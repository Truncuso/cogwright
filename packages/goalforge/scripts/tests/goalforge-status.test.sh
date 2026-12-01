#!/usr/bin/env bash
# goalforge-status.test.sh — path-argument resolution for goalforge-status.sh.
#
# Drives the REAL goalforge-status.sh over throwaway fixture trees.
#   feature-dir-arg   a feature dir (overview.md + wp-* subdirs) prints that
#                     feature only, as if --feature <dir> were given on its parent
#   plans-root-arg    the plans root still prints every feature
#   empty-dir-arg     an empty dir still prints "no feature directories found"
#   wp-dir-arg        a WP dir is rejected with a clear usage error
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

echo ""
echo "Results: $PASS passed, $FAIL failed"
[[ "$FAIL" -eq 0 ]]
