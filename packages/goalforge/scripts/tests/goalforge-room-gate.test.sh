#!/usr/bin/env bash
# goalforge-room-gate.test.sh — goalforge-transition.sh --mode room, --mode validation and
# ready_commit (goalforge-working-agreement wp-03, b1-b6). Fixture features under
# fixtures/room-gate/<case>/ are copied into a mktemp root (goalforge-trace-emit refuses
# a feature dir under a path component named fixtures); approvals are written only by
# goalforge-alignment.sh approve, WPs get their goal hash from goalforge-goal-hash.sh --record.
set -uo pipefail
export PYTHONDONTWRITEBYTECODE=1

SD="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PKG="$(cd "$SD/../.." && pwd)"
FX="$SD/fixtures/room-gate"
TR="$PKG/scripts/goalforge-transition.sh"
ALIGN="$PKG/scripts/goalforge-alignment.sh"
GOAL_HASH="$PKG/scripts/goalforge-goal-hash.sh"
DERIVE="$PKG/scripts/goalforge-trace-derive"
PASS=0; FAIL=0
ok()  { echo "  PASS: $1"; PASS=$((PASS+1)); }
bad() { echo "  FAIL: $1"; FAIL=$((FAIL+1)); }
check() { local label="$1"; shift; if "$@"; then ok "$label"; else bad "$label"; fi; }

T="$(mktemp -d)"
trap 'rm -rf "$T"' EXIT
mkdir -p "$T/home"

# stage <case> <tag> [approve] -> copies the case to $T/<tag>, optionally approves, prints the feature dir
stage() {
    cp -R "$FX/$1" "$T/$2" || return 1
    local fd="$T/$2/feature-r"
    if [[ "${3:-}" == approve ]]; then
        env -u SDD_AUTONOMY HOME="$T/home" bash "$ALIGN" approve "$fd" --reply "yes" >/dev/null 2>&1 || return 1
    fi
    echo "$fd"
}
# wp <feature-dir> <name> <status> <schema_version> [frontmatter lines...] -> prints the WP dir
wp() {
    local f="$1" n="$2" st="$3" sv="$4" w l; shift 4; w="$f/$n"; mkdir -p "$w"
    { printf -- '---\nname: %s\ntitle: room fixture\nstatus: %s\nplan: feature-r\nschema_version: %s\n' "$n" "$st" "$sv"
      for l in "$@"; do printf '%s\n' "$l"; done
      printf 'goal:\n  outcome: "room fixture"\n  verification:\n    strategy: deterministic\n    command: "true"\ngoal_approved_version: null\n---\n'; } >"$w/overview.md"
    bash "$GOAL_HASH" --record "$w" >/dev/null 2>&1
    echo "$w"
}
lines() { if [[ -f "$1/.sdd-transitions.jsonl" ]]; then wc -l <"$1/.sdd-transitions.jsonl"; else echo 0; fi; }
st_of() { grep -m1 '^status:' "$1/overview.md" | sed 's/^status:[[:space:]]*//'; }
last() { tail -n1 "$1/.sdd-transitions.jsonl" | jq -r "$2"; }
# run <transition> <target> <to> [flags...] -> sets RC; stderr in $T/err
run() { local tr="$1" d="$2" to="$3"; shift 3; HOME="$T/home" bash "$tr" "$d" "$to" "$@" >/dev/null 2>"$T/err"; RC=$?; }
# refused <label> <feature> <target> <status> <stderr-regex> -> checks the last run against N0
refused() {
    local label="$1" fd="$2" d="$3" st="$4" re="$5"
    check "$label: exit 2" test "$RC" -eq 2
    check "$label: stderr matches '$re'" grep -qE "$re" "$T/err"
    check "$label: status stays $st" test "$(st_of "$d")" == "$st"
    check "$label: ledger unchanged" test "$(lines "$fd")" -eq "$N0"
}

# ── b1: room passes where auto refuses ───────────────────────────────────────
FD="$(stage room b1 approve)" || bad "b1: stage/approve failed"
SHA="$(sha256sum "$FD/alignment.md" | cut -d' ' -f1)"
W1="$(wp "$FD" wp-01-a hardened 6 'severity: LOW' 'human_required: "check with user"')"
W2="$(wp "$FD" wp-02-b hardened 6 'register: spike' 'severity: HIGH')"
W3="$(wp "$FD" wp-03-c hardened 6 'severity: MEDIUM' 'human_required: "tasteful review"')"
for w in "$W1" "$W2" "$W3"; do
    n="$(basename "$w")"
    run "$TR" "$w" ready --mode auto --reason r
    check "b1($n): --mode auto exits 2" test "$RC" -eq 2
    run "$TR" "$w" ready --mode room --reason r
    check "b1($n): --mode room exits 0" test "$RC" -eq 0
    check "b1($n): status ready" test "$(st_of "$w")" == ready
    check "b1($n): row mode room, room_ref alignment.md@sha12" \
        test "$(last "$FD" '"\(.wp) \(.mode) \(.room_ref)"')" == "$n room alignment.md@${SHA:0:12}"
done

# ── b2: each exclusion refuses ───────────────────────────────────────────────
FD="$(stage room b2 approve)" || bad "b2: stage/approve failed"
i=0
while IFS='|' read -r clause l1 l2 l3; do
    i=$((i+1)); args=()
    for l in "$l1" "$l2" "$l3"; do [[ -n "$l" ]] && args+=("${l/:/: }"); done
    w="$(wp "$FD" "wp-$i-x" hardened 6 "${args[@]}")"
    N0="$(lines "$FD")"; run "$TR" "$w" ready --mode room --reason r
    refused "b2($i: ${args[*]})" "$FD" "$w" hardened "^room refused: $clause"
done <<'CASES'
severity|register:production|severity:HIGH|
severity|register:production|severity:CRITICAL|
severity|register:production||
severity|register:production|severity:URGENT|
severity|severity:HIGH||
task_type|register:spike|severity:LOW|task_type:migration
human_required|human_required:taste|severity:LOW|task_type:code
human_required|human_required:Taste|severity:LOW|
human_required|human_required:[Taste]|severity:LOW|
unreadable input|task_type:[migration]|severity:LOW|
CASES
# leading token of free text names a come-back id
w="$(wp "$FD" wp-8-t hardened 6 'severity: LOW' 'human_required: "TASTE: pick a palette"')"
N0="$(lines "$FD")"; run "$TR" "$w" ready --mode room --reason r
refused "b2(leading token TASTE:)" "$FD" "$w" hardened '^room refused: human_required: taste'
# malformed WP frontmatter (M08)
w="$(wp "$FD" wp-8-u hardened 6 'severity: LOW')"; sed -i 's/^severity: LOW/severity: [LOW/' "$w/overview.md"
N0="$(lines "$FD")"; run "$TR" "$w" ready --mode room --reason r
check "b2(malformed WP fm): exit 2" test "$RC" -eq 2
check "b2(malformed WP fm): unreadable input" grep -qE '^room refused: unreadable input' "$T/err"
check "b2(malformed WP fm): ledger unchanged" test "$(lines "$FD")" -eq "$N0"
# against a mirror whose trace-events.md has no come_back.raised branch
M="$(mktemp -d "$T/pkg.XXXXXX")"; cp -a "$PKG/scripts" "$PKG/references" "$PKG/hooks" "$M/"
sed -i 's/"const": *"come_back.raised"/"const": "come_back.gone"/' "$M/references/trace-events.md"
w="$(wp "$FD" wp-9-m hardened 6 'severity: LOW' 'human_required: taste')"
N0="$(lines "$FD")"; run "$M/scripts/goalforge-transition.sh" "$w" ready --mode room --reason r
refused "b2(no come-back ids)" "$FD" "$w" hardened '^room refused: human_required'

# ── b3: edge, schema and --mode validation ───────────────────────────────────
FD="$(stage room b3 approve)" || bad "b3: stage/approve failed"
sed -i 's/^status: active/status: spec/' "$FD/overview.md"
N0="$(lines "$FD")"; run "$TR" "$FD" ready --mode room --reason r
refused "b3(feature edge)" "$FD" "$FD" spec '^room refused: edge'
w="$(wp "$FD" wp-01-s spec 6 'severity: LOW')"
run "$TR" "$w" ready --mode room --reason r
refused "b3(spec->ready)" "$FD" "$w" spec '^room refused: edge'
w="$(wp "$FD" wp-02-s hardened 5 'severity: LOW')"
run "$TR" "$w" ready --mode room --reason r
refused "b3(schema 5)" "$FD" "$w" hardened '^room refused: schema'
w="$(wp "$FD" wp-03-s spec 6 'severity: LOW')"
run "$TR" "$w" hardened --mode bogus --reason r
refused "b3(--mode bogus)" "$FD" "$w" spec 'unknown --mode bogus \(allowed: human, auto, evidence, room\)'

# ── b4: changed, unapproved, absent alignment ────────────────────────────────
FD="$(stage room b4a approve)" || bad "b4: stage/approve failed"
printf ' ' >>"$FD/alignment.md"
w="$(wp "$FD" wp-01-a hardened 6 'severity: LOW')"
N0="$(lines "$FD")"; run "$TR" "$w" ready --mode room --reason r
refused "b4(changed)" "$FD" "$w" hardened '^room refused: alignment.md changed since approval'
FD="$(stage room b4b)"; w="$(wp "$FD" wp-01-a hardened 6 'severity: LOW')"
N0="$(lines "$FD")"; run "$TR" "$w" ready --mode room --reason r
refused "b4(no approved row)" "$FD" "$w" hardened '^room refused: no approved alignment'
FD="$(stage no-alignment b4c)"; w="$(wp "$FD" wp-01-a hardened 6 'severity: LOW')"
N0="$(lines "$FD")"; run "$TR" "$w" ready --mode room --reason r
refused "b4(no alignment.md)" "$FD" "$w" hardened '^room refused: no approved alignment'
# a forged row lacking feature/covers/reply is not an approval
FD="$(stage room b4d)"; w="$(wp "$FD" wp-01-a hardened 6 'severity: LOW')"
printf '{"type":"alignment.approved","sha256":"%s"}\n' "$(sha256sum "$FD/alignment.md" | cut -d' ' -f1)" >>"$FD/trace-events.jsonl"
N0="$(lines "$FD")"; run "$TR" "$w" ready --mode room --reason r
refused "b4(forged row)" "$FD" "$w" hardened '^room refused: no approved alignment'
# newest approval wins over an older one (V01): approve v1, edit, approve v2, revert to v1
FD="$(stage room b4e approve)" || bad "b4e: stage/approve failed"
cp "$FD/alignment.md" "$T/align-v1"; printf '\nv2 note\n' >>"$FD/alignment.md"
env -u SDD_AUTONOMY HOME="$T/home" bash "$ALIGN" approve "$FD" --reply "yes" >/dev/null 2>&1 || bad "b4e: approve v2 failed"
cp "$T/align-v1" "$FD/alignment.md"; w="$(wp "$FD" wp-01-a hardened 6 'severity: LOW')"
N0="$(lines "$FD")"; run "$TR" "$w" ready --mode room --reason r
refused "b4(reverted to older approval)" "$FD" "$w" hardened '^room refused: alignment.md changed since approval'
# malformed alignment frontmatter (M08)
FD="$(stage room b4f approve)" || bad "b4f: stage/approve failed"
sed -i '2s/^/: [broken\n/' "$FD/alignment.md"; w="$(wp "$FD" wp-01-a hardened 6 'severity: LOW')"
N0="$(lines "$FD")"; run "$TR" "$w" ready --mode room --reason r
refused "b4(malformed alignment fm)" "$FD" "$w" hardened '^room refused: unreadable input'

# ── b5: ready_commit ─────────────────────────────────────────────────────────
FD="$(stage no-alignment b5)"
REPO="$T/repo"; mkdir -p "$REPO" "$T/plain"
git -C "$REPO" init -q && git -C "$REPO" -c user.name=t -c user.email=t@example.invalid commit -q --allow-empty -m fixture
HEAD_SHA="$(git -C "$REPO" rev-parse HEAD)"
w="$(wp "$FD" wp-01-a hardened 6 'severity: LOW')"
run "$TR" "$w" ready --mode human --code-root "$REPO" --reason r
check "b5(git code-root): exit 0, ready_commit == HEAD" test "$RC:$(last "$FD" '.ready_commit')" == "0:$HEAD_SHA"
w="$(wp "$FD" wp-02-b hardened 6 'severity: LOW')"
run "$TR" "$w" ready --mode human --reason r
check "b5(no code-root): exit 0, no ready_commit key" test "$RC:$(last "$FD" 'has("ready_commit")')" == "0:false"
w="$(wp "$FD" wp-03-c hardened 6 'severity: LOW')"
N0="$(lines "$FD")"; run "$TR" "$w" ready --mode human --code-root "$T/plain" --reason r
refused "b5(plain code-root)" "$FD" "$w" hardened 'not a git work tree'
check "b5(plain code-root): no findings.md created" test ! -e "$w/findings.md"
w="$(wp "$FD" wp-04-d hardened 6 'severity: LOW')"
N0="$(lines "$FD")"; run "$TR" "$w" ready --mode human --code-root "$REPO/.git" --reason r
refused "b5(.git code-root)" "$FD" "$w" hardened 'not a git work tree'
# goalforge-trace-derive ignores room_ref and ready_commit
RF="$(stage room b5r approve)"; w="$(wp "$RF" wp-01-a hardened 6 'severity: LOW')"
run "$TR" "$w" ready --mode room --code-root "$REPO" --reason r
check "b5(room row): carries room_ref and ready_commit" test "$(last "$RF" 'has("room_ref") and has("ready_commit")')" == true
SR="$T/b5s/feature-r"; mkdir -p "$T/b5s"; cp -R "$RF" "$SR"
python3 - "$SR/.sdd-transitions.jsonl" <<'PY'
import json, sys
p = sys.argv[1]
rows = [json.loads(l) for l in open(p, encoding="utf-8") if l.strip()]
with open(p, "w", encoding="utf-8") as f:
    for r in rows:
        r.pop("room_ref", None); r.pop("ready_commit", None)
        f.write(json.dumps(r) + "\n")
PY
D1="$("$DERIVE" "$RF" 2>&1 | sed "s#$RF#FD#g")"; D2="$("$DERIVE" "$SR" 2>&1 | sed "s#$SR#FD#g")"
check "b5(trace-derive): identical output with and without the new fields" test "$D1" == "$D2"
check "b5(trace-derive): produced output" test -n "$D1"

# ── b6: room.covers [] and --override ────────────────────────────────────────
FD="$(stage no-room b6 approve)" || bad "b6: stage/approve failed"
w="$(wp "$FD" wp-01-a hardened 6 'severity: LOW')"
N0="$(lines "$FD")"; run "$TR" "$w" ready --mode room --reason r
refused "b6(covers [])" "$FD" "$w" hardened '^room refused: room'
FD="$(stage room b6o approve)" || bad "b6: stage/approve failed"
w="$(wp "$FD" wp-01-a hardened 6 'register: production' 'severity: HIGH')"
N0="$(lines "$FD")"; run "$TR" "$w" ready --mode room --override --reason x
refused "b6(--override)" "$FD" "$w" hardened '^room refused: '

echo "Results: $PASS passed, $FAIL failed"
[[ "$FAIL" -eq 0 ]]
