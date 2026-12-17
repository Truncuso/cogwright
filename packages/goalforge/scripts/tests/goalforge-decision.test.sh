#!/usr/bin/env bash
# goalforge-decision.test.sh — b1: goalforge-decision.sh is the only producer of decision.recorded rows.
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

DEC="$SD/../goalforge-decision.sh"
PKG="$(cd "$SD/../.." && pwd)"
FD="$(stage decision)"
LOG="$FD/trace-events.jsonl"
DR='.type == "decision.recorded"'

"$DEC" record --feature-dir "$FD" --wp wp-01 --kind choice --what x --why y --reversible yes
RC=$?
check "with --wp: exit 0" test "$RC" -eq 0
check "with --wp: one row, wp wp-01, non-empty session, reversible true" \
    test "$(count "$LOG" "$DR and .wp == \"wp-01\" and (.session | length) > 0 and .reversible == true")" -eq 1

"$DEC" record --feature-dir "$FD" --kind choice --what x --why y --reversible yes
RC=$?
check "without --wp: exit 0" test "$RC" -eq 0
check "without --wp: one row with wp null" test "$(count "$LOG" "$DR and .wp == null")" -eq 1

BEFORE="$(cat "$LOG")"
"$DEC" record --feature-dir "$FD" --wp wp-01 --kind other --what x --why y --reversible yes 2>/dev/null
RC=$?
check "--kind other: exit 2" test "$RC" -eq 2
check "--kind other: no row written" test "$(cat "$LOG")" == "$BEFORE"
check "two decision rows total" test "$(count "$LOG" "$DR")" -eq 2

"$DEC" record --feature-dir "$FD" --kind choice --what x --why y 2>/dev/null
check "missing --reversible: exit 2" test $? -eq 2

"$DEC" record --feature-dir "$T/no-such-dir" --kind choice --what x --why y --reversible yes 2>/dev/null
RC=$?
check "missing --feature-dir dir: exit 2" test "$RC" -eq 2
check "missing --feature-dir dir: nothing created" test ! -e "$T/no-such-dir"

# Only producer: no other file holds an event JSON literal for the type.
PAT='"?type"? *: *"decision\.recorded"'
check "only-producer pattern matches goalforge-decision.sh (self-check)" grep -qE "$PAT" "$SD/../goalforge-decision.sh"
OTHERS="$(grep -rlE "$PAT" --include='*.md' --include='*.sh' --include='*.py' "$PKG" \
    | grep -v -e "^$PKG/references/trace-events.md$" -e "^$PKG/scripts/goalforge-decision.sh$" -e "^$PKG/scripts/tests/")"
check "only producer: no other decision.recorded emit literal in packages/goalforge" test -z "$OTHERS"
[[ -n "$OTHERS" ]] && echo "$OTHERS" | sed 's/^/        /'

echo "passed=$PASS failed=$FAIL"
[[ "$FAIL" -eq 0 ]]
