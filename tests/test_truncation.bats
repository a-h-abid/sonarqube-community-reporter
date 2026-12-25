#!/usr/bin/env bats
# ==============================================================================
# test_truncation.bats — Detail lists cut off by the 10,000-result fetch cap
#
# Covers detection in fetch_all_metrics and the note in every report format.
# ==============================================================================

bats_require_minimum_version 1.5.0

REPO_ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)"
FIXTURES="${REPO_ROOT}/tests/fixtures"

setup() {
  # shellcheck source=../scripts/sonar-report.sh
  source "${REPO_ROOT}/scripts/sonar-report.sh"

  export SONAR_REPORT_TMP_DIR
  SONAR_REPORT_TMP_DIR=$(mktemp -d)
  OUT=$(mktemp -d)

  SONAR_URL="http://sonar.example.com"; SONAR_TOKEN="t"; SONAR_PROJECT_KEY="my-project"
  SONAR_BRANCH=""; SONAR_CLOUD="false"; SONAR_ORGANIZATION=""

  CUT='{"issues":{"fetched":10000,"total":23417},"hotspots":{"fetched":10400,"total":12000}}'
  ISSUE_NOTE="Issue list truncated: 10000 of 23417 issues fetched"
  HOTSPOT_NOTE="Hotspot list truncated: 10400 of 12000 hotspots fetched"

  TRUNCATED="${OUT}/truncated.json"
  jq --argjson t "$CUT" '.metadata.truncation = $t' \
    "${FIXTURES}/report_data.json" > "$TRUNCATED"
  # Second project truncated, first one complete.
  PORTFOLIO="${OUT}/portfolio.json"
  jq --argjson t "$CUT" '.portfolio.projects[1].metadata.truncation = $t' \
    "${FIXTURES}/portfolio_data.json" > "$PORTFOLIO"
  REPORTS="${OUT}/reports"
}

teardown() {
  rm -rf "$OUT" "$SONAR_REPORT_TMP_DIR"
}

# Mock the fetchers: <issues fetched> <issues total> <to-review fetched>
# <to-review total> <reviewed fetched> <reviewed total>
mock_fetch() {
  N_ISSUES="$1"; T_ISSUES="$2"; N_TODO="$3"; T_TODO="$4"; N_DONE="$5"; T_DONE="$6"
  fetch_quality_gate()       { echo '{"status":"OK","conditions":[]}'; }
  fetch_measures()           { echo '{"componentName":"P","measures":{}}'; }
  fetch_issues_summary()     { echo "{\"total\":${T_ISSUES}}"; }
  fetch_hotspots_summary()   { echo "{\"total\":$((T_TODO + T_DONE)),\"toReview\":${T_TODO},\"reviewed\":${T_DONE}}"; }
  fetch_all_issues()         { jq -nc --argjson n "$N_ISSUES" '[range($n) | {key: "I\(.)"}]'; }
  fetch_all_hotspots()       { jq -nc --argjson a "$N_TODO" --argjson b "$N_DONE" '[range($a) | {status:"TO_REVIEW"}] + [range($b) | {status:"REVIEWED"}]'; }
  fetch_last_analysis_date() { :; }
}

report() { find "$REPORTS" -name "$1" | head -1; }

# ===========================================================================
# Detection
# ===========================================================================

@test "fetch_all_metrics: records truncation when issues exceed the cap" {
  mock_fetch 10000 23417 1 1 0 0
  run --separate-stderr fetch_all_metrics
  [ "$status" -eq 0 ]
  [ "$(jq -c '.metadata.truncation' <<< "$output")" = '{"issues":{"fetched":10000,"total":23417}}' ]
}

@test "fetch_all_metrics: exactly 10,000 issues is not truncated" {
  mock_fetch 10000 10000 0 0 0 0
  run --separate-stderr fetch_all_metrics
  [ "$status" -eq 0 ]
  [ "$(jq '.metadata | has("truncation")' <<< "$output")" = "false" ]
}

@test "fetch_all_metrics: a total that moved mid-run below the cap is not truncated" {
  mock_fetch 120 123 5 6 0 0
  run --separate-stderr fetch_all_metrics
  [ "$status" -eq 0 ]
  [ "$(jq '.metadata | has("truncation")' <<< "$output")" = "false" ]
}

@test "fetch_all_metrics: hotspots are checked per review state" {
  # 12,000 hotspots in total, but neither state is over the cap.
  mock_fetch 1 1 6000 6000 6000 6000
  run --separate-stderr fetch_all_metrics
  [ "$status" -eq 0 ]
  [ "$(jq '.metadata | has("truncation")' <<< "$output")" = "false" ]

  # The reviewed state alone is over it.
  mock_fetch 1 1 400 400 10000 11600
  run --separate-stderr fetch_all_metrics
  [ "$status" -eq 0 ]
  [ "$(jq -c '.metadata.truncation' <<< "$output")" = '{"hotspots":{"fetched":10400,"total":12000}}' ]
}

@test "fetch_all_metrics: detects the cap through real pagination" {
  mock_fetch 0 5 0 0 0 0
  _METRICS_MAX_PAGES=2
  SONAR_API_PAGE_SIZE=2
  unset -f fetch_all_issues
  source <(sed -n '/^fetch_all_issues()/,/^}/p' "${REPO_ROOT}/scripts/lib/metrics.sh")
  sonar_api_get() {
    [[ "$1" == *"ps=2"* ]] || return 1
    local p="${1##*&p=}"; p="${p%%&*}"
    echo "{\"total\":5,\"issues\":[{\"key\":\"${p}a\"},{\"key\":\"${p}b\"}]}"
  }
  run --separate-stderr fetch_all_metrics
  [ "$status" -eq 0 ]
  [ "$(jq -c '.metadata.truncation' <<< "$output")" = '{"issues":{"fetched":4,"total":5}}' ]
}

# ===========================================================================
# Notes in single-project reports
# ===========================================================================

@test "main: every text format announces truncated lists" {
  run main --dry-run "$TRUNCATED" --formats json,md,html,csv,sarif --output-dir "$REPORTS"
  [ "$status" -eq 0 ]

  local f
  for f in "$(report '*.md')" "$(report '*.html')" "$(report '*_summary.csv')"; do
    grep -qF "$ISSUE_NOTE" "$f"
    grep -qF "$HOTSPOT_NOTE" "$f"
  done
  [ "$(jq '.metadata.truncation.issues.total' "$(report '*.json')")" -eq 23417 ]
  [ "$(jq '.runs[0].properties.truncation.issues.total' "$(report '*.sarif')")" -eq 23417 ]
}

@test "main: complete lists produce no truncation note in any format" {
  run main --dry-run "${FIXTURES}/report_data.json" --formats json,md,html,csv,sarif --output-dir "$REPORTS"
  [ "$status" -eq 0 ]
  run grep -rilE 'list truncated|"truncation"' "$REPORTS"
  [ "$status" -eq 1 ]
}

@test "generate_md_report: each note sits under its own heading" {
  generate_md_report "$TRUNCATED" "$REPORTS"
  local f; f=$(report '*.md')
  grep -A2 '^## Security Hotspots Details' "$f" | grep -qF "$HOTSPOT_NOTE"
  grep -A2 '^## Issues Details' "$f" | grep -qF "$ISSUE_NOTE"
}

@test "write_summary_csv: xlsx/ods summary sheet carries the rows" {
  write_summary_csv "$TRUNCATED" "${OUT}/s.csv"
  grep -q '^"Issue List Truncated","Issue list truncated' "${OUT}/s.csv"
  grep -q '^"Hotspot List Truncated","Hotspot list truncated' "${OUT}/s.csv"
}

@test "generate_html_report: a custom template shows the notes via existing placeholders" {
  printf '%s\n' '{{HOTSPOTS_TABLE}}' '{{FILTERS_NOTE}}' > "${OUT}/custom.tpl"
  HTML_TEMPLATE="${OUT}/custom.tpl"
  run generate_html_report "$TRUNCATED" "$REPORTS"
  [ "$status" -eq 0 ]
  local f; f=$(report '*.html')
  grep -qF "$ISSUE_NOTE" "$f"
  grep -qF "$HOTSPOT_NOTE" "$f"
}

@test "generate_html_report: truncation values are escaped" {
  jq '.metadata.truncation.issues.total = "<script>x</script>"' "$TRUNCATED" > "${OUT}/evil.json"
  run generate_html_report "${OUT}/evil.json" "$REPORTS"
  [ "$status" -eq 0 ]
  local f; f=$(report '*.html')
  grep -qF '&lt;script&gt;x' "$f"
  run grep -qF '<script>x' "$f"
  [ "$status" -eq 1 ]
}

@test "main: note says filters only saw the fetched issues" {
  run main --dry-run "$TRUNCATED" --max-issues 1 --formats md --output-dir "$REPORTS"
  [ "$status" -eq 0 ]
  grep -qF "$ISSUE_NOTE" "$(report '*.md')"
  grep -qF "Filters were applied to the fetched issues only." "$(report '*.md')"
}

# ===========================================================================
# Trend
# ===========================================================================

@test "main: trend counts are flagged when the current list is truncated" {
  run main --dry-run "$TRUNCATED" --compare-with "${FIXTURES}/report_data.json" --formats md --output-dir "$REPORTS"
  [ "$status" -eq 0 ]
  grep -qF "New and fixed issue counts against the baseline may be wrong." "$(report '*.md')"
}

@test "main: trend counts are flagged when only the baseline is truncated" {
  run main --dry-run "${FIXTURES}/report_data.json" --compare-with "$TRUNCATED" --formats md,html --output-dir "$REPORTS"
  [ "$status" -eq 0 ]
  local f
  for f in "$(report '*.md')" "$(report '*.html')"; do
    grep -qF "The baseline issue list was truncated. New and fixed issue counts" "$f"
    run grep -qF "Issue list truncated:" "$f"
    [ "$status" -eq 1 ]
  done
}

# ===========================================================================
# Portfolio
# ===========================================================================

@test "main: portfolio reports announce truncation for the affected project only" {
  run main --dry-run "$PORTFOLIO" --formats md,html,csv,sarif --output-dir "$REPORTS"
  [ "$status" -eq 0 ]

  local f
  for f in "$(report '*.md')" "$(report '*.html')" "$(report '*_summary.csv')"; do
    [ "$(grep -oF "$ISSUE_NOTE" "$f" | wc -l)" -eq 1 ]
    [ "$(grep -oF "$HOTSPOT_NOTE" "$f" | wc -l)" -eq 1 ]
  done
  local key
  key=$(jq -r '.portfolio.projects[1].metadata.projectKey' "$PORTFOLIO")
  grep -qF "\"Issue List Truncated (${key})\"" "$(report '*_summary.csv')"
  [ "$(jq -c '[.runs[].properties | has("truncation")]' "$(report '*.sarif')")" = "[false,true]" ]
}
