#!/usr/bin/env bash
# goalforge-generate-pycache.test.sh — scripts/goalforge-generate.sh --check
# ignores interpreter-written __pycache__/ and *.pyc in plugins/goalforge
# (gitignored; the copy pass never generates them), while real drift still
# exits 2.
#
# Root cause guarded: plugins/goalforge is also the live plugin root. Any
# plugin-side Python import (goalforge-gate-budget.sh, goalforge-retrospect and
# goalforge-stage-report.sh load the extensionless trace-read/trace-emit via
# SourceFileLoader) writes plugins/goalforge/scripts/__pycache__/, and the
# --check diff -rq used to report it as "Only in ...: __pycache__".
#
# Arms (all in a throwaway repo root; the real plugins/ tree is never touched):
#   allow     pyc planted at two depths -> --check exit 0, no DRIFT, pyc kept
#   block     one generated file edited, then a stray non-pyc file -> exit 2,
#             DRIFT names the file, no line names __pycache__ or .pyc
#   sabotage  a copy with the two pycache exclusions removed -> exit 2 naming
#             __pycache__, so the allow arm is load-bearing
#
# Usage: bash packages/goalforge/scripts/tests/goalforge-generate-pycache.test.sh
set -uo pipefail
export PYTHONDONTWRITEBYTECODE=1

PKG="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
REPO="$(cd "$PKG/../.." && pwd)"
PASS=0; FAIL=0
ok()  { echo "  PASS: $1"; PASS=$((PASS+1)); }
bad() { echo "  FAIL: $1"; FAIL=$((FAIL+1)); }

T="$(mktemp -d)"
trap 'rm -rf "$T"' EXIT

# ── fixture: a minimal repo root the generator can run in ─────────────────
mk_root() { # <dir>
    local R="$1"
    mkdir -p "$R/scripts" "$R/packages" "$R/.claude-plugin"
    cp "$REPO/scripts/goalforge-generate.sh" "$REPO/scripts/goalforge_refs.py" "$R/scripts/"
    if [ -f "$REPO/scripts/lint-baselines/reference-ignore.txt" ]; then
        mkdir -p "$R/scripts/lint-baselines"
        cp "$REPO/scripts/lint-baselines/reference-ignore.txt" "$R/scripts/lint-baselines/"
    fi
    cp "$REPO/.claude-plugin/marketplace.json" "$R/.claude-plugin/"
    # packages/goalforge without evals/ and without any ambient bytecode
    ( cd "$REPO/packages" && tar --exclude='goalforge/evals' --exclude='__pycache__' \
        --exclude='*.pyc' -cf - goalforge ) | ( cd "$R/packages" && tar -xf - )
    bash "$R/scripts/goalforge-generate.sh" >"$R.gen.out" 2>&1
}
plant_pyc() { # <root>
    mkdir -p "$1/plugins/goalforge/scripts/__pycache__" "$1/plugins/goalforge/hooks/__pycache__"
    printf 'pyc' >"$1/plugins/goalforge/scripts/__pycache__/goalforge-trace-readcpython-311.pyc"
    printf 'pyc' >"$1/plugins/goalforge/hooks/__pycache__/x.cpython-311.pyc"
}
run_check() { # <root> <outfile>; prints the exit code
    bash "$1/scripts/goalforge-generate.sh" --check >"$2" 2>&1; echo $?
}

R="$T/root"
if ! mk_root "$R" || [ ! -d "$R/plugins/goalforge/scripts" ]; then
    bad "fixture: plain generate in the temp root failed: $(head -n 5 "$R.gen.out" 2>/dev/null)"
    echo "=== Results: $PASS passed, $FAIL failed ==="; exit 1
fi
rc="$(run_check "$R" "$T/clean.out")"
[ "$rc" = 0 ] && ok "fixture: clean temp root --check exits 0" \
    || bad "fixture: clean temp root --check exit $rc: $(head -n 5 "$T/clean.out")"

# ── allow arm ──────────────────────────────────────────────────────────────
echo "[ allow: planted pycache is not drift ]"
plant_pyc "$R"
rc="$(run_check "$R" "$T/allow.out")"
[ "$rc" = 0 ] && ok "--check exits 0 with pyc at two depths" \
    || bad "--check exit $rc with planted pyc: $(head -n 5 "$T/allow.out")"
grep -q '^DRIFT:' "$T/allow.out" && bad "allow: DRIFT line printed" || ok "allow: no DRIFT line"
if [ -f "$R/plugins/goalforge/scripts/__pycache__/goalforge-trace-readcpython-311.pyc" ] \
    && [ -f "$R/plugins/goalforge/hooks/__pycache__/x.cpython-311.pyc" ]; then
    ok "allow: both pyc files still exist (ignored, not deleted)"
else
    bad "allow: --check deleted a planted pyc"
fi

# ── block arm (pyc still present) ──────────────────────────────────────────
echo "[ block: real drift still exits 2 ]"
victim="$(cd "$R/plugins/goalforge/scripts" && ls goalforge-*.sh | head -n 1)"
cp "$R/plugins/goalforge/scripts/$victim" "$T/victim.bak"
printf '# drift\n' >>"$R/plugins/goalforge/scripts/$victim"
rc="$(run_check "$R" "$T/edit.out")"
if [ "$rc" = 2 ] && grep -q '^DRIFT:' "$T/edit.out" && grep -qF "$victim" "$T/edit.out"; then
    ok "edited $victim: exit 2, DRIFT names the file"
else
    bad "edited $victim: exit $rc, output: $(head -n 5 "$T/edit.out")"
fi
grep -Eq '__pycache__|\.pyc' "$T/edit.out" && bad "edit: output names pycache" || ok "edit: no line names __pycache__ or .pyc"
cp "$T/victim.bak" "$R/plugins/goalforge/scripts/$victim"

printf 'stray\n' >"$R/plugins/goalforge/scripts/stray.txt"
rc="$(run_check "$R" "$T/stray.out")"
if [ "$rc" = 2 ] && grep -q '^DRIFT:' "$T/stray.out" && grep -qF 'stray.txt' "$T/stray.out"; then
    ok "stray.txt: exit 2, DRIFT names the file"
else
    bad "stray.txt: exit $rc, output: $(head -n 5 "$T/stray.out")"
fi
grep -Eq '__pycache__|\.pyc' "$T/stray.out" && bad "stray: output names pycache" || ok "stray: no line names __pycache__ or .pyc"
rm -f "$R/plugins/goalforge/scripts/stray.txt"

# ── sabotage arm: the exclusions are what makes the allow arm green ─────────
echo "[ sabotage: generator without the pycache exclusions ]"
cp "$R/scripts/goalforge-generate.sh" "$T/gen.orig"
sed -e "s/ --exclude=__pycache__//" -e "s/ --exclude='\*\.pyc'//" "$T/gen.orig" >"$R/scripts/goalforge-generate.sh"
if cmp -s "$T/gen.orig" "$R/scripts/goalforge-generate.sh"; then
    bad "sabotage: sed changed nothing (exclusion tokens not found)"
else
    rc="$(run_check "$R" "$T/sab.out")"
    if [ "$rc" = 2 ] && grep -q '__pycache__' "$T/sab.out"; then
        ok "sabotage: exclusions removed -> exit 2 naming __pycache__ (allow arm is load-bearing)"
    else
        bad "sabotage NOT caught: exit $rc, output: $(head -n 5 "$T/sab.out")"
    fi
fi
cp "$T/gen.orig" "$R/scripts/goalforge-generate.sh"

echo "=== Results: $PASS passed, $FAIL failed ==="
[ "$FAIL" -eq 0 ]
