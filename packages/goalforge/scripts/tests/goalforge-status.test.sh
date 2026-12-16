#!/usr/bin/env bash
# goalforge-status.test.sh — path-argument resolution for goalforge-status.sh.
#
# Drives the REAL goalforge-status.sh over throwaway fixture trees.
#   feature-dir-arg   a feature dir (overview.md + wp-* subdirs) prints that
#                     feature only, as if --feature <dir> were given on its parent
#   plans-root-arg    the plans root still prints every feature
#   empty-dir-arg     an empty dir still prints "no feature directories found"
#   wp-dir-arg        a WP dir is rejected with a clear usage error
#   no-plans-root     SDD_PLANS_DIR unset in a git repo with no plans/: refused
#                     by the shared resolver (block), resolved when set (allow)
set -uo pipefail

SD="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
STATUS="$SD/../goalforge-status.sh"
PASS=0; FAIL=0
ok()  { echo "  PASS: $1"; PASS=$((PASS+1)); }
bad() { echo "  FAIL: $1"; FAIL=$((FAIL+1)); }

ROOT="$(mktemp -d)"
trap 'rm -rf "$ROOT"' EXIT

mk() { # $1=dir $2=name $3=status
    mkdir -p "$1"
    printf -- '---\nname: %s\ntitle: %s\nstatus: %s\n---\n' "$2" "$2" "$3" > "$1/overview.md"
}
P="$ROOT/plans"
mk "$P/feat-a" feat-a active
mk "$P/feat-a/wp-01-x" wp-01-x ready
mk "$P/feat-b" feat-b active
mk "$P/feat-b/wp-01-y" wp-01-y spec
mkdir -p "$ROOT/empty"

out="$(bash "$STATUS" --json "$P/feat-a" 2>&1)"; rc=$?
if [[ $rc -eq 0 ]] && echo "$out" | grep -q '"slug": "feat-a"' && ! echo "$out" | grep -q 'feat-b'; then
    ok "feature-dir-arg prints that feature only"
else
    bad "feature-dir-arg prints that feature only (rc=$rc)"; echo "$out" | sed 's/^/        /'
fi

out="$(bash "$STATUS" --json "$P" 2>&1)"; rc=$?
if [[ $rc -eq 0 ]] && echo "$out" | grep -q '"slug": "feat-a"' && echo "$out" | grep -q '"slug": "feat-b"'; then
    ok "plans-root-arg unchanged (all features)"
else
    bad "plans-root-arg unchanged (rc=$rc)"; echo "$out" | sed 's/^/        /'
fi

out="$(bash "$STATUS" "$ROOT/empty" 2>&1)"; rc=$?
if [[ $rc -eq 0 ]] && echo "$out" | grep -q 'no feature directories found'; then
    ok "empty-dir-arg still reports no feature directories"
else
    bad "empty-dir-arg (rc=$rc)"; echo "$out" | sed 's/^/        /'
fi

out="$(bash "$STATUS" "$P/feat-a/wp-01-x" 2>&1)"; rc=$?
if [[ $rc -ne 0 ]] && echo "$out" | grep -q 'pass the plans root or feature dir'; then
    ok "wp-dir-arg rejected with usage error"
else
    bad "wp-dir-arg rejected (rc=$rc)"; echo "$out" | sed 's/^/        /'
fi

# ── wp-04 T5 (b11, b27): plans-root refusal comes from the shared resolver ──
# block: SDD_PLANS_DIR unset, git repo with no plans/, HOME empty -> non-zero,
# stderr names SDD_PLANS_DIR, no file changed. allow: the variable set.
NR="$ROOT/noplans"; mkdir -p "$NR" "$ROOT/home"; git -C "$NR" init -q
echo readme > "$NR/README.md"
before="$(cd "$NR" && find . -path ./.git -prune -o -type f -print0 | sort -z | xargs -0 sha1sum)"
out="$(cd "$NR" && env -u SDD_PLANS_DIR HOME="$ROOT/home" bash "$STATUS" 2>&1 >/dev/null)"; rc=$?
after="$(cd "$NR" && find . -path ./.git -prune -o -type f -print0 | sort -z | xargs -0 sha1sum)"
if [[ $rc -ne 0 ]] && echo "$out" | grep -q 'SDD_PLANS_DIR' && [[ "$before" == "$after" ]]; then
    ok "no-plans-root refused: non-zero, stderr names SDD_PLANS_DIR, no file changed"
else
    bad "no-plans-root refused (rc=$rc)"; echo "$out" | sed 's/^/        /'
fi
out="$(cd "$NR" && SDD_PLANS_DIR="$P" HOME="$ROOT/home" bash "$STATUS" --json 2>&1)"; rc=$?
if [[ $rc -eq 0 ]] && echo "$out" | grep -q '"slug": "feat-a"'; then
    ok "no-plans-root allow: SDD_PLANS_DIR set reads the named root"
else
    bad "no-plans-root allow (rc=$rc)"; echo "$out" | sed 's/^/        /'
fi

# D-05: implemented / abandoned render their own glyph, not "?"
P5="$ROOT/p5"
mk "$P5/feat-g" feat-g active
mk "$P5/feat-g/wp-01-i" wp-01-i implemented
mk "$P5/feat-g/wp-02-a" wp-02-a abandoned
out="$(bash "$STATUS" "$P5" 2>&1 | sed 's/\x1b\[[0-9;]*m//g')"
if echo "$out" | grep -q '◕ implemented' && echo "$out" | grep -q '⊘ abandoned' && ! echo "$out" | grep -q '? \(implemented\|abandoned\)'; then
    ok "d05-implemented-abandoned-glyphs"
else
    bad "d05-implemented-abandoned-glyphs"; echo "$out" | sed 's/^/        /'
fi

echo ""
echo "Results: $PASS passed, $FAIL failed"
[[ "$FAIL" -eq 0 ]]
