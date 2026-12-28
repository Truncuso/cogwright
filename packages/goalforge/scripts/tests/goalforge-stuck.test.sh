#!/usr/bin/env bash
# goalforge-stuck.test.sh — build-mode stuck rule, re-alignment report,
# idempotence, controls c1-c5, and a table of event sequences with their verdict.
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

# ── second episode, same day: answer, own switch, fail ────────────────────
FIRST_SUM="$(sha256sum "$REPORT")"
switch_to() { "$DEC" record --feature-dir "$1" --wp wp-01 --kind approach-switch --what "$2" --why "test" --reversible yes; }
last_seq() { jq -s 'last | .seq' "$1/trace-events.jsonl"; }
switch_to "$FD" "human answer: go on with a PEG grammar"
fail_a "$FD" "execute: grammar rejects escaped quotes"
"$STUCK" "$FD/wp-01"
check "answered, one fail: exit 0 (the answer is no switch)" test $? -eq 0
switch_to "$FD" "switch from the grammar to a hand-written scanner"
fail_a "$FD" "execute: scanner drops comments"
FAIL2_SEQ="$(last_seq "$FD")"
"$STUCK" "$FD/wp-01"
RC=$?
check "episode 2: exit 3" test "$RC" -eq 3
check "episode 2: two come_back.raised rows" test "$(count "$LOG" "$CB")" -eq 2
R2="$(report_of "$FD")"
check "episode 2: report_ref resolves to a new file" bash -c "[[ -f '$R2' && '$R2' != '$REPORT' ]]"
check "episode 2: report named by the triggering fail" test "$(basename "$R2")" == "realign-$(date -u +%F)-s$FAIL2_SEQ.md"
check "episode 2: Tried lists switch 1" grep -q 'switch from regex parsing to a tokenizer' <(section "$R2" Tried)
check "episode 2: Tried lists switch 2" grep -q 'switch from the grammar to a hand-written scanner' <(section "$R2" Tried)
check "episode 2: Learned cites fail2 seq" grep -q "seq $FAIL2_SEQ:" <(section "$R2" Learned)
check "episode 2: first report byte-unchanged" test "$(sha256sum "$REPORT")" == "$FIRST_SUM"

# ── third episode, same day, no switch: three fails after the answer ───────
SUM2="$(sha256sum "$R2")"
switch_to "$FD" "human answer: keep the scanner, fix the comments"
for n in 1 2 3; do fail_a "$FD" "execute: comment case $n"; done
"$STUCK" "$FD/wp-01"
check "episode 3: exit 3" test $? -eq 3
check "episode 3: three report files" test "$(find "$FD/wp-01" -name 'realign-*.md' | wc -l)" -eq 3
check "episode 3: three distinct report_refs" test "$(jq -rs "map(select($CB)) | map(.report_ref) | unique | length" "$LOG")" -eq 3
check "episode 3: earlier reports byte-unchanged" test "$(sha256sum "$REPORT")$(sha256sum "$R2")" == "$FIRST_SUM$SUM2"

# ── a fail after an unanswered come-back is a new row, so a new report ─────
fail_a "$FD" "execute: went on without an answer"
"$STUCK" "$FD/wp-01"
check "fail after an unanswered come-back: exit 3" test $? -eq 3
check "fail after an unanswered come-back: a fourth come_back row" test "$(count "$LOG" "$CB")" -eq 4

# ── tokens none: stuck WP without dispatch rows ────────────────────────────
cp -R "$FX/stuck-c1" "$T/nodispatch" && FD="$T/nodispatch/feature-x"
fail_a "$FD" "execute: still red"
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

# ── sequence table ─────────────────────────────────────────────────────────
# Tokens, in seq order: R = hardened -> ready, W = walk-back to ready,
# X = -> executing, I = -> implemented, V = walk-back implemented -> ready,
# S = approach-switch, O = scope (the answer "stop"), C = come_back.raised
# kind stuck, D = come_back.raised kind done, x = execute gate A fail, Ap = gate A pass, Af Bf Cf = verify gate
# fails. Verdict: "-" = not stuck, else the cause the script names.
# "new" = come_back rows (and reports) the first run adds.
build() { # <feature-dir> <token>... -> writes the trace and a WP dir
    local fd="$1" tok seq=0 body; shift
    mkdir -p "$fd/wp-01"
    printf -- '---\nname: wp-01\nstatus: executing\n---\n' > "$fd/wp-01/overview.md"
    : > "$fd/trace-events.jsonl"
    for tok in "$@"; do
        case "$tok" in
            R) body='"type":"wp.status_changed","from":"hardened","to":"ready"' ;;
            P) body='"type":"wp.status_changed","from":"spec","to":"ready"' ;;
            W) body='"type":"wp.status_changed","from":"executing","to":"ready"' ;;
            X) body='"type":"wp.status_changed","from":"ready","to":"executing"' ;;
            I) body='"type":"wp.status_changed","from":"executing","to":"implemented"' ;;
            S) body='"type":"decision.recorded","kind":"approach-switch","what":"switch at '$seq'","why":"w","reversible":true,"session":"s"' ;;
            V) body='"type":"wp.status_changed","from":"implemented","to":"ready"' ;;
            O) body='"type":"decision.recorded","kind":"scope","what":"stop at '$seq'","why":"w","reversible":true,"session":"s"' ;;
            C) body='"type":"come_back.raised","kind":"stuck","summary":"s","report_ref":"feature-x/wp-01/findings.md#stuck-'$seq'"' ;;
            D) body='"type":"come_back.raised","kind":"done","summary":"s","report_ref":"feature-x/wp-01/findings.md"' ;;
            x) body='"type":"gate.result","gate":"A","result":"fail","reason":"execute: red at '$seq'"' ;;
            Ap) body='"type":"gate.result","gate":"A","result":"pass","reason":"green"' ;;
            Af|Bf|Cf) body='"type":"gate.result","gate":"'${tok%f}'","result":"fail","reason":"finding at '$seq'"' ;;
            *) echo "unknown token $tok" >&2; return 1 ;;
        esac
        printf '{"seq":%d,"ts":"2026-12-17T10:%02d:00Z","wp":"wp-01",%s,"schema_version":2}\n' "$seq" "$seq" "$body" >> "$fd/trace-events.jsonl"
        seq=$((seq+1))
    done
}
filled() { grep -q '[^[:space:]]' <(section "$1" "$2"); }

N=0; STUCK_N=0; CLEAR_N=0
while IFS='|' read -r name rows verdict new; do
    [[ -n "$name" ]] || continue
    N=$((N+1)); FD="$T/seq-$N/feature-x"; LOG="$FD/trace-events.jsonl"
    # shellcheck disable=SC2086  # the row string is a token list
    build "$FD" $rows || { bad "$name: fixture"; continue; }
    BEFORE="$(sha256sum "$LOG")"; HAD="$(count "$LOG" "$CB")"
    OUT="$("$STUCK" "$FD/wp-01")"; RC=$?
    if [[ "$verdict" == "-" ]]; then
        CLEAR_N=$((CLEAR_N+1))
        check "$name: exit 0" test "$RC" -eq 0
        check "$name: trace unchanged" test "$(sha256sum "$LOG")" == "$BEFORE"
        check "$name: no report" test -z "$(find "$FD/wp-01" -name 'realign-*.md')"
        continue
    fi
    STUCK_N=$((STUCK_N+1))
    check "$name: exit 3" test "$RC" -eq 3
    check "$name: names the cause $verdict" grep -qF "stuck ($verdict)" <<<"$OUT"
    check "$name: $new new come_back row(s)" test "$(count "$LOG" "$CB")" -eq $((HAD+new))
    check "$name: $new report(s)" test "$(find "$FD/wp-01" -name 'realign-*.md' | wc -l)" -eq "$new"
    if [[ "$new" -eq 1 ]]; then
        REPORT="$(report_of "$FD")"
        for s in Tried Learned Options; do check "$name: $s filled" filled "$REPORT" "$s"; done
        check "$name: no placeholder left" bash -c "! grep -q '{{' '$REPORT'"
    fi
    AFTER="$(sha256sum "$LOG")"
    "$STUCK" "$FD/wp-01" >/dev/null
    check "$name: rerun exits 3" test $? -eq 3
    check "$name: rerun adds no row" test "$(sha256sum "$LOG")" == "$AFTER"
    check "$name: rerun adds no report" test "$(find "$FD/wp-01" -name 'realign-*.md' | wc -l)" -eq "$new"
done <<'CASES'
6 fails no switch|R X x x x x x x|execute:3|1
2 fails|R X x x|-|0
switch then fail|R X x S x|execute:switch|1
switch no later fail|R X x S|-|0
switch pass, verify fail|R X x S Ap I Af|-|0
verify A twice across commits|R X Ap I Af X Ap I Af|verify:A|1
gate B once then clean|R X Ap I Ap Bf X Ap I Ap|-|0
gate C twice|R X Ap I Ap Cf X Ap I Ap Cf|verify:C|1
A B C once each|R X Ap I Af X Ap I Ap Bf X Ap I Ap Cf|-|0
unprompted switch between B fails|R X Ap I Bf X S Ap I Bf|verify:B|1
goal change via hardened, 1 fail|R X x x R X x|-|0
stuck, answer, ready, 1 fail|R X x S x C S R X x|-|0
stuck, ready, answer after, 1 fail|R X x S x C R S X x|-|0
missing tool stuck, answered, 1 fail|R X C S x|-|0
gate B stuck, answered, 1 build fail|R X Ap I Bf X Ap I Bf C S X x|-|0
gate B stuck, answered, then B fails once|R X Ap I Bf X Ap I Bf C S X Ap I Bf|-|0
gate B stuck, answered, then B fails twice|R X Ap I Bf X Ap I Bf C S X Ap I Bf X Ap I Bf|verify:B|1
walk-back does not reset execute|R X x x W X x|execute:3|1
walk-back does not reset verify|R X Ap I Bf W X Ap I Bf|verify:B|1
1 verify A + 2 execute fails|R X Ap I Af X x x|-|0
lost status rows: 2 execute fails|R Ap Af x x|-|0
lost status rows: B twice|R Ap Bf Ap Bf|verify:B|1
answered verify stuck, then new unanswered stuck|R X Ap I Bf X Ap I Bf C S X C|-|0
answered, 3 more execute fails|R X x x x C S x x x|execute:3|1
answered, own switch, fail|R X x x x C S x S x|execute:switch|1
unanswered stays stuck|R X x x x C|execute:3|0
second switch does not hide the fail|R X x S x S|execute:switch|1
spec to ready is a start|P X x x P X x|-|0
a pass clears two execute fails|R X x x Ap x|-|0
a pass clears a switch|R X x S Ap x|-|0
a pass clears two execute fails, then a gate B round|R X x x Ap I Bf X x|-|0
a pass clears a switch, then a gate B round|R X x S Ap I Bf X x|-|0
a switch after another come-back is no answer|R X x x D S x|execute:switch|1
CASES
check "sequence table: 14 stuck cases, 19 controls ran" test "$STUCK_N/$CLEAR_N" == "14/19"

# ── no gate row for this WP: the caller used a wrong id, never "not stuck" ──
refuses() { # <label> <feature-dir> : exit 2, the message names the WP, nothing written
    local label="$1" fd="$2" err rc before after
    before="$(find "$fd" -type f -exec sha256sum {} + | sort)"
    err="$("$STUCK" "$fd/wp-01" 2>&1 >/dev/null)"; rc=$?
    after="$(find "$fd" -type f -exec sha256sum {} + | sort)"
    check "$label: exit 2" test "$rc" -eq 2
    check "$label: the message names the WP" grep -qF 'wp-01' <<<"$err"
    check "$label: nothing written" test "$before" == "$after"
}
build "$T/nolog/feature-x" x; rm "$T/nolog/feature-x/trace-events.jsonl"
refuses "missing log" "$T/nolog/feature-x"
build "$T/norow/feature-x" R X S
refuses "no gate row for the WP" "$T/norow/feature-x"
build "$T/otherwp/feature-x" R X x x x
sed -i 's/"wp":"wp-01"/"wp":"01"/' "$T/otherwp/feature-x/trace-events.jsonl"
refuses "fails recorded under another id" "$T/otherwp/feature-x"
build "$T/hardenrow/feature-x" Ap R X
sed -i 's/"gate":"A"/"gate":"G4"/' "$T/hardenrow/feature-x/trace-events.jsonl"
refuses "only a harden gate row" "$T/hardenrow/feature-x"

# ── --open: is a stuck without an answer there? Reads only ──────────────────
files_sum() { find "$1" -type f -exec sha256sum {} + | sort; }
asks() { # <label> <wp-dir> <exit code> <stdout> : the answer, and nothing written
    local out rc before; before="$(files_sum "$(dirname "$2")")"
    out="$("$STUCK" --open "$2" 2>/dev/null)"; rc=$?
    check "--open, $1: exit $3" test "$rc" -eq "$3"
    check "--open, $1: prints '$4'" test "$out" == "$4"
    check "--open, $1: writes nothing" test "$(files_sum "$(dirname "$2")")" == "$before"
}
N=0
while IFS='|' read -r name rows open; do   # open = seq of the open stuck, "-" = none
    N=$((N+1)); FD="$T/open-$N/feature-x"
    # shellcheck disable=SC2086  # the row string is a token list
    build "$FD" $rows || { bad "--open, $name: fixture"; continue; }
    if [[ "$open" == - ]]; then asks "$name" "$FD/wp-01" 0 ""
    else asks "$name" "$FD/wp-01" 3 "feature-x/wp-01/findings.md#stuck-$open"; fi
done <<'CASES'
no stuck|R X x|-
no stuck, no gate row|R X|-
raised by hand, no gate row|R X C|2
raised in verify|R X Ap I C|4
the answer is stop|R X C O|2
any other answer|R X C S|-
answered, then a second stuck|R X C S C|4
approved again|R X C R|-
approved again from spec|R X C P|-
walk-back from implemented|R X I C V|3
walk-back from executing|R X C W|2
stop, then another answer|R X C O S|-
two stucks, one answer after both|R X C C S|-
two stucks, no answer: the newest|R X C C|3
a switch before the stuck is no answer|R X S C|3
another come-back|R X D|-
CASES
check "--open: 16 sequences ran" test "$N" -eq 16

build "$T/open-script/feature-x" R X x x x; FD="$T/open-script/feature-x"; LOG="$FD/trace-events.jsonl"
"$STUCK" "$FD/wp-01" >/dev/null
REF="$(jq -rs "map(select($CB)) | last | .report_ref" "$LOG")"
asks "raised by the script" "$FD/wp-01" 3 "$REF"
"$DEC" record --feature-dir "$FD" --wp wp-02 --kind approach-switch --what "other WP" --why w --reversible yes
asks "an approach-switch of another WP" "$FD/wp-01" 3 "$REF"
"$DEC" record --feature-dir "$FD" --wp wp-01 --kind scope --what "the WP stops" --why '"stop"' --reversible yes
asks "the script's stuck answered with stop" "$FD/wp-01" 3 "$REF"
BEFORE="$(files_sum "$FD")"
"$STUCK" "$FD/wp-01" >/dev/null
check "plain call after stop: exit 3" test $? -eq 3
check "plain call after stop: no new row, no new report" test "$(files_sum "$FD")" == "$BEFORE"
switch_to "$FD" "human answer: go on with a parser"
asks "the script's stuck answered with another way" "$FD/wp-01" 0 ""

build "$T/open-nolog/feature-x" R; rm "$T/open-nolog/feature-x/trace-events.jsonl"
asks "no trace file" "$T/open-nolog/feature-x/wp-01" 0 ""
mkdir "$T/open-nolog/feature-x/trace-events.jsonl"
asks "a trace that cannot be read" "$T/open-nolog/feature-x/wp-01" 2 ""
# a corrupt line may hide a stuck: no answer; a torn last line is an unfinished write
build "$T/open-corrupt/feature-x" R X x x x C; FD="$T/open-corrupt/feature-x"
sed -i '6s/.*/{"seq":5,"type":"come_ba/' "$FD/trace-events.jsonl"
asks "a torn last line" "$FD/wp-01" 0 ""
printf '{"seq":6,"ts":"2026-12-17T10:06:00Z","wp":"wp-01","type":"gate.result","gate":"A","result":"fail","reason":"execute: red","schema_version":2}\n' >> "$FD/trace-events.jsonl"
asks "a corrupt line in the middle" "$FD/wp-01" 2 ""
ERR="$("$STUCK" --open "$FD/wp-01" 2>&1 >/dev/null)"
check "--open, a corrupt line in the middle: names the line" grep -qF 'unparseable line 5' <<<"$ERR"
"$STUCK" "$FD/wp-01" >/dev/null 2>&1
check "plain call, a corrupt line in the middle: read past it, exit 3" test $? -eq 3
for args in "--open" "--open $T/nowhere" "--closed $FD/wp-01" "$FD/wp-01 --open"; do
    # shellcheck disable=SC2086  # the arguments of one call
    "$STUCK" $args >/dev/null 2>&1
    check "usage: '${args//$T/T}' exits 2" test $? -eq 2
done

"$STUCK" 2>/dev/null
check "no argument: exit 2" test $? -eq 2
mkdir -p "$T/bare/feature-x/wp-01"
"$STUCK" "$T/bare/feature-x/wp-01" 2>/dev/null
check "no overview.md: exit 2" test $? -eq 2
"$STUCK" --open "$T/bare/feature-x/wp-01" >/dev/null 2>&1
check "--open, no overview.md: exit 2" test $? -eq 2

echo "passed=$PASS failed=$FAIL"
[[ "$FAIL" -eq 0 ]]
