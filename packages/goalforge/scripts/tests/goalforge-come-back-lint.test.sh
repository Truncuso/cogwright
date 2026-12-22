#!/usr/bin/env bash
# goalforge-come-back-lint.test.sh — the prose of the chain stops only at the
# seven come-backs. Reads the shipped text; every check also runs on a
# known-bad copy, which it must reject.
#
#   ids       the table "The seven" in references/come-backs.md lists exactly the
#             come_back.raised kind enum of references/trace-events.md
#   mapping   the stop mapping equals the MAPPING list below, row by row
#   cites     each file in CITE_FILES names references/come-backs.md
#   phrase    "in doubt, PARK" is gone
#   stops     every stop line in STOP_FILES carries its marker
#   clauses   execute and verify state the rules they must follow
#
# What counts as a stop line (function check_stops). Left out first: the YAML
# frontmatter (hook keys such as "Stop:"), fenced code (commands and their
# comments), headings, inline code spans, and the names "stop rule", "stop
# mapping" and "park protocol". A remaining line is a stop when it holds a form of
# park, stop, halt, wait, pause or escalate, or the words "to the human", "ask the
# human" or "ask for the (...) approval". It must then carry, on the same line, the
# marker come-back: <id> with the id in backticks and in the enum, or the words
# "not a come-back". come-backs.md defines the stops and is checked by "mapping".
#
# To cover another file, add it to CITE_FILES and STOP_FILES.
# shellcheck disable=SC2016  # backticks in the needles are markdown, not commands
set -uo pipefail

SD="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PKG="$(cd "$SD/../.." && pwd)"
CB="$PKG/references/come-backs.md"
EVENTS="$PKG/references/trace-events.md"
POLICY="$PKG/references/autonomy-policy.md"
RUN="$PKG/run/SKILL.md"
EXEC="$PKG/execute/SKILL.md"
VERIFY="$PKG/verify/SKILL.md"
BRIEF="$PKG/execute/references/brief.md"
CHAIN="$PKG/run/chain.yaml"
IMPL="$PKG/commands/implement.md"

CITE_FILES=("$POLICY" "$RUN" "$EXEC" "$VERIFY")
STOP_FILES=("$POLICY" "$RUN" "$EXEC" "$VERIFY" "$BRIEF" "$IMPL")
PHRASE_FILES=("$CB" "$CHAIN" "${STOP_FILES[@]}")

PASS=0; FAIL=0
ok()  { echo "  PASS: $1"; PASS=$((PASS+1)); }
bad() { echo "  FAIL: $1"; FAIL=$((FAIL+1)); }
T="$(mktemp -d)"
trap 'rm -rf "$T"' EXIT

good() { # <label> <fn> args... : the check must pass
    local label="$1" out; shift
    if out="$("$@" 2>&1)"; then ok "$label"; else bad "$label"; printf '%s\n' "$out" | sed 's/^/        /'; fi
}
red() { # <label> <original> <copy> <fn> args... : the copy differs and fails
    local label="$1" orig="$2" copy="$3"; shift 3
    if cmp -s "$orig" "$copy"; then bad "known-bad: $label (the edit matched nothing)"
    elif "$@" >/dev/null 2>&1; then bad "known-bad: $label (check stayed green)"
    else ok "known-bad: $label"; fi
}

# ── ids ─────────────────────────────────────────────────────────────────────
enum_ids() { # <trace-events.md> -> the come_back.raised kind enum, one per line
    python3 - "$1" <<'PY'
import json, re, sys
text = open(sys.argv[1], encoding="utf-8").read()
for block in re.findall(r"```json\n(.*?)\n```", text, re.S):
    try:
        doc = json.loads(block)
    except ValueError:
        continue
    for branch in doc.get("oneOf", []) if isinstance(doc, dict) else []:
        props = branch.get("properties", {})
        if props.get("type", {}).get("const") == "come_back.raised":
            print("\n".join(props["kind"]["enum"]))
PY
}
section() { awk -v h="## $2" '/^## /{f = ($0 == h); next} f' "$1"; }
table_ids() { section "$1" "The seven" | sed -n 's/^| `\([a-z-]*\)` |.*/\1/p'; }
check_ids() { # <come-backs.md> <trace-events.md>
    local want got
    want="$(enum_ids "$2" | sort)"; got="$(table_ids "$1" | sort)"
    [[ "$(wc -l <<<"$want")" -eq 7 ]] || { echo "enum does not hold seven ids"; return 1; }
    diff <(echo "$want") <(echo "$got")
}
echo "[ ids ]"
good "come-backs.md lists the enum ids" check_ids "$CB" "$EVENTS"
sed '/^| `taste` |/d' "$CB" > "$T/ids-missing.md"
red "one id missing" "$CB" "$T/ids-missing.md" check_ids "$T/ids-missing.md" "$EVENTS"
sed 's/^| `taste` |.*/&\n| `unsure` | in doubt |/' "$CB" > "$T/ids-eighth.md"
red "an eighth id" "$CB" "$T/ids-eighth.md" check_ids "$T/ids-eighth.md" "$EVENTS"

# ── mapping ─────────────────────────────────────────────────────────────────
# <stop text>|<ids in the "Becomes" cell, in order; "no" = not a come-back>
# This list is the independent copy of the ruled mapping: change it only with
# a new ruling, never to follow an edit of come-backs.md.
cat > "$T/mapping.txt" <<'ROWS'
repeated failed attempts at building the WP|stuck
the same gate fails twice|stuck
harden round cap (2 rounds)|stuck
`SDD_WP_TOKEN_CEILING` reached|boundary
`SDD_HARDEN_TOKEN_CEILING` reached|boundary
dependency deadlock: an unmet `depends_on` that no runnable WP can meet|stuck
fail-closed judge with an empty or unknown `block_on`|goal-change
blocking verdict of an adjudicator on a question that evidence can settle|no stuck
goal gate with `strategy: human`|done
architectural bet: two or more hard-to-reverse options|hard-to-reverse
irreversible operation, or egress that carries repository context|boundary
spec ratification (`spec -> ready`)|no
`hardened -> ready` that room does not cover|no
premise-blocked return, or a needed file outside `owned_files`|goal-change
question whose answer changes the goal or its verification|goal-change
route verdict grows from `fast` to `standard`|goal-change
open question about a preference|taste
vague question that fits none of the seven|no
goal judge and second opinion disagree|done
gate disabled after two failures (`gate.disabled`)|stuck
gate B with a CRITICAL or HIGH finding, or any gate C fail|no stuck
last-WP integration review finds a blocker|no stuck
last-WP integration review in an unattended run|no done
`human_required` set, or production with severity HIGH, at execute entry|no
on-disk status matches no step|stuck
missing required tool (harness check)|stuck
`EscalationRequired` after the one-tier hop, or with the provider list exhausted|stuck
script error (exit 2) that one repair does not clear|stuck
upgrade that changes a lockfile|new-dependency
ROWS
check_mapping() { # <come-backs.md>
    enum_ids "$EVENTS" > "$T/enum.txt"
    section "$1" "Stop mapping" > "$T/section.txt"
    python3 - "$T/section.txt" "$T/mapping.txt" "$T/enum.txt" <<'PY'
import re, sys
sec, want_f, enum_f = (open(p, encoding="utf-8").read() for p in sys.argv[1:4])
enum = set(enum_f.split())
got = {}
rows = [l for l in sec.splitlines() if l.startswith("|")][2:]
for line in rows:
    stop, _where, becomes = [c.strip() for c in line.strip().strip("|").split("|")]
    ids = [i for i in re.findall(r"`([a-z-]+)`", becomes) if i in enum]
    if becomes.lower().startswith("not a come-back"):
        ids = ["no"] + ids
    elif not re.match(r"`(%s)`" % "|".join(sorted(enum)), becomes):
        ids = ["unmapped"] + ids
    got[stop] = " ".join(ids)
want = dict(l.rsplit("|", 1) for l in want_f.splitlines())
rc = 0
for stop in want.keys() | got.keys():
    if want.get(stop) != got.get(stop):
        print("row %r: want %r, got %r" % (stop, want.get(stop), got.get(stop)))
        rc = 1
if len(rows) != len(want):
    print("rows: want %d, got %d" % (len(want), len(rows)))
    rc = 1
sys.exit(rc)
PY
}
echo "[ mapping ]"
good "every stop has its row and id ($(wc -l < "$T/mapping.txt") rows)" check_mapping "$CB"
sed '/^| dependency deadlock/d' "$CB" > "$T/map-missing.md"
red "a mapping row missing" "$CB" "$T/map-missing.md" check_mapping "$T/map-missing.md"
sed '/^| upgrade that changes a lockfile/s/new-dependency/boundary/' "$CB" > "$T/map-wrong.md"
red "a wrong id in a row" "$CB" "$T/map-wrong.md" check_mapping "$T/map-wrong.md"
sed 's/^| upgrade that changes a lockfile.*/&\n| the agent is unsure | all stages | `taste` |/' "$CB" > "$T/map-extra.md"
red "a row the list does not know" "$CB" "$T/map-extra.md" check_mapping "$T/map-extra.md"

# ── cites, phrase ───────────────────────────────────────────────────────────
check_cite() { grep -qF 'references/come-backs.md' "$1"; }
joined() { tr -s '[:space:]' ' ' < "$1"; }
check_phrase() { ! joined "$1" | grep -qiF 'in doubt, park'; }
name_of() { echo "${1#"$PKG"/}"; }
echo "[ cites and retired phrase ]"
for f in "${CITE_FILES[@]}"; do
    n="$(name_of "$f")"
    good "$n cites references/come-backs.md" check_cite "$f"
    sed 's#references/come-backs\.md##g' "$f" > "$T/nocite.md"
    red "$n without the citation" "$f" "$T/nocite.md" check_cite "$T/nocite.md"
done
for f in "${PHRASE_FILES[@]}"; do good "$(name_of "$f") has no 'in doubt, PARK'" check_phrase "$f"; done
{ cat "$POLICY"; printf 'Taste parks. In doubt,\nPARK.\n'; } > "$T/doubt.md"
red "'In doubt, PARK' across a line break" "$POLICY" "$T/doubt.md" check_phrase "$T/doubt.md"

# ── stops ───────────────────────────────────────────────────────────────────
check_stops() { # <file> : prints every stop line without a valid marker
    enum_ids "$EVENTS" > "$T/enum.txt"
    python3 - "$1" "$T/enum.txt" <<'PY'
import re, sys
lines = open(sys.argv[1], encoding="utf-8").read().splitlines()
ids = "|".join(open(sys.argv[2], encoding="utf-8").read().split())
STOP = re.compile(
    r"\b(park(s|ed|ing)?|stop(s|ped|ping)?|halt(s|ed|ing)?|wait(s|ed|ing)?|paus(e|es|ed|ing)"
    r"|escalat(e|es|ed|ing)|to the human|asks? the human|asks? for the (\S+ )?approval)\b", re.I)
NAMES = re.compile(r"\b(stop rule|stop mapping|park protocol)\b", re.I)
MARK = re.compile(r"come-back: `(%s)`|not a come-back" % ids)
rc, fenced, front = 0, False, bool(lines) and lines[0] == "---"
for n, line in enumerate(lines, 1):
    if front:
        front = not (n > 1 and line == "---")
        continue
    if line.lstrip().startswith("```"):
        fenced = not fenced
        continue
    if fenced or line.startswith("#"):
        continue
    prose = NAMES.sub("", re.sub(r"`[^`]*`", "", line))
    if STOP.search(prose) and not MARK.search(line):
        print("line %d: %s" % (n, line.strip()))
        rc = 1
sys.exit(rc)
PY
}
echo "[ stops ]"
for f in "${STOP_FILES[@]}"; do good "$(name_of "$f"): every stop line is marked" check_stops "$f"; done
i=0
while IFS='|' read -r label line; do
    i=$((i+1)); { cat "$RUN"; printf '\n%s\n' "$line"; } > "$T/stop-$i.md"
    red "$label" "$RUN" "$T/stop-$i.md" check_stops "$T/stop-$i.md"
done <<'BAD'
an unmarked 'halts' line|The driver halts rather than guessing.
a plain-word id without the marker|Stop when the work is stuck.
the marker without backticks|Stop here (come-back: stuck).
an id outside the enum|Stop here (come-back: `unsure`).
an unmarked escalation|Escalate a repeated failure.
an unmarked wait|Then wait for the reply.
an unmarked hand-over|Bring the finding to the human.
BAD
printf -- '---\nname: x\nhooks:\n  Stop:\n    - run\n---\n\n## Stop rule\n\nRun `park.sh`.\n```bash\nrun x   # stop here\n```\nStop (come-back: `stuck`).\n' > "$T/nostop.md"
good "hook keys, headings, code and its comments are no stops" check_stops "$T/nostop.md"

# the id on the line that names the case
check_stop_id() { grep -F -- "$2" "$1" | grep -qF "come-back: \`$3\`"; }
while IFS='|' read -r file needle id; do
    f="$PKG/$file"
    good "$file: '$needle' comes back as $id" check_stop_id "$f" "$needle" "$id"
    sed "s/come-back: \`$id\`/come-back: \`other\`/" "$f" > "$T/stopid.md"
    red "$file: '$needle' with another id" "$f" "$T/stopid.md" check_stop_id "$T/stopid.md" "$needle" "$id"
done <<'IDS'
run/SKILL.md|blocking dependency|stuck
run/SKILL.md|Still no match|stuck
run/SKILL.md|A push, a pull request|boundary
execute/SKILL.md|SDD_WP_TOKEN_CEILING|boundary
execute/SKILL.md|A file outside|goal-change
execute/SKILL.md|A new library or tool|new-dependency
execute/SKILL.md|strategy: human|done
execute/SKILL.md|exit 1 floor breach|stuck
execute/references/brief.md|the list is exhausted|stuck
verify/SKILL.md|SDD_WP_TOKEN_CEILING|boundary
verify/SKILL.md|Stuck rule exit 3|stuck
verify/SKILL.md|Budget exit 4|stuck
verify/SKILL.md|let the human judge|done
verify/SKILL.md|A blocker in the repeated review|stuck
verify/SKILL.md|of the stage report, and stop|done
IDS

# ── clauses ─────────────────────────────────────────────────────────────────
# Matched on whitespace-joined text, so a clause may wrap. Known-bad: the same
# text with that clause cut out.
check_clause() { joined "$1" | grep -qF -- "$2"; }
check_gone() { ! joined "$1" | grep -qiF -- "$2"; }
clause() { # <file> <label> <literal>
    local n; n="$(name_of "$1")"
    good "$n: $2" check_clause "$1" "$3"
    joined "$1" | python3 -c 'import sys; sys.stdout.write(sys.stdin.read().replace(sys.argv[1], ""))' "$3" > "$T/clause.md"
    if check_clause "$1" "$3"; then red "$n without: $2" "$1" "$T/clause.md" check_clause "$T/clause.md" "$3"; fi
}
gone() { # <file> <retired literal>
    local n; n="$(name_of "$1")"
    good "$n: '$2' is gone" check_gone "$1" "$2"
    { cat "$1"; printf '%s\n' "$2"; } > "$T/gone.md"
    red "$n carrying '$2'" "$1" "$T/gone.md" check_gone "$T/gone.md" "$2"
}

echo "[ execute clauses ]"
clause "$EXEC" "one gate A row per finished attempt, pass or fail" 'record the run as one gate A row, pass or fail'
clause "$EXEC" "the row's reason starts with execute:" '"gate":"A","result":"pass|fail","reason":"execute: <text>"'
clause "$EXEC" "no row for a test-first red run or a worker's inner run" "A test written first that fails as intended, and a worker's own inner runs, get no row"
clause "$EXEC" "the stuck rule runs after every fail row" 'scripts/goalforge-stuck.sh" <wp> # after every fail row'
clause "$EXEC" "an approach switch goes through goalforge-decision.sh" 'record an `approach-switch` with `goalforge-decision.sh`'
clause "$EXEC" "choices and assumptions are recorded" 'record a `choice` or an `assumption` the same way'
clause "$EXEC" "the answer to a stuck is an approach-switch row" "Record the human's answer to a \`stuck\` as an \`approach-switch\`"
clause "$EXEC" "no gate at entry" 'There is no human gate here'
clause "$EXEC" "the session may build the WP itself" 'Build the WP in this session'
clause "$EXEC" "one owner is dispatched when that pays" '**one owner** when that pays'
clause "$EXEC" "a file outside owned_files is no tier hop" 'no edit, no stronger model'
clause "$BRIEF" "a file outside owned_files is no re-dispatch" 'does not re-dispatch'
clause "$CHAIN" "chain purpose: delegate when it pays" 'through one dispatched owner when that pays'
clause "$IMPL" "/implement: delegate when it pays" 'dispatches it to one owner at an explicitly resolved model + effort when that pays'
for f in "$EXEC" "$BRIEF" "$CHAIN" "$IMPL"; do
    for old in 'attempts >= 2' '2 attempts' 'If stuck, ask' 'one owning agent' 'One agent owns the whole WP'; do gone "$f" "$old"; done
done
gone "$EXEC" 'is a human gate'

echo "[ verify clauses ]"
TREE='git -C <code-root> status --porcelain --untracked-files=no'
clause "$VERIFY" "clean-tree command" "$TREE"
clause "$VERIFY" "plans-root exclude is conditional" "Only when the plans root lies inside the code root, append \`-- ':(exclude)<plans-root>'\`"
clause "$VERIFY" "a dirty owned file fails gate A" 'It lists a path inside `owned_files:`: gate A fails'
clause "$VERIFY" "other dirty files write no fail row" 'It lists only other paths: write no fail row'
clause "$VERIFY" "never stash, revert or commit them" 'Never stash, revert or commit them'
clause "$VERIFY" "gates run in a clean worktree at the WP commit" 'Run gates A, B and C in a clean worktree at the WP commit'
clause "$VERIFY" "records go to the original plans root" 'still go to the original plans root'
clause "$VERIFY" "the stuck rule runs after each fail row" 'run the stuck rule after each fail row'
clause "$VERIFY" "stuck rule call" 'scripts/goalforge-stuck.sh" <wp>'
clause "$VERIFY" "a failed gate goes back to executing for one fix round" '`implemented → executing` with a `--reason`, and re-dispatch it to `goalforge-execute` for one fix round'
clause "$VERIFY" "gate B CRITICAL or HIGH writes a fail" 'A CRITICAL or HIGH finding writes `result: fail`'
clause "$VERIFY" "gate C FAIL writes a fail" 'Any FAIL is a not-met verdict and writes `result: fail`'
clause "$VERIFY" "fix rounds review the delta against the register" 'reviews only the delta since then against the register'
clause "$VERIFY" "a finding closes with a quoted line" 'closes a finding with a quoted line'
clause "$VERIFY" "gate B is one full review" 'ONE full review pass on the cumulative diff, in a **fresh context**'
clause "$VERIFY" "integration review, attended or not" 'attended or not'
clause "$VERIFY" "the done report only when clean" '**Clean:** set the feature `status: completed`, run `bash "${CLAUDE_PLUGIN_ROOT}/scripts/goalforge-done-report.sh" <feature>`'
gone "$VERIFY" 'attempts >= 2'
clause "$CB" "finding register columns" '| n | severity | confidence | where | finding | route | status | resolved_by |'

# the clean-tree step comes first in gate A, before the verification command
check_tree_first() {
    local g tree cmd; g="$(section "$1" "Gate A — deterministic")"
    tree="$(grep -nF -- "$TREE" <<<"$g" | head -1 | cut -d: -f1)"
    cmd="$(grep -nF 'goal.verification.command' <<<"$g" | head -1 | cut -d: -f1)"
    [[ -n "$tree" && -n "$cmd" && "$tree" -lt "$cmd" && "$(grep -n '^1\. ' <<<"$g" | cut -d: -f1)" -eq "$tree" ]]
}
good "verify/SKILL.md: clean tree is step 1 of gate A" check_tree_first "$VERIFY"
awk -v t="$TREE" 'index($0, t) {held = $0; next} /^## Gate B/ && held {print held} {print}' "$VERIFY" > "$T/late.md"
red "the clean-tree step after the verification command" "$VERIFY" "$T/late.md" check_tree_first "$T/late.md"

echo
echo "goalforge-come-back-lint.test.sh: $PASS passed, $FAIL failed"
[[ "$FAIL" -eq 0 ]]
