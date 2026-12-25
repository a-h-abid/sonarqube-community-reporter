#!/usr/bin/env bash
# ==============================================================================
# sonar-report.sh — Main entrypoint: fetch SonarQube analysis data & generate
#                    reports in JSON, Markdown, HTML, PDF, XLSX, ODS, CSV, and SARIF.
# ==============================================================================
# HELP_BEGIN
# Usage:
#   ./scripts/sonar-report.sh [OPTIONS]
#
# Options:
#   --url URL              SonarQube/SonarCloud base URL (env: SONAR_URL)
#   --token TOKEN          Authentication token          (env: SONAR_TOKEN)
#   --project-key KEY      Project key. Repeat the flag or pass a comma-separated
#                          list to aggregate multiple projects into one rolled-up
#                          portfolio report.           (env: SONAR_PROJECT_KEY)
#   --project-keys LIST    Alias for --project-key (comma-separated list).
#                                                       (env: SONAR_PROJECT_KEY)
#   --branch BRANCH        Branch name (optional)       (env: SONAR_BRANCH)
#   --task-id ID           CE task ID to poll           (env: SONAR_TASK_ID)
#   --formats FMT          Comma-separated: json,md,html,pdf,xlsx,ods,csv,sarif
#                                                       (env: REPORT_FORMATS)
#   --output-dir DIR       Output directory             (env: REPORT_OUTPUT_DIR)
#   --html-template PATH   Use a custom HTML template file instead of the bundled
#                          default. Affects the HTML report and the PDF derived
#                          from it.                     (env: HTML_TEMPLATE)
#   --sonarcloud           Use SonarCloud API (auto-detected from URL)
#                                                       (env: SONAR_CLOUD)
#   --organization ORG     SonarCloud organization key  (env: SONAR_ORGANIZATION)
#   --wait                 Wait for analysis to finish before generating report
#   --no-wait              Skip analysis polling (default)
#   --poll-interval SECS   Poll interval                (env: POLL_INTERVAL)
#   --poll-timeout SECS    Poll timeout                 (env: POLL_TIMEOUT)
#   --fail-on-gate         Exit 1 if quality gate failed
#   --compare-with FILE    Compare this run against a previously saved report
#                          data JSON file (baseline) and add a "Trend /
#                          Changes since last report" section to every report
#                                                       (env: COMPARE_WITH)
#   --fail-on-regression   Exit 1 when the comparison shows a regression: a key
#                          metric worsened or the quality gate turned to ERROR.
#                          Requires --compare-with.  (env: FAIL_ON_REGRESSION)
#   --dry-run FILE         Skip API calls; regenerate reports from a saved
#                          report data JSON file        (env: DRY_RUN_FILE)
#   --notify-webhook URL   Post a summary notification to a Slack/Teams/generic
#                          webhook URL after report generation
#                                                       (env: NOTIFY_WEBHOOK)
#   --include-rule-descriptions[=MODE]
#                          Include rule "Why is this an issue?" / "What's the
#                          risk?" text. MODE: short (default — first paragraph)
#                          or full (entire section).
#                                                       (env: INCLUDE_RULE_DESCRIPTIONS)
#   --include-code-snippets
#                          Include affected code snippets in HTML/PDF reports.
#                                                       (env: INCLUDE_CODE_SNIPPETS)
#   --snippet-context N    Lines of context around the affected lines (default: 3)
#                                                       (env: SNIPPET_CONTEXT)
#   --include-quality-profiles
#                          Show the Quality Profiles (rule sets, one per language)
#                          applied during analysis, in all report formats.
#                                                       (env: INCLUDE_QUALITY_PROFILES)
#   --include-quality-gate-name
#                          Show the name of the Quality Gate applied during
#                          analysis, in all report formats.
#                                                       (env: INCLUDE_QUALITY_GATE_NAME)
#   --severity-threshold SEV
#                          Show only issues at this severity or higher
#                          (BLOCKER, CRITICAL, MAJOR, MINOR, INFO). Limits what is
#                          shown in every format; summary counts stay full.
#                                                       (env: SEVERITY_THRESHOLD)
#   --issue-types TYPES    Show only these comma-separated issue types
#                          (BUG, VULNERABILITY, CODE_SMELL).
#                                                       (env: ISSUE_TYPES)
#   --max-issues N         Show at most N issues (highest severity kept), applied
#                          after the severity/type filters.
#                                                       (env: MAX_ISSUES)
#   --concurrency N        Parallel API workers for portfolio projects and
#                          enrichment lookups (default: 4; 1 = sequential).
#                                                       (env: CONCURRENCY)
#   --http-retries N       Retries for transient API failures — connection
#                          errors, timeouts, HTTP 408/429/502/503/504
#                          (default: 3; 0 = off)        (env: HTTP_RETRIES)
#   --http-retry-delay SECS
#                          Base retry backoff, doubled on each retry
#                          (default: 2)                 (env: HTTP_RETRY_DELAY)
#   --http-connect-timeout SECS
#                          Connection timeout per API request (default: 10)
#                                                       (env: HTTP_CONNECT_TIMEOUT)
#   --http-timeout SECS    Total timeout per API request (default: 120;
#                          0 = unlimited)               (env: HTTP_TIMEOUT)
#   --config FILE          Load configuration from FILE (default: auto-detect
#                          .sonar-report.yml or sonar-report.conf)
#   -h, --help             Show this help
#
# Configuration precedence (highest to lowest):
#   1. CLI flags (--url, --token, etc.)
#   2. Environment variables (SONAR_URL, SONAR_TOKEN, etc.)
#   3. Config file (.sonar-report.yml or sonar-report.conf)
#   4. Built-in defaults
# HELP_END
# ==============================================================================
set -euo pipefail

# Require bash 4.4+: the scripts run under `set -u`, which errors on empty-array
# expansion in bash older than 4.4 (and `declare -g` needs 4.2). This runs before
# the library `source`s, so the `log_*` helpers don't exist yet — use plain echo.
if (( BASH_VERSINFO[0] < 4 || (BASH_VERSINFO[0] == 4 && BASH_VERSINFO[1] < 4) )); then
  echo "Error: requires bash 4.4+ (found ${BASH_VERSINFO[0]}.${BASH_VERSINFO[1]}.${BASH_VERSINFO[2]:-0})." >&2
  echo "Upgrade bash, or run via the project's Docker image (it bundles bash 5.2)." >&2
  exit 1
fi

_MAIN_SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# Every setting that can come from the environment.
_SETTING_VARS=(
  SONAR_URL SONAR_TOKEN SONAR_PROJECT_KEY SONAR_BRANCH SONAR_TASK_ID
  SONAR_ORGANIZATION SONAR_CLOUD REPORT_FORMATS REPORT_OUTPUT_DIR HTML_TEMPLATE
  POLL_INTERVAL POLL_TIMEOUT ANALYSIS_ID DRY_RUN_FILE NOTIFY_WEBHOOK
  INCLUDE_RULE_DESCRIPTIONS INCLUDE_CODE_SNIPPETS SNIPPET_CONTEXT
  INCLUDE_QUALITY_PROFILES INCLUDE_QUALITY_GATE_NAME
  SEVERITY_THRESHOLD ISSUE_TYPES MAX_ISSUES
  WAIT_FOR_ANALYSIS FAIL_ON_GATE COMPARE_WITH FAIL_ON_REGRESSION
  CONCURRENCY HTTP_RETRIES HTTP_RETRY_DELAY HTTP_CONNECT_TIMEOUT HTTP_TIMEOUT
)

# Source .env from parent directory if it exists.
# WARNING: The .env file is sourced as shell code; only use trusted content.
# It only fills in what the real environment leaves unset or empty: a stale
# value (or an empty SONAR_TOKEN=) must not replace one the caller exported.
if [[ -f "${_MAIN_SCRIPT_DIR}/../.env" ]]; then
  # -g: this file may be sourced from inside a function.
  declare -gA _EXPORTED_SETTINGS=()
  for _var in "${_SETTING_VARS[@]}"; do
    [[ -n "${!_var:-}" ]] && _EXPORTED_SETTINGS["$_var"]="${!_var}"
  done
  # shellcheck source=/dev/null
  source "${_MAIN_SCRIPT_DIR}/../.env"
  for _var in "${!_EXPORTED_SETTINGS[@]}"; do
    printf -v "$_var" '%s' "${_EXPORTED_SETTINGS[$_var]}"
  done
fi

# ===========================================================================
# Snapshot environment variables set before defaults/config
# (These take precedence over config file values and defaults)
# Taken before the libraries are sourced: they assign defaults of their own
# (e.g. SONAR_CLOUD=false), which must not be mistaken for environment input.
# ===========================================================================
_ENV_SNAPSHOT_VARS=""
for _var in "${_SETTING_VARS[@]}"; do
  if [[ -n "${!_var:-}" ]]; then
    _ENV_SNAPSHOT_VARS="${_ENV_SNAPSHOT_VARS} ${_var}"
  fi
done

# Source library modules
# shellcheck source=scripts/lib/api.sh
source "${_MAIN_SCRIPT_DIR}/lib/api.sh"
# shellcheck source=scripts/lib/config.sh
source "${_MAIN_SCRIPT_DIR}/lib/config.sh"
# shellcheck source=scripts/lib/metrics.sh
source "${_MAIN_SCRIPT_DIR}/lib/metrics.sh"
# shellcheck source=scripts/lib/report-json.sh
source "${_MAIN_SCRIPT_DIR}/lib/report-json.sh"
# shellcheck source=scripts/lib/report-md.sh
source "${_MAIN_SCRIPT_DIR}/lib/report-md.sh"
# shellcheck source=scripts/lib/report-html.sh
source "${_MAIN_SCRIPT_DIR}/lib/report-html.sh"
# shellcheck source=scripts/lib/report-pdf.sh
source "${_MAIN_SCRIPT_DIR}/lib/report-pdf.sh"
# shellcheck source=scripts/lib/report-xlsx.sh
source "${_MAIN_SCRIPT_DIR}/lib/report-xlsx.sh"
# shellcheck source=scripts/lib/report-ods.sh
source "${_MAIN_SCRIPT_DIR}/lib/report-ods.sh"
# shellcheck source=scripts/lib/report-csv.sh
source "${_MAIN_SCRIPT_DIR}/lib/report-csv.sh"
# shellcheck source=scripts/lib/report-sarif.sh
source "${_MAIN_SCRIPT_DIR}/lib/report-sarif.sh"
# shellcheck source=scripts/lib/filter.sh
source "${_MAIN_SCRIPT_DIR}/lib/filter.sh"
# shellcheck source=scripts/lib/trend.sh
source "${_MAIN_SCRIPT_DIR}/lib/trend.sh"
# shellcheck source=scripts/lib/portfolio.sh
source "${_MAIN_SCRIPT_DIR}/lib/portfolio.sh"
# shellcheck source=scripts/lib/notify.sh
source "${_MAIN_SCRIPT_DIR}/lib/notify.sh"
# shellcheck source=scripts/wait-for-analysis.sh
source "${_MAIN_SCRIPT_DIR}/wait-for-analysis.sh"

WAIT_FOR_ANALYSIS="${WAIT_FOR_ANALYSIS:-false}"
FAIL_ON_GATE="${FAIL_ON_GATE:-false}"
FAIL_ON_REGRESSION="${FAIL_ON_REGRESSION:-false}"
REQUESTED_FORMATS=()
# Accumulates every project key requested (repeated --project-key flags and/or
# comma-separated values). 1 key → single-project report; 2+ → portfolio.
SONAR_PROJECT_KEYS=()

# ---------------------------------------------------------------------------
# apply_defaults — Sets default values for any variable not already configured
#   Called after config file loading to ensure precedence: env > config > defaults
# ---------------------------------------------------------------------------
apply_defaults() {
  [[ -z "${SONAR_URL:-}" ]]                 && SONAR_URL="http://localhost:9000"
  [[ -z "${SONAR_TOKEN:-}" ]]               && SONAR_TOKEN=""
  [[ -z "${SONAR_PROJECT_KEY:-}" ]]         && SONAR_PROJECT_KEY=""
  [[ -z "${SONAR_BRANCH:-}" ]]              && SONAR_BRANCH=""
  [[ -z "${SONAR_TASK_ID:-}" ]]             && SONAR_TASK_ID=""
  [[ -z "${SONAR_ORGANIZATION:-}" ]]        && SONAR_ORGANIZATION=""
  [[ -z "${SONAR_CLOUD:-}" ]]               && SONAR_CLOUD="false"
  [[ -z "${REPORT_FORMATS:-}" ]]            && REPORT_FORMATS="json,md,html,pdf,xlsx,ods"
  [[ -z "${REPORT_OUTPUT_DIR:-}" ]]         && REPORT_OUTPUT_DIR="./reports"
  [[ -z "${HTML_TEMPLATE:-}" ]]             && HTML_TEMPLATE=""
  [[ -z "${POLL_INTERVAL:-}" ]]             && POLL_INTERVAL="5"
  [[ -z "${POLL_TIMEOUT:-}" ]]              && POLL_TIMEOUT="300"
  [[ -z "${ANALYSIS_ID:-}" ]]               && ANALYSIS_ID=""
  [[ -z "${DRY_RUN_FILE:-}" ]]              && DRY_RUN_FILE=""
  [[ -z "${NOTIFY_WEBHOOK:-}" ]]            && NOTIFY_WEBHOOK=""
  [[ -z "${INCLUDE_RULE_DESCRIPTIONS:-}" ]] && INCLUDE_RULE_DESCRIPTIONS=""
  [[ -z "${INCLUDE_CODE_SNIPPETS:-}" ]]     && INCLUDE_CODE_SNIPPETS="false"
  [[ -z "${SNIPPET_CONTEXT:-}" ]]           && SNIPPET_CONTEXT="3"
  [[ -z "${INCLUDE_QUALITY_PROFILES:-}" ]]  && INCLUDE_QUALITY_PROFILES="false"
  [[ -z "${INCLUDE_QUALITY_GATE_NAME:-}" ]] && INCLUDE_QUALITY_GATE_NAME="false"
  [[ -z "${SEVERITY_THRESHOLD:-}" ]]        && SEVERITY_THRESHOLD=""
  [[ -z "${ISSUE_TYPES:-}" ]]               && ISSUE_TYPES=""
  [[ -z "${MAX_ISSUES:-}" ]]                && MAX_ISSUES=""
  [[ -z "${WAIT_FOR_ANALYSIS:-}" ]]         && WAIT_FOR_ANALYSIS="false"
  [[ -z "${FAIL_ON_GATE:-}" ]]              && FAIL_ON_GATE="false"
  [[ -z "${COMPARE_WITH:-}" ]]              && COMPARE_WITH=""
  [[ -z "${FAIL_ON_REGRESSION:-}" ]]        && FAIL_ON_REGRESSION="false"
  [[ -z "${CONCURRENCY:-}" ]]               && CONCURRENCY="4"
  [[ -z "${HTTP_RETRIES:-}" ]]              && HTTP_RETRIES="3"
  [[ -z "${HTTP_RETRY_DELAY:-}" ]]          && HTTP_RETRY_DELAY="2"
  [[ -z "${HTTP_CONNECT_TIMEOUT:-}" ]]      && HTTP_CONNECT_TIMEOUT="10"
  [[ -z "${HTTP_TIMEOUT:-}" ]]              && HTTP_TIMEOUT="120"

  return 0
}

# ===========================================================================
# CLI Argument Parsing
# ===========================================================================
show_help() {
  sed -n '/^# HELP_BEGIN$/,/^# HELP_END$/{/^# HELP_BEGIN$/d; /^# HELP_END$/d; s/^# \?//; p}' "$0"
  exit 0
}

# usage_error <message> — report a command-line mistake and exit non-zero, so
# a mistyped flag fails the pipeline instead of ending "successfully" with no
# report.
usage_error() {
  log_error "$1"
  log_info "Run with --help for usage information"
  exit 1
}

# ---------------------------------------------------------------------------
# append_project_keys <value>
#   Splits a (possibly comma-separated) value and appends each non-empty key to
#   the SONAR_PROJECT_KEYS array. Called once per --project-key/--project-keys
#   flag, so repeated flags and comma lists both accumulate.
# ---------------------------------------------------------------------------
append_project_keys() {
  local raw="$1"
  local -a parts=()
  local p
  IFS=',' read -ra parts <<< "$raw"
  for p in "${parts[@]}"; do
    p="${p//[[:space:]]/}"
    [[ -n "$p" ]] && SONAR_PROJECT_KEYS+=("$p")
  done
}

# ---------------------------------------------------------------------------
# normalize_project_keys
#   Reconciles the SONAR_PROJECT_KEYS array with the SONAR_PROJECT_KEY scalar.
#   When no key was supplied on the CLI, the scalar (from env/config/default,
#   which may itself be a comma list) seeds the array. SONAR_PROJECT_KEY is then
#   set to the first key so single-project code paths keep working unchanged.
# ---------------------------------------------------------------------------
normalize_project_keys() {
  if [[ "${#SONAR_PROJECT_KEYS[@]}" -eq 0 ]] && [[ -n "${SONAR_PROJECT_KEY:-}" ]]; then
    append_project_keys "$SONAR_PROJECT_KEY"
  fi
  if [[ "${#SONAR_PROJECT_KEYS[@]}" -gt 0 ]]; then
    SONAR_PROJECT_KEY="${SONAR_PROJECT_KEYS[0]}"
  fi
}

parse_args() {
  while [[ $# -gt 0 ]]; do
    # Options that take a value must be followed by one. Another option in
    # its place means the value was left out (e.g. an empty unquoted variable
    # in a CI script): "--branch --fail-on-gate" would otherwise swallow the
    # gate switch as the branch name and silently turn enforcement off.
    case "$1" in
      --url|--token|--project-key|--project-keys|--branch|--task-id|--formats|\
      --output-dir|--html-template|--organization|--poll-interval|--poll-timeout|\
      --compare-with|--dry-run|--notify-webhook|--config|--snippet-context|\
      --severity-threshold|--issue-types|--max-issues|--concurrency|--http-retries|\
      --http-retry-delay|--http-connect-timeout|--http-timeout)
        if [[ $# -lt 2 ]]; then
          usage_error "Option $1 requires a value"
        fi
        if [[ "$2" == --* ]] || [[ "$2" == "-h" ]]; then
          usage_error "Option $1 requires a value (found option '${2%%=*}' instead)"
        fi
        ;;
    esac

    case "$1" in
      --url)             SONAR_URL="$2";          shift 2 ;;
      --token)           SONAR_TOKEN="$2";        shift 2 ;;
      --project-key|--project-keys)
        append_project_keys "$2"; shift 2 ;;
      --project-key=*|--project-keys=*)
        append_project_keys "${1#*=}"; shift ;;
      --branch)          SONAR_BRANCH="$2";       shift 2 ;;
      --task-id)         SONAR_TASK_ID="$2";      shift 2 ;;
      --formats)         REPORT_FORMATS="$2";     shift 2 ;;
      --output-dir)      REPORT_OUTPUT_DIR="$2";  shift 2 ;;
      --html-template)   HTML_TEMPLATE="$2";      shift 2 ;;
      --html-template=*) HTML_TEMPLATE="${1#*=}"; shift   ;;
      --sonarcloud)      SONAR_CLOUD=true;         shift   ;;
      --organization)    SONAR_ORGANIZATION="$2"; shift 2 ;;
      --wait)            WAIT_FOR_ANALYSIS=true;  shift   ;;
      --no-wait)         WAIT_FOR_ANALYSIS=false; shift   ;;
      --poll-interval)   POLL_INTERVAL="$2";      shift 2 ;;
      --poll-timeout)    POLL_TIMEOUT="$2";       shift 2 ;;
      --fail-on-gate)    FAIL_ON_GATE=true;       shift   ;;
      --compare-with)    COMPARE_WITH="$2";       shift 2 ;;
      --compare-with=*)  COMPARE_WITH="${1#*=}";  shift   ;;
      --fail-on-regression) FAIL_ON_REGRESSION=true; shift ;;
      --dry-run)         DRY_RUN_FILE="$2";       shift 2 ;;
      --notify-webhook)  NOTIFY_WEBHOOK="$2";     shift 2 ;;
      --config)          shift 2 ;;  # Handled in main() before parse_args
      --include-rule-descriptions)
        INCLUDE_RULE_DESCRIPTIONS="short"; shift ;;
      --include-rule-descriptions=*)
        INCLUDE_RULE_DESCRIPTIONS="${1#*=}"; shift ;;
      --include-code-snippets)
        INCLUDE_CODE_SNIPPETS=true;       shift ;;
      --snippet-context)
        SNIPPET_CONTEXT="$2";             shift 2 ;;
      --include-quality-profiles)
        INCLUDE_QUALITY_PROFILES=true;    shift ;;
      --include-quality-gate-name)
        INCLUDE_QUALITY_GATE_NAME=true;   shift ;;
      --severity-threshold) SEVERITY_THRESHOLD="$2"; shift 2 ;;
      --issue-types)        ISSUE_TYPES="$2";        shift 2 ;;
      --max-issues)         MAX_ISSUES="$2";         shift 2 ;;
      --concurrency)            CONCURRENCY="$2";            shift 2 ;;
      --concurrency=*)          CONCURRENCY="${1#*=}";       shift   ;;
      --http-retries)           HTTP_RETRIES="$2";           shift 2 ;;
      --http-retries=*)         HTTP_RETRIES="${1#*=}";      shift   ;;
      --http-retry-delay)       HTTP_RETRY_DELAY="$2";       shift 2 ;;
      --http-retry-delay=*)     HTTP_RETRY_DELAY="${1#*=}";  shift   ;;
      --http-connect-timeout)   HTTP_CONNECT_TIMEOUT="$2";   shift 2 ;;
      --http-connect-timeout=*) HTTP_CONNECT_TIMEOUT="${1#*=}"; shift ;;
      --http-timeout)           HTTP_TIMEOUT="$2";           shift 2 ;;
      --http-timeout=*)         HTTP_TIMEOUT="${1#*=}";      shift   ;;
      -h|--help)         show_help ;;
      *)
        # Never print the value: "--token=..." must not end up in the log.
        [[ "$1" == *=* ]] && \
          usage_error "Unknown option: ${1%%=*}=... (separate the option and its value with a space)"
        usage_error "Unknown option: $1"
        ;;
    esac
  done
}

normalize_format() {
  local fmt="$1"

  fmt="${fmt//[[:space:]]/}"

  case "$fmt" in
    markdown) echo "md" ;;
    *) echo "$fmt" ;;
  esac
}

contains_value() {
  local needle="$1"
  shift

  local item
  for item in "$@"; do
    [[ "$item" == "$needle" ]] && return 0
  done

  return 1
}

# ---------------------------------------------------------------------------
# normalize_bool_var <VAR_NAME>
#   Rewrites the named variable to exactly "true" or "false", accepting the
#   usual spellings in any case (true/yes/1/on, false/no/0/off, empty = false).
#   Later code compares against "true", so an unrecognized spelling must be an
#   error rather than a silent "false". Returns 1 on an invalid value.
# ---------------------------------------------------------------------------
normalize_bool_var() {
  local name="$1"
  local value="${!name:-}"

  case "${value,,}" in
    true|yes|1|on)     printf -v "$name" '%s' "true"  ;;
    false|no|0|off|"") printf -v "$name" '%s' "false" ;;
    *)
      log_error "Invalid ${name} value: '${value}' (expected true or false)"
      return 1
      ;;
  esac
}

# ---------------------------------------------------------------------------
# validate_switch_flags — Normalize the on/off switches that gate behaviour
#   (WAIT_FOR_ANALYSIS, FAIL_ON_GATE, SONAR_CLOUD). Returns 1 on invalid input.
# ---------------------------------------------------------------------------
validate_switch_flags() {
  local errors=0 _name
  for _name in WAIT_FOR_ANALYSIS FAIL_ON_GATE SONAR_CLOUD; do
    normalize_bool_var "$_name" || errors=$((errors + 1))
  done

  [[ "$errors" -eq 0 ]]
}

validate_enrichment_flags() {
  # Normalize INCLUDE_RULE_DESCRIPTIONS
  case "${INCLUDE_RULE_DESCRIPTIONS:-}" in
    "" | short | full) : ;;
    *)
      log_error "Invalid INCLUDE_RULE_DESCRIPTIONS value: '${INCLUDE_RULE_DESCRIPTIONS}' (expected short or full)"
      return 1
      ;;
  esac

  # Normalize INCLUDE_CODE_SNIPPETS to "true"/"false"
  normalize_bool_var INCLUDE_CODE_SNIPPETS || return 1

  # Validate + clamp SNIPPET_CONTEXT
  if ! [[ "${SNIPPET_CONTEXT:-3}" =~ ^[0-9]+$ ]]; then
    log_error "SNIPPET_CONTEXT must be a non-negative integer (got '${SNIPPET_CONTEXT}')"
    return 1
  fi
  if [[ "${SNIPPET_CONTEXT}" -gt 50 ]]; then
    log_warn "SNIPPET_CONTEXT=${SNIPPET_CONTEXT} is unusually large — clamping to 50"
    SNIPPET_CONTEXT=50
  fi

  # Normalize INCLUDE_QUALITY_PROFILES to "true"/"false"
  normalize_bool_var INCLUDE_QUALITY_PROFILES || return 1

  # Normalize INCLUDE_QUALITY_GATE_NAME to "true"/"false"
  normalize_bool_var INCLUDE_QUALITY_GATE_NAME || return 1

  # Validate HTML_TEMPLATE: when set it must be an existing, readable file.
  if [[ -n "${HTML_TEMPLATE:-}" ]]; then
    if [[ ! -f "$HTML_TEMPLATE" ]]; then
      log_error "HTML template file not found: '${HTML_TEMPLATE}'"
      return 1
    fi
    if [[ ! -r "$HTML_TEMPLATE" ]]; then
      log_error "HTML template file is not readable: '${HTML_TEMPLATE}'"
      return 1
    fi
  fi
}

# ---------------------------------------------------------------------------
# validate_filter_flags — Normalize and validate the issue-display filters
#   (SEVERITY_THRESHOLD, ISSUE_TYPES, MAX_ISSUES). Uppercases recognized values
#   and rejects unknown ones. Returns 1 on invalid input.
# ---------------------------------------------------------------------------
validate_filter_flags() {
  # Normalize + validate SEVERITY_THRESHOLD
  if [[ -n "${SEVERITY_THRESHOLD:-}" ]]; then
    SEVERITY_THRESHOLD="${SEVERITY_THRESHOLD^^}"
    case "$SEVERITY_THRESHOLD" in
      BLOCKER|CRITICAL|MAJOR|MINOR|INFO) : ;;
      *)
        log_error "Invalid --severity-threshold: '${SEVERITY_THRESHOLD}' (expected BLOCKER, CRITICAL, MAJOR, MINOR, or INFO)"
        return 1
        ;;
    esac
  fi

  # Normalize + validate ISSUE_TYPES (comma-separated whitelist)
  if [[ -n "${ISSUE_TYPES:-}" ]]; then
    local _raw_types=() _normalized_types=() _t
    IFS=',' read -ra _raw_types <<< "${ISSUE_TYPES^^}"
    for _t in "${_raw_types[@]}"; do
      _t="${_t//[[:space:]]/}"
      [[ -z "$_t" ]] && continue
      case "$_t" in
        BUG|VULNERABILITY|CODE_SMELL) _normalized_types+=("$_t") ;;
        *)
          log_error "Invalid --issue-types value: '${_t}' (expected BUG, VULNERABILITY, or CODE_SMELL)"
          return 1
          ;;
      esac
    done
    ISSUE_TYPES=$(IFS=','; echo "${_normalized_types[*]:-}")
  fi

  # Validate MAX_ISSUES (positive integer)
  if [[ -n "${MAX_ISSUES:-}" ]]; then
    if ! [[ "$MAX_ISSUES" =~ ^[1-9][0-9]*$ ]]; then
      log_error "--max-issues must be a positive integer (got '${MAX_ISSUES}')"
      return 1
    fi
  fi

  return 0
}

# ---------------------------------------------------------------------------
# validate_trend_flags — Normalize FAIL_ON_REGRESSION and validate the baseline
#   referenced by COMPARE_WITH (it must exist and hold report data JSON).
#   Returns 1 on invalid input.
# ---------------------------------------------------------------------------
validate_trend_flags() {
  normalize_bool_var FAIL_ON_REGRESSION || return 1

  if [[ -z "${COMPARE_WITH:-}" ]]; then
    if [[ "$FAIL_ON_REGRESSION" == "true" ]]; then
      log_warn "--fail-on-regression has no effect without --compare-with"
    fi
    return 0
  fi

  validate_baseline_file "$COMPARE_WITH" || return 1

  return 0
}

# ---------------------------------------------------------------------------
# validate_http_flags — Validate the HTTP resilience and concurrency settings
#   (CONCURRENCY, HTTP_RETRIES, HTTP_RETRY_DELAY, HTTP_CONNECT_TIMEOUT,
#   HTTP_TIMEOUT). Exports them so parallel workers and sourced libraries see
#   the same values. Returns 1 on invalid input.
# ---------------------------------------------------------------------------
validate_http_flags() {
  CONCURRENCY="${CONCURRENCY:-4}"
  HTTP_RETRIES="${HTTP_RETRIES:-3}"
  HTTP_RETRY_DELAY="${HTTP_RETRY_DELAY:-2}"
  HTTP_CONNECT_TIMEOUT="${HTTP_CONNECT_TIMEOUT:-10}"
  HTTP_TIMEOUT="${HTTP_TIMEOUT:-120}"

  if ! [[ "${CONCURRENCY:-}" =~ ^[1-9][0-9]*$ ]]; then
    log_error "--concurrency must be a positive integer (got '${CONCURRENCY:-}')"
    return 1
  fi
  if [[ "$CONCURRENCY" -gt 16 ]]; then
    log_warn "CONCURRENCY=${CONCURRENCY} would put heavy load on the server — clamping to 16"
    CONCURRENCY=16
  fi

  local _name
  for _name in HTTP_RETRIES HTTP_RETRY_DELAY HTTP_TIMEOUT; do
    if ! [[ "${!_name:-}" =~ ^[0-9]+$ ]]; then
      log_error "${_name} must be a non-negative integer (got '${!_name:-}')"
      return 1
    fi
  done
  if ! [[ "${HTTP_CONNECT_TIMEOUT:-}" =~ ^[1-9][0-9]*$ ]]; then
    log_error "HTTP_CONNECT_TIMEOUT must be a positive integer (got '${HTTP_CONNECT_TIMEOUT:-}')"
    return 1
  fi

  export CONCURRENCY HTTP_RETRIES HTTP_RETRY_DELAY HTTP_CONNECT_TIMEOUT HTTP_TIMEOUT
  return 0
}

validate_report_formats() {
  local raw_formats=()
  local normalized_formats=()
  local raw fmt
  local errors=0

  IFS=',' read -ra raw_formats <<< "$REPORT_FORMATS"

  if [[ "${#raw_formats[@]}" -eq 0 ]]; then
    log_error "At least one report format is required"
    log_info "Supported formats: json, md, markdown, html, pdf, xlsx, ods, csv, sarif"
    return 1
  fi

  for raw in "${raw_formats[@]}"; do
    fmt=$(normalize_format "$raw")

    if [[ -z "$fmt" ]]; then
      log_error "Empty report format in '${REPORT_FORMATS}'"
      errors=$((errors + 1))
      continue
    fi

    case "$fmt" in
      json|md|html|pdf|xlsx|ods|csv|sarif)
        if contains_value "$fmt" "${normalized_formats[@]}"; then
          log_warn "Duplicate format '${raw}' requested — keeping one"
          continue
        fi
        normalized_formats+=("$fmt")
        ;;
      *)
        log_error "Unsupported report format: ${raw}"
        errors=$((errors + 1))
        ;;
    esac
  done

  if [[ "$errors" -gt 0 ]]; then
    log_info "Supported formats: json, md, markdown, html, pdf, xlsx, ods, csv, sarif"
    return 1
  fi

  if [[ "${#normalized_formats[@]}" -eq 0 ]]; then
    log_error "At least one valid report format is required"
    return 1
  fi

  REQUESTED_FORMATS=("${normalized_formats[@]}")
}

# ===========================================================================
# Validation
# ===========================================================================
validate_params() {
  local errors=0

  # Normalize the on/off switches first: everything below compares them to
  # the literal "true".
  if ! validate_switch_flags; then
    errors=$((errors + 1))
  fi

  # Auto-detect SonarCloud from URL before validating other parameters
  detect_sonarcloud

  if [[ -n "$DRY_RUN_FILE" ]]; then
    # Dry-run mode: validate the provided JSON file; no token/URL needed.
    if [[ ! -f "$DRY_RUN_FILE" ]]; then
      log_error "Dry-run file not found: ${DRY_RUN_FILE}"
      errors=$((errors + 1))
    else
      local dry_run_key
      dry_run_key=$(jq -r '.metadata.projectKey // empty' "$DRY_RUN_FILE" 2>/dev/null) || {
        log_error "Dry-run file is not valid JSON: ${DRY_RUN_FILE}"
        errors=$((errors + 1))
      }
      # Auto-populate project key from the file when not set explicitly
      if [[ -z "$SONAR_PROJECT_KEY" ]] && [[ -n "${dry_run_key:-}" ]]; then
        SONAR_PROJECT_KEY="$dry_run_key"
        log_info "Project key from dry-run file: ${SONAR_PROJECT_KEY}"
      fi
    fi
  else
    if [[ -z "$SONAR_TOKEN" ]]; then
      log_error "SONAR_TOKEN is required (use --token or set env var)"
      errors=$((errors + 1))
    fi

    if [[ -z "$SONAR_PROJECT_KEY" ]]; then
      log_error "SONAR_PROJECT_KEY is required (use --project-key or set env var)"
      errors=$((errors + 1))
    fi

    if [[ "${SONAR_CLOUD:-false}" == "true" ]] && [[ -z "$SONAR_ORGANIZATION" ]]; then
      log_error "SONAR_ORGANIZATION is required for SonarCloud (use --organization or set env var)"
      errors=$((errors + 1))
    fi
  fi

  if ! validate_report_formats; then
    errors=$((errors + 1))
  fi

  if ! validate_enrichment_flags; then
    errors=$((errors + 1))
  fi

  if ! validate_filter_flags; then
    errors=$((errors + 1))
  fi

  if ! validate_trend_flags; then
    errors=$((errors + 1))
  fi

  if ! validate_http_flags; then
    errors=$((errors + 1))
  fi

  if [[ "$errors" -gt 0 ]]; then
    echo ""
    log_info "Run with --help for usage information"
    exit 1
  fi
}

# ---------------------------------------------------------------------------
# require_report_file <path>
#   A generator that reported success must have left a non-empty file behind.
#   Returns 1 otherwise, so a broken report never counts as generated.
# ---------------------------------------------------------------------------
require_report_file() {
  local path="${1:-}"

  if [[ -z "$path" ]] || [[ ! -s "$path" ]]; then
    log_error "Report file is missing or empty: ${path:-<none>}"
    return 1
  fi
}

# ===========================================================================
# Main
# ===========================================================================
main() {
  # bash turns errexit off inside $(...) unless told otherwise, and every
  # report generator runs inside one. Without this a failing step in a
  # generator is skipped over and the run still ends "successfully".
  shopt -s inherit_errexit

  # First pass: look for --config flag only (to load config early)
  local explicit_config=""
  for arg in "$@"; do
    if [[ "$arg" == "--config" ]]; then
      # Next arg after --config is the file path
      local next_is_config=true
      continue
    fi
    if [[ "${next_is_config:-false}" == "true" ]]; then
      # Another option here means the path is missing. parse_args reports that;
      # loading it would print "--token=..." as a config path.
      [[ "$arg" == --* ]] || explicit_config="$arg"
      break
    fi
  done

  # Load config file (auto-detect or explicit)
  # This happens after .env but before parse_args, so precedence is:
  #   CLI args > env vars > config file > defaults
  if [[ -n "$explicit_config" ]]; then
    load_config_file "" "$explicit_config"
  else
    load_config_file "${_MAIN_SCRIPT_DIR}/.."
  fi

  # Apply defaults for any variables not set by env or config
  apply_defaults

  # Second pass: parse all arguments
  parse_args "$@"

  # Fold repeated/comma project keys into SONAR_PROJECT_KEYS and seed the scalar.
  normalize_project_keys

  echo ""
  echo "╔══════════════════════════════════════════════════════════════╗"
  echo "║           SonarQube Analysis Report Generator               ║"
  echo "╚══════════════════════════════════════════════════════════════╝"
  echo ""

  validate_params

  # Portfolio mode: 2+ project keys requested for a live (non-dry-run) run.
  local portfolio_mode=false
  if [[ -z "$DRY_RUN_FILE" ]] && [[ "${#SONAR_PROJECT_KEYS[@]}" -gt 1 ]]; then
    portfolio_mode=true
  fi

  if [[ "$portfolio_mode" == "true" ]]; then
    log_info "Projects:   ${SONAR_PROJECT_KEYS[*]}"
    log_info "Mode:       portfolio (${#SONAR_PROJECT_KEYS[@]} projects)"
  else
    log_info "Project:    ${SONAR_PROJECT_KEY}"
  fi
  log_info "Branch:     ${SONAR_BRANCH:-<default>}"
  if [[ -n "$DRY_RUN_FILE" ]]; then
    log_info "Mode:       dry-run (offline — using ${DRY_RUN_FILE})"
  elif [[ "${SONAR_CLOUD:-false}" == "true" ]]; then
    [[ "$portfolio_mode" == "true" ]] || log_info "Mode:       SonarCloud"
    log_info "URL:        ${SONAR_URL}"
    [[ -n "$SONAR_ORGANIZATION" ]] && log_info "Org:        ${SONAR_ORGANIZATION}"
  else
    [[ "$portfolio_mode" == "true" ]] || log_info "Mode:       SonarQube"
    log_info "URL:        ${SONAR_URL}"
  fi
  log_info "Formats:    ${REPORT_FORMATS}"
  log_info "Output:     ${REPORT_OUTPUT_DIR}"
  if [[ -n "${INCLUDE_RULE_DESCRIPTIONS:-}" ]]; then
    log_info "Rule descriptions: ${INCLUDE_RULE_DESCRIPTIONS}"
  fi
  if [[ "${INCLUDE_CODE_SNIPPETS:-false}" == "true" ]]; then
    log_info "Code snippets:    enabled (context=${SNIPPET_CONTEXT})"
  fi
  if [[ "${INCLUDE_QUALITY_PROFILES:-false}" == "true" ]]; then
    log_info "Quality profiles: enabled"
  fi
  if [[ "${INCLUDE_QUALITY_GATE_NAME:-false}" == "true" ]]; then
    log_info "Quality gate name: enabled"
  fi
  if [[ -n "${COMPARE_WITH:-}" ]]; then
    log_info "Baseline:   ${COMPARE_WITH}"
  fi
  echo ""

  # Every temp file of the run lives in one directory, removed by this EXIT
  # trap on success, failure and interruption alike.
  # These are globals, not locals: when errexit ends the run, bash unwinds the
  # function scope before the EXIT trap fires, and locals would be gone.
  # _generating_format is set while a report format is being generated, so an
  # abort inside a generator is reported with the format it happened in.
  _generating_format=""
  _main_exit_status=0
  trap '_main_exit_status=$?
        cleanup_run_tmp_dir
        if [[ "$_main_exit_status" -ne 0 ]] && [[ -n "${_generating_format:-}" ]]; then
          log_error "Failed to generate ${_generating_format^^} report"
        fi
        true' EXIT
  init_run_tmp_dir || { log_error "Failed to create a temp directory"; exit 1; }

  # --- Step 1: Check connectivity (skipped in dry-run mode) ---
  if [[ -z "$DRY_RUN_FILE" ]]; then
    check_connectivity || exit 1
    echo ""
  fi

  # --- Step 2: Wait for analysis (skipped in dry-run mode) ---
  if [[ "$WAIT_FOR_ANALYSIS" == "true" ]] && [[ -z "$DRY_RUN_FILE" ]]; then
    if [[ "$portfolio_mode" == "true" ]]; then
      wait_for_analysis "${SONAR_PROJECT_KEYS[@]}" || exit 1
    else
      wait_for_analysis || exit 1
    fi
    echo ""
  fi

  # --- Step 3: Fetch all metrics (or reuse dry-run file) ---
  local report_data_file

  if [[ -n "$DRY_RUN_FILE" ]]; then
    report_data_file="$DRY_RUN_FILE"
    log_info "Loading report data from: ${DRY_RUN_FILE}"
    echo ""
  else
    log_info "Collecting analysis data ..."
    echo ""

    # Write report data to a temp file to avoid holding large JSON in shell
    # variables and passing it as function arguments (which degrades with
    # large issue sets).
    report_data_file=$(create_temp_file)

    if [[ "$portfolio_mode" == "true" ]]; then
      # Portfolio: fetch + filter each project, then roll up. Per-project display
      # filters are applied inside fetch_portfolio_metrics, so Step 3.5 is skipped.
      fetch_portfolio_metrics > "$report_data_file" || {
        log_error "Failed to collect portfolio data"
        exit 1
      }
    else
      fetch_all_metrics > "$report_data_file" || {
        log_error "Failed to collect analysis data"
        exit 1
      }
    fi
    echo ""
  fi

  # Detect a portfolio report (live multi-key run, or a portfolio dry-run file).
  local report_type
  report_type=$(jq -r '.metadata.reportType // "single"' "$report_data_file" 2>/dev/null || echo "single")

  # --- Step 3.4: Compare against the baseline (optional) ---
  # Runs before the display filters so the issue comparison sees the full issue
  # list rather than the subset that happens to be shown.
  if [[ -n "${COMPARE_WITH:-}" ]]; then
    if [[ "$report_type" == "portfolio" ]]; then
      log_warn "--compare-with is not supported for portfolio reports — skipping trend"
    else
      local trend_file
      trend_file=$(apply_trend "$report_data_file" "$COMPARE_WITH") || {
        log_error "Failed to compute trend against ${COMPARE_WITH}"
        exit 1
      }
      report_data_file="$trend_file"
      log_trend_summary "$report_data_file"
      echo ""
    fi
  fi

  # --- Step 3.5: Apply display filters (issues only) ---
  # Limits what is SHOWN without changing what was fetched. Hotspots and summary
  # counts are untouched; the original (unfiltered) issue list is replaced for
  # all downstream generators by a filtered copy. Portfolio runs filter per
  # project during collection, so the top-level filter step is skipped for them.
  if [[ "$report_type" != "portfolio" ]] \
     && { [[ -n "${SEVERITY_THRESHOLD:-}" ]] || [[ -n "${ISSUE_TYPES:-}" ]] \
     || [[ -n "${MAX_ISSUES:-}" ]]; }; then
    local filtered_file
    filtered_file=$(apply_issue_filters "$report_data_file") || {
      log_error "Failed to apply issue filters"
      exit 1
    }
    if [[ "$filtered_file" != "$report_data_file" ]]; then
      report_data_file="$filtered_file"
    fi
    local _shown _before
    _shown=$(jq -r '.metadata.filtersApplied.issuesShown // 0' "$report_data_file")
    _before=$(jq -r '.metadata.filtersApplied.issuesBeforeFilter // 0' "$report_data_file")
    log_info "Filters applied — showing ${_shown} of ${_before} issues (summary counts reflect the full project)"
    echo ""
  fi

  # --- Step 4: Generate reports ---
  local generated_files=()
  local skipped_formats=()
  local html_file=""

  mkdir -p "$REPORT_OUTPUT_DIR"

  # Generators are called as plain assignments (no "|| handler") on purpose:
  # a handler would switch errexit off for the whole generator. A generator
  # that fails therefore ends the run; the EXIT trap names the format.
  local f
  for fmt in "${REQUESTED_FORMATS[@]}"; do
    _generating_format="$fmt"
    case "$fmt" in
      json)
        f=$(generate_json_report "$report_data_file" "$REPORT_OUTPUT_DIR")
        require_report_file "$f" || exit 1
        generated_files+=("$f")
        ;;
      md)
        f=$(generate_md_report "$report_data_file" "$REPORT_OUTPUT_DIR")
        require_report_file "$f" || exit 1
        generated_files+=("$f")
        ;;
      html)
        if [[ -z "$html_file" ]]; then
          html_file=$(generate_html_report "$report_data_file" "$REPORT_OUTPUT_DIR")
          require_report_file "$html_file" || exit 1
          generated_files+=("$html_file")
        else
          log_info "Reusing previously generated HTML report"
        fi
        ;;
      pdf)
        # PDF needs HTML — generate it first if not already done
        if [[ -z "$html_file" ]]; then
          html_file=$(generate_html_report "$report_data_file" "$REPORT_OUTPUT_DIR")
          require_report_file "$html_file" || exit 1
          generated_files+=("$html_file")
        fi
        # An empty path means the converter is not installed (format skipped).
        f=$(generate_pdf_report "$html_file" "$REPORT_OUTPUT_DIR")
        if [[ -n "$f" ]]; then
          require_report_file "$f" || exit 1
          generated_files+=("$f")
        else
          skipped_formats+=("pdf")
        fi
        ;;
      xlsx)
        f=$(generate_xlsx_report "$report_data_file" "$REPORT_OUTPUT_DIR")
        if [[ -n "$f" ]]; then
          require_report_file "$f" || exit 1
          generated_files+=("$f")
        else
          skipped_formats+=("xlsx")
        fi
        ;;
      ods)
        f=$(generate_ods_report "$report_data_file" "$REPORT_OUTPUT_DIR")
        if [[ -n "$f" ]]; then
          require_report_file "$f" || exit 1
          generated_files+=("$f")
        else
          skipped_formats+=("ods")
        fi
        ;;
      csv)
        local csv_out
        csv_out=$(generate_csv_report "$report_data_file" "$REPORT_OUTPUT_DIR")
        require_report_file "${csv_out%%$'\n'*}" || exit 1
        while IFS= read -r f; do
          [[ -n "$f" ]] || continue
          require_report_file "$f" || exit 1
          generated_files+=("$f")
        done <<< "$csv_out"
        ;;
      sarif)
        f=$(generate_sarif_report "$report_data_file" "$REPORT_OUTPUT_DIR")
        require_report_file "$f" || exit 1
        generated_files+=("$f")
        ;;
    esac
  done
  _generating_format=""

  # --- Step 5: Summary ---
  echo ""
  echo "────────────────────────────────────────────────────────────────"
  # gates_failed > 0 drives both the summary line and the --fail-on-gate exit.
  local gates_failed=0
  if [[ "$report_type" == "portfolio" ]]; then
    local gates_passed project_count
    gates_passed=$(jq -r '.portfolio.totals.gatesPassed // 0' "$report_data_file")
    gates_failed=$(jq -r '.portfolio.totals.gatesFailed // 0' "$report_data_file")
    project_count=$(jq -r '.metadata.projectCount // 0' "$report_data_file")
    if [[ "$gates_failed" -gt 0 ]]; then
      log_error "Quality Gates: ${gates_failed} FAILED / ${gates_passed} passed across ${project_count} projects ❌"
    else
      log_ok "Quality Gates: all ${gates_passed} PASSED across ${project_count} projects ✅"
    fi
  else
    local qg_status
    qg_status=$(jq -r '.qualityGate.status // "UNKNOWN"' "$report_data_file")
    if [[ "$qg_status" == "OK" ]]; then
      log_ok "Quality Gate: PASSED ✅"
    elif [[ "$qg_status" == "ERROR" ]]; then
      log_error "Quality Gate: FAILED ❌"
      gates_failed=1
    else
      log_warn "Quality Gate: ${qg_status}"
    fi
  fi

  echo ""
  log_info "Generated ${#generated_files[@]} report(s):"
  for f in "${generated_files[@]}"; do
    echo "  → ${f}"
  done

  if [[ "${#skipped_formats[@]}" -gt 0 ]]; then
    log_warn "Skipped format(s): ${skipped_formats[*]}"
  fi
  echo "────────────────────────────────────────────────────────────────"
  echo ""

  # --- Step 6: Webhook notification (optional) ---
  if [[ -n "$NOTIFY_WEBHOOK" ]]; then
    send_webhook_notification "$NOTIFY_WEBHOOK" "$report_data_file" "${generated_files[@]}" || \
      log_warn "Webhook notification failed — continuing"
    echo ""
  fi

  # --- Step 7: Exit code ---
  # In portfolio mode this fails when ANY project's gate failed.
  if [[ "$FAIL_ON_GATE" == "true" ]] && [[ "$gates_failed" -gt 0 ]]; then
    log_error "Exiting with code 1 because quality gate failed (--fail-on-gate)"
    exit 1
  fi

  # Regression gate: a key metric worsened, or the gate turned to ERROR, versus
  # the baseline given with --compare-with.
  if [[ "${FAIL_ON_REGRESSION:-false}" == "true" ]] && trend_has_regression "$report_data_file"; then
    log_error "Exiting with code 1 because the report regressed against the baseline (--fail-on-regression)"
    exit 1
  fi

  exit 0
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
  main "$@"
fi
