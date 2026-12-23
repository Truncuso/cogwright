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
#   clauses   the skills, commands and references state the rules they must follow
#   forms     the documented trace row and stage report are accepted by the scripts
#
# What counts as a stop line (function check_stops). Left out first: the YAML
# frontmatter (hook keys such as "Stop:"), fenced code (commands and their
# comments), headings, inline code spans, and the names "stop rule", "stop
# mapping" and "park protocol". A remaining line is a stop when it holds a form of
# park, stop, halt, wait, pause, escalate or sign off, or the words "to the human",
# "ask the human", "check with the human" (each also with "user"), "ask for the (...)
# approval" or AskUserQuestion (that one also in backticks). It must then carry, on
# the same line, the marker come-back: <id> with the id in backticks and in the enum, or the words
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
VCMD="$PKG/commands/verify.md"
RCMD="$PKG/commands/goalforge-run.md"
RESOLUTION="$PKG/execute/references/dispatch-resolution.md"

CITE_FILES=("$POLICY" "$RUN" "$EXEC" "$VERIFY" "$VCMD" "$RCMD")
STOP_FILES=("$POLICY" "$RUN" "$EXEC" "$VERIFY" "$BRIEF" "$IMPL" "$VCMD" "$RCMD")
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
    r"|escalat(e|es|ed|ing)|sign(s|ing)?[- ]off|to the (human|user)|ask(s|ed|ing)? the (human|user)"
    r"|check(s|ed|ing)? with the (human|user)|ask(s|ed|ing)? for the (\S+ )?approval|AskUserQuestion)\b", re.I)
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
    prose = NAMES.sub("", re.sub(r"`(?!AskUserQuestion`)[^`]*`", "", line))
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
an unmarked 'ask the user'|Ask the user which layout is right.
an unmarked 'asks the user'|The driver asks the user about it.
an unmarked AskUserQuestion|Put the options in AskUserQuestion.
an unmarked AskUserQuestion in backticks|Put the options in `AskUserQuestion`.
an unmarked 'sign-off'|Get a sign-off first.
an unmarked 'sign off'|The reader must sign off the plan.
an unmarked 'check with the human'|Check with the human before the edit.
an unmarked 'check with the user'|Check with the user before the edit.
an unmarked 'to the user'|Report the choice to the user.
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
run/SKILL.md|the script refuses|stuck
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
commands/verify.md|you judge both verdicts|done
commands/verify.md|the same gate fails again|stuck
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
flip() { # <file> <label> <whole sentence or row> <old> <new> : pinned, and red once <old> reads <new>
    local n; n="$(name_of "$1")"
    clause "$1" "$2" "$3"
    joined "$1" | python3 -c 'import sys; s, a, b = sys.argv[1:]; sys.stdout.write(sys.stdin.read().replace(s, s.replace(a, b)))' "$3" "$4" "$5" > "$T/flip.md"
    red "$n inverted: $2" "$1" "$T/flip.md" check_clause "$T/flip.md" "$3"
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
clause "$VERIFY" "a blocking integration finding keeps the feature active" 'the feature stays `active`'
clause "$VERIFY" "exit codes of the gate budget" '# 0 run, 4 disabled, 2 error'
clause "$VERIFY" "exit codes of the stuck rule" '# 0 fix round, 3 come back, 2 error'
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

echo "[ second opinion clauses ]"
clause "$VERIFY" "trigger: production with HIGH or CRITICAL" 'the WP is `register: production` with `severity: HIGH` or `CRITICAL`'
clause "$VERIFY" "trigger: borderline or flipped" 'or the verdict is borderline (the judge could not fully settle a behavior) or flipped (it differs from the previous round)'
clause "$VERIFY" "one row either way" 'writes exactly one `second_opinion.*` row'
clause "$VERIFY" "attended: call without asking" '**Triggered, attended:** run the script without asking'
clause "$VERIFY" "egress: none switches it off" '`egress: none` in the feature'"'"'s `spec.md` switches the call off'
clause "$VERIFY" "unattended: never call" '**Triggered, `SDD_AUTONOMY=unattended`:** never call it'
clause "$VERIFY" "unattended: reason" 'reason `egress-withheld`'
clause "$VERIFY" "not triggered: no call, own row" '**Not triggered:** no call; emit the skip row with reason `not-triggered`'
clause "$VERIFY" "the human's verdict becomes the gate C row" "write the gate C row with the human's verdict and go on from there"
clause "$CB" "standing approval for the triggered attended call" 'An attended run makes a triggered call without asking'
clause "$CB" "the standing approval does not hold unattended" 'An unattended run never makes the call'
clause "$CB" "egress: none withdraws the standing approval" '`egress: none` in the feature'"'"'s `spec.md` frontmatter withdraws it'
clause "$POLICY" "attended: call without asking" 'make the call without asking'
clause "$POLICY" "unattended: never call, skip and go on" 'never call; record it as skipped and continue'
clause "$POLICY" "unattended: a withheld second opinion is no stop" 'The second opinion is never a reason to come back here'

# Whole sentences and rows: each one also runs with its rule turned around.
echo "[ inverted rules ]"
flip "$CB" 'boundary row' \
    '| `boundary` | the next step is irreversible, publishes something (push, pull request, release), sends repository context out of the session without a standing approval, or spends more than the approved budget |' \
    ' without a standing approval' ''
flip "$CB" 'the attended call is no boundary stop' \
    'An attended run makes a triggered call without asking. It is not a `boundary` stop.' \
    'It is not a' 'It is a'
flip "$CB" 'unattended: record the skip, do not come back' \
    'It records the skip and continues; it does not come back.' \
    'records the skip and continues; it does not come back' 'records nothing and comes back'
flip "$CB" 'the approval covers one transfer' \
    'The approval covers no other transfer.' \
    'no other' 'every other'
flip "$CB" 'mapping row of an irreversible operation or egress' \
    '| irreversible operation, or egress that carries repository context | all stages | `boundary`; the second opinion of verify gate C has a standing approval, see above |' \
    'has a standing' 'has no standing'
flip "$CB" 'mapping row of a disagreement' \
    '| goal judge and second opinion disagree | verify | `done`; the human judges both verdicts, and that verdict is the gate C result |' \
    'that verdict is the gate C result' 'the judge'"'"'s verdict stands'
flip "$CB" 'the approval needs an allowed provider' \
    'The approval holds only where the rules of the repository and of the user allow the provider that the row names.' \
    'only where' 'even where the rules do not say that'
flip "$CB" 'a provider that is not allowed gets no call' \
    'Where they do not allow it, make no call, record the skip with reason `egress-withheld` and continue.' \
    'make no call' 'make the call'
flip "$POLICY" 'second opinion row, attended and unattended' \
    '| second opinion of verify gate C, when its trigger holds | make the call without asking, if the rules allow the provider | never call; record it as skipped and continue |' \
    'make the call without asking, if the rules allow the provider | never call; record it as skipped and continue' 'never call; record it as skipped and continue | make the call without asking, if the rules allow the provider'
flip "$POLICY" 'no plan lifts the two unattended limits' \
    'Two limits hold in an unattended run even when an instruction in the plan says otherwise: nothing is pushed or published, and no repository context leaves the session.' \
    'even when' 'unless'
flip "$POLICY" 'the approval is for one call' \
    'In an attended run the `second_opinion` row in `references/dispatch.yaml` is the human'"'"'s standing approval for that one call, where the rules of the repository and of the user allow the provider it names.' \
    'that one call' 'every transfer'
flip "$VERIFY" 'one second_opinion row, before the gate C row' \
    'A verify that reaches gate C writes exactly one `second_opinion.*` row, before the gate C row:' \
    'before' 'after'
flip "$VERIFY" 'a skipped or invalid row leaves the verdict' \
    'A `skipped` or `invalid` row does not change the judge'"'"'s verdict.' \
    'does not change the judge'"'"'s verdict' 'makes the verdict not met'
flip "$VERIFY" 'no gate C row before the human decides' \
    '**When judge and second opinion disagree**, never break the tie yourself and write no gate C row yet:' \
    'write no gate C row yet' 'write the judge'"'"'s gate C row first'
flip "$VERIFY" 'the approval needs an allowed provider' \
    'The `second_opinion` row in `references/dispatch.yaml` is the human'"'"'s standing approval, but only where the rules of the repository and of the user allow the provider it names;' \
    'but only where' 'even if not'
flip "$VERIFY" 'no call unattended or to a provider that is not allowed' \
    '**Triggered, `SDD_AUTONOMY=unattended`:** never call it. The same holds for a provider that those rules do not allow. Do not run the script; emit the skip row with reason `egress-withheld`.' \
    'The same holds' 'This does not hold'
flip "$VERIFY" 'the integration review is due with abandoned WPs' \
    'When every WP of the feature is complete (`verified`, `abandoned` or `archived`) and at least one is `verified`, run one integration review over the whole-feature diff' \
    '(`verified`, `abandoned` or `archived`)' '(`verified`)'
flip "$VCMD" 'trigger and limits of the second opinion' \
    'Gate C takes a second opinion from another provider when the WP is production with severity HIGH or CRITICAL, or the goal judge'"'"'s verdict is borderline or flipped; never unattended, and never from a provider that the rules of the repository or your own rules exclude.' \
    'when the WP is production with severity HIGH or CRITICAL, or the goal judge'"'"'s verdict is borderline or flipped' 'for every WP'
flip "$RUN" 'a WP is runnable only after its dependencies' \
    'It is runnable when it is not complete and every WP in its `depends_on` is complete.' \
    'and every WP in its `depends_on` is complete' 'whatever its `depends_on` says'
flip "$RUN" 'which WPs are complete' \
    'A WP is complete when it is `verified`, `abandoned` or `archived`.' \
    ', `abandoned` or `archived`' ''
flip "$RUN" 'when the integration review is due' \
    'The integration review is due when every WP is complete and at least one is `verified`.' \
    'and at least one is' 'and every one is'
flip "$RUN" 'the repair target is the own last ledger row' \
    'the `to` status of the last row of this WP or feature in the transition ledger' \
    'of the last row of this WP or feature' 'of the last row'
flip "$EXEC" 'a row needs the WP directory name' \
    'the row must carry it, otherwise `goalforge-stuck.sh` cannot count the row' \
    'must carry it, otherwise' 'may carry any id;'
flip "$RESOLUTION" 'the second opinion is no step of the workflow' \
    'The second opinion belongs to verify gate C (`verify/SKILL.md`): it is taken only when its trigger holds, and never unattended.' \
    'only when its trigger holds, and never unattended' 'after every run'
flip "$EVENTS" 'reason not-triggered' \
    '| `not-triggered` | no call was due |' \
    'no call was due' 'the call failed'
flip "$EVENTS" 'reason egress-withheld' \
    '| `egress-withheld` | the call was due but not allowed: the run is unattended, or the rules of the repository or of the user do not allow the provider |' \
    'but not allowed' 'and was made'
gone "$RUN" 'all WPs `verified`'
gone "$VERIFY" 'If every sibling'

echo "[ autonomy limits, counts, decision command ]"
clause "$POLICY" "unattended limit: nothing is pushed or published" 'nothing is pushed or published'
clause "$POLICY" "unattended limit: no repository context leaves" 'no repository context leaves the session'
clause "$CB" "count: a fail after a switch" 'when a finished attempt fails after an approach switch'
clause "$CB" "count: three fails without a switch" 'when three finished attempts fail without a recorded switch'
clause "$CB" "count: the same gate twice" 'when the same gate (A, B or C) has failed twice'
clause "$CB" "decision record command" 'bash "${CLAUDE_PLUGIN_ROOT}/scripts/goalforge-decision.sh" record --feature-dir <PLANS_ROOT>/<feature> \ --wp <wp-id> --kind choice|assumption|approach-switch|scope --what "<text>" --why "<text>" --reversible yes|no'
clause "$CB" "the answer is recorded before an own switch" "record the human's answer before you record a switch of your own"
clause "$EXEC" "<wp-id> is the directory name" '`<wp-id>` is the name of the WP directory'
clause "$VERIFY" "<wp-id> is the directory name" '`<wp-id>` = WP directory name'

echo "[ run routing clauses ]"
clause "$RUN" "a refused repair is the failed attempt" 'a refusal is the failed attempt'
clause "$RUN" "the status is never hand-edited" 'Never hand-edit `status:`'

echo "[ command clauses ]"
clause "$VCMD" "trigger of the second opinion" 'production with severity HIGH or CRITICAL, or the goal judge'"'"'s verdict is borderline or flipped'
clause "$VCMD" "never unattended" 'never unattended'
clause "$VCMD" "a failed gate goes back for one fix round" 'back to `executing` for one fix round'
clause "$VCMD" "the stuck script decides" '`goalforge-stuck.sh` decides'
clause "$RCMD" "a failed gate goes back for one fix round" 'back to `executing` for one fix round'
clause "$RCMD" "the second opinion is conditional" 'only when verify'"'"'s trigger holds, and never unattended'
clause "$RCMD" "approvals are not come-backs" 'waits for a missing approval (not a come-back)'
clause "$RCMD" "room" 'an approved `alignment.md` gives it room'
for f in "$VCMD" "$RCMD"; do clause "$f" "seven come-backs" 'seven come-backs'; done
gone "$VCMD" 'plus one foreign second opinion'
gone "$VCMD" 'goalforge-verify REFUSED'
gone "$RCMD" 'wait for explicit user approval'

# ── documented forms ────────────────────────────────────────────────────────
# The text shows a trace row and a stage report. Both run as written, with only
# the alternatives (a|b) resolved, in a throwaway feature dir.
echo "[ documented forms ]"
FORM="$T/form/feature-x"; mkdir -p "$FORM"
skip_form() { grep -oE -- "'\{\"type\":\"second_opinion.skipped\"[^']*\}'" "$1" | head -1 | tr -d "'"; }
check_skip_form() { # <verify/SKILL.md> : each documented reason lands as one row
    local form reason before after; form="$(skip_form "$1")"
    [[ -n "$form" ]] || { echo "no second_opinion.skipped form"; return 1; }
    for reason in not-triggered egress-withheld; do
        [[ "$form" == *"$reason"* ]] || { echo "form lacks $reason"; return 1; }
        before="$(cat "$FORM/trace-events.jsonl" 2>/dev/null | wc -l)"
        python3 "$PKG/scripts/goalforge-trace-emit" --feature-dir "$FORM" \
            --event "${form/not-triggered|egress-withheld/$reason}" || return 1
        after="$(wc -l < "$FORM/trace-events.jsonl")"
        [[ $((after - before)) -eq 1 ]] || { echo "$reason: $((after - before)) rows"; return 1; }
        tail -1 "$FORM/trace-events.jsonl" | grep -qF "\"$reason\"" || return 1
    done
}
good "verify/SKILL.md: the skip row is accepted, one row per reason" check_skip_form "$VERIFY"
sed 's/"second_opinion.skipped","wp"/"second_opinion.skipped","wp_id"/' "$VERIFY" > "$T/skipform.md"
red "a skip row with an unknown field" "$VERIFY" "$T/skipform.md" check_skip_form "$T/skipform.md"

report_form() { section "$1" "How to come back" | awk '/^ *```json/{f=1; next} /^ *```/{f=0} f'; }
check_report_form() { # <come-backs.md> <stage>
    report_form "$1" > "$T/report.json"; [[ -s "$T/report.json" ]] || { echo "no report form"; return 1; }
    bash "$PKG/scripts/goalforge-stage-report.sh" "$2" wp-01 --json "$T/report.json" --feature-dir "$FORM"
}
for s in capture spec harden execute verify; do
    good "come-backs.md: the stage report form is accepted for $s" check_report_form "$CB" "$s"
done
sed 's/findings\.md#<heading>/findings.md/g' "$CB" > "$T/bareref.md"
red "a bare file as ref" "$CB" "$T/bareref.md" check_report_form "$T/bareref.md" verify
if check_report_form "$CB" run >/dev/null 2>&1; then bad "stage 'run' is refused"; else ok "stage 'run' is refused"; fi
clause "$CB" "ref needs a line or a heading" 'a bare file is refused'
clause "$CB" "a come-back raised by run uses the stage it was in" 'uses the stage it was in or was about to enter'

echo
echo "goalforge-come-back-lint.test.sh: $PASS passed, $FAIL failed"
[[ "$FAIL" -eq 0 ]]
