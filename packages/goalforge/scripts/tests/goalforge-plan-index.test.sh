#!/usr/bin/env bash
# goalforge-plan-index.test.sh — wp-04 T7 (b11): goalforge-plan-index.py takes
# its plans root from the ONE resolver's CLI form
# (bash hooks/goalforge-plans-root.sh --print), never from a chain of its own.
#
# Drives the REAL goalforge-plan-index.py over the sibling-repo fixture
# (scripts/tests/fixtures/sibling-repo/, built under mktemp; HOME empty).
#   refusal  SDD_PLANS_DIR unset, no --plans-root, run from the plans repository
#            (no plans/): exit 2, stderr names SDD_PLANS_DIR, no INDEX.md written
#   allow    SDD_PLANS_DIR set to the plans repository: exit 0, the index
#            names its feature
#   explicit --plans-root wins over a refusing resolver
set -uo pipefail

SD="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
GEN="$SD/../goalforge-plan-index.py"
PASS=0; FAIL=0
ok()  { echo "  PASS: $1"; PASS=$((PASS+1)); }
bad() { echo "  FAIL: $1"; FAIL=$((FAIL+1)); }

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
mkdir -p "$TMP/home"
export PYTHONDONTWRITEBYTECODE=1
SIB="$TMP/sib"
bash "$SD/fixtures/sibling-repo/build.sh" "$SIB" >/dev/null 2>&1 || { echo "builder failed"; exit 1; }
PR="$SIB/plans-repo"

err="$(cd "$PR" && env -u SDD_PLANS_DIR HOME="$TMP/home" python3 "$GEN" 2>&1 >/dev/null)"; rc=$?
if [ "$rc" -eq 2 ] && grep -q SDD_PLANS_DIR <<<"$err" && [ ! -e "$PR/INDEX.md" ] && [ ! -e "$TMP/home/.claude" ]; then
    ok "refusal: SDD_PLANS_DIR unset in a repo without plans/ -> exit 2 naming SDD_PLANS_DIR, nothing written"
else
    bad "refusal (rc=$rc err=$err)"
fi

out="$(cd "$PR" && SDD_PLANS_DIR="$PR" HOME="$TMP/home" python3 "$GEN" -o - 2>"$TMP/err")"; rc=$?
if [ "$rc" -eq 0 ] && grep -q 'feat' <<<"$out"; then
    ok "allow: SDD_PLANS_DIR set -> resolves the plans repository"
else
    bad "allow (rc=$rc err=$(cat "$TMP/err"))"
fi

out="$(cd "$PR" && env -u SDD_PLANS_DIR HOME="$TMP/home" python3 "$GEN" --plans-root "$PR" -o - 2>"$TMP/err")"; rc=$?
if [ "$rc" -eq 0 ] && grep -q 'feat' <<<"$out"; then
    ok "explicit --plans-root wins over the resolver"
else
    bad "explicit --plans-root (rc=$rc err=$(cat "$TMP/err"))"
fi

echo "Results: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
