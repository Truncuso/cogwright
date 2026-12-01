#!/usr/bin/env bash
# goalforge-plans-root.test.sh — a git root with feature dirs directly at its
# top level (workbench layout: no plans/ subdir, SDD_PLANS_DIR unset) must make
# goalforge-status.sh and goalforge-validate.sh fail loudly, naming
# SDD_PLANS_DIR, instead of reading a wrong or empty root. Hermetic: throwaway
# git repo, HOME redirected to an empty dir.
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SCRIPTS="$(cd "$HERE/.." && pwd)"
PASS=0; FAIL=0
chk() { if [ "$2" = pass ]; then echo "  PASS: $1"; PASS=$((PASS+1)); else echo "  FAIL: $1"; FAIL=$((FAIL+1)); fi; }
WORK="$(mktemp -d)"; trap 'rm -rf "$WORK"' EXIT
mkdir -p "$WORK/home" "$WORK/wb/feat/wp-01-x"
git -C "$WORK/wb" init -q
printf -- '---\nname: feat\nstatus: spec\n---\n' > "$WORK/wb/feat/overview.md"

for s in status validate; do
  OUT="$(cd "$WORK/wb" && env -u SDD_PLANS_DIR HOME="$WORK/home" bash "$SCRIPTS/goalforge-$s.sh" 2>&1)"; RC=$?
  { [ "$RC" -eq 2 ] && echo "$OUT" | grep -q 'SDD_PLANS_DIR'; } \
    && chk "$s: workbench layout, no override -> exit 2 naming SDD_PLANS_DIR" pass \
    || chk "$s: workbench layout (rc=$RC out=$OUT)" fail
done

# --quiet (session-end hook contract): one-line summary, always exit 0
OUT="$(cd "$WORK/wb" && env -u SDD_PLANS_DIR HOME="$WORK/home" bash "$SCRIPTS/goalforge-validate.sh" --quiet 2>&1)"; RC=$?
{ [ "$RC" -eq 0 ] && [ "$(printf '%s\n' "$OUT" | wc -l)" -eq 1 ] && echo "$OUT" | grep -q 'SDD_PLANS_DIR'; } \
  && chk "validate --quiet: workbench layout -> exit 0, one line" pass \
  || chk "validate --quiet: workbench layout (rc=$RC out=$OUT)" fail

# the override still works
OUT="$(cd "$WORK/wb" && SDD_PLANS_DIR="$WORK/wb" HOME="$WORK/home" bash "$SCRIPTS/goalforge-status.sh" 2>&1)"; RC=$?
{ [ "$RC" -eq 0 ] && echo "$OUT" | grep -q 'feat'; } \
  && chk "status: SDD_PLANS_DIR=<root> reads the workbench root" pass \
  || chk "status: SDD_PLANS_DIR override (rc=$RC out=$OUT)" fail

# a normal repo with plans/ is unaffected
mkdir -p "$WORK/n/plans/feat" "$WORK/n/other"; git -C "$WORK/n" init -q
printf -- '---\nname: feat\nstatus: spec\n---\n' > "$WORK/n/plans/feat/overview.md"
printf -- '---\nname: o\nstatus: spec\n---\n' > "$WORK/n/other/overview.md"
OUT="$(cd "$WORK/n" && env -u SDD_PLANS_DIR HOME="$WORK/home" bash "$SCRIPTS/goalforge-status.sh" 2>&1)"; RC=$?
{ [ "$RC" -eq 0 ] && echo "$OUT" | grep -q 'feat'; } \
  && chk "status: repo with plans/ unaffected" pass || chk "status: repo with plans/ (rc=$RC)" fail

echo ""; echo "Results: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
