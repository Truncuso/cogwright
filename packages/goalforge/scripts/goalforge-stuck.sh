#!/usr/bin/env bash
# goalforge-stuck.sh — build-mode stuck rule (goalforge-working-agreement C7).
#
# One approach switch is taken alone; a gate A failure after it comes back.
# Reads <feature>/trace-events.jsonl ordered by seq, scoped to this WP:
#   switch = decision.recorded rows with kind approach-switch
#   fail   = gate.result rows with gate "A" and result "fail"
# Stuck when a fail row has a seq greater than the newest switch row's seq.
#
# Usage: goalforge-stuck.sh <wp-dir>     (feature dir = parent of <wp-dir>;
#        <wp-dir>/overview.md must exist)
# Callers serialise runs per WP: the raised check and the emit are not atomic.
#
# Exit 0: not stuck; nothing written.
# Exit 3: stuck. Writes <wp-dir>/realign-<YYYY-MM-DD>.md from
#         references/templates/realign-report.md and emits one
#         come_back.raised kind stuck whose report_ref is
#         <feature>/<wp>/realign-<YYYY-MM-DD>.md (relative to the plans root).
#         A later episode on the same UTC day writes
#         realign-<YYYY-MM-DD>-s<switch-seq>.md instead, so earlier refs stay valid.
#         Idempotent: a stuck come_back.raised row for this WP newer than the
#         newest switch suppresses both the report and a second row.
# Exit 2: usage or internal error, or goalforge-trace-emit rejected the row.
set -uo pipefail

SD="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
EMIT="$SD/goalforge-trace-emit"
READ="$SD/goalforge-trace-read"
TEMPLATE="$SD/../references/templates/realign-report.md"

[[ $# -eq 1 && -d "${1:-}" ]] || { echo "usage: goalforge-stuck.sh <wp-dir>" >&2; exit 2; }
[[ -f "$1/overview.md" ]] || { echo "goalforge-stuck: not a WP dir (no overview.md): $1" >&2; exit 2; }

WP_DIR="$(cd "$1" && pwd)"
FEATURE_DIR="$(dirname "$WP_DIR")"
WP="$(basename "$WP_DIR")"
FEATURE="$(basename "$FEATURE_DIR")"
LOG="$FEATURE_DIR/trace-events.jsonl"

[[ -f "$LOG" ]] || exit 0

ROWS="$("$READ" --best-effort "$LOG")" || { echo "goalforge-stuck: cannot read $LOG" >&2; exit 2; }

# One jq pass: the WP's rows sorted by seq, reduced to the verdict inputs.
STATE="$(printf '%s\n' "$ROWS" | jq -s --arg wp "$WP" '
    map(select(.wp == $wp)) | sort_by(.seq) as $r
    | ($r | map(select(.type == "decision.recorded" and .kind == "approach-switch"))) as $sw
    | ($sw | last | .seq // -1) as $s
    | {
        switch_seq: $s,
        switches: ($sw | map(.what)),
        fails: ($r | map(select(.type == "gate.result" and .gate == "A"
                                and .result == "fail" and .seq > $s))),
        raised: ($r | any(.type == "come_back.raised" and .kind == "stuck" and .seq > $s)),
        first_ts: ($r | first | .ts // null),
        tokens: ($r | map(select(.type == "dispatch.completed") | .tokens)
                    | if length == 0 then null else add end)
      }')" || { echo "goalforge-stuck: cannot parse trace rows" >&2; exit 2; }

[[ "$(jq -r '.switch_seq >= 0 and (.fails | length) > 0' <<<"$STATE")" == "true" ]] || exit 0

# Already raised for this switch: still stuck, nothing re-written or re-emitted.
[[ "$(jq -r '.raised' <<<"$STATE")" == "true" ]] && exit 3

[[ -f "$TEMPLATE" ]] || { echo "goalforge-stuck: template missing: $TEMPLATE" >&2; exit 2; }

DATE="$(date -u +%F)"
NAME="realign-$DATE.md"
# A previous episode already owns that name: keep its report_ref valid.
[[ -e "$WP_DIR/$NAME" ]] && NAME="realign-$DATE-s$(jq -r '.switch_seq' <<<"$STATE").md"
REPORT="$WP_DIR/$NAME"
REPORT_REF="$FEATURE/$WP/$NAME"

{
    jq -r --rawfile tpl "$TEMPLATE" --arg wp "$WP" --arg feature "$FEATURE" --arg date "$DATE" '
        def elapsed($a; $b):
            if $a == null or $b == null then "none"
            else try ((($b | fromdateiso8601) - ($a | fromdateiso8601)) as $d
                 | "\($d / 3600 | floor)h \($d % 3600 / 60 | floor)m") catch "none" end;
        . as $st | (.fails | last) as $f
        | $tpl
        | gsub("{{WP}}"; $wp) | gsub("{{FEATURE}}"; $feature) | gsub("{{DATE}}"; $date)
        | gsub("{{FAIL_SEQ}}"; ($f.seq | tostring))
        | gsub("{{SWITCH_SEQ}}"; ($st.switch_seq | tostring))
        | gsub("{{TRIED}}"; ($st.switches | map("- approach switch: " + .) | join("\n")))
        | gsub("{{LEARNED}}"; ($st.fails | map("- gate A failed at seq \(.seq): \(.reason // "no reason recorded")") | join("\n")))
        | gsub("{{ELAPSED}}"; elapsed($st.first_ts; $f.ts))
        | gsub("{{TOKENS}}"; ($st.tokens // "none" | tostring))
    ' <<<"$STATE" > "$REPORT.tmp" && mv "$REPORT.tmp" "$REPORT" \
        || { rm -f "$REPORT.tmp"; echo "goalforge-stuck: cannot write $REPORT" >&2; exit 2; }
}

EVENT="$(jq -cn --arg wp "$WP" --arg ref "$REPORT_REF" \
    '{type: "come_back.raised", wp: $wp, kind: "stuck",
      summary: "gate A failed after an approach switch; re-alignment needed",
      report_ref: $ref}')"
"$EMIT" --feature-dir "$FEATURE_DIR" --event "$EVENT" || exit 2
exit 3
