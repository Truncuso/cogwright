#!/usr/bin/env bash
# goalforge-alignment.test.sh — goalforge-alignment.sh approve (working-agreement wp-02, b1-b3).
# Fixtures under fixtures/alignment/<case>/ are copied into a mktemp root first:
# goalforge-trace-emit refuses a feature dir under a path component named fixtures.
set -uo pipefail

SD="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
FX="$SD/fixtures/alignment"
ALIGN="$SD/../goalforge-alignment.sh"
PASS=0; FAIL=0
ok()  { echo "  PASS: $1"; PASS=$((PASS+1)); }
bad() { echo "  FAIL: $1"; FAIL=$((FAIL+1)); }
check() { local label="$1"; shift; if "$@"; then ok "$label"; else bad "$label"; fi; }

T="$(mktemp -d)"
trap 'rm -rf "$T"' EXIT
# stage <case> <tag> -> copies the case into $T/<tag> and prints the feature dir
stage() { cp -R "$FX/$1" "$T/$2" && echo "$T/$2/feature-x"; }
# rows <log> <jq-filter> -> number of rows matching the filter
rows() { [[ -f "$1" ]] || { echo 0; return; }; jq -s "map(select($2)) | length" "$1"; }
# approve <feature-dir> <reply> [env assignments...] -> runs attended unless env says otherwise
approve() { local fd="$1" reply="$2"; shift 2; env -u SDD_AUTONOMY "$@" bash "$ALIGN" approve "$fd" --reply "$reply"; }
AP='.type == "alignment.approved"'

# ── b1: attended approve writes exactly one row ──────────────────────────────
FD="$(stage valid b1)"; LOG="$FD/trace-events.jsonl"
approve "$FD" yes >/dev/null 2>"$T/err"; RC=$?
check "b1: exit 0" test "$RC" -eq 0
check "b1: exactly one alignment.approved row" test "$(rows "$LOG" "$AP")" -eq 1
SHA="$(sha256sum "$FD/alignment.md" | cut -d' ' -f1)"
check "b1: row sha256 equals sha256sum of alignment.md" \
    test "$(rows "$LOG" "$AP and .sha256 == \"$SHA\"")" -eq 1
check "b1: row reply is 'yes', feature, version, covers, session" \
    test "$(rows "$LOG" "$AP and .reply == \"yes\" and .feature == \"feature-x\" and .alignment_version == 1 and .covers == [\"hardened->ready\"] and (.session | length) > 0")" -eq 1
check "b1: .sdd-transitions.jsonl is never written" test ! -e "$FD/.sdd-transitions.jsonl"

# ── b2: unattended refuses, on the copy b1 just wrote to ─────────────────────
BEFORE="$(cat "$LOG")"
approve "$FD" yes SDD_AUTONOMY=unattended >/dev/null 2>"$T/err"; RC=$?
check "b2: SDD_AUTONOMY=unattended exits 2" test "$RC" -eq 2
check "b2: stderr names the refusal" grep -q 'unattended' "$T/err"
check "b2: no row written" test "$(cat "$LOG")" == "$BEFORE"

# ── b3: widening must be quoted ──────────────────────────────────────────────
FD="$(stage covers-empty b3)"; LOG="$FD/trace-events.jsonl"
approve "$FD" yes >/dev/null 2>&1; RC=$?
check "b3: first approval with covers [] exits 0" test "$RC" -eq 0
check "b3: first row has covers []" test "$(rows "$LOG" "$AP and .covers == []")" -eq 1
cp "$FX/valid/feature-x/alignment.md" "$FD/alignment.md"      # widen to [hardened->ready]
approve "$FD" yes >/dev/null 2>"$T/err"; RC=$?
check "b3: widened covers with reply 'yes' exits 2" test "$RC" -eq 2
check "b3: stderr says 'widening not quoted'" grep -q 'widening not quoted' "$T/err"
check "b3: no second row" test "$(rows "$LOG" "$AP")" -eq 1
approve "$FD" 'yes, grant hardened->ready' >/dev/null 2>&1; RC=$?
check "b3: reply quoting the widening exits 0" test "$RC" -eq 0
check "b3: second row carries the widened covers and the reply" \
    test "$(rows "$LOG" "$AP and .covers == [\"hardened->ready\"] and .reply == \"yes, grant hardened->ready\"")" -eq 1
check "b3: two rows in total" test "$(rows "$LOG" "$AP")" -eq 2
# the newest row is the baseline: re-approving unchanged covers needs no quote
approve "$FD" yes >/dev/null 2>&1; RC=$?
check "b3: re-approval without a widening exits 0 (baseline is the newest row)" test "$RC" -eq 0
# narrowing is not a widening
cp "$FX/covers-empty/feature-x/alignment.md" "$FD/alignment.md"
approve "$FD" yes >/dev/null 2>&1; RC=$?
check "b3: narrowing covers exits 0" test "$RC" -eq 0

# ── an alignment.md the validator rejects is never approved (gate B, 2026-12-19) ─
for c in approved-by bad-work-mode; do
    FD="$(stage "$c" "inv-$c")"; LOG="$FD/trace-events.jsonl"
    approve "$FD" yes >/dev/null 2>"$T/err"; RC=$?
    check "invalid ($c): exit 2" test "$RC" -eq 2
    check "invalid ($c): stderr names the C1 finding" grep -q '^alignment.md: ' "$T/err"
    check "invalid ($c): no row written" test "$(rows "$LOG" "$AP")" -eq 0
done

# ── a previous approval without covers counts every value as a widening ─────
FD="$(stage valid nocovers)"; LOG="$FD/trace-events.jsonl"
printf '%s\n' '{"seq":0,"ts":"2026-12-19T00:00:00Z","type":"alignment.approved","schema_version":2,"feature":"feature-x","sha256":"0000000000000000000000000000000000000000000000000000000000000000","alignment_version":1,"reply":"yes","session":"s"}' >"$LOG"
approve "$FD" yes >/dev/null 2>"$T/err"; RC=$?
check "no-covers baseline: unquoted reply exits 2" test "$RC" -eq 2
check "no-covers baseline: stderr says 'widening not quoted'" grep -q 'widening not quoted' "$T/err"
check "no-covers baseline: no row added" test "$(rows "$LOG" "$AP")" -eq 1

# ── usage and input refusals leave the log alone ─────────────────────────────
FD="$(stage valid refusals)"; LOG="$FD/trace-events.jsonl"
approve "$FD" "   " >/dev/null 2>&1; check "blank reply exits 2" test $? -eq 2
approve "$T/no-such-dir" yes >/dev/null 2>&1; check "missing feature dir exits 2" test $? -eq 2
rm "$FD/alignment.md"
approve "$FD" yes >/dev/null 2>&1; check "missing alignment.md exits 2" test $? -eq 2
env -u SDD_AUTONOMY bash "$ALIGN" bogus "$FD" >/dev/null 2>&1; check "unknown subcommand exits 2" test $? -eq 2
check "refusals wrote no row" test "$(rows "$LOG" "$AP")" -eq 0

echo ""
echo "Results: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
