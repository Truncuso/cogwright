#!/usr/bin/env bash
# goalforge-come-back-lint.test.sh — the prose of the chain stops only at the
# seven come-backs. Reads the shipped text. The functions that search for one
# text prove themselves first, on small good and bad texts written by hand, and
# refuse a text that they cannot search for. Every other check also runs on a
# known-bad copy, which it must reject.
#
#   ids       the table "The seven" in references/come-backs.md lists exactly the
#             come_back.raised kind enum of references/trace-events.md
#   mapping   the stop mapping equals the MAPPING list below, row by row
#   cites     each file in CITE_FILES names references/come-backs.md
#   phrase    "in doubt, PARK" is gone
#   stops     every stop line in STOP_FILES carries its marker
#   clauses   the skills, commands and references state the rules they must follow
#   one reviewer   the harden files name no panel; the token band matches the script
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
HARDEN="$PKG/harden/SKILL.md"
HRULES="$PKG/harden/references/harden-rules.md"
RESPONDENT="$PKG/references/harden-respondent.md"
RESPEC="$PKG/references/respec.md"
PLAN="$PKG/commands/plan.md"
REVIEWER="$PKG/agents/reviewer.md"
LENS="$PKG/references/lens-ownership.md"
STOPSH="$PKG/scripts/goalforge-harden-stop.sh"
DECOMPOSE="$PKG/decompose/SKILL.md"
SPECSK="$PKG/spec/SKILL.md"
WPTPL="$PKG/references/templates/wp-overview.md"
ALTPL="$PKG/references/templates/alignment.md"
REALIGN="$PKG/references/templates/realign-report.md"
SCHEMA="$PKG/references/schema.md"
SM="$PKG/references/state-machine.md"
README="$PKG/README.md"
PKGSKILL="$PKG/SKILL.md"
HEVALS="$PKG/harden/evals/evals.json"
VEVALS="$PKG/verify/evals/evals.json"
ROOMPY="$PKG/scripts/goalforge_room.py"
ALIGNPY="$PKG/scripts/goalforge_validate_alignment.py"

CITE_FILES=("$POLICY" "$RUN" "$EXEC" "$VERIFY" "$VCMD" "$RCMD" "$HARDEN" "$HRULES" "$RESPONDENT" "$PLAN")
STOP_FILES=("$POLICY" "$RUN" "$EXEC" "$VERIFY" "$BRIEF" "$IMPL" "$VCMD" "$RCMD"
            "$HARDEN" "$HRULES" "$RESPONDENT" "$PLAN")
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

# ── search functions and their self-test ────────────────────────────────────
check_cite() { grep -qF 'references/come-backs.md' "$1"; }
joined() { tr -s '[:space:]' ' ' < "$1"; }
name_of() { echo "${1#"$PKG"/}"; }
check_stop_id() { grep -qF "come-back: \`$3\`" <<<"$(grep -F -- "$2" "$1")"; }
# Matched on whitespace-joined text, so a clause may wrap.
check_clause() { grep -qF -- "$2" <<<"$(joined "$1")"; }
check_gone() { local text; text="$(joined "$1")" || return 1; ! grep -qiF -- "$2" <<<"$text"; }
clause() { # <file> <label> <literal>
    # grep reads a text of two lines as two texts, and finds an empty one everywhere
    if [[ -z "$3" || "$3" == *$'\n'* ]]; then bad "clause refused: $2: the text is empty or has two lines"; return; fi
    good "$(name_of "$1"): $2" check_clause "$1" "$3"
}
flip() { # <file> <label> <whole sentence or row> <old> <new> : pinned, so that <new> in place of <old> is found
    if [[ -z "$4" || "${3//"$4"/"$5"}" == *"$3"* ]]; then bad "flip refused: $2: the sentence with the new text still holds the old one"; return; fi
    clause "$1" "$2" "$3"
}
gone() { # <file> <retired literal>
    # any other whitespace never matches the joined text
    if [[ -z "$2" || "$2" != "$(joined <(printf '%s' "$2"))" ]]; then bad "gone refused: '$2' is empty or not in single spaces"; return; fi
    good "$(name_of "$1"): '$2' is gone" check_gone "$1" "$2"
}

refused() { # <what is wrong> <fn> args... : fn reports only "<fn> refused: ..." and checks nothing
    local label="$1" out; shift
    out="$("$@" 2>&1)"
    if [[ "$out" == "  FAIL: $1 refused: "* && "$out" != *"  PASS: "* ]]; then ok "self-test: $1 refuses $label"
    else bad "self-test: $1 does not refuse $label"; fi
}
# Texts written by hand: in each bad one the words are nearly there.
echo "[ self-test ]"
printf 'The agent reads\nplan.md first. Never push.\n' > "$T/self-clause.md"
printf 'The agent reads\nplan-md first. Never push.\n' > "$T/self-noclause.md"
printf 'Never push. In a\nhurry, push.\n' > "$T/self-retired.md"
printf 'The stops are in references/come-backs.md.\n' > "$T/self-cite.md"
printf 'The stops are in references/comebacks.md.\n' > "$T/self-nocite.md"
printf 'Budget exit 4: stop (come-back: `stuck`).\nA push: stop (come-back: `boundary`).\n' > "$T/self-id.md"
printf 'Budget exit 4: stop (come-back: `boundary`).\nA push: stop (come-back: `stuck`).\n' > "$T/self-otherid.md"
good "self-test: check_clause finds a clause that wraps" check_clause "$T/self-clause.md" 'reads plan.md first'
red "self-test: check_clause on a text without the clause" "$T/self-clause.md" "$T/self-noclause.md" check_clause "$T/self-noclause.md" 'reads plan.md first'
good "self-test: check_gone passes without the retired text" check_gone "$T/self-clause.md" 'in a hurry'
red "self-test: check_gone on a retired text that wraps, with a capital" "$T/self-clause.md" "$T/self-retired.md" check_gone "$T/self-retired.md" 'in a hurry'
good "self-test: check_cite finds the citation" check_cite "$T/self-cite.md"
red "self-test: check_cite on another file name" "$T/self-cite.md" "$T/self-nocite.md" check_cite "$T/self-nocite.md"
good "self-test: check_stop_id finds the id on the line" check_stop_id "$T/self-id.md" 'Budget exit 4' stuck
red "self-test: check_stop_id with the id on another line" "$T/self-id.md" "$T/self-otherid.md" check_stop_id "$T/self-otherid.md" 'Budget exit 4' stuck
refused "an empty text" clause "$T/self-clause.md" x ''
refused "a text of two lines" clause "$T/self-clause.md" x $'Never\npush.'
refused "an empty text" gone "$T/self-clause.md" ''
refused "a text of two lines" gone "$T/self-clause.md" $'in a\nhurry'
refused "a text with two spaces in a row" gone "$T/self-clause.md" 'in a  hurry'
refused "an empty old text" flip "$T/self-clause.md" x 'Never push.' '' 'Always'
refused "an old text from another sentence" flip "$T/self-clause.md" x 'Never push.' 'reads' 'skips'
refused "an old text equal to the new one" flip "$T/self-clause.md" x 'Never push.' 'Never' 'Never'
refused "a new text that keeps the whole sentence" flip "$T/self-clause.md" x 'Never push.' 'push.' 'push. In a hurry, push.'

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
# Read the whole text before grep -q sees it: grep -q ends early, and under pipefail
# the broken pipe of the writer would fail a match and pass a negated check.
check_phrase() { local text; text="$(joined "$1")" || return 1; ! grep -qiF 'in doubt, park' <<<"$text"; }
echo "[ cites and retired phrase ]"
for f in "${CITE_FILES[@]}"; do
    good "$(name_of "$f") cites references/come-backs.md" check_cite "$f"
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
# respec.md also describes the spec stage; only §Re-entry belongs to harden.
awk '/^## /{f = ($0 == "## Re-entry"); next} f' "$RESPEC" > "$T/reentry.md"
[[ -s "$T/reentry.md" ]] || bad "references/respec.md §Re-entry is empty"
good "references/respec.md §Re-entry: every stop line is marked" check_stops "$T/reentry.md"
sed 's/ (come-back: `boundary`)//' "$T/reentry.md" > "$T/reentry-bad.md"
red "§Re-entry with an unmarked stop" "$T/reentry.md" "$T/reentry-bad.md" check_stops "$T/reentry-bad.md"

# the id on the line that names the case
while IFS='|' read -r file needle id; do
    good "$file: '$needle' comes back as $id" check_stop_id "$PKG/$file" "$needle" "$id"
done <<'IDS'
run/SKILL.md|blocking dependency|stuck
run/SKILL.md|the script refuses|stuck
run/SKILL.md|or WPs behind them|stuck
run/SKILL.md|A push, a pull request|boundary
execute/SKILL.md|before an answer other than|stuck
execute/SKILL.md|SDD_WP_TOKEN_CEILING|boundary
execute/SKILL.md|A file outside|goal-change
execute/SKILL.md|A new library or tool|new-dependency
execute/SKILL.md|strategy: human|done
execute/SKILL.md|exit 1 floor breach|stuck
execute/references/brief.md|the list is exhausted|stuck
verify/SKILL.md|SDD_WP_TOKEN_CEILING|boundary
verify/SKILL.md|before an answer other than|stuck
verify/SKILL.md|Stuck rule exit 3|stuck
verify/SKILL.md|Budget exit 4|stuck
verify/SKILL.md|let the human judge|done
verify/SKILL.md|A blocker in the repeated review|stuck
verify/SKILL.md|of the stage report, and stop|done
commands/verify.md|you judge both verdicts|done
commands/verify.md|the same gate fails again|stuck
harden/SKILL.md|Exit 2 of a goalforge script|stuck
harden/SKILL.md|`deadlock: true`|stuck
harden/SKILL.md|are never agent-answered|goal-change
harden/SKILL.md|then stop at this gate|stuck
harden/SKILL.md|**Round cap:**|stuck
harden/SKILL.md|**Token ceiling**|boundary
harden/references/harden-rules.md|it parks harden|goal-change
harden/references/harden-rules.md|report the new verdict|goal-change
references/harden-respondent.md|that question parks harden|goal-change
references/respec.md|**`token-ceiling`:**|boundary
references/respec.md|**Every other case:**|stuck
IDS

# ── clauses ─────────────────────────────────────────────────────────────────
echo "[ execute clauses ]"
clause "$EXEC" "one gate A row per finished attempt, pass or fail" 'record the run as one gate A row, pass or fail'
clause "$EXEC" "the row's reason starts with execute:" '"gate":"A","result":"pass|fail","reason":"execute: <text>"'
clause "$EXEC" "no row for a test-first red run or a worker's inner run" "A test written first that fails as intended, and a worker's own inner runs, get no row"
clause "$EXEC" "the stuck rule runs after every fail row" 'scripts/goalforge-stuck.sh" <wp> # after every fail row'
clause "$EXEC" "an approach switch goes through goalforge-decision.sh" 'record an `approach-switch` with `goalforge-decision.sh`'
clause "$EXEC" "choices and assumptions are recorded" 'record a `choice` or an `assumption` the same way'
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
flip "$VERIFY" 'the done report comes before completed' \
    '**Clean:** first run `"${CLAUDE_PLUGIN_ROOT}/scripts/goalforge-retrospect" <feature>` (never with `bash`), then `bash "${CLAUDE_PLUGIN_ROOT}/scripts/goalforge-done-report.sh" <feature>`. Only when both exit 0, set the feature `status: completed`,' \
    'then `bash "${CLAUDE_PLUGIN_ROOT}/scripts/goalforge-done-report.sh" <feature>`. Only when both exit 0, set the feature `status: completed`,' 'then set the feature `status: completed` and run `bash "${CLAUDE_PLUGIN_ROOT}/scripts/goalforge-done-report.sh" <feature>`,'

flip "$VERIFY" 'a failed done report leaves the feature active' \
    'Any other exit follows the exit 2 rule above, and the feature stays `active`.' \
    'stays `active`' 'is `completed`'
gone "$VERIFY" 'attempts >= 2'
ACTIVE='**Blocking finding:** the feature stays `active`.' # the last words stand in another place too
clause "$VERIFY" "a blocking integration finding keeps the feature active" "$ACTIVE"
sed 's/\(\*\*Blocking finding:\*\*\) the feature stays `active`\./\1/' "$VERIFY" > "$T/blocking.md"
red "a blocking integration finding that does not name the status" "$VERIFY" "$T/blocking.md" check_clause "$T/blocking.md" "$ACTIVE"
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

# the retrospective runs before the done report, in the Completion section
check_retro_first() { # <verify/SKILL.md>
    section "$1" "Completion" | tr -s '[:space:]' ' ' | python3 -c '
import sys
text = sys.stdin.read()
retro, done = (text.find("/scripts/" + name) for name in ("goalforge-retrospect\"", "goalforge-done-report.sh\""))
sys.exit(0 if 0 <= retro < done else 1)'
}
good "verify/SKILL.md: goalforge-retrospect comes before the done report" check_retro_first "$VERIFY"
python3 - "$VERIFY" > "$T/retro-late.md" <<'PY'
import sys
text = open(sys.argv[1], encoding="utf-8").read()
retro, done = "goalforge-retrospect\"", "goalforge-done-report.sh\""
sys.stdout.write(text.replace(retro, "\0").replace(done, retro).replace("\0", done))
PY
red "goalforge-retrospect after the done report" "$VERIFY" "$T/retro-late.md" check_retro_first "$T/retro-late.md"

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

# Whole sentences and rows: each call names the words that would turn the rule around.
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
    'It is runnable when it is not complete, every WP in its `depends_on` is complete and it has no open `stuck` (`goalforge-stuck.sh --open <wp-dir>` exits 0).' \
    'every WP in its `depends_on` is complete' 'whatever its `depends_on` says'
flip "$RUN" 'a WP with an open stuck is not runnable' \
    'It is runnable when it is not complete, every WP in its `depends_on` is complete and it has no open `stuck` (`goalforge-stuck.sh --open <wp-dir>` exits 0).' \
    'it has no open `stuck`' 'it may have an open `stuck`'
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

# Three rules of the run and come-back text.
flip "$RUN" 'the run ends after the integration review' \
    'repeat with the next step or the next WP until every WP is complete and the integration review, when due, has run, a human gate needs an answer, or a come-back is raised.' \
    ' and the integration review, when due, has run' ''
flip "$CB" 'egress: none withdraws the approval' \
    '`egress: none` in the feature'"'"'s `spec.md` frontmatter withdraws it for that feature; in the `second_opinion` row itself, for every feature.' \
    'withdraws it' 'does not withdraw it'
flip "$CB" 'the script refuses the unattended call' \
    'With `SDD_AUTONOMY=unattended` the script itself refuses the call.' \
    'refuses' 'makes'

echo "[ harden: G2 and the open questions ]"
flip "$HARDEN" 'lint exit 2 blocks, exit 1 does not' \
    'Lint exit 2 blocks G2: a V5, V7 or V8 error, or an input it cannot read. Exit 1 does not block: it means warnings only.' \
    'Exit 1 does not block' 'Exit 1 blocks too'
flip "$HARDEN" 'the open-question gate is read by its number' \
    'The gate prints the number of unresolved `## Open Questions` bullets and always exits 0, so read the number.' \
    'always exits 0, so read the number' 'exits 1 when one is open'
flip "$HARDEN" 'an open question blocks G2' \
    'Any number but `0` blocks: resolve, re-run to `0`.' \
    'blocks: resolve, re-run to `0`' 'is advice'
flip "$HARDEN" 'a question that fits another of the seven' \
    'A question that fits another of the seven comes back under its own id.' \
    'comes back under its own id' 'is decided and recorded too'
flip "$HARDEN" 'a vague question is decided and recorded' \
    'Decide a vague question that fits none of the seven come-backs, record it with `goalforge-decision.sh` as kind `assumption` and mark it `[assumption]`.' \
    'Decide' 'Leave open'
flip "$HARDEN" 'goal facets are never agent-answered' \
    '**The goal facets `goal.outcome` and `goal.verification` are never agent-answered** (come-back: `goal-change`).' \
    'never agent-answered' 'agent-answered when evidence settles them'
flip "$HARDEN" 'the description decides vague questions' \
    'An agent answers what evidence can settle and decides a vague question as a recorded assumption, stamped answered_by: agent; goal facets are never agent-answered.' \
    'decides a vague question as a recorded assumption' 'parks a vague question'
gone "$HARDEN" 'foggy'
flip "$HRULES" 'a facet question is not deferred or narrowed' \
    'may not defer or narrow an open question whose answer changes a goal facet' \
    'may not' 'may'
flip "$HRULES" 'a narrower answer is a facet answer' \
    'Marking it `[deferred]`, or answering a narrower question than the one asked, is a facet answer in disguise.' \
    'is a facet answer in disguise' 'is allowed'
flip "$RESPONDENT" 'a facet question is not deferred or narrowed' \
    'An agent respondent may not defer or narrow a question whose answer changes a goal facet (`goal.outcome`, `goal.verification`); that question parks harden (come-back: `goal-change`).' \
    'may not' 'may'
flip "$RESPONDENT" 'the human gets only the questions of the seven' \
    'The agent answers every other open question itself; the stage skill says how.' \
    'answers every other open question itself' 'brings every other open question too'

echo "[ harden: G3 ]"
flip "$HARDEN" 'only the script decides' \
    '**`goalforge-g3-needed.sh` alone decides whether G3 runs.**' \
    'alone decides whether G3 runs' 'is advice; G3 always runs'
flip "$HARDEN" 'exit 0 runs one reviewer' \
    'Exit 0: run G3 with one reviewer.' \
    'one reviewer' 'three reviewers'
flip "$HARDEN" 'exit 1 skips G3 with a pass row' \
    'Exit 1: skip G3; its row has result `pass` and a reason that starts with `skipped:`.' \
    'skip G3; its row has' 'run G3; its row has'
flip "$HARDEN" 'exit 2 is never a skip' \
    'Exit 2 is never a skip: repair the cause once, then stop at this gate (come-back: `stuck`).' \
    'is never a skip: repair the cause once, then stop at this gate' 'is a skip too: go on to G4'
flip "$HARDEN" 'this session dispatches the reviewer' \
    'This session dispatches one `${CLAUDE_PLUGIN_ROOT}/agents/reviewer.md` in fresh context on another model.' \
    'This session dispatches one' 'A workflow subagent dispatches three'
flip "$HARDEN" 'the dispatch states model and effort' \
    'The dispatch states model and effort (role `harden-review` in `${CLAUDE_PLUGIN_ROOT}/references/tier-map.md`).' \
    'states model and effort' 'leaves model and effort to the default'
flip "$HRULES" 'no dispatch from a subagent or headless' \
    'Never dispatch it from a workflow subagent or through headless `claude -p`.' \
    'Never dispatch' 'You may dispatch'
flip "$HARDEN" 'round 2 reviews the delta against the register' \
    'After a BLOCK, fix it and run round 2, which reviews only the delta since round 1 against the register and closes a finding with a quoted line.' \
    'only the delta since round 1 against the register' 'the whole WP again'
flip "$HARDEN" 'no third review' \
    '**Round cap:** two rounds; a BLOCK that is open after round 2 gets no third review (come-back: `stuck`).' \
    'gets no third review' 'gets a third review'
flip "$HARDEN" 'the script writes the park record' \
    'with `already parked` it writes neither. You write neither.' \
    'You write neither' 'You write both'
flip "$HARDEN" 'a re-entry asks with --check first' \
    'A re-entry asks with `--check` first and has one exception, for a human ruling: references/respec.md §Re-entry.' \
    'asks with `--check` first' 'makes the plain call first'
flip "$HARDEN" '--reset only for a human who asks' \
    '**Only when the human asks for another review round:** `goalforge-harden-stop.sh --reset' \
    'Only when the human asks for another review round' 'After every human ruling'
flip "$HRULES" 'the answer after a park needs no further round' \
    'Then go on with G4 and the `hardened -> ready` gate, without another review round.' \
    'without another review round' 'after another review round'
flip "$REVIEWER" 'a fix round reviews the delta' \
    'review only that delta against the register.' \
    'only that delta' 'the whole artifact'
flip "$REVIEWER" 'a finding closes only by a quoted line' \
    'Close a finding by quoting the line that resolves it; leave it open when no line does.' \
    'leave it open when no line does' 'close it too when no line does'
clause "$REVIEWER" "one reviewer" 'You are the only reviewer.'
flip "$LENS" 'one reviewer owns every class' \
    'The one G3 reviewer owns every class.' \
    'The one G3 reviewer owns every class' 'Several G3 reviewers share the classes'
flip "$LENS" 'the verify owner checks after a skipped G3' \
    'When `goalforge-g3-needed.sh` skips G3, no reviewer reads the WP before the build. The verify owner in the same row then checks that concern on the build.' \
    'then checks that concern' 'need not check that concern'
flip "$LENS" 'a skipped G3 is no accepted risk' \
    'Never record the concerns of a skipped G3 as deferred or as an accepted risk.' \
    'Never record' 'Record'

echo "[ harden: the three doors ]"
flip "$HARDEN" 'the order of the doors' \
    'Three doors. Try them in this order and take the first that opens: 1. **`--mode room`**,' \
    '--mode room' '--mode auto'
flip "$HARDEN" 'room needs an approved alignment' \
    '1. **`--mode room`**, when the feature has an approved `alignment.md`: the script checks that it covers the WP.' \
    'when the feature has an approved `alignment.md`' 'for every feature'
flip "$HARDEN" 'auto needs the predicate' \
    '2. **`--mode auto`**, without such an alignment or after room refused: the script checks the auto-advance predicate in references/state-machine.md §Policy.' \
    'the script checks the auto-advance predicate in' 'no check is needed, see'
flip "$HARDEN" 'below schema 6 the agent checks the predicate' \
    'On a WP below `schema_version: 6`, or without one, it does not: check the predicate yourself, and take door 3 when it fails.' \
    'it does not: check the predicate yourself, and take door 3 when it fails' 'the predicate does not apply'
flip "$HARDEN" 'the human takes everything else' \
    '3. **`--mode human`**, for everything else.' \
    'everything else' 'every WP'
flip "$HARDEN" 'a refused door is no error' \
    'Exit 2 of door 1 or 2 is a refusal, not an error: try the next door.' \
    'try the next door' 'repair it and call it again'
flip "$HARDEN" 'human_required over room and auto' \
    '`human_required` is a **veto** over `--mode room` and `--mode auto`: any set value holds, with or without a come-back id.' \
    'any set value holds, with or without a come-back id' 'only a come-back id holds'
flip "$HARDEN" 'human_required is never cleared' \
    'An agent may set it, never clear it;' \
    'never clear it' 'and clear it'
flip "$HARDEN" 'an irreversible action sets boundary' \
    'set it to `boundary: <reason>` when the WP holds an irreversible action.' \
    'set it to `boundary: <reason>` when' 'leave it unset even when'
flip "$HARDEN" 'an open come-back closes every door' \
    'An open come-back needs an answer of the human other than `stop` before any door; doors 1 and 2 refuse while a `stuck` is open.' \
    'before any door' 'before door 3 only'
flip "$HARDEN" 'stop opens no door' \
    'An open come-back needs an answer of the human other than `stop` before any door; doors 1 and 2 refuse while a `stuck` is open.' \
    ' other than `stop`' ''
flip "$HARDEN" 'an open stuck closes room and auto' \
    'An open come-back needs an answer of the human other than `stop` before any door; doors 1 and 2 refuse while a `stuck` is open.' \
    'doors 1 and 2 refuse' 'doors 1 and 2 pass'
flip "$HARDEN" 'door 3 renders its report' \
    'Door 3: RENDER that gate with the report call above' \
    'RENDER that gate with' 'ask in chat without'
flip "$HARDEN" 'the approval is committed first' \
    'Commit the approval before any other edit of the WP (references/respec.md §Re-entry).' \
    'before any other edit' 'together with the next edit'
flip "$HARDEN" 'the human door needs an explicit yes' \
    'and advance only on an explicit yes.' \
    'only on an explicit yes' 'when no objection comes'
flip "$HARDEN" 'unattended waits at hardened' \
    'Unattended (`SDD_AUTONOMY=unattended`): write the gate prompt verbatim to `findings.md` and park at `hardened` (not a come-back).' \
    'park at `hardened`' 'advance with `--mode human`'
gone "$HARDEN" 'no other signal overrides it'
flip "$HRULES" 'the route is classified again before both doors' \
    'Before an autonomous `hardened -> ready` advance (`--mode room` or `--mode auto`), re-run the classifier' \
    'Before' 'After'

flip "$HRULES" 'only a move to standard blocks room and auto' \
    'Only a verdict that moved from `fast` to `standard` blocks both of these doors: stop and report the new verdict (come-back: `goal-change`).' \
    'Only a verdict that moved from `fast` to `standard` blocks' 'No verdict blocks'
flip "$HRULES" 'with a spec.md no verdict is a move' \
    '**With a `spec.md`** the feature is already on the standard route. A `standard` or `borderline` verdict is no move and blocks nothing.' \
    'is no move and blocks nothing' 'is a move and blocks both doors'
flip "$HRULES" 'without a spec.md borderline is a move' \
    '**Without a `spec.md`** the feature is on the fast route. A `standard` verdict is a move, and so is a `borderline` one.' \
    'and so is a `borderline` one' 'but a `borderline` one is not'

echo "[ respec re-entry clauses ]"
flip "$CB" 'the round-cap row points to the exception' \
    '| harden round cap (2 rounds) | harden | `stuck`; a re-entry whose only change is a human ruling goes on without a third round, see `references/respec.md` §Re-entry |' \
    'goes on without a third round' 'gets a third round'
flip "$RESPEC" 'G3 follows the script on a re-entry' \
    'G3 runs under the same `goalforge-g3-needed.sh` rule as the first harden: exit 0 reviews, exit 1 skips, exit 2 is never a skip.' \
    'runs under the same `goalforge-g3-needed.sh` rule as the first harden' 'always re-runs'
gone "$RESPEC" 'G2 and G3 re-run'
flip "$RESPEC" '--check comes first' \
    'When G3 is due, ask `goalforge-harden-stop.sh <wp-dir> --check` before the plain call.' \
    'before the plain call' 'after the plain call'
flip "$RESPEC" 'exit 0 runs the round' \
    '- **Exit 0:** run the round as `harden/SKILL.md` G3 says.' \
    'run the round' 'skip the round'
flip "$RESPEC" 'exit 2 is repaired once, then stops' \
    '- **Exit 2:** repair the cause once and rerun, then stop (come-back: `stuck`).' \
    'repair the cause once and rerun, then stop' 'go on to G4'
flip "$RESPEC" 'already parked: the reason comes from the park row' \
    '`already parked` names no reason: read `reason` in the WP'"'"'s last `harden.parked` row in `trace-events.jsonl`.' \
    'names no reason: read `reason` in' 'means the round cap; do not read'
flip "$RESPEC" 'no third round for a ruling' \
    '**`round-cap`, and the change is ruling-only:** do not run G3.' \
    'do not run G3' 'run a third round'
flip "$RESPEC" 'no park row and no reset for a ruling' \
    'Make no plain call, so that no `harden.parked` row is written, and do not use `--reset`.' \
    'do not use `--reset`' 'use `--reset`'
flip "$RESPEC" 'no plain call for a ruling' \
    'Make no plain call, so that no `harden.parked` row is written,' \
    'Make no plain call, so that no' 'Make the plain call, so that a'
flip "$RESPEC" 'the skip is recorded' \
    'Record the skip as shown below and go on to G4.' \
    'Record the skip as shown below and go on' 'Go on'
flip "$RESPEC" 'the record names ruling and baseline' \
    'Record the skip with both commands. The decision names the ruling and the baseline commit:' \
    'the ruling and the baseline commit' 'nothing'
flip "$RESPEC" 'the token ceiling has no exception' \
    '**`token-ceiling`:** make the plain call and stop, also for a ruling-only change (come-back: `boundary`).' \
    'make the plain call and stop, also for' 'go on to G4 with'
flip "$RESPEC" 'any other change at the cap comes back' \
    '**Every other case:** make the plain call and stop (come-back: `stuck`).' \
    'make the plain call and stop' 'skip G3'
flip "$RESPEC" '--reset is for a human who asks' \
    '`--reset` is only for a human who asks for another review round.' \
    'only for a human who asks for another review round' 'for every ruling'
flip "$RESPEC" 'the baseline is a human approval' \
    'the first commit that holds the WP'"'"'s last `hardened -> ready` ledger row with mode `human`.' \
    ' with mode `human`' ''
flip "$RESPEC" 'the approval is later than the last round' \
    'That row must be later than the WP'"'"'s last `harden.round` row.' \
    'must be later' 'may be earlier'
flip "$RESPEC" 'every contract change carries out a ruling' \
    '**The change is ruling-only** when every change in that diff to the `goal` block, `owned_files`, `depends_on`, `contract_slice`, `severity`, `register` or `task_type` carries out a ruling that is recorded with `answered_by: human` and a quoted reply.' \
    'when every change in that diff' 'when you judge that the change'
flip "$RESPEC" 'which changes do not count' \
    'Changes to status, dates, the goal hash, ticks, the checklist, notes and the changelog do not count.' \
    'do not count' 'count too'
flip "$RESPEC" 'an approval is committed first' \
    'Commit an approval before any other edit of the WP; otherwise the baseline already holds that edit and the diff does not show it.' \
    'before any other edit' 'together with the next edit'
flip "$RESPEC" 'not ruling-only: no baseline or an old one' \
    'It is not ruling-only when one of these holds: - `row` or `baseline` is empty, or the row is not later than the last round.' \
    'It is not ruling-only' 'It is still ruling-only'
flip "$RESPEC" 'not ruling-only: the approval shares its commit with an edit' \
    '- `overview.md` in the baseline commit is not at status `ready` or `executing`: the approval was committed together with a later edit.' \
    'is not at status' 'is at status'
flip "$RESPEC" 'not ruling-only: no counted change' \
    '- The diff has no counted change.' \
    'has no counted change' 'has a counted change'
flip "$RESPEC" 'not ruling-only: a change without a ruling' \
    '- One counted change has no such ruling.' \
    'One counted change has' 'Every counted change has'
flip "$RESPEC" 'the same three doors' \
    'through the same three doors as the first harden, in this order: `--mode room`, `--mode auto`, `--mode human`' \
    '`--mode room`, `--mode auto`, `--mode human`' '`--mode human`'

echo "[ /plan clauses ]"
flip "$PLAN" 'the per-WP approval only where no other door opens' \
    '**Your approval:** neither room nor the auto-advance predicate covers the WP. Only then ask for the per-WP approval, wait for an explicit yes (not a come-back), and advance with `--mode human`.' \
    'neither room nor the auto-advance predicate covers the WP. Only then ask' 'before every WP, ask'
flip "$PLAN" 'room' \
    '**Room:** an approved `alignment.md` covers the WP. It advances with `--mode room`.' \
    'It advances with `--mode room`' 'It still needs the approval'
flip "$PLAN" 'auto-advance' \
    'covers the WP. It advances with `--mode auto`.' \
    'It advances with `--mode auto`' 'It still needs the approval'
flip "$PLAN" 'no wait after decompose' \
    'Show the decomposed plan and go on to harden.' \
    'go on to harden' 'ask before you harden'
flip "$PLAN" 'the order of the doors' \
    'harden tries three doors in this order (conditions: `${CLAUDE_PLUGIN_ROOT}/skills/harden/SKILL.md`): - **Room:** an approved `alignment.md` covers the WP. It advances with `--mode room`. - **Auto-advance:** the predicate in `${CLAUDE_PLUGIN_ROOT}/references/state-machine.md` §Policy covers the WP. It advances with `--mode auto`. - **Your approval:**' \
    'in this order' 'in any order'
flip "$PLAN" 'the agent decides alone elsewhere' \
    'Everywhere else the agent decides alone and records the decision, except for the seven come-backs in' \
    'decides alone and records the decision' 'asks for a decision'
# The frontmatter description is what the command list shows; it is checked on its own.
check_plan_description() { # <plan.md>
    local d; d="$(sed -n '2,/^---$/s/^description: //p' "$1")"
    grep -qF -- 'Asks for your approval of a WP only where neither room nor the auto-advance predicate covers it.' <<<"$d" \
        && ! grep -qiE '(every|each) WP|wait' <<<"$d"
}
good "commands/plan.md: the description asks only where no other door opens" check_plan_description "$PLAN"
sed '/^description: /s/ only where neither room nor the auto-advance predicate covers it/ before every WP advances/' "$PLAN" > "$T/plan-desc.md"
red "a /plan description that asks for approval of every WP" "$PLAN" "$T/plan-desc.md" check_plan_description "$T/plan-desc.md"
sed '/^description: /s/ Writes no code\./ Asks for your approval of every WP. Writes no code./' "$PLAN" > "$T/plan-desc-add.md"
red "a /plan description that adds an approval of every WP" "$PLAN" "$T/plan-desc-add.md" check_plan_description "$T/plan-desc-add.md"
gone "$PLAN" 'WAIT for user confirmation'
gone "$PLAN" 'WAIT for explicit user confirmation'

echo "[ human_required: one rule for writers and readers ]"
flip "$DECOMPOSE" 'the form and when to set it' \
    'Write `human_required: null`, or `human_required: "<come-back id>: <reason>"` when the human must decide or do something for this WP.' \
    'when the human must decide or do something for this WP' 'for every WP with a risk'
flip "$DECOMPOSE" 'any value holds' \
    'It is set once, and any value holds the gate.' \
    'any value holds the gate' 'only an id holds the gate'
flip "$DECOMPOSE" 'what holds without it' \
    'Do not set it for production with severity HIGH or for a migration: those hold without it.' \
    'Do not set it' 'Set it'
flip "$WPTPL" 'the form and when to set it' \
    '# human_required is null, or "<come-back id>: <reason>" when the human must decide or do # something for this WP.' \
    '"<come-back id>: <reason>"' '"<reason>"'
flip "$WPTPL" 'any value holds' \
    'Set once; any value holds the gate.' \
    'any value holds' 'only an id holds'
flip "$WPTPL" 'what holds without it' \
    'Not for production with severity # HIGH or for a migration: those hold without it.' \
    'Not for' 'Also for'
flip "$SCHEMA" 'the form in the field list' \
    '# null, or "<come-back id>: <reason>" when the human # must decide or do something for this WP.' \
    '"<come-back id>: <reason>"' '"<reason>"'
flip "$SCHEMA" 'the form and when to set it' \
    'It is `null`, or `"<come-back id>: <reason>"` when the human must decide or do something for this WP.' \
    'when the human must decide or do something for this WP' 'for every WP with a risk'
flip "$SCHEMA" 'what holds without it' \
    'Do not set it for production with severity HIGH or for a migration: those hold without it.' \
    'Do not set it' 'Set it'
flip "$SCHEMA" 'the field is set once' \
    'It is set once: an agent may set it, never change or clear it.' \
    'never change or clear it' 'and clear it'
flip "$SCHEMA" 'any set value holds' \
    'Any set value holds `hardened -> ready` under `--mode room` and `--mode auto`, also one without an id' \
    'also one without an id' 'but not one without an id'
flip "$SM" 'any set value holds' \
    'Any set `human_required:` holds the gate under `--mode room` and `--mode auto`; only `--mode human` moves that WP (C7).' \
    'under `--mode room` and `--mode auto`' 'under `--mode auto`'
flip "$SM" 'what unset means' \
    'Unset is absent, empty or `null`. Every other value is set: any text, `false`, a number, a list or a mapping.' \
    'any text, `false`,' 'any text but `false`,'
flip "$SM" 'a condition of room' \
    '`task_type ≠ migration`; and `human_required:` is unset.' \
    'is unset' 'names no come-back id'
flip "$SM" 'unreadable frontmatter fails the predicate' \
    'Frontmatter that is no YAML fails the `human_required` clause.' \
    'fails' 'passes'
flip "$CB" 'the form' \
    'A `human_required` starts with one of them, in the form `<come-back id>: <reason>`.' \
    'in the form `<come-back id>: <reason>`' 'or with any text'
flip "$CB" 'any set value holds' \
    'Any set value of it holds `hardened -> ready` under room and auto, also one without an id' \
    'also one without an id' 'but not one without an id'
flip "$POLICY" 'any set value holds' \
    'Any set `human_required` holds under room and auto alike.' \
    'under room and auto alike' 'under auto only'
gone "$DECOMPOSE" 'or a reason string'
gone "$WPTPL" 'naming why a human'
gone "$SCHEMA" 'naming why a human'
gone "$SCHEMA" 'ignored under room'
gone "$SCHEMA" 'does not hold under room'
gone "$SCHEMA" 'come-back id holds the gate'
gone "$SM" 'any other value does not'
gone "$SM" 'names no come-back id'
gone "$CB" 'that holds under room'
gone "$HARDEN" 'only when it names a come-back id'
gone "$HEVALS" 'only when it names a come-back id'
gone "$ROOMPY" 'is ignored'
gone "$ALIGNPY" 'ignored under room'

echo "[ an open stuck ]"
flip "$CB" 'only the answer of a human is recorded' \
    'Only a human'"'"'s answer may be recorded this way.' \
    'Only a human' 'Also an agent'
flip "$CB" 'room and auto refuse while a stuck is open' \
    'While a `stuck` is open, `goalforge-transition.sh` refuses the move from `hardened` or `spec` to `ready` with `--mode room` and with `--mode auto`.' \
    'refuses' 'takes'
flip "$CB" 'the human door is the answer' \
    'It takes the move with `--mode human`, because that is the human'"'"'s answer, and the move closes the `stuck`.' \
    'closes the `stuck`' 'leaves the `stuck` open'
flip "$CB" 'a stop for the feature ends its run' \
    '**A `stuck` of the feature (`wp` is `null`), answered with `stop`:** the run ends for the feature. The integration review does not start again before another answer of the human.' \
    'does not start again before another answer of the human' 'starts again in the next run'
flip "$CB" 'when a stuck of the feature is open' \
    'Such a `stuck` is open while the newest `come_back.raised` row with kind `stuck` and `wp` `null` has no later `approach-switch` row with `wp` `null`.' \
    'has no later' 'has a later'
flip "$RUN" 'a stop for the feature ends its run' \
    'the run ends for the feature, and the integration review does not start again before an answer of the human other than `stop` (come-back: `stuck`).' \
    'does not start again before' 'starts again without'
flip "$SM" 'room and auto refuse while a stuck is open' \
    'While a `stuck` come-back of the WP is open (`goalforge-stuck.sh --open` exits 3), `hardened→ready` and `spec→ready` are refused under `--mode room` and `--mode auto` with exit 2 and the clause `open stuck`.' \
    'under `--mode room` and `--mode auto`' 'under `--mode auto`'
flip "$SM" 'an unreadable trace refuses' \
    'A trace log that cannot be read refuses too; without a trace log no `stuck` is open.' \
    'refuses too' 'passes'
flip "$SM" 'the human moves a WP with an open stuck' \
    '`--mode human` moves the WP, and `--override` does not lift the refusal.' \
    'does not lift' 'lifts'
clause "$HEVALS" 'any set human_required closes room and auto' 'any set human_required vetoes room and auto'
clause "$HEVALS" 'an open stuck closes room and auto' 'room and auto refuse while a stuck is open; only an answer other than stop opens a door'
clause "$VEVALS" 'completed only after the done report' 'sets completed only after that script exits 0'
clause "$VEVALS" 'a fix round after the answer' 'after an answer other than stop to exit 3 of the stuck rule, the WP goes back to executing before any gate runs'
flip "$CB" 'stop leaves the stuck open' \
    '**The answer is `stop`:** use kind `scope`. The `stuck` stays open and no attempt runs on the WP.' \
    'stays open' 'is closed'
flip "$CB" 'stop is kind scope' \
    '**The answer is `stop`:** use kind `scope`. The `stuck` stays open and no attempt runs on the WP.' \
    'kind `scope`' 'kind `approach-switch`'
flip "$CB" 'any other answer closes it' \
    '**Any other answer:** use kind `approach-switch`. That row closes the `stuck` and starts a new count.' \
    'closes the `stuck`' 'leaves the `stuck` open'
flip "$CB" 'only the human reopens or gives up' \
    'Only a later answer of the human closes a `stuck` that was answered with `stop`. Only the human may give the WP up for good (`abandoned`).' \
    'Only the human may' 'The agent may'
flip "$CB" 'a later answer closes a stop' \
    'Only a later answer of the human closes a `stuck` that was answered with `stop`. Only the human may give the WP up for good (`abandoned`).' \
    'Only a later answer of the human closes' 'A later run closes'
flip "$CB" '--open is the check' \
    '`goalforge-stuck.sh --open <wp-dir>` says whether a `stuck` is open: exit 0 no, exit 3 yes (it prints the path of the report), exit 2 error.' \
    'exit 0 no, exit 3 yes' 'exit 0 yes, exit 3 no'
flip "$CB" 'a WP with an open stuck is not runnable' \
    'A WP with an open `stuck` is not runnable: run skips it, and execute and verify do not start on it.' \
    'is not runnable' 'is runnable'
flip "$RUN" 'an open stuck is skipped' \
    '**Open `stuck`:** skip the WP and go on with the next runnable one.' \
    'skip the WP' 'start the WP'
flip "$RUN" 'only open stucks are left' \
    'When only WPs with an open `stuck`, or WPs behind them, are left, report them (come-back: `stuck`).' \
    'report them' 'start them again'
flip "$RUN" 'no second row' \
    'Their `come_back.raised` rows exist already: emit no second one.' \
    'emit no second one' 'emit them again'
flip "$EXEC" '--open is asked first' \
    'Run `bash "${CLAUDE_PLUGIN_ROOT}/scripts/goalforge-stuck.sh" --open <wp>` and start only on exit 0.' \
    'only on exit 0' 'on any exit'
flip "$EXEC" 'no start on an open stuck' \
    'Exit 3: a `stuck` is open; do not start before an answer other than `stop` is recorded (come-back: `stuck`; its row exists already).' \
    'do not start before an answer other than `stop` is recorded' 'start'
flip "$EXEC" 'the answer follows step 5' \
    'Record the human'"'"'s answer to a `stuck` as step 5 of that procedure says, and go on only when `goalforge-stuck.sh --open` exits 0.' \
    'only when `goalforge-stuck.sh --open` exits 0' 'in any case'
gone "$EXEC" 'to a `stuck` as an `approach-switch`'
flip "$VERIFY" '--open is asked first' \
    'First run `bash "${CLAUDE_PLUGIN_ROOT}/scripts/goalforge-stuck.sh" --open <wp>` and start only on exit 0.' \
    'only on exit 0' 'on any exit'
flip "$VERIFY" 'no start on an open stuck' \
    'Exit 3: a `stuck` is open; do not start before an answer other than `stop` is recorded (come-back: `stuck`; its row exists already).' \
    'do not start before an answer other than `stop` is recorded' 'start'
flip "$VERIFY" 'a fix round before the next gate' \
    'After an answer other than `stop`, record it, move the WP `implemented → executing` with a `--reason` and re-dispatch it to `goalforge-execute`; no gate runs before that fix round.' \
    'no gate runs before that fix round' 'the gate runs again first'
flip "$VERIFY" 'stop starts no fix round' \
    'After an answer other than `stop`, record it, move the WP `implemented → executing` with a `--reason` and re-dispatch it to `goalforge-execute`; no gate runs before that fix round.' \
    'After an answer other than `stop`' 'After any answer'
flip "$VERIFY" 'another stuck follows the human' \
    'A `stuck` that verify raised for another reason continues as the human says.' \
    'continues as the human says' 'goes back to `executing` too'
flip "$REALIGN" 'stop means wait' \
    '- stop: leave the WP where it is; it waits for another answer, and no attempt runs until then.' \
    'it waits for another answer, and no attempt runs until then' 'the next run tries again'
# --open comes before the status move of execute and before the gates of verify
check_open_first() { # <file> <literal that must come later>
    local open late
    open="$(grep -nF -- 'goalforge-stuck.sh" --open <wp>' "$1" | head -n 1 | cut -d: -f1)"
    late="$(grep -nF -- "$2" "$1" | head -n 1 | cut -d: -f1)"
    [[ -n "$open" && -n "$late" && "$open" -lt "$late" ]]
}
for pair in "$EXEC|--from ready --reason" "$VERIFY|goalforge-gate-budget.sh"; do
    f="${pair%%|*}"
    good "$(name_of "$f"): --open comes first" check_open_first "$f" "${pair#*|}"
    awk 'index($0, "goalforge-stuck.sh\" --open <wp>") {held = held $0 "\n"; next} {print} END {printf "%s", held}' "$f" > "$T/open-late.md"
    red "$(name_of "$f"): --open at the end" "$f" "$T/open-late.md" check_open_first "$T/open-late.md" "${pair#*|}"
done

echo "[ alignment after the approval, and what works today ]"
flip "$POLICY" 'an edit closes room' \
    'An edit of `alignment.md` after the approval closes room for the feature until the human approves the changed file.' \
    'closes room for the feature until the human approves the changed file' 'keeps room open'
flip "$POLICY" 'the new approval is attended' \
    'Record that approval with `goalforge-alignment.sh approve <feature-dir> --reply "<verbatim reply>"`, in an attended run only.' \
    'in an attended run only' 'in any run'
flip "$POLICY" 'a wider room needs the quoted value' \
    'When `room.covers` gains a value, the reply must quote that value.' \
    'must quote' 'need not quote'
flip "$SCHEMA" 'build is the only mode with rules' \
    '`build` is the only work mode with rules today; a feature with another `work_mode` runs under the build rules.' \
    'is the only work mode' 'is one of four work modes'
flip "$SCHEMA" 'the agent compares the spend' \
    'No script compares the spend with `budget`, so the agent does (come-back: `boundary`).' \
    'No script compares the spend with `budget`, so the agent does' 'A script compares the spend with `budget`'
flip "$SPECSK" 'build is the only mode with rules' \
    '`build` is the only work mode with rules today; a feature with another `work_mode` runs under the build rules.' \
    'is the only work mode' 'is one of four work modes'
flip "$SPECSK" 'the agent compares the spend' \
    'No script compares the spend with `budget`, so the agent does (come-back: `boundary`).' \
    'No script compares the spend with `budget`, so the agent does' 'A script compares the spend with `budget`'
flip "$ALTPL" 'build is the only mode with rules' \
    '# build | solve | explore | taste; only build has rules today' \
    'only build has rules today' 'each has its rules'
flip "$ALTPL" 'the agent compares the spend' \
    '# no script compares the spend with it; the agent does' \
    'no script compares the spend with it; the agent does' 'a script compares the spend with it'

echo "[ stages, doors and paths in the reference texts ]"
flip "$SM" 'who checks human_required below schema 6' \
    'At `schema_version >= 6` `goalforge-transition.sh` enforces this rule; below 6 the agent checks it (`harden/SKILL.md`).' \
    'below 6 the agent checks it' 'below 6 nobody checks it'
flip "$SCHEMA" 'who checks human_required below schema 6' \
    'At `schema_version >= 6` `goalforge-transition.sh` enforces this rule; below 6 the agent checks it (`harden/SKILL.md`).' \
    'below 6 the agent checks it' 'below 6 nobody checks it'
flip "$SM" 'three ways through the gate' \
    'passed, it finds the auto-advance predicate below true (`--mode auto`), or room below covers the WP (`--mode room`, `hardened→ready` only).' \
    ', or room below covers the WP (`--mode room`, `hardened→ready` only)' ''
flip "$SM" 'a re-promotion has the same doors' \
    'reverse `hardened→ready` **re-promotion takes the same three doors as the first promotion**: room, the auto-advance predicate and the human.' \
    'room, the auto-advance predicate and the human' 'the human'
flip "$SCHEMA" 'a re-promotion has the same doors' \
    're-promotion takes the same three doors as the first promotion: room, the auto-advance predicate and the human.' \
    'room, the auto-advance predicate and the human' 'the human'
flip "$EVENTS" 'the modes of a transition' \
    '| `mode` | string (`human`\|`auto`\|`room`\|`evidence`) | Human-gated, autonomous, under the approved room (`room`, only `hardened→ready`), or evidence-gated' \
    '\|`room`' ''
flip "$SPECSK" 'the WP gate has other doors' \
    '`hardened → ready` (the WP gate) is the other gated edge, and room or the auto-advance predicate may open it without the human' \
    'may open it without the human' 'may not open it'
gone "$SM" 'keeps its human gate unchanged'
gone "$SCHEMA" 'its human gate unchanged'
gone "$SCHEMA" 'set takes only the last one'
gone "$SPECSK" 'one of the two human-gated edges'
gone "$CB" 'after harden closes'
flip "$SCHEMA" 'what hardened needs' \
    '| `hardened` | Gates G1-G4 of harden passed | One `gate.result` row per gate; the reason of the G3 row starts with `skipped:` when no review was due; zero `open` items in `## Open Questions` |' \
    'when no review was due' 'never'
flip "$SCHEMA" 'what ready needs' \
    '| `ready` | Approved for exec | A `-> ready` ledger row with mode `room`, `auto` or `human`; `depends_on` WPs are `ready`+ |' \
    '`room`, `auto` or `human`' '`human`'
flip "$SCHEMA" 'three doors' \
    '`hardened → ready` (WP gate, in `goalforge-harden`) has three doors: room, the auto-advance predicate and the human (`state-machine.md` §Policy).' \
    'three doors: room, the auto-advance predicate and the human' 'one door: the human'
flip "$SCHEMA" 'an agent decides a vague question' \
    'It decides a vague question that fits none of the seven come-backs and marks the bullet `[assumption]`. Only a question that fits one of the seven stays `open` and comes back under that id (`references/come-backs.md`).' \
    'decides a vague question' 'parks a vague question'
flip "$SCHEMA" 'only the seven stay open' \
    'It decides a vague question that fits none of the seven come-backs and marks the bullet `[assumption]`. Only a question that fits one of the seven stays `open` and comes back under that id (`references/come-backs.md`).' \
    'Only a question that fits one of the seven stays' 'Every unsure question stays'
flip "$README" 'execute may build in the session' \
    '| `goalforge-execute` | Build the WP in the session or through one dispatched owner; one commit, no per-task checkpoint; `ready`/`executing` → `implemented` |' \
    'in the session or through one dispatched owner' 'through one dispatched owner'
flip "$README" 'the WP statuses' \
    '`spec → hardened → ready → executing → implemented → verified`' \
    ' → implemented' ''
flip "$README" 'three doors' \
    '`hardened → ready` (WP gate) has three doors: room, the auto-advance predicate and the human.' \
    'three doors: room, the auto-advance predicate and the human' 'one door: the human'
flip "$PKGSKILL" 'execute may build in the session' \
    '| `goalforge-execute` | ready → executing → implemented (built in the session or by one owner, one commit) | `execute/` |' \
    'built in the session or by one owner' 'one owner'
flip "$CHAIN" 'a review only when it is due' \
    'one review pass only when it is due' \
    ' only when it is due' ''
flip "$CHAIN" 'three doors' \
    'human_gated: true # hardened → ready, by the first of three doors that opens: room, auto, human' \
    'by the first of three doors that opens: room, auto, human' 'by the human'
flip "$RCMD" 'the gate of harden' \
    'The gate of harden needs your approval only where neither room nor the auto-advance predicate covers the WP.' \
    'only where neither room nor the auto-advance predicate covers the WP' 'for every WP'
flip "$EVENTS" 'report_ref is relative to the plans root' \
    '| `report_ref` | string | yes | Path to the report or handoff, relative to the plans root. |' \
    'relative to the plans root' 'relative to the repository'
gone "$SCHEMA" 'SDD_MAX_RETRIES'
gone "$SCHEMA" 'Human approval recorded'
gone "$SCHEMA" 'One harden review pass recorded'
gone "$SCHEMA" 'is **parked**, not guessed'
gone "$README" 'Dispatch one owner for the whole WP'
gone "$README" 'ready → executing → verified'
gone "$PKGSKILL" '(one owner, one commit)'
gone "$EVENTS" 'Repo-relative path to the report'

# ── one reviewer ────────────────────────────────────────────────────────────
echo "[ one reviewer ]"
check_no_panel() { ! grep -rniE '3x|panel' "$@"; }
ONE=("$PKG/harden" "$REVIEWER" "$LENS" "$RESPEC" "$PLAN" "$RESPONDENT" "$PKG/evals/fixtures/lens-ownership"
     "$SD/goalforge-lens-ownership.test.sh" "$SD/goalforge-stage-wiring.test.sh")
good "harden/, the reviewer, the lens table, respec.md, /plan, the respondent and their tests name no panel" check_no_panel "${ONE[@]}"
for line in 'Convene a 3x review.' '## Panel mode' '| Concern class | Panel owner |'; do
    { cat "$LENS"; printf '%s\n' "$line"; } > "$T/panel.md"
    red "a lens table with '$line'" "$LENS" "$T/panel.md" check_no_panel "$T/panel.md"
done

check_band() { # <harden/SKILL.md> <goalforge-harden-stop.sh> : the two values, in order
    local want got
    want="$(sed -n 's/^readonly SOFT_SINGLE=//p' "$2") $(sed -n 's/^readonly SOFT_PANEL=//p' "$2")"
    got="$(sed -n 's/^- \*\*Token band\*\* per WP: \([0-9]*\), or \([0-9]*\) for `severity: HIGH` with `register: production`; a WARN, not a budget\.$/\1 \2/p' "$1")"
    [[ "$want" =~ ^[0-9]+\ [0-9]+$ && "$got" == "$want" ]] || { echo "script: $want, text: $got"; return 1; }
}
good "harden/SKILL.md: the token band equals the script's" check_band "$HARDEN" "$STOPSH"
sed '/Token band/s/1150000/1150001/' "$HARDEN" > "$T/band.md"
red "another band in the text" "$HARDEN" "$T/band.md" check_band "$T/band.md" "$STOPSH"
sed 's/^readonly SOFT_SINGLE=.*/readonly SOFT_SINGLE=300000/' "$STOPSH" > "$T/band.sh"
red "another band in the script" "$STOPSH" "$T/band.sh" check_band "$HARDEN" "$T/band.sh"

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
        grep -qF "\"$reason\"" <<<"$(tail -1 "$FORM/trace-events.jsonl")" || return 1
    done
}
good "verify/SKILL.md: the skip row is accepted, one row per reason" check_skip_form "$VERIFY"
sed 's/"second_opinion.skipped","wp"/"second_opinion.skipped","wp_id"/' "$VERIFY" > "$T/skipform.md"
red "a skip row with an unknown field" "$VERIFY" "$T/skipform.md" check_skip_form "$T/skipform.md"

# respec.md §Re-entry: the two command blocks run as written on a throwaway plans repo.
block_with() { # <file> <literal> : the first bash block that holds the literal
    awk -v lit="$2" '/^```bash$/{f = 1; b = ""; next} /^```$/{if (f && index(b, lit)) {printf "%s", b; exit} f = 0} f{b = b $0 "\n"}' "$1"
}
PLANS="$T/plans"; mkdir -p "$PLANS/feature-x/wp-01"
(
    cd "$PLANS" && git init -q . || exit 1
    save() { git add feature-x && git -c user.name=t -c user.email=t@example.invalid -c commit.gpgsign=false -c core.hooksPath=/dev/null commit -qm "$1"; }
    move() { printf '{"ts":"%s","wp":"%s","from":"%s","to":"%s","mode":"%s"}\n' "$1" "$2" "${4:-hardened}" "${5:-ready}" "$3" >> feature-x/.sdd-transitions.jsonl; }
    overview() { printf 'status: %s\nseverity: %s\n' "$2" "$3" > "feature-x/$1/overview.md"; }
    overview wp-01 ready first; move 2026-01-01T00:00:00Z wp-01 human; save first
    overview wp-01 ready approved; move 2026-01-02T00:00:00Z wp-01 human; save approved
    overview wp-01 hardened after; move 2026-01-03T00:00:00Z wp-01 room; save room
    move 2026-01-04T00:00:00Z wp-02 human; save other
    move 2026-01-05T00:00:00Z wp-01 human implemented executing; save fix-round
    # wp-03: the approval and a later edit share one commit
    mkdir -p feature-x/wp-03 && overview wp-03 spec reviewed; save wp-03
    overview wp-03 hardened edited; move 2026-01-06T00:00:00Z wp-03 human; save approval-with-edit
) || bad "throwaway plans repo"
fill() { sed -e "s#<PLANS_ROOT>#$PLANS#g; s#<feature>#feature-x#g; s#<wp-id>#${1:-wp-01}#g; s#<ledger>#.sdd-transitions.jsonl#g"; }
check_baseline_form() { # <respec.md> : the diff starts at the last human approval of this WP
    local out
    out="$(block_with "$1" 'baseline=' | fill | bash)" || return 1
    grep -qxF -- '-severity: approved' <<<"$out" && grep -qxF -- '+severity: after' <<<"$out" || { echo "diff: $out"; return 1; }
}
good "respec.md: the baseline commands find the last human approval" check_baseline_form "$RESPEC"
sed 's/ and .mode == "human"//' "$RESPEC" > "$T/baseline-mode.md"
red "a baseline of any mode" "$RESPEC" "$T/baseline-mode.md" check_baseline_form "$T/baseline-mode.md"
sed 's/| tail -n 1/| head -n 1/' "$RESPEC" > "$T/baseline-first.md"
red "a baseline at the first approval" "$RESPEC" "$T/baseline-first.md" check_baseline_form "$T/baseline-first.md"
sed 's/ and .from == "hardened" and .to == "ready"//' "$RESPEC" > "$T/baseline-edge.md"
red "a baseline of any human row" "$RESPEC" "$T/baseline-edge.md" check_baseline_form "$T/baseline-edge.md"
check_baseline_status() { # <respec.md> : an approval that shares its commit with an edit shows
    local wp out want
    for wp in wp-01:ready wp-03:hardened; do
        want="status: ${wp#*:}"
        out="$(block_with "$1" 'baseline=' | fill "${wp%:*}" | bash)" || return 1
        [[ "$(head -n 1 <<<"$out")" == "$want" ]] || { echo "${wp%:*}: want '$want', got: $out"; return 1; }
    done
}
good "respec.md: the baseline commands show the status in the baseline commit" check_baseline_status "$RESPEC"
sed '/must be ready or executing$/d' "$RESPEC" > "$T/baseline-status.md"
red "no look at the status in the baseline commit" "$RESPEC" "$T/baseline-status.md" check_baseline_status "$T/baseline-status.md"
# wp-04 has no human approval; the approval of wp-05 is not committed yet
printf '{"ts":"2026-01-07T00:00:00Z","wp":"wp-05","from":"hardened","to":"ready","mode":"human"}\n' >> "$PLANS/feature-x/.sdd-transitions.jsonl"
for w in wp-04 wp-05; do mkdir -p "$PLANS/feature-x/$w"; printf 'status: ready\n' > "$PLANS/feature-x/$w/overview.md"; done
git -C "$PLANS" add feature-x/wp-04 feature-x/wp-05
check_baseline_empty() { # <respec.md> : no baseline -> nothing on stdout, a line on stderr
    local wp out
    for wp in wp-04 wp-05; do
        out="$(block_with "$1" 'baseline=' | fill "$wp" | bash 2>"$T/baseline.err")"
        [[ -z "$out" ]] || { echo "$wp: printed: $out"; return 1; }
        grep -qF 'no baseline' "$T/baseline.err" || { echo "$wp: stderr: $(cat "$T/baseline.err")"; return 1; }
    done
}
good "respec.md: without a baseline the commands print no status and no diff, and say so" check_baseline_empty "$RESPEC"
sed 's/^if \[ -z "\$baseline" \]; then$/if false; then/' "$RESPEC" > "$T/baseline-empty.md"
red "baseline commands that go on without a baseline" "$RESPEC" "$T/baseline-empty.md" check_baseline_empty "$T/baseline-empty.md"
check_skip_record() { # <respec.md> : one decision of kind choice and one G3 pass row
    local trace="$PLANS/feature-x/trace-events.jsonl"; rm -f "$trace"
    block_with "$1" 'goalforge-decision.sh' | fill | CLAUDE_PLUGIN_ROOT="$PKG" bash || return 1
    [[ "$(jq -r 'select(.type == "decision.recorded" and .kind == "choice" and .wp == "wp-01" and (.why | test("baseline"))) | .kind' "$trace")" == choice ]] || return 1
    [[ "$(jq -r 'select(.type == "gate.result" and .gate == "G3" and .result == "pass" and (.reason | startswith("skipped:"))) | .gate' "$trace")" == G3 ]]
}
good "respec.md: the skip is recorded by the shown commands" check_skip_record "$RESPEC"
sed 's/--kind choice/--kind ruling/' "$RESPEC" > "$T/record.md"
red "a skip recorded with an unknown kind" "$RESPEC" "$T/record.md" check_skip_record "$T/record.md"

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
