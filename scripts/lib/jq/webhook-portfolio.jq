# ==============================================================================
# webhook-portfolio.jq — Webhook payload for a portfolio (multi-project) report.
#
# Input  : portfolio report data (see portfolio-aggregate.jq).
# Output : {"text": "..."}, the shape Slack and Teams incoming webhooks accept.
# Arguments (via --arg): files — comma-separated names of the generated files.
# ==============================================================================

.metadata as $meta
| .portfolio.totals as $t
| ($t.gatesFailed // 0) as $failed
| ($t.gatesOther // 0) as $other
| [.portfolio.worstOffenders[]? | select(.gateStatus == "ERROR") | .projectName] as $failedNames
| {
    text: (
      "*SonarQube Portfolio Report — \($meta.projectCount // 0) projects*\n"
      + "Branch: `\($meta.branch // "main")`\n"
      + (if $failed > 0 then "❌" elif $other > 0 then "⚠️" else "✅" end)
      + " Quality Gates: *\($failed) failed*, \($t.gatesPassed // 0) passed"
      + (if $other > 0 then ", \($other) unknown" else "" end) + "\n"
      + (if $failedNames == [] then ""
         else "Failed: " + ($failedNames[:10] | join(", "))
              + (if ($failedNames | length) > 10
                 then " and \(($failedNames | length) - 10) more" else "" end) + "\n"
         end)
      + "Bugs: *\($t.bugs // 0)*"
      + " | Vulnerabilities: *\($t.vulnerabilities // 0)*"
      + " | Code Smells: *\($t.code_smells // 0)*"
      + " | Total Issues: *\($t.issues.total // 0)*"
      + " | Hotspots: *\($t.hotspots.total // 0)*\n"
      + "Report Date: \($meta.reportDate)\n"
      + "SonarQube: \($meta.sonarUrl)"
      + (if $files != "" then "\nGenerated: " + $files else "" end)
    )
  }
