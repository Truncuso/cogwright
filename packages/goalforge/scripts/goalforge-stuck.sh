#!/usr/bin/env bash
# goalforge-stuck.sh — build-mode stuck rule (references/come-backs.md).
#
# Reads <feature>/trace-events.jsonl ordered by seq, scoped to this WP, and
# looks only at rows after one START, the newer of
#   - the last wp.status_changed row hardened -> ready or spec -> ready
#     (a walk-back to ready from a later status is no start);
#   - the newest answer to a stuck come-back: the first approach-switch row
#     after a come_back.raised kind stuck. The answer does not count as a switch.
#     The row does not say which stage raised the come-back, so that first switch
#     is read as the answer even when the agent meant one of its own: callers
#     record the human's answer before they record a switch.
# Execute fails: gate.result gate A result fail with a reason starting
#   "execute:". Any gate A pass clears the earlier ones and earlier switches.
#   Stuck when a fail follows an approach-switch, or at three fails without one.
# Verify fails: every other gate A, B or C fail. Stuck when one gate has two;
#   neither a pass nor a switch clears them.
#
# Usage: goalforge-stuck.sh [--open] <wp-dir>   (feature dir = parent of <wp-dir>;
#        <wp-dir>/overview.md must exist; rows are matched on wp = its directory name)
#
# --open asks whether a stuck come-back of this WP waits for an answer: a
# come_back.raised kind stuck newer than START, whoever raised it. It writes nothing.
#   Exit 0: none, also without a trace log or a gate row.
#   Exit 3: one is open; prints the report_ref of the newest.
#   Exit 2: usage, or the log cannot be read. A corrupt line is named on stderr:
#           it could hide a stuck. A torn last line is skipped, as goalforge-trace-read
#           does; the plain call skips corrupt lines too.
#
# Without --open:
# Callers serialise runs per WP: the raised check and the emit are not atomic.
#
# Exit 0: not stuck; nothing written.
# Exit 3: stuck; prints "stuck (<cause>): <report_ref>", cause = execute:switch,
#         execute:3, verify:A, verify:B or verify:C (comma-joined when several hold).
#         Writes <wp-dir>/realign-<YYYY-MM-DD>.md from
#         references/templates/realign-report.md and emits one
#         come_back.raised kind stuck whose report_ref is
#         <feature>/<wp>/realign-<YYYY-MM-DD>.md (relative to the plans root).
#         When that file exists, the name is realign-<YYYY-MM-DD>-s<fail-seq>.md,
#         fail-seq = the newest fail that makes the WP stuck, so earlier refs
#         stay valid. Idempotent: a stuck come_back.raised row newer than that
#         fail suppresses both the report and a second row.
# Exit 2: usage or internal error, or goalforge-trace-emit rejected the row; also
#         when the log is missing or holds no gate A, B or C row for this WP. The
#         caller runs this after writing a fail row, so no row means that the row
#         was written under another wp id, and "not stuck" would be a guess.
set -uo pipefail

SD="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
EMIT="$SD/goalforge-trace-emit"
READ="$SD/goalforge-trace-read"
TEMPLATE="$SD/../references/templates/realign-report.md"

OPEN=0
[[ "${1:-}" != --open ]] || { OPEN=1; shift; }
[[ $# -eq 1 && -d "${1:-}" ]] || { echo "usage: goalforge-stuck.sh [--open] <wp-dir>" >&2; exit 2; }
[[ -f "$1/overview.md" ]] || { echo "goalforge-stuck: not a WP dir (no overview.md): $1" >&2; exit 2; }

WP_DIR="$(cd "$1" && pwd)"
FEATURE_DIR="$(dirname "$WP_DIR")"
WP="$(basename "$WP_DIR")"
FEATURE="$(basename "$FEATURE_DIR")"
LOG="$FEATURE_DIR/trace-events.jsonl"

no_rows() {
    echo "goalforge-stuck: $1 for WP '$WP' ($LOG); the wp field of a gate.result row is the WP directory name" >&2
    exit 2
}
[[ "$OPEN" -eq 0 || -e "$LOG" ]] || exit 0
[[ -f "$LOG" ]] || no_rows "no trace log"

READ_ARGS=(--best-effort)
[[ "$OPEN" -eq 0 ]] || READ_ARGS=()
ROWS="$("$READ" "${READ_ARGS[@]}" "$LOG")" || { echo "goalforge-stuck: cannot read $LOG" >&2; exit 2; }

# One jq pass: the WP's rows sorted by seq, reduced to the verdict inputs.
# shellcheck disable=SC2016  # $names below are jq variables
STATE="$(printf '%s\n' "$ROWS" | jq -s --arg wp "$WP" '
    def is_switch: .type == "decision.recorded" and .kind == "approach-switch";
    def is_raised: .type == "come_back.raised" and .kind == "stuck";
    def is_fail: .type == "gate.result" and .result == "fail";
    def is_execute: .gate == "A" and ((.reason // "") | startswith("execute:"));
    map(select(.wp == $wp)) | sort_by(.seq) as $r
    | ($r | map(select(is_switch))) as $sw
    | ($r | map(select(is_raised) | .seq)) as $raised
    | [$raised[] as $c | first($sw[] | select(.seq > $c)) | .seq] as $answers
    | [$r[] | select(.type == "wp.status_changed" and .to == "ready"
                     and (.from == "hardened" or .from == "spec")) | .seq] as $ready
    | (($answers + $ready) | max // -1) as $start
    | ($r | map(select(.seq > $start))) as $live
    | ([$live[] | select(.type == "gate.result" and .gate == "A" and .result == "pass") | .seq]
        | max // $start) as $cleared
    | ($live | map(select(is_fail and is_execute and .seq > $cleared))) as $ef
    | ([$live[] | select(is_switch and .seq > $cleared) | .seq] | min) as $s
    | (if $s != null and any($ef[]; .seq > $s)
         then [{cause: "execute:switch", fails: $ef,
                text: "a finished attempt failed after an approach switch"}]
       elif $s == null and ($ef | length) >= 3
         then [{cause: "execute:3", fails: $ef,
                text: "\($ef | length) finished attempts failed without a recorded approach switch"}]
       else [] end) as $execute
    | ($live | map(select(is_fail and (is_execute | not)
                          and (.gate == "A" or .gate == "B" or .gate == "C")))
        | group_by(.gate) | map(select(length >= 2)
        | {cause: "verify:\(.[0].gate)", fails: .,
           text: "verify gate \(.[0].gate) failed \(length) times"})) as $verify
    | ($execute + $verify) as $stuck
    | ($stuck | map(.fails[]) | sort_by(.seq)) as $fails
    | ($fails | last | .seq // null) as $trigger
    | {
        open: ($live | map(select(is_raised)) | last),
        gate_rows: ($r | map(select(.type == "gate.result" and (.gate | IN("A", "B", "C")))) | length),
        causes: ($stuck | map(.cause) | join(",")),
        text: ($stuck | map(.text) | join("; ")),
        tried: (($sw | map("- approach switch: " + .what)) + ($stuck | map("- \(.text)"))),
        fails: $fails,
        trigger: $trigger,
        raised_ref: ([$r[] | select(is_raised and $trigger != null and .seq > $trigger)]
                     | last | .report_ref // null),
        first_ts: ($r | first | .ts // null),
        tokens: ($r | map(select(.type == "dispatch.completed") | .tokens)
                    | if length == 0 then null else add end)
      }')" || { echo "goalforge-stuck: cannot parse trace rows" >&2; exit 2; }

if [[ "$OPEN" -eq 1 ]]; then
    [[ "$(jq -r '.open != null' <<<"$STATE")" == true ]] || exit 0
    jq -r '.open.report_ref // empty' <<<"$STATE"
    exit 3
fi

[[ "$(jq -r '.gate_rows' <<<"$STATE")" -gt 0 ]] || no_rows "no gate A, B or C row"

CAUSES="$(jq -r '.causes' <<<"$STATE")"
[[ -n "$CAUSES" ]] || exit 0

# Already raised for this fail: still stuck, nothing re-written or re-emitted.
RAISED_REF="$(jq -r '.raised_ref // empty' <<<"$STATE")"
if [[ -n "$RAISED_REF" ]]; then
    echo "stuck ($CAUSES): $RAISED_REF"
    exit 3
fi

[[ -f "$TEMPLATE" ]] || { echo "goalforge-stuck: template missing: $TEMPLATE" >&2; exit 2; }

DATE="$(date -u +%F)"
NAME="realign-$DATE.md"
# A previous episode already owns that name: keep its report_ref valid.
[[ -e "$WP_DIR/$NAME" ]] && NAME="realign-$DATE-s$(jq -r '.trigger' <<<"$STATE").md"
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
        | gsub("{{CAUSE}}"; $st.text) | gsub("{{FAIL_SEQ}}"; ($st.trigger | tostring))
        | gsub("{{TRIED}}"; ($st.tried | join("\n")))
        | gsub("{{LEARNED}}"; ($st.fails | map("- gate \(.gate) failed at seq \(.seq): \(.reason // "no reason recorded")") | join("\n")))
        | gsub("{{ELAPSED}}"; elapsed($st.first_ts; $f.ts))
        | gsub("{{TOKENS}}"; ($st.tokens // "none" | tostring))
    ' <<<"$STATE" > "$REPORT.tmp" && mv "$REPORT.tmp" "$REPORT" \
        || { rm -f "$REPORT.tmp"; echo "goalforge-stuck: cannot write $REPORT" >&2; exit 2; }
}

EVENT="$(jq -cn --arg wp "$WP" --arg ref "$REPORT_REF" \
    --arg text "$(jq -r '.text' <<<"$STATE")" \
    '{type: "come_back.raised", wp: $wp, kind: "stuck",
      summary: ($text + "; re-alignment needed"),
      report_ref: $ref}')"
"$EMIT" --feature-dir "$FEATURE_DIR" --event "$EVENT" || exit 2
echo "stuck ($CAUSES): $REPORT_REF"
exit 3
