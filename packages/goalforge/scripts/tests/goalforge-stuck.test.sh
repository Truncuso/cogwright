#!/usr/bin/env bash
# goalforge-stuck.test.sh — b2: build-mode stuck rule, re-alignment report, idempotence, controls c1-c5.
# Fixtures under fixtures/decision-log/<case>/ are copied into a mktemp root
# first: goalforge-trace-emit refuses a feature dir under a path named fixtures.
set -uo pipefail

SD="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
FX="$SD/fixtures/decision-log"
PASS=0; FAIL=0
ok()  { echo "  PASS: $1"; PASS=$((PASS+1)); }
bad() { echo "  FAIL: $1"; FAIL=$((FAIL+1)); }
check() { local label="$1"; shift; if "$@"; then ok "$label"; else bad "$label"; fi; }

T="$(mktemp -d)"
trap 'rm -rf "$T"' EXIT
# stage <case> -> copies the case into $T/<case> and prints the feature dir
stage() { cp -R "$FX/$1" "$T/$1" && echo "$T/$1/feature-x"; }
# count <log> <jq-filter> -> number of rows matching the filter
count() { [[ -f "$1" ]] || { echo 0; return; }; jq -s "map(select($2)) | length" "$1"; }

STUCK="$SD/../goalforge-stuck.sh"
EMIT="$SD/../goalforge-trace-emit"
DEC="$SD/../goalforge-decision.sh"
# report_of <feature-dir> -> path of the newest come_back row's report_ref (plans root = parent of feature dir)
report_of() { echo "$(dirname "$1")/$(jq -rs 'map(select(.type == "come_back.raised")) | last | .report_ref' "$1/trace-events.jsonl")"; }
fail_a() { "$EMIT" --feature-dir "$1" --event '{"type":"gate.result","wp":"wp-01","gate":"A","result":"fail","reason":"'"$2"'"}'; }
CB='.type == "come_back.raised"'

# ── positive: switch then gate A fail ──────────────────────────────────────
FD="$(stage stuck-positive)"
LOG="$FD/trace-events.jsonl"
"$STUCK" "$FD/wp-01"
RC=$?
REPORT="$(report_of "$FD")"
check "positive: exit 3" test "$RC" -eq 3
check "positive: report written" test -f "$REPORT"
check "positive: report named realign-<UTC date>.md (C7)" test "$(basename "$REPORT")" == "realign-$(date -u +%F).md"
section() { awk -v h="## $2" '$0 == h {f=1; next} /^## / {f=0} f' "$1"; }
check "Tried cites the switch row's what" grep -q 'switch from regex parsing to a tokenizer' <(section "$REPORT" Tried)
check "Learned non-empty" grep -q '[^[:space:]]' <(section "$REPORT" Learned)
for opt in "change approach" "change goal" "stop"; do
    check "Options lists '$opt'" grep -q -- "- $opt" <(section "$REPORT" Options)
done
check "Spend elapsed exact (10:00 -> 10:03)" grep -qx -- '- elapsed: 0h 3m' <(section "$REPORT" Spend)
check "Spend tokens exact" grep -qx -- '- tokens: 12000' <(section "$REPORT" Spend)
check "no template placeholder left" bash -c "! grep -q '{{' '$REPORT'"
check "one come_back.raised kind stuck, plans-root-relative report_ref" \
    test "$(count "$LOG" "$CB and .kind == \"stuck\" and .wp == \"wp-01\" and .report_ref == \"feature-x/wp-01/$(basename "$REPORT")\"")" -eq 1

SUM_BEFORE="$(sha256sum "$REPORT")"
"$STUCK" "$FD/wp-01"
RC=$?
check "rerun: exit 3" test "$RC" -eq 3
check "rerun: no second come_back.raised" test "$(count "$LOG" "$CB")" -eq 1
check "rerun: report byte-unchanged" test "$(sha256sum "$REPORT")" == "$SUM_BEFORE"

# ── second episode, same day: switch2 then fail2 ──────────────────────────
FIRST_SUM="$(sha256sum "$REPORT")"
"$DEC" record --feature-dir "$FD" --wp wp-01 --kind approach-switch --what "switch from tokenizer to a PEG grammar" --why "tokenizer failed" --reversible yes
SW2_SEQ="$(jq -s 'map(select(.type == "decision.recorded")) | last | .seq' "$LOG")"
fail_a "$FD" "grammar rejects escaped quotes"
FAIL2_SEQ="$(jq -s 'map(select(.type == "gate.result")) | last | .seq' "$LOG")"
"$STUCK" "$FD/wp-01"
RC=$?
check "episode 2: exit 3" test "$RC" -eq 3
check "episode 2: two come_back.raised rows" test "$(count "$LOG" "$CB")" -eq 2
R2="$(report_of "$FD")"
check "episode 2: report_ref resolves to a new file" bash -c "[[ -f '$R2' && '$R2' != '$REPORT' ]]"
check "episode 2: report named realign-<date>-s<switch2 seq>.md" test "$(basename "$R2")" == "realign-$(date -u +%F)-s$SW2_SEQ.md"
check "episode 2: Tried lists switch 1" grep -q 'switch from regex parsing to a tokenizer' <(section "$R2" Tried)
check "episode 2: Tried lists switch 2" grep -q 'switch from tokenizer to a PEG grammar' <(section "$R2" Tried)
check "episode 2: Learned cites fail2 seq" grep -q "seq $FAIL2_SEQ:" <(section "$R2" Learned)
check "episode 2: first report byte-unchanged" test "$(sha256sum "$REPORT")" == "$FIRST_SUM"

# ── tokens none: stuck WP without dispatch rows ────────────────────────────
cp -R "$FX/stuck-c1" "$T/nodispatch" && FD="$T/nodispatch/feature-x"
fail_a "$FD" "still red"
"$STUCK" "$FD/wp-01"
check "no dispatch rows: exit 3" test $? -eq 3
check "no dispatch rows: tokens none" grep -qx -- '- tokens: none' <(section "$(report_of "$FD")" Spend)

# ── non-Z timestamp: Spend degrades to none, verdict unchanged ─────────────
cp -R "$FX/stuck-positive" "$T/offset" && FD="$T/offset/feature-x"
jq -c -s '(map(.wp == "wp-01") | index(true)) as $i | .[$i].ts = "2026-12-17T10:00:00.123+01:00" | .[]' "$FD/trace-events.jsonl" > "$T/offset.jsonl" && mv "$T/offset.jsonl" "$FD/trace-events.jsonl"
"$STUCK" "$FD/wp-01"
check "offset ts: exit 3" test $? -eq 3
check "offset ts: elapsed none" grep -qx -- '- elapsed: none' <(section "$(report_of "$FD")" Spend)

# ── controls: exit 0, nothing emitted, no report ───────────────────────────
for c in c1 c2 c3 c4 c5; do
    FD="$(stage "stuck-$c")"
    WPD="$FD/wp-01"; [[ "$c" == c4 ]] && WPD="$FD/wp-y"
    BEFORE="$(sha256sum "$FD/trace-events.jsonl")"
    "$STUCK" "$WPD"
    RC=$?
    check "$c: exit 0" test "$RC" -eq 0
    check "$c: trace unchanged" test "$(sha256sum "$FD/trace-events.jsonl")" == "$BEFORE"
    check "$c: no report" bash -c "! ls '$WPD'/realign-*.md >/dev/null 2>&1"
done

"$STUCK" 2>/dev/null
check "no argument: exit 2" test $? -eq 2
mkdir -p "$T/bare/feature-x/wp-01"
"$STUCK" "$T/bare/feature-x/wp-01" 2>/dev/null
check "no overview.md: exit 2" test $? -eq 2

echo "passed=$PASS failed=$FAIL"
[[ "$FAIL" -eq 0 ]]
