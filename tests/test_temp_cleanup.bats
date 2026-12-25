#!/usr/bin/env bats
# shellcheck shell=bash
# shellcheck disable=SC2317  # bats @test blocks appear unreachable to shellcheck
# ==============================================================================
# test_temp_cleanup.bats — No temp file may outlive a run
#
# Runs the real script as a subprocess against a fake curl, so that subshells,
# traps and signals behave as they do in production, then checks that the temp
# directory is empty.
# ==============================================================================

setup() {
  REPO_ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)"
  WORK=$(mktemp -d)
  RUN_PID=""
  mkdir "${WORK}/bin" "${WORK}/tmp" "${WORK}/state"
  : > "${WORK}/empty.conf"

  export FAKE_FIXTURES="${REPO_ROOT}/tests/fixtures" FAKE_STATE="${WORK}/state"
  export FAKE_FAIL="" FAKE_BLOCK="" FAKE_SLOW_MKTEMP="" REAL_MKTEMP
  REAL_MKTEMP=$(command -v mktemp)
  export SONAR_REPORT_TMP_DIR="${WORK}/tmp"
  export SONAR_URL="http://sonar.example.com" SONAR_TOKEN="t" HTTP_RETRIES=0

  # Answers from the fixtures. A URL containing FAKE_FAIL gets HTTP 404; one
  # containing FAKE_BLOCK hangs until ${FAKE_STATE}/release exists (max 20s).
  cat > "${WORK}/bin/curl" <<'SH'
#!/usr/bin/env bash
url="${*: -1}" out="" code=200
while [[ $# -gt 0 ]]; do
  [[ "$1" == "-o" ]] && out="$2"
  shift
done
if [[ -n "$FAKE_BLOCK" && "$url" == *"$FAKE_BLOCK"* ]]; then
  : > "${FAKE_STATE}/blocked.$$"
  for ((i = 0; i < 200; i++)); do
    [[ -e "${FAKE_STATE}/release" ]] && break
    sleep 0.1
  done
fi
case "$url" in
  */system/status*)               f=system_status.json ;;
  */authentication/validate*)     f=auth_validate.json ;;
  */qualitygates/project_status*) f=quality_gate.json ;;
  */measures/component*)          f=measures.json ;;
  */issues/search*ps=500*)        f=issues_page1.json ;;
  */issues/search*)               f=issues_summary.json ;;
  */hotspots/search*TO_REVIEW*)   f=hotspots_to_review.json ;;
  */hotspots/search*)             f=hotspots_reviewed.json ;;
  */hotspots/show*)               f=hotspot_show.json ;;
  */rules/show*)                  f=rule_show.json ;;
  */sources/raw*)                 f=source_raw.txt ;;
  *)                              f="" ;;
esac
if [[ -n "$FAKE_FAIL" && "$url" == *"$FAKE_FAIL"* ]]; then
  code=404 f=""
fi
if [[ -n "$f" ]]; then cat "${FAKE_FIXTURES}/${f}" > "$out"; else echo '{}' > "$out"; fi
printf '%s' "$code"
SH
  # With FAKE_SLOW_MKTEMP set, hangs after creating the path but before
  # printing it, again until ${FAKE_STATE}/release exists.
  cat > "${WORK}/bin/mktemp" <<'SH'
#!/usr/bin/env bash
path=$("$REAL_MKTEMP" "$@") || exit 1
if [[ -n "$FAKE_SLOW_MKTEMP" ]]; then
  : > "${FAKE_STATE}/blocked.$$"
  for ((i = 0; i < 200; i++)); do
    [[ -e "${FAKE_STATE}/release" ]] && break
    sleep 0.1
  done
fi
echo "$path"
SH
  chmod +x "${WORK}/bin/curl" "${WORK}/bin/mktemp"
  PATH="${WORK}/bin:${PATH}"

  CMD=(bash "${REPO_ROOT}/scripts/sonar-report.sh" --config "${WORK}/empty.conf"
       --formats "json,html" --output-dir "${WORK}/out"
       --include-rule-descriptions --include-code-snippets)
}

teardown() {
  [[ -n "$RUN_PID" ]] && kill -KILL -- "-${RUN_PID}" 2>/dev/null
  rm -rf "$WORK"
}

assert_no_temp_files() {
  local left
  left=$(ls -A "${WORK}/tmp")
  [[ -z "$left" ]] || { echo "left behind: ${left}"; return 1; }
}

# wait_until <command...> — poll for up to 15 seconds.
wait_until() {
  local i
  for ((i = 0; i < 150; i++)); do
    "$@" && return 0
    sleep 0.1
  done
  echo "timed out waiting for: $*"
  return 1
}

blocked_workers() { [[ "$(find "$FAKE_STATE" -name 'blocked.*' | wc -l)" -ge "$1" ]]; }

# group_gone — no live process is left in the run's process group. Zombies do
# not count: PID 1 of a CI job container may never reap them.
group_gone() {
  if [[ ! -r /proc/self/stat ]]; then
    ! kill -0 -- "-${RUN_PID}" 2>/dev/null
    return
  fi
  # After "pid (name) " the fields are: state, parent pid, process group.
  # cat tolerates processes that exit while it reads.
  local live
  live=$({ cat /proc/[0-9]*/stat 2>/dev/null || true; } \
    | awk -v pgrp="$RUN_PID" '{ sub(/^.*\) /, "") } $3 == pgrp && $1 != "Z" { n++ } END { print n + 0 }')
  [[ "$live" -eq 0 ]]
}

# interrupt_run <signal> <main|group> <blocked_workers> [args...]
#   Starts a run in its own process group, waits until its API calls hang,
#   signals it, then lets surviving workers finish. Sets RUN_STATUS.
interrupt_run() {
  local sig="$1" target="$2" workers="$3"
  shift 3
  command -v setsid >/dev/null || skip "setsid not available"
  # Background jobs of a script ignore SIGINT; Ctrl-C needs the default back.
  env --default-signal=INT true 2>/dev/null || skip "env --default-signal not available"

  setsid env --default-signal=INT "${CMD[@]}" "$@" > "${WORK}/log" 2>&1 3>&- &
  RUN_PID=$!
  wait_until blocked_workers "$workers"
  [[ -n "$(ls -A "${WORK}/tmp")" ]]   # the run really had temp files

  if [[ "$target" == "group" ]]; then
    kill -s "$sig" -- "-${RUN_PID}"
  else
    kill -s "$sig" "$RUN_PID"
  fi
  # A signal during mktemp is held back, so main only exits once it returns.
  if [[ -n "$FAKE_SLOW_MKTEMP" ]]; then : > "${FAKE_STATE}/release"; fi
  RUN_STATUS=0
  wait "$RUN_PID" || RUN_STATUS=$?
  : > "${FAKE_STATE}/release"
  wait_until group_gone
}

@test "temp cleanup: a successful run leaves nothing behind" {
  run "${CMD[@]}" --project-key a
  [ "$status" -eq 0 ]
  assert_no_temp_files
}

@test "temp cleanup: a successful sequential run leaves nothing behind" {
  run "${CMD[@]}" --project-key a --concurrency 1
  [ "$status" -eq 0 ]
  assert_no_temp_files
}

@test "temp cleanup: a parallel portfolio run leaves nothing behind" {
  run "${CMD[@]}" --project-key a,b,c --concurrency 3
  [ "$status" -eq 0 ]
  assert_no_temp_files
}

@test "temp cleanup: a failed API call leaves nothing behind" {
  FAKE_FAIL="measures/" run "${CMD[@]}" --project-key a
  [ "$status" -eq 1 ]
  assert_no_temp_files
}

@test "temp cleanup: a failed portfolio project leaves nothing behind" {
  FAKE_FAIL="measures/component?component=b" run "${CMD[@]}" --project-key a,b --concurrency 2
  [ "$status" -eq 1 ]
  assert_no_temp_files
}

@test "temp cleanup: a failing generator leaves nothing behind" {
  jq '.issues = 5' "${FAKE_FIXTURES}/report_data.json" > "${WORK}/bad.json"
  run "${CMD[@]}" --dry-run "${WORK}/bad.json"
  [ "$status" -eq 1 ]
  [[ "$output" == *"Failed to generate"* ]]
  assert_no_temp_files
}

@test "temp cleanup: Ctrl-C leaves nothing behind" {
  export FAKE_BLOCK="measures/"
  interrupt_run INT group 1 --project-key a
  [ "$RUN_STATUS" -eq 130 ]
  assert_no_temp_files
}

@test "temp cleanup: SIGTERM leaves nothing behind" {
  export FAKE_BLOCK="measures/"
  interrupt_run TERM group 1 --project-key a
  [ "$RUN_STATUS" -eq 143 ]
  assert_no_temp_files
}

@test "temp cleanup: SIGTERM during a parallel portfolio leaves nothing, even from late workers" {
  export FAKE_BLOCK="measures/"
  interrupt_run TERM main 2 --project-key a,b --concurrency 2
  [ "$RUN_STATUS" -eq 143 ]
  assert_no_temp_files
}

@test "temp cleanup: SIGTERM while the run directory is being created leaves nothing behind" {
  export FAKE_SLOW_MKTEMP=1
  interrupt_run TERM main 1 --project-key a
  [ "$RUN_STATUS" -eq 143 ]
  assert_no_temp_files
}

@test "temp cleanup: Ctrl-C while the run directory is being created leaves nothing behind" {
  export FAKE_SLOW_MKTEMP=1
  interrupt_run INT group 1 --project-key a
  [ "$RUN_STATUS" -eq 130 ]
  assert_no_temp_files
}

@test "sonar_api_paginated: frees its page file without help from the run directory" {
  # A separate bash: bats sets traps of its own, which switch off the exec
  # optimisation that used to skip the RETURN trap.
  # It is a script file rather than "bash -c", which kcov cannot trace.
  cat > "${WORK}/paginate.sh" <<'SH'
source "$1"
items=$(sonar_api_paginated "issues/search" ".issues" 1)
jq length <<< "$items" > "$2"
SH
  bash "${WORK}/paginate.sh" "${REPO_ROOT}/scripts/lib/api.sh" "${WORK}/count"
  [ "$(cat "${WORK}/count")" = "2" ]
  assert_no_temp_files
}

@test "cleanup_run_tmp_dir: a failing rm only warns" {
  source "${REPO_ROOT}/scripts/lib/api.sh"
  init_run_tmp_dir
  rm() { return 1; }
  run cleanup_run_tmp_dir
  unset -f rm
  [ "$status" -eq 0 ]
  [[ "$output" == *"Could not remove temp directory"* ]]
}
