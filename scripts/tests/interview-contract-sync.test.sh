#!/usr/bin/env bash
# interview-contract-sync.test.sh — regression tests for how the machine-local
# scripts/interview-contract-sync.sh finds the INSTALLED interview contract.
#
# Defect (2026-12-10): the script picked the contract by globbing the plugin
# cache and taking `sort -V | tail -1`. The cache keeps orphaned directories
# such as `5673955567ae-988f05da`, and sort -V ranks that 12-digit SHA prefix
# above any semver, so the check read an orphan, not the installed plugin.
# The installed copy is the one Claude Code's installed_plugins.json names.
#
# Hermetic: every case runs the REAL script with HOME pointed at a throwaway
# tree, never the live ~/.claude. Needs bash, jq.
#
# Cases:
#   1 orphan cache dir with a DRIFTED enum + installed dir that matches -> exit 0
#   2 negative control: installed dir DRIFTED, orphan matches -> exit 1 (DRIFT),
#     so case 1 passes because of the manifest, not by accident
#   3 user scope wins in either order: [project, user] and [user, project]
#   4 no install manifest, cache dirs present -> exit 1, "not installed"
#     (a cache-glob fallback would exit 0 here)
#   5 INTERVIEW_SIGNALS_CONTRACT override wins over the manifest
#   6 malformed manifest -> exit 1, "cannot read"
#   7 manifest names a deleted dir -> exit 1, "install is broken"
#   8 only a project-scope entry -> it is used (no user entry to prefer)
#
# Runs in CI (validate-plugins.yml): hermetic, unlike the script it tests.

set -uo pipefail
SD="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SYNC="$SD/../interview-contract-sync.sh"
FIXTURE="$SD/../lint-baselines/interview-contract-enum.txt"
PASS=0; FAIL=0
ok()  { echo "  PASS: $1"; PASS=$((PASS+1)); }
bad() { echo "  FAIL: $1"; FAIL=$((FAIL+1)); }

TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT
ENUM="$(grep -v '^[[:space:]]*#' "$FIXTURE" | grep -v '^[[:space:]]*$')"

mk_contract() { # $1=plugin dir  $2=enum members, one per line
  mkdir -p "$1/references"
  { echo "# signals contract"; echo; echo "## Frozen HANDOFF_SUGGESTION enum"; echo
    echo "| member | meaning |"; echo "|---|---|"
    while IFS= read -r m; do [ -n "$m" ] && echo "| \`$m\` | x |"; done <<<"$2"
    echo; echo "## Next section"; } >"$1/references/signals-contract.md"
}
mk_home() { # $1=home  $2=enum for installed  $3=enum for orphan  $4=manifest entries JSON
  local cache="$1/.claude/plugins/cache/cogwright/interview"
  mk_contract "$cache/1.2.2-32ed7b57607e" "$2"
  mk_contract "$cache/5673955567ae-988f05da" "$3"
  printf '{"version":2,"plugins":{"interview@cogwright":%s}}\n' "$4" \
    >"$1/.claude/plugins/installed_plugins.json"
}
user_entry() { printf '{"scope":"user","installPath":"%s/.claude/plugins/cache/cogwright/interview/1.2.2-32ed7b57607e"}' "$1"; }
DRIFTED="$(printf '%s\nEXTRA_MEMBER\n' "$ENUM")"

echo "[ interview-contract-sync: installed-copy resolution ]"

H1="$TMP/h1"; mk_home "$H1" "$ENUM" "$DRIFTED" "[$(user_entry "$H1")]"
out="$(HOME="$H1" bash "$SYNC" 2>&1)"; rc=$?
if [ $rc -eq 0 ] && grep -q '1.2.2-32ed7b57607e' <<<"$out"; then ok "1 manifest beats orphan cache dir"
else bad "1 manifest beats orphan cache dir (rc=$rc): $out"; fi

H2="$TMP/h2"; mk_home "$H2" "$DRIFTED" "$ENUM" "[$(user_entry "$H2")]"
out="$(HOME="$H2" bash "$SYNC" 2>&1)"; rc=$?
if [ $rc -eq 1 ] && grep -q 'DRIFT' <<<"$out"; then ok "2 drift in the installed copy is reported"
else bad "2 drift in the installed copy is reported (rc=$rc): $out"; fi

H3="$TMP/h3"
mk_home "$H3" "$ENUM" "$DRIFTED" \
  "[{\"scope\":\"project\",\"installPath\":\"$H3/.claude/plugins/cache/cogwright/interview/5673955567ae-988f05da\"},$(user_entry "$H3")]"
out="$(HOME="$H3" bash "$SYNC" 2>&1)"; rc=$?
if [ $rc -eq 0 ]; then ok "3a user scope wins over an earlier project entry"
else bad "3a user scope wins over an earlier project entry (rc=$rc): $out"; fi
H3b="$TMP/h3b"
mk_home "$H3b" "$ENUM" "$DRIFTED" \
  "[$(user_entry "$H3b"),{\"scope\":\"project\",\"installPath\":\"$H3b/.claude/plugins/cache/cogwright/interview/5673955567ae-988f05da\"}]"
out="$(HOME="$H3b" bash "$SYNC" 2>&1)"; rc=$?
if [ $rc -eq 0 ]; then ok "3b user scope wins over a later project entry"
else bad "3b user scope wins over a later project entry (rc=$rc): $out"; fi

H4="$TMP/h4"; mk_home "$H4" "$ENUM" "$ENUM" "[]"; rm "$H4/.claude/plugins/installed_plugins.json"
out="$(HOME="$H4" bash "$SYNC" 2>&1)"; rc=$?
if [ $rc -eq 1 ] && grep -q 'not installed' <<<"$out"; then ok "4 missing manifest -> not installed"
else bad "4 missing manifest -> not installed (rc=$rc): $out"; fi

out="$(HOME="$H2" INTERVIEW_SIGNALS_CONTRACT="$H2/.claude/plugins/cache/cogwright/interview/5673955567ae-988f05da/references/signals-contract.md" bash "$SYNC" 2>&1)"; rc=$?
if [ $rc -eq 0 ]; then ok "5 INTERVIEW_SIGNALS_CONTRACT override wins"
else bad "5 INTERVIEW_SIGNALS_CONTRACT override wins (rc=$rc): $out"; fi

H6="$TMP/h6"; mk_home "$H6" "$ENUM" "$ENUM" "[]"; echo '{not json' >"$H6/.claude/plugins/installed_plugins.json"
out="$(HOME="$H6" bash "$SYNC" 2>&1)"; rc=$?
if [ $rc -eq 1 ] && grep -q 'cannot read' <<<"$out"; then ok "6 malformed manifest -> cannot read"
else bad "6 malformed manifest -> cannot read (rc=$rc): $out"; fi

H7="$TMP/h7"; mk_home "$H7" "$ENUM" "$ENUM" "[$(user_entry "$H7")]"
rm -rf "$H7/.claude/plugins/cache/cogwright/interview/1.2.2-32ed7b57607e"
out="$(HOME="$H7" bash "$SYNC" 2>&1)"; rc=$?
if [ $rc -eq 1 ] && grep -q 'install is broken' <<<"$out"; then ok "7 stale installPath -> install is broken"
else bad "7 stale installPath -> install is broken (rc=$rc): $out"; fi

H8="$TMP/h8"; mk_home "$H8" "$DRIFTED" "$ENUM" \
  "[{\"scope\":\"project\",\"installPath\":\"$H8/.claude/plugins/cache/cogwright/interview/5673955567ae-988f05da\"}]"
out="$(HOME="$H8" bash "$SYNC" 2>&1)"; rc=$?
if [ $rc -eq 0 ]; then ok "8 project-only entry is used"
else bad "8 project-only entry is used (rc=$rc): $out"; fi

echo "  $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
