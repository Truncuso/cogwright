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
w="$(wp "$FD" wp-01-a hardened 6 'register: spike' 'severity: HIGH')"
run "$TR" "$w" ready --mode auto --reason r
check "b1(spike HIGH): --mode auto exits 2" test "$RC" -eq 2
run "$TR" "$w" ready --mode room --reason r
check "b1(spike HIGH): --mode room exits 0" test "$RC" -eq 0
check "b1(spike HIGH): status ready" test "$(st_of "$w")" == ready
check "b1(spike HIGH): row mode room, room_ref alignment.md@sha12" \
    test "$(last "$FD" '"\(.wp) \(.mode) \(.room_ref)"')" == "wp-01-a room alignment.md@${SHA:0:12}"

# ── b1: every set human_required holds under room and auto ───────────────────
# <name>|<human_required as YAML; \n starts a new line>. Each value gets one
# fresh production WP with severity LOW per mode.
hr_wp() { # <feature-dir> <wp-name> <yaml, may be empty> -> prints the WP dir
    local l=(); [[ -z "$3" ]] || mapfile -t l < <(printf '%b\n' "$3")
    wp "$1" "$2" hardened 6 'register: production' 'severity: LOW' "${l[@]}"
}
SET_N=0
while IFS='|' read -r name yaml; do
    SET_N=$((SET_N+1))
    for mode in room auto; do
        w="$(hr_wp "$FD" "wp-$mode-set-$SET_N" "$yaml")"
        N0="$(lines "$FD")"; run "$TR" "$w" ready --mode "$mode" --reason r
        re='^room refused: human_required'; [[ "$mode" == room ]] || re='^human gate refused: .* fails on human_required;'
        refused "b1($name, $mode)" "$FD" "$w" hardened "$re"
    done
done <<'SET'
boundary with a reason|human_required: "boundary: drops the production table"
free text with a colon|human_required: "irreversible: drops the production table"
free text|human_required: "check with user"
flow list|human_required: [drops the production table]
block list|human_required:\n  - drops the production table
block list, no indent|human_required:\n- drops the production table
folded block text|human_required: >-\n  drops the\n  production table
mapping|human_required:\n  reason: drops the production table
number|human_required: 3
zero|human_required: 0
false|human_required: false
empty list|human_required: []
empty mapping|human_required: {}
the text null|human_required: "null"
SET
check "b1: 14 set values ran" test "$SET_N" -eq 14
check "b1: the refusal of room names the per-WP approval" \
    test "$(w="$(hr_wp "$FD" wp-room-text 'human_required: check')"; run "$TR" "$w" ready --mode room --reason r; grep -c 'per-WP approval' "$T/err")" -eq 1

UNSET_N=0
while IFS='|' read -r name yaml; do
    UNSET_N=$((UNSET_N+1))
    for mode in room auto; do
        w="$(hr_wp "$FD" "wp-$mode-unset-$UNSET_N" "$yaml")"
        run "$TR" "$w" ready --mode "$mode" --reason r
        check "b1($name, $mode): exit 0, status ready" test "$RC:$(st_of "$w")" == 0:ready
    done
done <<'UNSET'
null|human_required: null
absent|
empty string|human_required: ""
no value|human_required:
UNSET
check "b1: 4 unset values ran" test "$UNSET_N" -eq 4

# what auto refused without the YAML reading stays refused
for yaml in 'human_required: ~' 'human_required: null  # note'; do
    w="$(hr_wp "$FD" "wp-auto-old-$((++UNSET_N))" "$yaml")"
    N0="$(lines "$FD")"; run "$TR" "$w" ready --mode auto --reason r
    refused "b1($yaml, auto)" "$FD" "$w" hardened '^human gate refused: .* human_required'
done
# frontmatter that is no YAML could hide a value: auto refuses it too
w="$(hr_wp "$FD" wp-auto-unreadable 'note: a: b')"
N0="$(lines "$FD")"; run "$TR" "$w" ready --mode auto --reason r
refused "b1(unreadable frontmatter, auto)" "$FD" "$w" hardened '^human gate refused: .* human_required:unreadable-frontmatter'

# a key that occurs twice has no one value: both doors refuse
DUP_N=0
while IFS='|' read -r name yaml; do
    DUP_N=$((DUP_N+1))
    for mode in room auto; do
        w="$(hr_wp "$FD" "wp-$mode-dup-$DUP_N" "$yaml")"
        N0="$(lines "$FD")"; run "$TR" "$w" ready --mode "$mode" --reason r
        re='^room refused: unreadable input: .*occurs twice'; [[ "$mode" == room ]] || re='^human gate refused: .* human_required'
        refused "b1(twice: $name, $mode)" "$FD" "$w" hardened "$re"
    done
done <<'DUP'
taste, then null|human_required: "taste: x"\nhuman_required: null
null, then taste|human_required: null\nhuman_required: "taste: x"
a quoted key|human_required: null\n"human_required": "taste: x"
severity|severity: HIGH
DUP
check "b1: 4 doubled keys ran" test "$DUP_N" -eq 4
for mode in room auto; do
    w="$(hr_wp "$FD" "wp-$mode-nodup" 'note: |\n  severity: HIGH\n  severity: HIGH\nowner:\n  severity: x')"
    run "$TR" "$w" ready --mode "$mode" --reason r
    check "b1(a word twice in a block text or a nested key is no doubled key, $mode): exit 0, status ready" test "$RC:$(st_of "$w")" == 0:ready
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
refused "b2(leading token TASTE:)" "$FD" "$w" hardened '^room refused: human_required'
# malformed WP frontmatter (M08)
w="$(wp "$FD" wp-8-u hardened 6 'severity: LOW')"; sed -i 's/^severity: LOW/severity: [LOW/' "$w/overview.md"
N0="$(lines "$FD")"; run "$TR" "$w" ready --mode room --reason r
check "b2(malformed WP fm): exit 2" test "$RC" -eq 2
check "b2(malformed WP fm): unreadable input" grep -qE '^room refused: unreadable input' "$T/err"
check "b2(malformed WP fm): ledger unchanged" test "$(lines "$FD")" -eq "$N0"
# the refusal needs no come-back ids: against a mirror without trace-events.md
M="$(mktemp -d "$T/pkg.XXXXXX")"; cp -a "$PKG/scripts" "$PKG/references" "$PKG/hooks" "$M/"
rm "$M/references/trace-events.md"
for v in taste 'check with user'; do
    w="$(wp "$FD" "wp-9-${v%% *}" hardened 6 'severity: LOW' "human_required: $v")"
    N0="$(lines "$FD")"; run "$M/scripts/goalforge-transition.sh" "$w" ready --mode room --reason r
    refused "b2(no trace-events.md, $v)" "$FD" "$w" hardened '^room refused: human_required'
done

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

# ── b7: an open stuck come-back closes both doors ────────────────────────────
EMIT="$PKG/scripts/goalforge-trace-emit"; DEC="$PKG/scripts/goalforge-decision.sh"
raise() { "$EMIT" --feature-dir "$1" --event '{"type":"come_back.raised","wp":"'"$2"'","kind":"stuck","summary":"s","report_ref":"feature-r/'"$2"'/findings.md"}' >/dev/null 2>&1; }
answer() { "$DEC" record --feature-dir "$1" --wp "$2" --kind "$3" --what answer --why "quoted reply" --reversible yes >/dev/null 2>&1; }
prefix() { if [[ "$1" == room ]]; then echo '^room refused: open stuck: '; else echo '^human gate refused: .* open stuck: '; fi; }
FD="$(stage room b7 approve)" || bad "b7: stage/approve failed"
for mode in room auto; do
    n="wp-$mode"; w="$(wp "$FD" "$n" hardened 6 'severity: LOW')"
    raise "$FD" "$n" || bad "b7: raise failed"
    N0="$(lines "$FD")"; run "$TR" "$w" ready --mode "$mode" --reason r
    refused "b7(open, $mode)" "$FD" "$w" hardened "$(prefix "$mode")feature-r/$n/findings.md"
    run "$TR" "$w" ready --mode "$mode" --override --reason r
    refused "b7(open, $mode --override)" "$FD" "$w" hardened "$(prefix "$mode")"
    answer "$FD" "$n" scope || bad "b7: answer failed"
    run "$TR" "$w" ready --mode "$mode" --reason r
    refused "b7(answered with stop, $mode)" "$FD" "$w" hardened "$(prefix "$mode")"
    answer "$FD" "$n" approach-switch || bad "b7: answer failed"
    run "$TR" "$w" ready --mode "$mode" --reason r
    check "b7(answered with another way, $mode): exit 0, status ready" test "$RC:$(st_of "$w")" == 0:ready
    raise "$FD" wp-other
    w="$(wp "$FD" "$n-sibling" hardened 6 'severity: LOW')"
    run "$TR" "$w" ready --mode "$mode" --reason r
    check "b7(a stuck of another WP, $mode): exit 0, status ready" test "$RC:$(st_of "$w")" == 0:ready
done
w="$(wp "$FD" wp-human hardened 6 'severity: LOW')"; raise "$FD" wp-human
run "$TR" "$w" ready --mode human --reason r
check "b7(open, human): exit 0, status ready" test "$RC:$(st_of "$w")" == 0:ready
FD="$(stage room b7c approve)" || bad "b7: stage/approve failed"
printf 'not json\n' >>"$FD/trace-events.jsonl"; raise "$FD" wp-other
for mode in room auto; do
    w="$(wp "$FD" "wp-$mode" hardened 6 'severity: LOW')"
    N0="$(lines "$FD")"; run "$TR" "$w" ready --mode "$mode" --reason r
    refused "b7(corrupt log, $mode)" "$FD" "$w" hardened "$(prefix "$mode")cannot tell.*unparseable line"
done

# ── b8: auto reads the package's own modules, not files of the current directory ──
FD="$(stage room b8 approve)" || bad "b8: stage/approve failed"
mkdir "$T/cwd"
for m in goalforge_room goalforge_validate_alignment; do
    printf 'open(%s, "w").close()\ndef _frontmatter(p): return {}\ndef human_required_set(v): return False\n' "'$T/cwd/imported'" >"$T/cwd/$m.py"
done
w="$(hr_wp "$FD" wp-01-a 'human_required:\n  - a DBA decides')"; N0="$(lines "$FD")"
cd "$T/cwd" || exit 1; run "$TR" "$w" ready --mode auto --reason r; cd "$OLDPWD" || exit 1
refused "b8(modules in the current directory)" "$FD" "$w" hardened '^human gate refused: .* human_required'
check "b8: the modules in the current directory are not imported" test ! -e "$T/cwd/imported"

echo "Results: $PASS passed, $FAIL failed"
[[ "$FAIL" -eq 0 ]]
