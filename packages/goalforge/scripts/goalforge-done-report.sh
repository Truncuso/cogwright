#!/usr/bin/env bash
# goalforge-done-report.sh — write <feature>/done-report.md for the done
# come-back (goalforge-working-agreement C7).
#
# Sections:
#   Decided alone      every decision.recorded row: what, why, reversible
#   Evidence for done  each WP's gate.result rows (seq, gate, result, reason)
#                      and its verification ref (<wp>/overview.md)
#
# Usage: goalforge-done-report.sh <feature-dir>
# Exit 0: done-report.md written. Exit 2: usage or read/write error.
set -uo pipefail

SD="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
READ="$SD/goalforge-trace-read"

[[ $# -eq 1 && -d "${1:-}" ]] || { echo "usage: goalforge-done-report.sh <feature-dir>" >&2; exit 2; }

FEATURE_DIR="$(cd "$1" && pwd)"
FEATURE="$(basename "$FEATURE_DIR")"
LOG="$FEATURE_DIR/trace-events.jsonl"
OUT="$FEATURE_DIR/done-report.md"

ROWS=""
if [[ -f "$LOG" ]]; then
    ROWS="$("$READ" --best-effort "$LOG")" || { echo "goalforge-done-report: cannot read $LOG" >&2; exit 2; }
fi

printf '%s\n' "$ROWS" | jq -rs --arg feature "$FEATURE" '
    map(select(type == "object")) | sort_by(.seq) as $r
    | ($r | map(select(.type == "decision.recorded"))) as $d
    | ($r | map(select(.type == "gate.result"))) as $g
    | [
        "# Done report: \($feature)", "",
        "## Decided alone", "",
        (if ($d | length) == 0 then "None recorded."
         else $d[] | (.what |= gsub("\\s+"; " ")) | (.why |= gsub("\\s+"; " ")) | "- \(.what) (wp: \(.wp // "feature"), kind: \(.kind)); why: \(.why); reversible: \(if .reversible then "yes" else "no" end)"
         end),
        "",
        "## Evidence for done", "",
        (if ($g | length) == 0 then "No gate.result rows recorded."
         else ($g | group_by(.wp)[] |
               "### \(.[0].wp)", "",
               "Verification ref: \(.[0].wp)/overview.md (goal.verification)", "",
               (.[] | "- seq \(.seq): gate \(.gate) \(.result)" + (if .reason then " (\(.reason))" else "" end)),
               "")
         end)
      ] | join("\n")
' > "$OUT.tmp" && mv "$OUT.tmp" "$OUT" \
    || { rm -f "$OUT.tmp"; echo "goalforge-done-report: cannot write $OUT" >&2; exit 2; }
exit 0
