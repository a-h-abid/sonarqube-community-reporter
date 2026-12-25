# Agents Instructions

## Repo Map

- `scripts/sonar-report.sh`: main CLI, orchestration, config precedence, `--dry-run`.
- `scripts/wait-for-analysis.sh`: standalone SonarQube CE task polling.
- `scripts/lib/api.sh`: HTTP helpers (retry/backoff/timeouts), pagination, `run_parallel` worker pool, shared logging helpers.
- `scripts/lib/config.sh`: config parsing and safe key allowlist (`is_allowed_key`).
- `scripts/lib/metrics.sh`: quality gate, issues, hotspots, rules, and measures collection.
- `scripts/lib/portfolio.sh`: multi-project (portfolio) aggregation; rolls per-project report data up into one `.portfolio` node via `jq/portfolio-aggregate.jq`. Triggered when 2+ `--project-key`s are given. Generators branch on `.metadata.reportType == "portfolio"`.
- `scripts/lib/report-*.sh`: JSON, Markdown, HTML, CSV, PDF, XLSX, ODS, and SARIF generators (each handles single-project and portfolio inputs).
- `scripts/lib/notify.sh`: webhook delivery.
- `scripts/lib/rule-details.sh`: optional rule description and source snippet enrichment.

## Shell Patterns

- Target Bash 4.4+. `scripts/sonar-report.sh` enforces this; avoid Bash 5+ features.
- Every script uses `#!/usr/bin/env bash`, `set -euo pipefail`, and double-quoted variables.
- Function names use `snake_case`; function-scoped variables use `local`.
- Environment variables and constants are `UPPERCASE`; sourced-script path variables are prefixed, such as `_METRICS_SCRIPT_DIR`.
- Put `# shellcheck source=...` before every `source` command.
- Library files in `scripts/lib/` must use a unique source guard:

```bash
[[ -n "${_API_SH_LOADED:-}" ]] && return 0
_API_SH_LOADED=1
```

- Functions return `1` on failure; only `main()` should `exit`.
- Validate required inputs early and chain critical commands with `|| return 1` or `|| exit 1`.
- Use `log_info`, `log_ok`, `log_warn`, and `log_error` from `api.sh`; do not use bare `echo` for status messages.
- Create temp files under the project `tmp/` directory when it is available; if the configured/project temp directory cannot be created or is not writable (for example on a read-only mount), fall back to `${TMPDIR:-/tmp}/sonar-report`, always through `create_temp_file` / `create_temp_dir`. `main()` puts them all in one per-run directory (`init_run_tmp_dir`) that its EXIT trap removes, which is what guarantees cleanup on failure and interruption.
- `trap 'rm -f "$tmpfile"' RETURN` frees a temp file early. A function that uses it must not end in a bare external command: inside `$(...)` bash execs that command in place of the subshell and the trap never runs. End with `|| return 1` or a builtin.

## Validation

Run ShellCheck after shell changes:

```bash
shellcheck scripts/sonar-report.sh scripts/wait-for-analysis.sh scripts/lib/*.sh
```

Run all tests after code changes:

```bash
bash tests/run_tests.sh
```

Use sequential mode when debugging order-sensitive failures:

```bash
BATS_JOBS=1 bash tests/run_tests.sh
```

Run coverage when behavior or report generation changes; CI enforces 92% minimum:

```bash
bash tests/run_coverage.sh --min-coverage 92
```

Tests must be parallel-safe: isolate mutable state in `setup()` with unique `mktemp` paths or ports, and never depend on test order. Integration tests use `--dry-run` plus PATH sandboxing for fake `wkhtmltopdf`, `xvfb-run`, and spreadsheet tools.

## Project Constraints

- Config precedence is CLI flags, environment variables, config file (`.sonar-report.yml` or `sonar-report.conf`), then defaults.
- Never commit secrets or tokens; use environment variables or `.env` files (`.env` is gitignored).
- `reports/` is gitignored except `.gitkeep`; generated reports do not belong in commits.
- Keep `templates/report.html.tpl` and `scripts/lib/report-html.sh` in sync.
- Everything in the report data is untrusted (it comes from the SonarQube server or a saved JSON file). Never paste a value into a `sed`/`awk`/`jq` program or a shell command. In HTML, single values go through `scripts/lib/awk/render-template.awk` (which escapes them), jq-built blocks must escape every field, and rule-description HTML is only ever emitted through `sanitize_html` in `scripts/lib/jq/html-sanitize.jq`.
- `main()` turns on `inherit_errexit` and calls each report generator as a plain `f=$(generate_…)` assignment. Do not add `|| handler` to those calls: it switches errexit off inside the generator. Inside generators, guard steps with `|| return 1`.
- Pass every variable part of an API query string through `uri_encode`. Keep secrets (the token, the webhook URL) out of log messages and off curl's command line, where `ps` shows them: use `--config <(curl_config_entry …)`.
- On/off settings are normalized to `true`/`false` with `normalize_bool_var` before use; an unrecognized value must be an error, never a silent `false`.
- PDF generation depends on `wkhtmltopdf` and `xvfb`; spreadsheet generation depends on external converters. Handle missing tools gracefully.
- `ssconvert --merge-to` names XLSX/ODS sheets from CSV filenames, including the `.csv` suffix.
- Rule enrichment (`--include-rule-descriptions`) is optional and must degrade cleanly on API errors or insufficient permissions.
- Fan-out API work goes through `run_parallel` (bounded by `CONCURRENCY`). Workers are subshells: return results via their stdout file, never via globals or in-memory caches, and keep `CONCURRENCY=1` output identical to the parallel output.
- Put large reusable jq/awk programs in `scripts/lib/jq/` or `scripts/lib/awk/`; wrap smaller embedded programs with `# kcov-skip-start` / `# kcov-skip-end` when coverage would be misleading.
- Keep awk portable for mawk: prefer `length()` checks over interval quantifiers like `{32,128}`.
