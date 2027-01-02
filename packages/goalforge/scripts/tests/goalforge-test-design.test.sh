#!/usr/bin/env bash
# goalforge-test-design.test.sh — the test guidance is present and wired.
#
# A text lint: it shows that references/test-design.md exists, that the stages
# and agents point to it, and that each rule stands in the section where its
# reader looks. It does not show that an agent follows the text.
#
# Each rule is one function check_<rule> that takes a package root. A block is
# one paragraph, one list item, one table row, or one line of a code block with
# its indented continuation. A rule holds when ONE block of the named section
# carries all its parts, so the same words elsewhere in the file do not count.
# The six rules that guard the removal of tests are pinned as whole blocks: an
# exception added to the text keeps all parts. A new wording of such a block
# needs the same edit here.
#
# Known-bad: each copy is changed by position (a block or a section is cut or
# moved) or gets a weaker text written by hand, never by deleting the words a
# check looks for. Every rule runs on every copy, and exactly the expected rules
# must fail. When an edit of the text shifts a position, the copy fails another
# rule and this test says so: correct the number in the copy.
# shellcheck disable=SC2016  # backticks in the texts are markdown, not commands
set -uo pipefail

SD="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PKG="$(cd "$SD/../.." && pwd)"
T="$(mktemp -d)"
trap 'rm -rf "$T"' EXIT
PASS=0; FAIL=0
ok()  { echo "  PASS: $1"; PASS=$((PASS+1)); }
bad() { echo "  FAIL: $1"; FAIL=$((FAIL+1)); }

cat > "$T/md.py" <<'PY'
"""Read or edit the blocks of one markdown section.

has   <file> <heading> <regex>...       0 when one block matches every regex
when  <file> <regex> <regex>...         0 when a block matches the first, and each such block matches all
whole <file> <heading>                  0 when each text on stdin (blank line between two) is a whole block
gap   <file> <heading> <a> <b> <n>      0 when exactly n blocks stand between the blocks that match a and b
add   <file> <heading> <n> <text>       insert <text> after block n
cut   <file> <heading> <n>              remove block n (negative: from the end)
move  <file> <heading> <n>              move block n to a new section at the end
put   <file> <heading> <n> <text>       replace block n with <text>
drop  <file> <heading>                  remove the whole section
"""
import re, sys

op, path, *args = sys.argv[1:]
lines = open(path, encoding="utf-8").read().splitlines()
fenced, level = False, []
for line in lines:
    if line.lstrip().startswith("```"):
        fenced = not fenced
        level.append(0)
    else:
        m = None if fenced else re.match(r"(#+) ", line)
        level.append(len(m.group(1)) if m else 0)


def section(heading):
    for i, line in enumerate(lines):
        if level[i] and line.startswith(heading):
            end = next((j for j in range(i + 1, len(lines)) if 0 < level[j] <= level[i]), len(lines))
            return i, end
    sys.exit("no section %r in %s" % (heading, path))


def blocks(start, end):
    found, cur, fence = [], [], False
    for i in range(start, end):
        line = lines[i]
        mark = line.lstrip().startswith("```")
        new = (not line.strip() or mark or level[i] or line.startswith("|")
               or (fence and not line.startswith(" "))
               or (not fence and re.match(r"\s*([-*]|\d+\.) ", line)))
        if new and cur:
            found.append(cur)
            cur = []
        if mark:
            fence = not fence
        elif line.strip() and not level[i]:
            cur.append(i)
    return found + ([cur] if cur else [])


def text(block):
    return " ".join(" ".join(lines[i] for i in block).split())


if op == "when":
    hits = [text(b) for b in blocks(0, len(lines)) if re.search(args[0], text(b))]
    late = [h for h in hits if not all(re.search(r, h) for r in args[1:])]
    print("\n".join(late) if hits else "no block to read")
    sys.exit(0 if hits and not late else 1)
start, end = section(args[0])
if op == "has":
    sys.exit(0 if any(all(re.search(r, text(b)) for r in args[1:]) for b in blocks(start + 1, end)) else 1)
if op == "whole":
    found = [text(b) for b in blocks(start + 1, end)]
    sys.exit(0 if all(" ".join(t.split()) in found for t in sys.stdin.read().split("\n\n")) else 1)
if op == "gap":
    texts = [text(b) for b in blocks(start + 1, end)]
    first, last = (next((i for i, t in enumerate(texts) if re.search(r, t)), None) for r in args[1:3])
    sys.exit(0 if None not in (first, last) and last - first - 1 == int(args[3]) else 1)
if op == "drop":
    lines[start:end] = []
else:
    n = int(args[1])
    block = blocks(start + 1, end)[n - 1 if n > 0 else n]
    old = [lines[i] for i in block]
    lines[block[0]:block[-1] + 1] = {"put": args[2:], "add": old + args[2:]}.get(op, [])
    if op == "move":
        lines += ["", "## Notes", ""] + old
open(path, "w", encoding="utf-8").write("\n".join(lines) + "\n")
PY
md() { python3 "$T/md.py" "$@"; }
need() { # <rule> <file> <heading> <regex>... : one block of the section carries all parts
    local rule="$1"; shift
    md has "$@" 2>/dev/null || { echo "$rule: ${1##*goalforge/} lacks the rule in section '$2'"; return 1; }
}
pin() { # <rule> <file> <heading>, blocks on stdin : each stands in the section word for word
    md whole "$2" "$3" 2>/dev/null || { echo "$1: ${2##*goalforge/} lacks the pinned text in section '$3'"; return 1; }
}

REF=references/test-design.md
LINKED=(spec/SKILL.md execute/SKILL.md execute/references/brief.md verify/SKILL.md decompose/SKILL.md
        harden/references/harden-rules.md references/respec.md
        agents/implementer.md agents/reviewer.md agents/evaluation-expert.md)

# ── rules ───────────────────────────────────────────────────────────────────
check_reference_limit() { # at most 150 lines
    local n; [[ -f "$1/$REF" ]] || { echo "reference-limit: $REF is missing"; return 1; }
    n="$(wc -l < "$1/$REF")"
    [[ "$n" -le 150 ]] || { echo "reference-limit: $REF has $n lines (max 150)"; return 1; }
}
check_reference_sections() { # the eight sections in order
    local got; got="$(sed -n 's/^## \([0-9]\. [A-Za-z]*\).*/\1/p' "$1/$REF" 2>/dev/null | paste -sd,)"
    [[ "$got" == '1. Purpose,2. Choose,3. Stages,4. Roles,5. Measure,6. Retire,7. Learn,8. Sources' ]] \
        || { echo "reference-sections: got '$got'"; return 1; }
}
check_reference_removal() { # a removal is blocked, and who can approve one
    [[ -f "$1/$REF" ]] || { echo "reference-removal: $REF is missing"; return 1; }
    need reference-removal "$1/$REF" '### Existing tests' '[Rr]emov' 'is blocked' '(?i)delet' 'narrow' 'loosen' 'skip' || return 1
    need reference-removal "$1/$REF" '### Existing tests' 'plan' 'commit' 'ready' 'mode: human' || return 1
    need reference-removal "$1/$REF" '### Existing tests' 'reply' 'goalforge-decision\.sh' '--why'
}
check_removal_exceptions() { # two exceptions, and no third one beside them
    pin removal-exceptions "$1/$REF" '### Existing tests' <<'TXT' || return 1
There are exactly two exceptions. Both need a human: the agent that removes a test cannot approve it.

1. **A human approved the record of this removal before the build.** The record stands in the ratified spec, or in the
plan of the package in the commit of its last move to `ready`, and the row of that move in the transition ledger
says `mode: human`. A plan that moved with mode `room` or `auto` was read by no human and approves nothing.

2. **A later reply of the human names the test.** It counts only as the row that `goalforge-decision.sh` wrote to
`trace-events.jsonl` with the reply quoted in `--why`.
TXT
    md gap "$1/$REF" '### Existing tests' 'exactly two exceptions' '^A record names' 2 \
        || { echo "removal-exceptions: $REF does not list two exceptions"; return 1; }
}
check_changed_test() { # same proof, or a new result that an approved text states
    local h='### Existing tests' f
    need changed-test "$1/$REF" "$h" 'Changing a test' 'checklist line' || return 1
    need changed-test "$1/$REF" "$h" '^- \(a\)' 'still proves' || return 1
    need changed-test "$1/$REF" "$h" '^- \(b\)' 'human approved' 'ratified spec' 'exactly' 'never .*output of the code' || return 1
    f="$1/agents/evaluation-expert.md"
    need changed-test "$f" '## Removed tests' 'new expected result' '[Qq]uote' 'approved text' 'output of the code' || return 1
    need changed-test "$1/agents/reviewer.md" '## Tests in the diff' 'new expected result' 'approved text' 'HIGH finding'
}
check_approval_time() { # a commit with a later row does not show when the text was written
    pin approval-time "$1/$REF" '### Existing tests' <<'TXT' || return 1
An approved text, for a record or for (b), is read in one commit: the first commit that holds the ledger row of the
last move of the package to `ready` (for the spec: of the feature from `spec` to `ready`). If it also holds a later row
of the same package, nobody knows when the text was written, and it does not count. Then only a later reply counts.
The ledger has one row per status move (`references/schema.md`). The orchestrator names file and commit, or the
decision row, to gates B and C; the goal judge opens it there.
TXT
    pin approval-time "$1/agents/evaluation-expert.md" '## Removed tests' <<<"$JUDGE_APPROVAL"
}
JUDGE_APPROVAL="$(cat <<'TXT'
2. **Check the approval in the transition ledger.** For a record in the plan of the package, take the
last row that moves the package to `ready`: it must have `mode: human`. For a record in `spec.md`,
take the last row that moves the feature from `spec` to `ready`, by the same rule. The commit must
be the first one that contains this row. If it also holds a later row of the same package (for the
spec: of the feature), the time of the record is not known and it does not count.
TXT
)" # two rules read this block
check_disputed_test() { # the implementer returns it, the orchestrator decides
    local f="$1/execute/references/brief.md" h='## A disputed test'
    need disputed-test "$1/$REF" '### Existing tests' 'thinks that a test is wrong' '`blocked`' 'behaviour text' || return 1
    need disputed-test "$1/agents/implementer.md" '## Tests' 'test is wrong' 'leave it as it is' '`blocked`' 'behaviour text' || return 1
    need disputed-test "$f" "$h" 'contradicts the text' 'test author' 'once' || return 1
    need disputed-test "$f" "$h" 'contradicts the text' 'older' 'existing tests' || return 1
    need disputed-test "$f" "$h" 'fits the text' 'implementer continues' || return 1
    need disputed-test "$f" "$h" 'text is wrong' 'second time' 'come-back: `goal-change`'
}
check_implementer_ban() { # the implementer removes no test on its own
    pin implementer-ban "$1/agents/implementer.md" '## Tests' <<'TXT'
- Do not delete, narrow, loosen or skip a test. The only exception is a removal
that a checklist line names and for which the brief gives the approved record
or the decision row with the human's later reply.
TXT
}
check_harden_record() { # a record in the plan needs the human door
    local f="$1/harden/references/harden-rules.md" h='## Checks and removed tests'
    need harden-record "$f" "$h" 'record' 'only after `--mode human`' 'human_required: "goal-change:' 'after the move to `ready` does not count'
}
check_respec_record() { # the proposal carries the record that the human ratifies
    need respec-record "$1/references/respec.md" '## Proposal' 'List the tests' 'record of each removal' 'proposed-spec\.md' 'ratification'
}
check_link() { # each file of the list points to the reference
    local f rc=0
    for f in "${LINKED[@]}"; do
        grep -qF '${CLAUDE_PLUGIN_ROOT}/references/test-design.md' "$1/$f" || { echo "link: $f has no link"; rc=1; }
    done
    return "$rc"
}
check_link_when() { # each link says when to read which section
    local f out rc=0
    for f in "${LINKED[@]}"; do
        out="$(md when "$1/$f" 'references/test-design\.md' '[Ss]ections? [1-8]' '\b([Bb]efore|[Ww]hen)\b')" \
            || { echo "link-when: $f: $out"; rc=1; }
    done
    return "$rc"
}
check_brief_behaviour() { # the worker gets the text of its behaviours
    local parts=('[Bb]ehaviou?rs?\b' 'given' 'when' 'then' 'oracle')
    need brief-behaviour "$1/execute/SKILL.md" '## 4' "${parts[@]}" || return 1
    need brief-behaviour "$1/execute/references/brief.md" '## What the brief carries' "${parts[@]}" || return 1
    need brief-behaviour "$1/execute/references/brief.md" '## What the brief carries' 'goal\.outcome' 'goal\.verification\.command'
}
check_author_step() { # production HIGH and CRITICAL: dispatch, session and batches
    need author-step "$1/execute/SKILL.md" '## 3' 'register: production' 'HIGH' 'CRITICAL' \
        'test author first, then the implementer' '[Ii]n (the|this) session dispatches the test author first' \
        '[Bb]atches get one test author [^.]*before the first batch'
}
check_author_brief() { # gets, does not get, may change
    local f="$1/execute/references/brief.md" h='## Brief of the test author'
    need author-brief "$f" "$h" 'Gets:' 'outcome' 'behaviour' 'interface' 'existing tests' || return 1
    need author-brief "$f" "$h" 'Does not get:' 'diff' 'conversation' || return 1
    need author-brief "$f" "$h" 'May change:' 'new tests'
}
check_author_verification() { # its tests must fail, for the right reason
    need author-verification "$1/execute/references/brief.md" '## Brief of the test author' '`Verification:`' 'instead' \
        'new tests' 'fails because the behaviour is missing' 'not because of an error in the test'
}
check_implementer_red() { # the return shows that each check failed first
    need implementer-red "$1/agents/implementer.md" '## Return contract' '^- `red`' 'behaviou?r' 'command' \
        'failing output' 'before the code' 'why there is none'
}
check_red_handed_on() { # return -> findings.md -> gate C brief
    need red-handed-on "$1/execute/references/brief.md" '## Failed runs' '`red`' 'findings\.md' '`## Red`' 'gate C' || return 1
    need red-handed-on "$1/execute/SKILL.md" '## 5' '`red`' 'findings\.md' '`## Red`' || return 1
    need red-handed-on "$1/verify/SKILL.md" '## Gate C' '`red`' 'findings\.md' '`## Red`'
}
check_red_used() { # the judge compares the lines, or runs the check itself
    need red-used "$1/agents/evaluation-expert.md" '## Gate C rubric' '`red`' 'compare' 'missing' 'base commit' 'broken copy' \
        'yourself' 'stays green' 'BLOCK'
}
check_reviewer_removed() { # gate B reports a removed test
    pin reviewer-removed "$1/agents/reviewer.md" '## Tests in the diff' <<'TXT'
- Report each test that the diff deletes, narrows, loosens or skips as a HIGH finding, unless the
brief names the file and commit of its approved record, or the decision row with the human's
later reply. A reason in the diff, in a commit message or in the brief is no record.
TXT
}
check_judge_removed() { # gate C blocks one, and opens the record itself
    local f="$1/agents/evaluation-expert.md"
    pin judge-removed "$f" '## Gate C rubric' <<'TXT' || return 1
8. **Removed tests** — a test that the diff deletes, narrows, loosens or skips
is BLOCK, and so is a new expected result that no approved text states.
Only a human's approval lifts it, checked as §Removed tests says.
TXT
    pin judge-removed "$f" '## Removed tests' <<<"$JUDGE_APPROVAL" || return 1
    pin judge-removed "$f" '## Removed tests' <<'TXT'
1. **Open the record yourself**, in the commit that the brief names:
`git -C <plans root> show <commit>:<path>`. It must name this test and either the approved goal
text that dropped the behaviour, or the kept check and the bad input on which that check fails.
Check that this is true: the goal no longer has the behaviour, or the kept check does fail there.

3. **A later reply of the human** counts only as a `decision.recorded` row in `trace-events.jsonl`,
written by `goalforge-decision.sh`: its `why` quotes the reply, and the reply names the test.
Open that row too.

BLOCK when the record or the approved text is not there, the record does not name the test, the mode is
not `human`, or the commit fails step 2. A reason in the diff, in a commit message or in the brief is no record. Quote the record
and the ledger row, or the decision row, as evidence.
TXT
}
check_gate_record() { # the briefs of gates B and C say where the record is
    pin gate-record "$1/verify/SKILL.md" '## Gate B' <<'TXT'
- **Removed and changed tests:** before you write the briefs of gates B and C, read `${CLAUDE_PLUGIN_ROOT}/references/test-design.md` section 4.
List each test that the diff deletes, narrows, loosens, skips or gives a new expected result. For each one both briefs name the file and commit
that hold its record or approved text, or the row in `trace-events.jsonl` with the human's later reply, or say that there is none.
TXT
}
check_siblings() { # gate A runs only the commands of built siblings
    need siblings "$1/verify/SKILL.md" '## Gate A' 'sibling' '`implemented`' '`verified`' 'without `superseded_by:`'
}
RULES=(reference-limit reference-sections reference-removal removal-exceptions changed-test approval-time
       disputed-test implementer-ban harden-record respec-record link link-when brief-behaviour author-step
       author-brief author-verification implementer-red red-handed-on red-used reviewer-removed judge-removed
       gate-record siblings)

# ── the shipped package ─────────────────────────────────────────────────────
echo "[ shipped package ]"
for r in "${RULES[@]}"; do
    if out="$("check_${r//-/_}" "$PKG" 2>&1)"; then ok "$r"; else bad "$out"; fi
done

# ── bad copies ──────────────────────────────────────────────────────────────
red() { # <label> <expected rules, in the order of RULES> <file> <edit> args...
    local label="$1" want="$2" file="$3" root="$T/copy" r out got=""; shift 3
    rm -rf "$root"; mkdir -p "$root"
    for r in "$REF" "${LINKED[@]}"; do
        mkdir -p "$root/$(dirname "$r")"
        cp "$PKG/$r" "$root/$r" 2>/dev/null || { bad "known-bad: $label ($r is missing)"; return; }
    done
    out="$("$1" "$root/$file" "${@:2}" 2>&1)" || { bad "known-bad: $label (the edit failed: $out)"; return; }
    cmp -s "$PKG/$file" "$root/$file" && { bad "known-bad: $label (the edit changed nothing)"; return; }
    for r in "${RULES[@]}"; do
        out="$("check_${r//-/_}" "$root" 2>&1)" && continue
        [[ "$out" == "$r: "* ]] || got+=" (no name printed for $r)"
        got+=" $r"
    done
    if [[ "${got# }" == "$want" ]]; then ok "known-bad: $label -> $want"
    else bad "known-bad: $label (want: $want; failed:${got:- none})"; fi
}
pad() { while [[ "$(wc -l < "$1")" -le 150 ]]; do echo >> "$1"; done; }
edit() { md "$2" "$1" "${@:3}"; }

echo "[ bad copies ]"
red 'the reference has 151 lines' reference-limit "$REF" pad
red 'the reference without its section on retiring' reference-sections "$REF" edit drop '## 6.'
red 'the reference allows a removal with a reason' reference-removal "$REF" edit put '### Existing tests' 4 \
    'A test may be deleted, narrowed, loosened or skipped when the diff gives a good reason.'
red 'spec without the pointer' 'link link-when' spec/SKILL.md edit cut '### Step 2b' 5
red 'a bare link' link-when harden/references/harden-rules.md edit put '## Checks and removed tests' 1 \
    'See `${CLAUDE_PLUGIN_ROOT}/references/test-design.md`.'
red 'a worker brief with ids only' brief-behaviour execute/SKILL.md edit cut '## 4' 7
red 'brief.md without the behaviour item' brief-behaviour execute/references/brief.md edit cut '## What the brief carries' 3
red 'the test author step in another section' author-step execute/SKILL.md edit move '## 3' 3
red 'a session and batches without a test author' author-step execute/SKILL.md edit put '## 3' 3 \
    '- **Test author.** For `register: production` with `severity: HIGH` or `CRITICAL`, a dispatch sends the test author first, then the implementer. A build in this session needs none. Batches need none before the first batch.'
red 'no brief for the test author' 'author-brief author-verification' execute/references/brief.md edit drop '## Brief of the test author'
red 'a test author who sees the code' author-brief execute/references/brief.md edit put '## Brief of the test author' 3 \
    '- **Does not get:** nothing is held back.'
red 'an implementer return without the red lines' implementer-red agents/implementer.md edit cut '## Return contract' 5
red 'red lines that are not handed on' red-handed-on execute/references/brief.md edit cut '## Failed runs' 1
red 'gate C without the red lines' red-handed-on verify/SKILL.md edit cut '## Gate C' 1
red 'a reviewer without the rule' reviewer-removed agents/reviewer.md edit cut '## Tests in the diff' 2
red 'a judge whose rubric has no item for removed tests' judge-removed agents/evaluation-expert.md edit cut '## Gate C rubric' 9
red 'a judge who accepts any move to ready' 'approval-time judge-removed' agents/evaluation-expert.md edit put '## Removed tests' 3 \
    '2. **Check the approval.** A record in the plan of the package is approved once the ledger shows a move to `ready`.'
red 'gate briefs that only list the removed tests' gate-record verify/SKILL.md edit put '## Gate B' 2 \
    '- **Removed tests:** before you write the briefs of gates B and C, read `${CLAUDE_PLUGIN_ROOT}/references/test-design.md` section 4. They list each test that the diff removes.'
red 'the rule on removed tests stands in another section' gate-record verify/SKILL.md edit move '## Gate B' 2
red 'gate A runs the command of every sibling' siblings verify/SKILL.md edit put '## Gate A' 5 \
    '3. The own `goal.verification.command`, then the command of every sibling, also when it is not `implemented` or `verified`.'
red 'a third exception' removal-exceptions "$REF" edit add '### Existing tests' 7 \
    '3. **The lead of the package agrees.** A line in the plan says so.'
red 'a third exception as a bullet' removal-exceptions "$REF" edit add '### Existing tests' 5 \
    '- Tests that take too long may go as well.'
red 'a test may follow the code' changed-test "$REF" edit put '### Existing tests' 3 \
    '- (b) The code now gives a new expected result, and the test demands exactly that.'
red 'a judge who accepts a new result with a reason' changed-test agents/evaluation-expert.md edit put '## Removed tests' 5 \
    '4. **A new expected result** is in order when the diff explains it.'
red 'a reviewer who lets a new result pass' changed-test agents/reviewer.md edit cut '## Tests in the diff' 3
red 'the reference takes any commit with the row' approval-time "$REF" edit put '### Existing tests' 11 \
    'The approved text is the one in any commit that contains the row of the last move to `ready`.'
red 'a judge who takes the first commit whatever else it holds' 'approval-time judge-removed' agents/evaluation-expert.md edit put '## Removed tests' 3 \
    '2. **Check the approval in the transition ledger.** The last row that moves the package to `ready` must have `mode: human`, and the commit must be the first one that contains it.'
red 'an implementer who repairs the test' disputed-test agents/implementer.md edit put '## Tests' 5 \
    '- When you think that a test is wrong, correct it and say so in `notes`.'
red 'no limit for a disputed test' disputed-test execute/references/brief.md edit cut '## A disputed test' 5
red 'an implementer without the ban' implementer-ban agents/implementer.md edit cut '## Tests' 3
red 'a record that room can approve' harden-record harden/references/harden-rules.md edit put '## Checks and removed tests' 2 \
    'Such a record counts after every move to `ready`, whatever its mode.'
red 'a proposal without the records' respec-record references/respec.md edit put '## Proposal' 5 \
    'When the revision drops a behaviour, read `${CLAUDE_PLUGIN_ROOT}/references/test-design.md` section 6 before you write the proposal.'
# Every word of the rule is still there; one more sentence lets a removal through.
while IFS='|' read -r rules file heading n more; do
    red "$file, '$heading', block $n: $more" "$rules" "$file" edit add "$heading" "$n" "  $more"
done <<'MORE'
removal-exceptions|references/test-design.md|### Existing tests|5|A slow test may go as well.
removal-exceptions|references/test-design.md|### Existing tests|7|A test of old code needs no reply.
approval-time|references/test-design.md|### Existing tests|11|A commit of the same day counts too.
implementer-ban|agents/implementer.md|## Tests|3|A slow test may go without one.
reviewer-removed|agents/reviewer.md|## Tests in the diff|2|A slow test needs no record.
judge-removed|agents/evaluation-expert.md|## Removed tests|6|When the reason is good, PASS all the same.
gate-record|verify/SKILL.md|## Gate B|2|A slow test need not be listed.
MORE
red 'a test author whose command must pass' author-verification execute/references/brief.md edit cut '## Brief of the test author' 5
red 'a judge who does not read the red lines' red-used agents/evaluation-expert.md edit put '## Gate C rubric' 3 \
    '2. **Oracle integrity** — the `red` lines are present for each behaviour; a missing line is BLOCK.'

echo
echo "goalforge-test-design.test.sh: $PASS passed, $FAIL failed"
[[ "$FAIL" -eq 0 ]]
