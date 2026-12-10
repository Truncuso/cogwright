#!/usr/bin/env bash
# goalforge-plans-root.test.sh — a git root with feature dirs directly at its
# top level (workbench layout: no plans/ subdir, SDD_PLANS_DIR unset) must make
# goalforge-status.sh and goalforge-validate.sh fail loudly, naming
# SDD_PLANS_DIR, instead of reading a wrong or empty root. Since wp-04 the
# refusal comes from the shared resolver (hooks/goalforge-plans-root.sh,
# goalforge_resolve_plans_root), not from a per-script workbench-layout check
# (b27). Also pins goalforge-archive-batch.sh's refusal (b11). Hermetic:
# throwaway git repos, HOME redirected to an empty dir.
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

# archive-batch (wp-04 T6, b11): refusal from the shared resolver, no file changed
mkdir -p "$WORK/nb"; git -C "$WORK/nb" init -q; echo r > "$WORK/nb/README.md"
before="$(cd "$WORK/nb" && find . -path ./.git -prune -o -type f -print0 | sort -z | xargs -0 sha1sum)"
OUT="$(cd "$WORK/nb" && env -u SDD_PLANS_DIR HOME="$WORK/home" bash "$SCRIPTS/goalforge-archive-batch.sh" 2>&1 >/dev/null)"; RC=$?
after="$(cd "$WORK/nb" && find . -path ./.git -prune -o -type f -print0 | sort -z | xargs -0 sha1sum)"
{ [ "$RC" -ne 0 ] && echo "$OUT" | grep -q 'SDD_PLANS_DIR' && [ "$before" = "$after" ]; } \
  && chk "archive-batch: git repo without plans/, no override -> refused naming SDD_PLANS_DIR, no file changed" pass \
  || chk "archive-batch: no plans root (rc=$RC out=$OUT)" fail
OUT="$(cd "$WORK/nb" && SDD_PLANS_DIR="$WORK/n/plans" HOME="$WORK/home" bash "$SCRIPTS/goalforge-archive-batch.sh" 2>&1)"; RC=$?
[ "$RC" -eq 0 ] && chk "archive-batch: SDD_PLANS_DIR set -> preview of the named root, exit 0" pass \
  || chk "archive-batch: SDD_PLANS_DIR set (rc=$RC out=$OUT)" fail

echo ""; echo "Results: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
