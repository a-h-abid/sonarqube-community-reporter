#!/usr/bin/env bash
# ==============================================================================
# metrics.sh — Fetch SonarQube measures, quality gate, issues, and hotspots
# ==============================================================================
# Source guard — prevent multiple inclusions
[[ -n "${_METRICS_SH_LOADED:-}" ]] && return 0
_METRICS_SH_LOADED=1

set -euo pipefail

_METRICS_SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=scripts/lib/api.sh
source "${_METRICS_SCRIPT_DIR}/api.sh"
# shellcheck source=scripts/lib/rule-details.sh
source "${_METRICS_SCRIPT_DIR}/rule-details.sh"

# ---------------------------------------------------------------------------
# Standard metric keys to fetch
# ---------------------------------------------------------------------------
METRIC_KEYS="bugs,vulnerabilities,code_smells,coverage,duplicated_lines_density"
METRIC_KEYS="${METRIC_KEYS},ncloc,sqale_index,sqale_debt_ratio"
METRIC_KEYS="${METRIC_KEYS},reliability_rating,security_rating,sqale_rating"
METRIC_KEYS="${METRIC_KEYS},security_hotspots_reviewed,security_review_rating"
METRIC_KEYS="${METRIC_KEYS},alert_status"
METRIC_KEYS="${METRIC_KEYS},new_bugs,new_vulnerabilities,new_code_smells"
METRIC_KEYS="${METRIC_KEYS},new_coverage,new_duplicated_lines_density"

# Page limit for the issue and hotspot detail lists. SonarQube refuses to return
# issues past the first 10,000, so 20 pages of 500 is all one query can yield.
_METRICS_MAX_PAGES=20

# ---------------------------------------------------------------------------
# fetch_quality_gate
#   Fetches the quality gate status for the project.
#   Output: JSON object with status and conditions.
# ---------------------------------------------------------------------------
fetch_quality_gate() {
  local project_key
  project_key=$(uri_encode "$SONAR_PROJECT_KEY")
  local branch_param=""
  [[ -n "${SONAR_BRANCH:-}" ]] && branch_param="&branch=$(uri_encode "$SONAR_BRANCH")"

  local response
  response=$(sonar_api_get "qualitygates/project_status?projectKey=${project_key}${branch_param}") || return 1

  # kcov-skip-start
  echo "$response" | jq '{
    status: .projectStatus.status,
    conditions: [
      .projectStatus.conditions[]? | {
        metric: .metricKey,
        status: .status,
        actualValue: .actualValue,
        errorThreshold: .errorThreshold,
        comparator: .comparator
      }
    ]
  }'
  # kcov-skip-end
}

# ---------------------------------------------------------------------------
# fetch_quality_gate_name
#   Fetches the name of the quality gate assigned to the project.
#   Output: gate name string, or empty when unavailable.
#   Note: get_by_project uses the `project` query param (not `projectKey`),
#   and is project-level (no branch parameter).
# ---------------------------------------------------------------------------
fetch_quality_gate_name() {
  local project_key
  project_key=$(uri_encode "$SONAR_PROJECT_KEY")

  local response
  response=$(sonar_api_get "qualitygates/get_by_project?project=${project_key}") || return 1

  echo "$response" | jq -r '.qualityGate.name // empty'
}

# ---------------------------------------------------------------------------
# fetch_quality_profiles
#   Fetches the quality profiles associated with the project (one per
#   language used). Output: JSON array of {key, name, language, languageName}.
#   Note: qualityprofiles/search uses the `project` query param and is
#   project-level (no branch parameter).
# ---------------------------------------------------------------------------
fetch_quality_profiles() {
  local project_key
  project_key=$(uri_encode "$SONAR_PROJECT_KEY")

  local response
  response=$(sonar_api_get "qualityprofiles/search?project=${project_key}") || return 1

  # kcov-skip-start
  echo "$response" | jq '[.profiles[]? | {
    key: .key,
    name: .name,
    language: .language,
    languageName: .languageName
  }]'
  # kcov-skip-end
}

# ---------------------------------------------------------------------------
# fetch_measures
#   Fetches all key metrics for the project.
#   Output: JSON object with metric key-value pairs.
# ---------------------------------------------------------------------------
fetch_measures() {
  local project_key
  project_key=$(uri_encode "$SONAR_PROJECT_KEY")
  local branch_param=""
  [[ -n "${SONAR_BRANCH:-}" ]] && branch_param="&branch=$(uri_encode "$SONAR_BRANCH")"

  local response
  response=$(sonar_api_get "measures/component?component=${project_key}&metricKeys=${METRIC_KEYS}${branch_param}") || return 1

  # Transform into a convenient key-value map. SonarQube puts the value of
  # new_* metrics under .period (older versions: .periods), not in .value.
  # kcov-skip-start
  echo "$response" | jq '{
    measures: (
      [.component.measures[]? | {(.metric): (.value // .period.value // .periods[0].value)}] | add // {}
    ),
    componentName: .component.name,
    componentKey: .component.key,
    qualifier: .component.qualifier
  }'
  # kcov-skip-end
}

# ---------------------------------------------------------------------------
# fetch_issues_summary
#   Fetches aggregate issue counts using facets (no bulk issue fetch).
#   Output: JSON object with counts by type and severity.
# ---------------------------------------------------------------------------
fetch_issues_summary() {
  local project_key
  project_key=$(uri_encode "$SONAR_PROJECT_KEY")
  local branch_param=""
  [[ -n "${SONAR_BRANCH:-}" ]] && branch_param="&branch=$(uri_encode "$SONAR_BRANCH")"

  local response
  response=$(sonar_api_get "issues/search?componentKeys=${project_key}&issueStatuses=OPEN,CONFIRMED&facets=types,severities&ps=1${branch_param}") || return 1

  # kcov-skip-start
  echo "$response" | jq '{
    total: .total,
    byType: (
      [.facets[]? | select(.property == "types") | .values[]? | {(.val): .count}] | add // {}
    ),
    bySeverity: (
      [.facets[]? | select(.property == "severities") | .values[]? | {(.val): .count}] | add // {}
    )
  }'
  # kcov-skip-end
}

# ---------------------------------------------------------------------------
# _hotspots_project_param <project_key>
#   Query parameters that select the project on hotspots/search. SonarQube 10.2
#   renamed `projectKey` to `project` and 26.10 dropped the old name. Servers
#   ignore the name they do not know, so sending both works on every version.
# ---------------------------------------------------------------------------
_hotspots_project_param() {
  local key_enc
  key_enc=$(uri_encode "$1")
  printf 'project=%s&projectKey=%s' "$key_enc" "$key_enc"
}

# ---------------------------------------------------------------------------
# fetch_hotspots_summary
#   Fetches security hotspot counts.
#   Output: JSON object with total, toReview, and reviewed counts.
# ---------------------------------------------------------------------------
fetch_hotspots_summary() {
  local project_param
  project_param=$(_hotspots_project_param "${SONAR_PROJECT_KEY}")
  local branch_param=""
  [[ -n "${SONAR_BRANCH:-}" ]] && branch_param="&branch=$(uri_encode "$SONAR_BRANCH")"

  # Fetch TO_REVIEW hotspots count
  local to_review_response
  to_review_response=$(sonar_api_get "hotspots/search?${project_param}&status=TO_REVIEW&ps=1${branch_param}") || return 1

  local to_review
  to_review=$(echo "$to_review_response" | jq '.paging.total // 0')

  # Fetch REVIEWED hotspots count
  local reviewed_response
  reviewed_response=$(sonar_api_get "hotspots/search?${project_param}&status=REVIEWED&ps=1${branch_param}") || return 1

  local reviewed
  reviewed=$(echo "$reviewed_response" | jq '.paging.total // 0')

  local total=$((to_review + reviewed))

  jq -n --argjson total "$total" \
        --argjson toReview "$to_review" \
        --argjson reviewed "$reviewed" \
    '{total: $total, toReview: $toReview, reviewed: $reviewed}'
}

# ---------------------------------------------------------------------------
# fetch_all_issues
#   Fetches all unresolved issues using pagination, sorted by severity, and
#   tags each with `newCode` (true when raised in the new code period).
#   `newCode` is omitted when the new code period lookup fails.
#   New code issues beyond the page limit of the full list are added to it.
#   Output: JSON array of issue objects.
# ---------------------------------------------------------------------------
fetch_all_issues() {
  local project_key
  project_key=$(uri_encode "$SONAR_PROJECT_KEY")

  local params=("componentKeys=${project_key}" "issueStatuses=OPEN,CONFIRMED" "s=SEVERITY" "asc=false")
  [[ -n "${SONAR_BRANCH:-}" ]] && params+=("branch=$(uri_encode "$SONAR_BRANCH")")

  local all_issues
  all_issues=$(sonar_api_paginated "issues/search" ".issues" "$_METRICS_MAX_PAGES" "${params[@]}") || return 1

  # Issues raised in the new code period — the ones behind the new_violations /
  # new_* counts. Optional: degrade to no tagging on failure.
  local new_code_issues
  if ! new_code_issues=$(sonar_api_paginated "issues/search" ".issues" "$_METRICS_MAX_PAGES" "${params[@]}" "inNewCodePeriod=true"); then
    new_code_issues="null"
    log_warn "Failed to fetch new code period issues; issues will not be tagged as new"
  fi

  # kcov-skip-start
  {
    echo "$all_issues"
    echo "$new_code_issues"
  } | jq -s '
    def key_set: map({key: (.key // empty), value: true}) | from_entries;
    def severity_order:
      {BLOCKER: 0, CRITICAL: 1, MAJOR: 2, MINOR: 3, INFO: 4}[.severity // ""] // 5;
    (.[0] // []) as $listed
    | .[1] as $newIssues
    | (if $newIssues == null then null else ($newIssues | key_set) end) as $newKeys
    # The full list stops at the page limit, so it can lack new code issues of
    # the lowest severities. Add those back, keeping the severity order that
    # the display filters rely on (sort_by is stable).
    | ($listed | key_set) as $listedKeys
    | [($newIssues // [])[] | select(.key != null and ($listedKeys[.key] | not))] as $missing
    | (if $missing == [] then $listed else ($listed + $missing | sort_by(severity_order)) end)
    | [.[] | {
    key: .key,
    severity: .severity,
    type: .type,
    message: .message,
    component: .component,
    line: .line,
    startLine: (.textRange.startLine // .line),
    endLine: (.textRange.endLine // .line),
    rule: .rule,
    effort: .effort,
    creationDate: .creationDate
  } + (if $newKeys == null then {} else {newCode: ($newKeys[.key] == true)} end)]'
  # kcov-skip-end
}

# ---------------------------------------------------------------------------
# fetch_all_hotspots
#   Fetches all security hotspots for both review states, and tags each with
#   `newCode` (true when raised in the new code period). `newCode` is omitted
#   when the new code period lookup fails.
#   Output: JSON array of hotspot objects.
# ---------------------------------------------------------------------------
fetch_all_hotspots() {
  local base_params
  base_params=("$(_hotspots_project_param "${SONAR_PROJECT_KEY}")")
  [[ -n "${SONAR_BRANCH:-}" ]] && base_params+=("branch=$(uri_encode "$SONAR_BRANCH")")

  local to_review_params=("${base_params[@]}" "status=TO_REVIEW")
  local reviewed_params=("${base_params[@]}" "status=REVIEWED")

  local to_review_hotspots
  to_review_hotspots=$(sonar_api_paginated "hotspots/search" ".hotspots" "$_METRICS_MAX_PAGES" "${to_review_params[@]}") || return 1

  local reviewed_hotspots
  reviewed_hotspots=$(sonar_api_paginated "hotspots/search" ".hotspots" "$_METRICS_MAX_PAGES" "${reviewed_params[@]}") || return 1

  # Hotspots are not part of new_violations, but SonarQube 26 reports the same
  # findings as issues, which are tagged. Optional, as for issues.
  local new_code_hotspots
  if ! new_code_hotspots=$(sonar_api_paginated "hotspots/search" ".hotspots" "$_METRICS_MAX_PAGES" "${base_params[@]}" "inNewCodePeriod=true"); then
    new_code_hotspots="null"
    log_warn "Failed to fetch new code period hotspots; hotspots will not be tagged as new"
  fi

  # kcov-skip-start
  {
    echo "$to_review_hotspots"
    echo "$reviewed_hotspots"
    echo "$new_code_hotspots"
  } | jq -s '
    (if .[2] == null then null
     else (.[2] | map({key: (.key // empty), value: true}) | from_entries) end) as $newKeys
    | (.[0] + .[1]) // [] | map({
    key: .key,
    status: .status,
    resolution: (.resolution // ""),
    vulnerabilityProbability: (.vulnerabilityProbability // .probability // ""),
    securityCategory: (.securityCategory // ""),
    message: (.message // .vulnerabilityDescription // ""),
    component: .component,
    line: .line,
    startLine: (.textRange.startLine // .line),
    endLine: (.textRange.endLine // .line),
    rule: (.ruleKey // .rule // ""),
    author: (.author // ""),
    creationDate: (.creationDate // ""),
    updateDate: (.updateDate // "")
  } + (if $newKeys == null then {} else {newCode: ($newKeys[.key // ""] == true)} end))'
  # kcov-skip-end
}

# ---------------------------------------------------------------------------
# fetch_last_analysis_date
#   Fetches the latest analysis timestamp for the project.
#   Output: ISO-8601 timestamp string, or empty when unavailable.
# ---------------------------------------------------------------------------
fetch_last_analysis_date() {
  local project_key
  project_key=$(uri_encode "$SONAR_PROJECT_KEY")
  local branch_param=""
  [[ -n "${SONAR_BRANCH:-}" ]] && branch_param="&branch=$(uri_encode "$SONAR_BRANCH")"

  local response
  response=$(sonar_api_get "project_analyses/search?project=${project_key}&ps=1${branch_param}") || return 1

  echo "$response" | jq -r '.analyses[0].date // empty'
}

# ---------------------------------------------------------------------------
# fetch_all_metrics
#   Fetches everything and assembles a unified JSON object.
#   Output: Complete JSON report data.
# ---------------------------------------------------------------------------
fetch_all_metrics() {
  log_info "Fetching quality gate status ..."
  local quality_gate
  quality_gate=$(fetch_quality_gate) || { log_error "Failed to fetch quality gate"; return 1; }
  log_ok "Quality gate fetched"

  log_info "Fetching project measures ..."
  local measures
  measures=$(fetch_measures) || { log_error "Failed to fetch measures"; return 1; }
  log_ok "Measures fetched"

  log_info "Fetching issues summary ..."
  local issues_summary
  issues_summary=$(fetch_issues_summary) || { log_error "Failed to fetch issues"; return 1; }
  log_ok "Issues summary fetched"

  log_info "Fetching security hotspots ..."
  local hotspots_summary
  hotspots_summary=$(fetch_hotspots_summary) || { log_error "Failed to fetch hotspots"; return 1; }
  log_ok "Hotspots summary fetched"

  log_info "Fetching all issues ..."
  local all_issues
  all_issues=$(fetch_all_issues) || { log_error "Failed to fetch issues"; return 1; }
  log_ok "Issues fetched"

  log_info "Fetching security hotspot details ..."
  local all_hotspots
  all_hotspots=$(fetch_all_hotspots) || { log_error "Failed to fetch hotspot details"; return 1; }
  log_ok "Hotspot details fetched"

  if [[ -n "${INCLUDE_RULE_DESCRIPTIONS:-}" ]] || [[ "${INCLUDE_CODE_SNIPPETS:-false}" == "true" ]]; then
    log_info "Enriching issue details ..."
    all_issues=$(enrich_issue_objects "$all_issues") || {
      log_error "Failed to enrich issue details"
      return 1
    }
    log_ok "Issues enriched"

    log_info "Enriching hotspot details ..."
    all_hotspots=$(enrich_hotspot_objects "$all_hotspots") || {
      log_error "Failed to enrich hotspot details"
      return 1
    }
    log_ok "Hotspots enriched"
  fi

  local last_analysis_date=""
  if [[ "${SONAR_CLOUD:-false}" == "true" ]]; then
    log_info "Skipping last analysis date (not available on SonarCloud)"
  else
    log_info "Fetching last analysis date ..."
    if last_analysis_date=$(fetch_last_analysis_date); then
      if [[ -n "$last_analysis_date" ]]; then
        log_ok "Last analysis date fetched"
      else
        log_warn "Last analysis date is unavailable for this project"
      fi
    else
      log_warn "Failed to fetch last analysis date; continuing without it"
      last_analysis_date=""
    fi
  fi

  # Quality gate name — only fetched when INCLUDE_QUALITY_GATE_NAME is enabled.
  # Audit metadata: failures degrade gracefully (logged) and never abort the run.
  local quality_gate_name_json="null"
  if [[ "${INCLUDE_QUALITY_GATE_NAME:-false}" == "true" ]]; then
    log_info "Fetching quality gate name ..."
    local qgn=""
    if qgn=$(fetch_quality_gate_name); then
      log_ok "Quality gate name fetched"
    else
      log_warn "Failed to fetch quality gate name; continuing without it"
      qgn=""
    fi
    quality_gate_name_json=$(jq -n --arg n "$qgn" '$n')
  fi

  # Quality profiles — only fetched when INCLUDE_QUALITY_PROFILES is enabled.
  local quality_profiles_json="null"
  if [[ "${INCLUDE_QUALITY_PROFILES:-false}" == "true" ]]; then
    log_info "Fetching quality profiles ..."
    if quality_profiles_json=$(fetch_quality_profiles); then
      log_ok "Quality profiles fetched"
    else
      log_warn "Failed to fetch quality profiles; continuing without them"
      quality_profiles_json="[]"
    fi
  fi

  # Assemble the complete report data
  local report_date
  report_date=$(date -u '+%Y-%m-%dT%H:%M:%SZ')

  # Normalize SONAR_CLOUD to a JSON boolean literal for jq --argjson
  local sonar_cloud_bool="false"
  [[ "${SONAR_CLOUD:-false}" == "true" ]] && sonar_cloud_bool="true"

  # Build enrichment metadata block — only populated when any flag is on.
  local enrichment_json="null"
  if [[ -n "${INCLUDE_RULE_DESCRIPTIONS:-}" ]] || [[ "${INCLUDE_CODE_SNIPPETS:-false}" == "true" ]]; then
    local cs_bool="false"
    [[ "${INCLUDE_CODE_SNIPPETS:-false}" == "true" ]] && cs_bool="true"
    enrichment_json=$(jq -n \
      --arg ruleDescriptions "${INCLUDE_RULE_DESCRIPTIONS:-}" \
      --argjson codeSnippets "$cs_bool" \
      --argjson snippetContext "${SNIPPET_CONTEXT:-3}" \
      '{ruleDescriptions: $ruleDescriptions, codeSnippets: $codeSnippets, snippetContext: $snippetContext}')
  fi

  # Pipe large JSON data via stdin to avoid "Argument list too long" errors
  # when the issues list is large enough to exceed the OS ARG_MAX limit.
  # kcov-skip-start
  {
    echo "$quality_gate"
    echo "$measures"
    echo "$issues_summary"
    echo "$hotspots_summary"
    echo "$all_issues"
    echo "$all_hotspots"
  } | jq -s \
    --arg projectKey "${SONAR_PROJECT_KEY}" \
    --arg branch "${SONAR_BRANCH:-main}" \
    --arg sonarUrl "${SONAR_URL}" \
    --arg reportDate "$report_date" \
    --arg lastAnalysisDate "$last_analysis_date" \
    --arg analysisId "${ANALYSIS_ID:-}" \
    --argjson sonarCloud "$sonar_cloud_bool" \
    --arg organization "${SONAR_ORGANIZATION:-}" \
    --argjson enrichment "$enrichment_json" \
    --argjson qualityGateName "$quality_gate_name_json" \
    --argjson qualityProfiles "$quality_profiles_json" \
    --argjson fetchCap "$((_METRICS_MAX_PAGES * SONAR_API_PAGE_SIZE))" \
    '
    # A list is truncated only when its query hit the cap AND the server counts
    # more. Comparing totals alone would misfire when an analysis lands between
    # the count and the list request. Hotspots are fetched per review state.
    def cut($fetched; $total): $fetched >= $fetchCap and ($total // 0) > $fetched;
    (.[4] | length) as $issuesFetched
    | ([.[5][] | select(.status == "TO_REVIEW")] | length) as $toReviewFetched
    | ([.[5][] | select(.status == "REVIEWED")] | length) as $reviewedFetched
    | ((if cut($issuesFetched; .[2].total)
        then {issues: {fetched: $issuesFetched, total: .[2].total}} else {} end)
      + (if cut($toReviewFetched; .[3].toReview) or cut($reviewedFetched; .[3].reviewed)
         then {hotspots: {fetched: (.[5] | length), total: .[3].total}} else {} end)) as $truncation
    | {
      metadata: ({
        projectKey: $projectKey,
        projectName: .[1].componentName,
        branch: $branch,
        sonarUrl: $sonarUrl,
        reportDate: $reportDate,
        lastAnalysisDate: $lastAnalysisDate,
        analysisId: $analysisId,
        sonarCloud: $sonarCloud,
        organization: $organization
      } + (if $enrichment == null then {} else {enrichment: $enrichment} end)
        + (if $qualityGateName == null then {} else {qualityGateName: $qualityGateName} end)
        + (if $qualityProfiles == null then {} else {qualityProfiles: $qualityProfiles} end)
        + (if $truncation == {} then {} else {truncation: $truncation} end)),
      qualityGate: .[0],
      measures: .[1].measures,
      issuesSummary: .[2],
      hotspotsSummary: .[3],
      issues: .[4],
      hotspots: .[5]
    }'
  # kcov-skip-end
}
