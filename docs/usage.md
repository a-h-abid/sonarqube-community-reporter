# Usage

[← Back to README](../README.md)

## CLI Options

```
./scripts/sonar-report.sh [OPTIONS]

Options:
  --url URL              SonarQube base URL         (env: SONAR_URL)
  --token TOKEN          Authentication token       (env: SONAR_TOKEN)
  --project-key KEY      Project key. Repeat the flag or pass a comma-separated
                         list to roll several projects into one portfolio
                         report.                    (env: SONAR_PROJECT_KEY)
  --project-keys LIST    Alias for --project-key (comma-separated list).
  --branch BRANCH        Branch name (optional)     (env: SONAR_BRANCH)
  --task-id ID           CE task ID to poll         (env: SONAR_TASK_ID)
  --formats FMT          Comma-separated formats    (env: REPORT_FORMATS)
                         Supported: json,md,html,pdf,xlsx,ods,csv,sarif
  --output-dir DIR       Output directory           (env: REPORT_OUTPUT_DIR)
  --html-template PATH   Custom HTML template file instead of the bundled
                         default; affects HTML and the derived PDF.
                                                    (env: HTML_TEMPLATE)
  --wait                 Wait for analysis to complete (in portfolio mode: of
                         every project; --poll-timeout applies to each)
  --no-wait              Skip analysis polling (default)
  --poll-interval SECS   Seconds between polls      (env: POLL_INTERVAL)
  --poll-timeout SECS    Max wait time in seconds   (env: POLL_TIMEOUT)
  --fail-on-gate         Exit 1 if quality gate fails
  --compare-with FILE    Compare this run against a previously saved report
                         data JSON file (baseline) and add a "Trend / Changes
                         since last report" section  (env: COMPARE_WITH)
  --fail-on-regression   Exit 1 when the comparison shows a regression.
                         Requires --compare-with.  (env: FAIL_ON_REGRESSION)
  --dry-run FILE         Skip API calls; use saved report data JSON
                                                    (env: DRY_RUN_FILE)
  --notify-webhook URL   Post summary to a webhook after generation
                                                    (env: NOTIFY_WEBHOOK)
  --include-rule-descriptions[=MODE]
                         Include rule "Why is this an issue?" text (all formats).
                         MODE: short (default — first paragraph) or full.
                                                    (env: INCLUDE_RULE_DESCRIPTIONS)
  --include-code-snippets
                         Include affected code snippets in HTML/PDF.
                                                    (env: INCLUDE_CODE_SNIPPETS)
  --snippet-context N    Lines of context around the affected lines (default: 3)
                                                    (env: SNIPPET_CONTEXT)
  --include-quality-profiles
                         Show the Quality Profiles applied during analysis
                         (all formats).            (env: INCLUDE_QUALITY_PROFILES)
  --include-quality-gate-name
                         Show the name of the Quality Gate applied during
                         analysis (all formats). (env: INCLUDE_QUALITY_GATE_NAME)
  --severity-threshold SEV
                         Show only issues at this severity or higher
                         (BLOCKER,CRITICAL,MAJOR,MINOR,INFO). (env: SEVERITY_THRESHOLD)
  --issue-types TYPES    Show only these comma-separated issue types
                         (BUG,VULNERABILITY,CODE_SMELL). (env: ISSUE_TYPES)
  --max-issues N         Show at most N issues (highest severity kept), applied
                         after severity/type filters. (env: MAX_ISSUES)
  --concurrency N        Parallel API workers for portfolio projects and
                         enrichment lookups (default: 4; 1 = sequential).
                                                    (env: CONCURRENCY)
  --http-retries N       Retries for transient API failures (default: 3;
                         0 = off)                   (env: HTTP_RETRIES)
  --http-retry-delay SECS
                         Base retry backoff, doubled on each retry
                         (default: 2)               (env: HTTP_RETRY_DELAY)
  --http-connect-timeout SECS
                         Connection timeout per API request (default: 10)
                                                    (env: HTTP_CONNECT_TIMEOUT)
  --http-timeout SECS    Total timeout per API request (default: 120;
                         0 = unlimited)             (env: HTTP_TIMEOUT)
  -h, --help             Show help
```

## Environment Variables

All CLI options can be set via environment variables. Create a `.env` file from the template:

```bash
cp .env.example .env
```

## Configuration Files

As an alternative to environment variables and CLI flags, you can use configuration files to manage your settings. The tool supports two formats:

### Shell-style config: `sonar-report.conf`

```bash
# Copy and edit the example
cp sonar-report.conf.example sonar-report.conf

# Example content:
SONAR_URL=http://localhost:9000
SONAR_TOKEN=your_token_here
SONAR_PROJECT_KEY=my-project
REPORT_FORMATS=json,md,html,pdf
```

### YAML config: `.sonar-report.yml`

```yaml
# Copy and edit the example
cp .sonar-report.yml.example .sonar-report.yml

# Example content:
sonar:
  url: http://localhost:9000
  token: your_token_here
  project_key: my-project

report:
  formats: json,md,html,pdf
  output_dir: ./reports
```

### Configuration Precedence

Settings are applied in the following order (highest to lowest priority):

1. **CLI flags** — `--url`, `--token`, etc.
2. **Environment variables** — `SONAR_URL`, `SONAR_TOKEN`, etc.
3. **Config file** — `sonar-report.conf` or `.sonar-report.yml`
4. **Built-in defaults**

A config file value replaces a built-in default (for example
`options.fail_on_gate: true`); it is only ignored when the same setting is
present in the environment or on the command line.

A `.env` file in the project root counts as environment, but it only fills in
variables that are not already set to a non-empty value.

**On/off settings** (`FAIL_ON_GATE`, `FAIL_ON_REGRESSION`, `WAIT_FOR_ANALYSIS`,
`SONAR_CLOUD`, `INCLUDE_CODE_SNIPPETS`, `INCLUDE_QUALITY_PROFILES`,
`INCLUDE_QUALITY_GATE_NAME`) accept `true`/`yes`/`1`/`on` and
`false`/`no`/`0`/`off` in any letter case. Any other value stops the run with
an error instead of being read as "off".

**Unknown options** and options missing their value stop the run with exit
code 1. A value that itself starts with `--` counts as missing, so
`--branch --fail-on-gate` is an error rather than a branch named
`--fail-on-gate`. Options take their value as a separate argument
(`--formats json`).
Only `--project-key`, `--html-template`, `--compare-with`,
`--include-rule-descriptions`, `--concurrency` and the `--http-*` options also
accept the `--name=value` form.

### Auto-detection

The tool automatically searches for config files in the project root:

- Prefers `.sonar-report.yml` if it exists
- Falls back to `sonar-report.conf` if YAML not found
- No error if neither file exists

To use a config file at a custom location:

```bash
./scripts/sonar-report.sh --config /path/to/my-config.yml
```

### Docker Usage

Mount your config file into the container:

```bash
docker run --rm \
  -v $(pwd)/.sonar-report.yml:/opt/sonar-report/.sonar-report.yml \
  -v $(pwd)/reports:/reports \
  sonar-report-tool
```

The image sets `REPORT_OUTPUT_DIR=/reports`, so `report.output_dir` in the config
file has no effect there. Mount your output directory at `/reports` instead.

`docker-compose.yml` passes its own values for the URL, formats, polling and HTTP
settings, and these also win over a config file.

## SonarCloud Support

The tool works with **SonarCloud** in addition to self-hosted SonarQube Community Edition.
SonarCloud is auto-detected when the URL contains `sonarcloud.io`, or you can enable it
explicitly with `--sonarcloud`.

### Key differences handled automatically

| Behaviour | SonarQube | SonarCloud |
|-----------|-----------|------------|
| `system/status` check | ✅ performed | ⏭ skipped (endpoint absent) |
| CE task polling (`--wait`) | ✅ supported | ⚠️ skipped with a warning |
| `project_analyses/search` | ✅ fetched | ⏭ skipped |
| `organization=` param | not required | required on most endpoints |

### Usage

```bash
./scripts/sonar-report.sh \
  --url https://sonarcloud.io \
  --token YOUR_SONARCLOUD_TOKEN \
  --project-key my-org_my-project \
  --organization my-org \
  --formats json,md,html \
  --output-dir ./reports
```

Or via environment variables:

```bash
export SONAR_URL=https://sonarcloud.io
export SONAR_TOKEN=YOUR_SONARCLOUD_TOKEN
export SONAR_PROJECT_KEY=my-org_my-project
export SONAR_ORGANIZATION=my-org
export REPORT_FORMATS=json,md,html

./scripts/sonar-report.sh
```

### Notes

- `--organization` / `SONAR_ORGANIZATION` is **required** when targeting SonarCloud.
- `--wait` is accepted but has no effect on SonarCloud (CE endpoints are not available); a warning is logged and execution continues normally.
- SonarCloud is auto-detected from the URL, so `--sonarcloud` is optional when using `https://sonarcloud.io`.

## Issue & Hotspot Enrichment

By default, each issue and hotspot in the report shows only the basics returned by SonarQube's search APIs — rule ID, severity, message, file, line. Enable the optional enrichment flags to make the report self-contained:

| Flag (env var) | Effect | Formats |
|---|---|---|
| `--include-rule-descriptions[=short\|full]` (`INCLUDE_RULE_DESCRIPTIONS`) | Adds **"Why is this an issue?"** / **"What's the risk?"** text on each issue and hotspot. `short` (default) shows only the first paragraph; `full` shows the entire section. | All formats |
| `--include-code-snippets` (`INCLUDE_CODE_SNIPPETS`) | Embeds the affected code lines with surrounding context. The flagged lines are highlighted. | HTML/PDF only (data also in JSON) |
| `--snippet-context N` (`SNIPPET_CONTEXT`, default `3`) | Number of context lines shown before/after the affected lines. | HTML/PDF |

When `--include-rule-descriptions` is enabled, the **"How to fix it"** section is also rendered in HTML and PDF.

Example:

```bash
./scripts/sonar-report.sh \
  --url http://localhost:9000 \
  --token YOUR_TOKEN \
  --project-key my-project \
  --include-rule-descriptions=full \
  --include-code-snippets \
  --snippet-context 5 \
  --formats html,pdf,json
```

**API cost.** Enabling these flags adds one `/api/rules/show` call per unique rule (issues) and `/api/hotspots/show` call per unique hotspot rule, plus one `/api/sources/raw` call per unique file (when snippets are on). Results are cached in-process so duplicates collapse to a single fetch. On a typical project with 200 issues across 30 rules and 50 files, expect ~85 extra API calls instead of 400.

**Permissions.** Source snippet fetching requires the token to have *Browse* permission on the project. Missing rules or unavailable source files are skipped silently with a warning to stderr — the run never aborts on enrichment failures.

**SonarQube version notes.** SonarQube 9.5+ exposes structured rule sections (`descriptionSections[]`) that cleanly separate "Why" and "How to fix"; older versions return a single `htmlDesc` and the split is heuristic.

## Custom HTML Template

By default the HTML report (and the PDF derived from it) is rendered from the
bundled `templates/report.html.tpl`. Supply your own template for custom
branding, colors, or sections without forking:

```bash
./scripts/sonar-report.sh \
  --project-key my-project \
  --token "$SONAR_TOKEN" \
  --formats html,pdf \
  --html-template ./my-branding/report.html.tpl
```

Also settable via the `HTML_TEMPLATE` env var or the `report.html_template`
config key. The path must point to an existing, readable file — otherwise the
run fails fast. The template is used verbatim; only the placeholders it
references are substituted, and any unknown `{{...}}` text is left as-is.

**Escaping.** Report values come from the SonarQube server, so they are
treated as untrusted. Single-value tokens are HTML-escaped when inserted
(`&`, `<`, `>`, `"`, `'`), which makes them safe both as text and inside a
quoted attribute — always quote attributes that contain a token
(`class="rating-{{REL_RATING}}"`). `{{SONAR_URL}}` becomes `#` unless it is an
`http://` or `https://` URL. Rule descriptions (`--include-rule-descriptions=full`)
are reduced to a small set of formatting tags with all attributes removed;
only `http(s)` links are kept, and table markup is kept only where it forms a
well-structured table (loose rows or cells are reduced to their text).

**PDF and local assets.** For the PDF, the bundled template is rendered with
JavaScript off and with no access to local files. With a custom template,
scripts stay enabled and the renderer may read files from the template's own
directory (reference them by absolute `file://` path); any other local path is
blocked and makes the PDF step fail.

**Getting started:** copy the bundled template and edit it:

```bash
cp templates/report.html.tpl my-branding/report.html.tpl
```

**Available placeholders.** Single-value tokens (replaced with text):

`{{PROJECT_NAME}}`, `{{PROJECT_KEY}}`, `{{BRANCH}}`, `{{REPORT_DATE}}`,
`{{LAST_ANALYSIS_DATE}}`, `{{SONAR_URL}}`, `{{ANALYSIS_ID}}`, `{{QG_STATUS}}`,
`{{QG_CLASS}}`, `{{BUGS}}`, `{{VULNS}}`, `{{SMELLS}}`, `{{COVERAGE}}`,
`{{DUPLICATION}}`, `{{LOC}}`, `{{TECH_DEBT}}`, `{{DEBT_RATIO}}`,
`{{REL_RATING}}`, `{{SEC_RATING}}`, `{{MAINT_RATING}}`,
`{{HOTSPOTS_REVIEWED_PCT}}`, `{{SEC_REVIEW_RATING}}`, `{{NEW_BUGS}}`,
`{{NEW_VULNS}}`, `{{NEW_SMELLS}}`, `{{NEW_COVERAGE}}`, `{{NEW_DUPLICATION}}`,
`{{TOTAL_ISSUES}}`, `{{ISSUE_BUGS}}`, `{{ISSUE_VULNS}}`, `{{ISSUE_SMELLS}}`,
`{{SEV_BLOCKER}}`, `{{SEV_CRITICAL}}`, `{{SEV_MAJOR}}`, `{{SEV_MINOR}}`,
`{{SEV_INFO}}`, `{{HOTSPOT_TOTAL}}`, `{{HOTSPOT_TO_REVIEW}}`,
`{{HOTSPOT_REVIEWED}}`.

Multi-line HTML block tokens (replaced with generated tables/sections):

`{{QG_CONDITIONS_TABLE}}`, `{{HOTSPOTS_TABLE}}`, `{{ISSUES_TABLE}}`,
`{{QUALITY_GATE_NAME_ROW}}`, `{{QUALITY_PROFILES_SECTION}}`, `{{TREND_SECTION}}`,
`{{FILTERS_NOTE}}`.

## Quality Profiles & Quality Gate (audit metadata)

For audit trails, the report can record **which** Quality Gate and Quality Profiles (rule sets, one per language) were applied during analysis. Both are **opt-in** and toggled independently:

| Flag (env var) | Effect | Formats |
|---|---|---|
| `--include-quality-profiles` (`INCLUDE_QUALITY_PROFILES`) | Adds a **Quality Profiles** table (Language → Profile) listing the profile used per language. | All formats |
| `--include-quality-gate-name` (`INCLUDE_QUALITY_GATE_NAME`) | Shows the **name** of the Quality Gate (alongside the existing PASS/FAIL status). | All formats |

Example:

```bash
./scripts/sonar-report.sh \
  --url http://localhost:9000 \
  --token YOUR_TOKEN \
  --project-key my-project \
  --include-quality-profiles \
  --include-quality-gate-name \
  --formats html,pdf,md,json,csv
```

**API cost.** Each enabled flag adds one project-level API call: `/api/qualitygates/get_by_project` (gate name) and `/api/qualityprofiles/search` (profiles).

**Permissions.** Both require the token to have *Browse* permission on the project. If a call fails (e.g. insufficient permission or an older server), the field is logged as a warning and rendered as `N/A` / omitted — the run never aborts.

## Issue Display Filters

For large projects the detailed issue list can be noisy. These flags **limit which issues are shown** in every report format without changing what is fetched from SonarQube. They compose in the order severity → type → cap:

| Flag (env var) | Effect | Formats |
|---|---|---|
| `--severity-threshold SEV` (`SEVERITY_THRESHOLD`) | Keep only issues at `SEV` or higher (rank `BLOCKER > CRITICAL > MAJOR > MINOR > INFO`). | All formats |
| `--issue-types TYPES` (`ISSUE_TYPES`) | Keep only the comma-separated types (`BUG`, `VULNERABILITY`, `CODE_SMELL`). | All formats |
| `--max-issues N` (`MAX_ISSUES`) | Keep at most `N` issues, applied after the above filters. Issues are severity-sorted, so the highest-severity issues are kept. | All formats |

Example — show only the 10 most severe bugs and vulnerabilities at MAJOR or above:

```bash
./scripts/sonar-report.sh \
  --url http://localhost:9000 \
  --token YOUR_TOKEN \
  --project-key my-project \
  --severity-threshold MAJOR \
  --issue-types BUG,VULNERABILITY \
  --max-issues 10 \
  --formats html,pdf,md,json,csv,sarif
```

**Scope.** Filters apply to issues only — **security hotspots are never filtered** (they have no severity/type). Summary counts (totals by type and severity) always reflect the **full project**; only the detail lists shrink. When any filter is active, every format renders a "filters applied" note so readers know the detail is a subset, and the SARIF run records a machine-readable `filtersApplied` property.

### Truncated Lists (10,000-result cap)

The tool fetches at most 10,000 issues, which is the most SonarQube returns for one issue search, and at most 10,000 hotspots per review state. On very large projects those lists can be incomplete. Issues are fetched by severity, so the missing ones are the least severe. Summary counts are still correct.

When a list is cut off, the reports say so:

| Format | Where |
|--------|-------|
| Markdown, HTML, PDF | A note above the affected list (per project in a portfolio) |
| CSV, XLSX, ODS | `Issue List Truncated` / `Hotspot List Truncated` rows in the summary |
| JSON | `metadata.truncation.issues` / `.hotspots`, each with `fetched` and `total` |
| SARIF | The run's `truncation` property |

Issues raised in the new code period are fetched separately (up to 10,000 of their own) and always added to the list, so the cap does not hide them.

Display filters only see the fetched issues, and `--compare-with` can miscount new and fixed issues when either report's list was truncated; the note says so in both cases. Custom HTML templates show the notes through `{{FILTERS_NOTE}}` and `{{HOTSPOTS_TABLE}}`. Report JSON saved before this was added carries no truncation record, so replaying it with `--dry-run` shows no note.

## Portfolio / Multi-Project Aggregation

Pass more than one project key — either by repeating `--project-key` or with a comma-separated list — to produce a single **portfolio** report that rolls every project up together:

```bash
# Repeated flags
./scripts/sonar-report.sh \
  --url http://localhost:9000 --token YOUR_TOKEN \
  --project-key service-a --project-key service-b --project-key service-c \
  --formats html,md,csv,sarif

# Comma-separated list (equivalent)
./scripts/sonar-report.sh \
  --url http://localhost:9000 --token YOUR_TOKEN \
  --project-key "service-a,service-b,service-c" \
  --formats html
```

A portfolio report contains:

- **Organization totals** — summed bugs, vulnerabilities, code smells, issues (by type and severity), hotspots, lines of code, and technical debt, plus **ncloc-weighted** average coverage and duplication.
- **Quality gate roll-up** — how many projects passed / failed.
- **Worst offenders** — projects ranked by failed quality gate first, then Blocker+Critical issue count, then total issues.
- **Per-project comparison** — one row per project (gate, bugs, vulns, smells, coverage, duplication, LOC).
- **Per-project drill-down** — each project's full issue and hotspot detail.

Every format participates: HTML/Markdown gain comparison and worst-offender tables plus per-project sections; CSV emits `portfolio_{timestamp}_{summary,comparison,worst_offenders,issues,hotspots}.csv` (the issue/hotspot files carry a leading `Project` column); XLSX/ODS get five sheets (Portfolio Summary, Project Comparison, Worst Offenders, Issues Details, Hotspots Details); SARIF emits one `runs[]` entry per project. Output files are named `portfolio_{timestamp}.*`.

Display filters (`--severity-threshold` / `--issue-types` / `--max-issues`) are applied per project, and `--fail-on-gate` exits 1 when **any** project's gate failed. A single project key keeps the original single-project report unchanged.

> SonarQube **Portfolios** are an Enterprise-only feature; this brings the core capability to the community edition.

## CSV Export

The `csv` format generates three plain-text CSV files — summary, issues, and hotspots — that require no additional tools beyond `jq` (already a prerequisite):

```bash
./scripts/sonar-report.sh \
  --url http://localhost:9000 \
  --token YOUR_TOKEN \
  --project-key my-project \
  --formats csv
```

Three files are written to the output directory:
- `{project_key}_{timestamp}_summary.csv` — KPI-level metrics
- `{project_key}_{timestamp}_issues.csv` — All open issues
- `{project_key}_{timestamp}_hotspots.csv` — All security hotspots

## SARIF 2.1 Export

The `sarif` format exports findings as a single [SARIF 2.1.0](https://docs.oasis-open.org/sarif/sarif/v2.1.0/sarif-v2.1.0.html) JSON document (`{project_key}_{timestamp}.sarif`). It requires no tools beyond `jq` (already a prerequisite) and is designed for upload to **GitHub code scanning** (the repository **Security** tab) or any other SARIF-aware tool:

```bash
./scripts/sonar-report.sh \
  --url http://localhost:9000 \
  --token YOUR_TOKEN \
  --project-key my-project \
  --formats sarif
```

What the document contains:

- **Results** — every open issue plus every `TO_REVIEW` security hotspot (reviewed/safe hotspots are excluded so they don't surface as open alerts).
- **Rules** — de-duplicated by SonarQube rule key, with a `helpUri` linking back to the rule page on your SonarQube server. When `--include-rule-descriptions` is enabled, the rule's "Why is this an issue?" / "How to fix it" text is embedded as the rule description.
- **Severity** — SonarQube severities map to SARIF levels: `BLOCKER`/`CRITICAL` → `error`, `MAJOR` → `warning`, `MINOR`/`INFO` → `note`. Security rules also carry a numeric `security-severity` property used by GitHub to bucket alerts.
- **Locations** — file paths are repo-relative (the `projectKey:` prefix is stripped) with `region.startLine`/`endLine`. File-/project-level findings with no line are emitted as file-level locations without a region. Findings with no file are skipped (and logged).
- **Stable tracking** — each result carries `partialFingerprints` derived from the stable SonarQube issue key, so GitHub tracks one alert per issue across runs.

> **Note.** Column offsets are not emitted; line-level locations are sufficient for clickable GitHub alerts. Code flows are not available from the SonarQube Community API.

### Upload to GitHub code scanning

```yaml
# In a GitHub Actions workflow, after generating the report:
- name: Upload SARIF to GitHub
  uses: github/codeql-action/upload-sarif@v3
  with:
    sarif_file: reports/   # directory containing the .sarif file(s)
```

## Dry-Run / Offline Mode

Use `--dry-run FILE` to regenerate reports from a previously saved JSON report data file without making any SonarQube API calls. This is useful for iterating on report formatting or re-exporting in a different format:

```bash
# Regenerate HTML and CSV from an existing JSON report data file
./scripts/sonar-report.sh \
  --dry-run ./reports/my-project_20240601_120000.json \
  --formats html,csv \
  --output-dir ./reports/regen
```

- `SONAR_TOKEN` and `SONAR_URL` are not required in dry-run mode
- `SONAR_PROJECT_KEY` is auto-populated from the file's metadata if not set

## Trend / Changes Since Last Report

Pass `--compare-with FILE` (env: `COMPARE_WITH`, YAML: `options.compare_with`) to compare the current run against a **previously saved report-data JSON file** — any JSON report this tool produced, i.e. the same file `--dry-run` accepts. The baseline must exist, be readable, and contain valid report-data JSON; otherwise the run fails before any API call. The baseline file is never modified.

```bash
# Keep the last run as the baseline for the next one
./scripts/sonar-report.sh \
  --url http://localhost:9000 \
  --token YOUR_TOKEN \
  --project-key my-project \
  --formats json,md,html \
  --compare-with ./reports/previous_report.json \
  --fail-on-regression
```

Every generated report then carries a **Trend / Changes since last report** section (a `.trend` object in JSON, a table in Markdown/HTML, extra rows in the CSV/XLSX/ODS summary sheet). Reports are unchanged when the flag is not used.

What is compared:

| Signal | Regression direction |
|--------|----------------------|
| Bugs | higher is worse |
| Vulnerabilities | higher is worse |
| Code smells | higher is worse |
| Coverage (%) | **lower** is worse |
| Duplicated lines density (%) | higher is worse |
| Technical debt (`sqale_index`, minutes) | higher is worse |
| Quality gate | worse when it turns to `ERROR` |
| Issues | new vs fixed counts, matched on issue key |

Deltas are rendered as `↑` (increase), `↓` (decrease), `→` (unchanged), and `—` (not comparable, e.g. the metric is missing or `N/A` on either side). Arrows describe direction only — whether a direction is good or bad is metric-aware, so a rising coverage is an improvement while rising bugs is a regression. New issues on their own do not count as a regression; the metric that they move (bugs, vulnerabilities, code smells) does.

Issues that are new since the baseline are tagged `newSinceBaseline: true` in the report data and marked **NEW SINCE BASELINE** in the HTML/PDF and Markdown issue lists (and in the `New Since Baseline` column of the CSV/XLSX/ODS issues sheet), so the "New Issues" count can be traced to the individual issues.

Independently of `--compare-with`, every issue raised in SonarQube's new code period (the issues behind the `new_violations` / New Code Period counts) is tagged `newCode: true` and marked **NEW CODE** in the same lists (`New Code` column in spreadsheets). Security hotspots are tagged the same way in the hotspot lists. They are not part of `new_violations`, but recent SonarQube 26 versions report the same findings as regular issues. If a new code lookup fails, the run continues without the tag for that list.

`--fail-on-regression` (env: `FAIL_ON_REGRESSION`, YAML: `options.fail_on_regression`) exits `1` when any tracked metric worsened or the quality gate turned to `ERROR`. It is independent of `--fail-on-gate`, which only looks at the current gate status; either one failing exits `1`. Without `--compare-with` the flag warns and has no effect.

YAML equivalents:

```yaml
options:
  compare_with: ./reports/previous_report.json
  fail_on_regression: true
```

Comparison applies to single-project reports; for a portfolio run (2+ project keys) the trend is skipped with a warning.

## Reliability & Performance

### Retries and timeouts

Every SonarQube API request is bounded by a connection timeout and a total timeout, and **transient** failures are retried with exponential backoff:

| Setting | Flag | Env / YAML | Default |
|---|---|---|---|
| Retries after a transient failure (`0` disables) | `--http-retries N` | `HTTP_RETRIES` / `http.retries` | `3` |
| Base backoff in seconds, doubled per retry (2s, 4s, 8s …, capped at 60s) | `--http-retry-delay SECS` | `HTTP_RETRY_DELAY` / `http.retry_delay` | `2` |
| Connection timeout in seconds | `--http-connect-timeout SECS` | `HTTP_CONNECT_TIMEOUT` / `http.connect_timeout` | `10` |
| Total time per request in seconds (`0` = unlimited) | `--http-timeout SECS` | `HTTP_TIMEOUT` / `http.timeout` | `120` |

What is retried: transport failures (connection refused/reset, DNS, timeouts) and HTTP `408`, `429`, `502`, `503`, `504`. A `Retry-After` header (seconds form) is honoured when it is longer than the backoff, up to the 60s cap. Other responses — `401`, `403`, `404`, `500` and so on — are deterministic and fail immediately. Each retry is logged as a warning.

A request that still fails after the last retry fails the run (or, for optional data such as quality profiles, degrades as before). An unreachable server is always reported as an error rather than as an empty response.

The webhook POST (`--notify-webhook`) uses the same two timeouts but is **not** retried, so a notification is never delivered twice.

### Concurrency

`--concurrency N` (env `CONCURRENCY`, YAML `http.concurrency`, default `4`) sets how many API workers run at once for the two fan-out workloads:

- **Portfolio runs** — projects are fetched `N` at a time. Each project's log block is printed in key order once the fetch finishes, and the report lists projects in the order the keys were given, exactly as in a sequential run.
- **Enrichment** (`--include-rule-descriptions`, `--include-code-snippets`) — unique rules, hotspot rules, and source files are fetched `N` at a time, once each.

The two do not multiply: inside a portfolio run each project's enrichment is sequential, so at most `N` requests are in flight. Values above `16` are clamped. Use `--concurrency 1` for the fully sequential behaviour of earlier versions, for example against a small or rate-limited server.

```bash
./scripts/sonar-report.sh \
  --url http://localhost:9000 --token YOUR_TOKEN \
  --project-key "service-a,service-b,service-c,service-d" \
  --include-rule-descriptions \
  --concurrency 8 --http-retries 5 --http-timeout 60
```

```yaml
http:
  concurrency: 8
  retries: 5
  retry_delay: 2
  connect_timeout: 10
  timeout: 60
```

## Webhook Notifications

Use `--notify-webhook URL` to post a summary to a Slack Incoming Webhook, Microsoft Teams Incoming Webhook, or any generic HTTP endpoint that accepts a JSON POST:

```bash
./scripts/sonar-report.sh \
  --url http://localhost:9000 \
  --token YOUR_TOKEN \
  --project-key my-project \
  --formats json,html \
  --notify-webhook https://hooks.slack.com/services/T.../B.../xxx
```

The payload is a standard `{"text": "..."}` JSON body compatible with both Slack and Teams webhooks. It includes:
- Project name, key, and branch
- Quality gate status (with ✅ / ❌ / ⚠️ emoji)
- Bug, vulnerability, code smell, and total issue counts
- Hotspot count
- Report date and SonarQube URL
- List of generated file names

The webhook is also configurable via the `NOTIFY_WEBHOOK` environment variable.

For a portfolio report the message shows the totals across all projects, how many
quality gates failed, and the names of the failed projects (at most 10).

## Using Docker

```bash
# Build the report tool image
docker build -t sonar-report-tool .

# Run standalone
docker run --rm \
  -e SONAR_URL=http://host.docker.internal:9000 \
  -e SONAR_TOKEN=squ_xxxxx \
  -e SONAR_PROJECT_KEY=my-project \
  -e REPORT_FORMATS=json,md,html,pdf,xlsx,ods \
  -v $(pwd)/reports:/reports \
  sonar-report-tool --wait

# Or via Docker Compose (report service)
SONAR_TOKEN=squ_xxxxx SONAR_PROJECT_KEY=my-project \
  docker compose -f docker-compose.yml run --rm report-tool --wait
```

## Using Published GHCR Image

This repository publishes container images to GitHub Container Registry (GHCR).

Run with `latest`:

```bash
docker pull ghcr.io/a-h-abid/sonarqube-community-reporter:latest

docker run --rm \
  -e SONAR_URL=http://host.docker.internal:9000 \
  -e SONAR_TOKEN=squ_xxxxx \
  -e SONAR_PROJECT_KEY=my-project \
  -e REPORT_FORMATS=json,md,html,pdf,xlsx,ods \
  -v "$(pwd)/reports:/reports" \
  ghcr.io/a-h-abid/sonarqube-community-reporter:latest --wait
```

For specific version, [see here](https://github.com/users/a-h-abid/packages/container/package/sonarqube-community-reporter).

If the package is private, authenticate first:

```bash
echo "<GITHUB_TOKEN>" | docker login ghcr.io -u <github-username> --password-stdin
```
