# ==============================================================================
# truncation.jq — Shared wording for detail lists cut off by the fetch cap.
#
# Library module: `include "truncation";` and run jq with `-L <this directory>`.
#
# Input to each function is a single-project report object. metrics.sh records
#   .metadata.truncation.issues   = {fetched, total}
#   .metadata.truncation.hotspots = {fetched, total}
# only for a list that is incomplete. The functions return plain text ("" when
# there is nothing to announce); callers escape it for their output format.
# ==============================================================================

def issues_truncation_note:
  (.metadata.truncation.issues // null) as $t
  | (.trend.baseline.issuesTruncated // false) as $baselineCut
  | [ (if $t != null then
         "Issue list truncated: \($t.fetched) of \($t.total) issues fetched, the lowest severities are missing. Summary counts reflect the full project."
       else empty end),
      (if $t != null and (.metadata.filtersApplied // null) != null then
         "Filters were applied to the fetched issues only."
       else empty end),
      (if $t == null and $baselineCut then
         "The baseline issue list was truncated."
       else empty end),
      (if (.trend // null) != null and ($t != null or $baselineCut) then
         "New and fixed issue counts against the baseline may be wrong."
       else empty end) ]
  | join(" ");

def hotspots_truncation_note:
  (.metadata.truncation.hotspots // null) as $t
  | if $t != null then
      "Hotspot list truncated: \($t.fetched) of \($t.total) hotspots fetched. Summary counts reflect the full project."
    else "" end;

# HTML block for a note; the numbers come from report data, so escape them too.
def truncation_html:
  if . == "" then ""
  else "<div class=\"filters-note truncation-note\">⚠ "
    + (gsub("&"; "&amp;") | gsub("<"; "&lt;") | gsub(">"; "&gt;")) + "</div>" end;

# Markdown blockquote for a note.
def truncation_md:
  if . == "" then ""
  else "> ⚠️ " + (gsub("<"; "&lt;") | gsub(">"; "&gt;")) + "\n\n" end;
