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
if op == "drop":
    lines[start:end] = []
else:
    n = int(args[1])
    block = blocks(start + 1, end)[n - 1 if n > 0 else n]
    old = [lines[i] for i in block]
    lines[block[0]:block[-1] + 1] = [args[2]] if op == "put" else []
    if op == "move":
        lines += ["", "## Notes", ""] + old
open(path, "w", encoding="utf-8").write("\n".join(lines) + "\n")
PY
md() { python3 "$T/md.py" "$@"; }
need() { # <rule> <file> <heading> <regex>... : one block of the section carries all parts
    local rule="$1"; shift
    md has "$@" 2>/dev/null || { echo "$rule: ${1##*goalforge/} lacks the rule in section '$2'"; return 1; }
}

REF=references/test-design.md
LINKED=(spec/SKILL.md execute/SKILL.md execute/references/brief.md decompose/SKILL.md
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
check_link() { # each of the nine files points to the reference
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
        'test author first, then the implementer' '[Ii]n (the|this) session' '[Bb]atches.*before the first batch'
}
check_author_brief() { # gets, does not get, may change
    local f="$1/execute/references/brief.md" h='## Brief of the test author'
    need author-brief "$f" "$h" 'Gets:' 'outcome' 'behaviour' 'interface' 'existing tests' || return 1
    need author-brief "$f" "$h" 'Does not get:' 'diff' 'conversation' || return 1
    need author-brief "$f" "$h" 'May change:' 'new tests'
}
check_implementer_red() { # the return shows that each check failed first
    need implementer-red "$1/agents/implementer.md" '## Return contract' '^- `red`' 'behaviou?r' 'command' \
        'failing output' 'before the code' 'why there is none'
}
check_red_handed_on() { # return -> findings.md -> gate C brief
    need red-handed-on "$1/execute/references/brief.md" '## Failed runs' '`red`' 'findings\.md' 'gate C' || return 1
    need red-handed-on "$1/execute/SKILL.md" '## 5' '`red`' 'findings\.md' || return 1
    need red-handed-on "$1/verify/SKILL.md" '## Gate C' '`red`' 'findings\.md'
}
check_reviewer_removed() { # gate B reports a removed test
    need reviewer-removed "$1/agents/reviewer.md" '## Tests in the diff' 'delet' 'narrow' 'loosen' 'skip' 'HIGH finding' 'commit'
}
check_judge_removed() { # gate C blocks one, and opens the record itself
    local f="$1/agents/evaluation-expert.md" h='## Removed tests'
    need judge-removed "$f" '## Gate C rubric' 'delet' 'narrow' 'loosen' 'skip' 'BLOCK' || return 1
    need judge-removed "$f" "$h" '[Oo]pen' 'yourself' 'commit' || return 1
    need judge-removed "$f" "$h" 'ledger' 'ready' 'mode: human' || return 1
    need judge-removed "$f" "$h" 'trace-events\.jsonl' 'goalforge-decision\.sh' '`why`' || return 1
    need judge-removed "$f" "$h" 'BLOCK' 'not there' 'not `human`'
}
check_gate_record() { # the briefs of gates B and C say where the record is
    need gate-record "$1/verify/SKILL.md" '## Gate B' 'gates B and C' '[Ee]ach' 'file and (the )?commit' 'trace-events\.jsonl'
}
check_siblings() { # gate A runs only the commands of built siblings
    need siblings "$1/verify/SKILL.md" '## Gate A' 'sibling' '`implemented`' '`verified`' 'without `superseded_by:`'
}
RULES=(reference-limit reference-sections reference-removal link link-when brief-behaviour author-step
       author-brief implementer-red red-handed-on reviewer-removed judge-removed gate-record siblings)

# ── the shipped package ─────────────────────────────────────────────────────
echo "[ shipped package ]"
for r in "${RULES[@]}"; do
    if out="$("check_${r//-/_}" "$PKG" 2>&1)"; then ok "$r"; else bad "$out"; fi
done

# ── bad copies ──────────────────────────────────────────────────────────────
red() { # <label> <expected rules, in the order of RULES> <file> <edit> args...
    local label="$1" want="$2" file="$3" root="$T/copy" r out got=""; shift 3
    rm -rf "$root"; mkdir -p "$root"
    for r in "$REF" verify/SKILL.md "${LINKED[@]}"; do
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
red 'the reference allows a removal with a reason' reference-removal "$REF" edit put '### Existing tests' 2 \
    'A test may be deleted, narrowed, loosened or skipped when the diff gives a good reason.'
red 'spec without the pointer' 'link link-when' spec/SKILL.md edit cut '### Step 2b' 5
red 'a bare link' link-when harden/references/harden-rules.md edit put '## Checks and removed tests' 1 \
    'See `${CLAUDE_PLUGIN_ROOT}/references/test-design.md`.'
red 'a worker brief with ids only' brief-behaviour execute/SKILL.md edit cut '## 4' 7
red 'brief.md without the behaviour item' brief-behaviour execute/references/brief.md edit cut '## What the brief carries' 3
red 'the test author step in another section' author-step execute/SKILL.md edit move '## 3' 3
red 'no brief for the test author' author-brief execute/references/brief.md edit drop '## Brief of the test author'
red 'a test author who sees the code' author-brief execute/references/brief.md edit put '## Brief of the test author' 3 \
    '- **Does not get:** nothing is held back.'
red 'an implementer return without the red lines' implementer-red agents/implementer.md edit cut '## Return contract' 5
red 'red lines that are not handed on' red-handed-on execute/references/brief.md edit cut '## Failed runs' 1
red 'gate C without the red lines' red-handed-on verify/SKILL.md edit cut '## Gate C' 1
red 'a reviewer without the rule' reviewer-removed agents/reviewer.md edit cut '## Tests in the diff' 2
red 'a judge whose rubric has no item for removed tests' judge-removed agents/evaluation-expert.md edit cut '## Gate C rubric' 9
red 'a judge who accepts any move to ready' judge-removed agents/evaluation-expert.md edit put '## Removed tests' 3 \
    '2. **Check the approval.** A record in the plan of the package is approved once the ledger shows a move to `ready`.'
red 'gate briefs that only list the removed tests' gate-record verify/SKILL.md edit put '## Gate B' 2 \
    '- **Removed tests:** the briefs of gates B and C list each test that the diff removes.'
red 'the rule on removed tests stands in another section' gate-record verify/SKILL.md edit move '## Gate B' 2
red 'gate A runs the command of every sibling' siblings verify/SKILL.md edit put '## Gate A' 5 \
    '3. The own `goal.verification.command`, then the command of every sibling, also when it is not `implemented` or `verified`.'

echo
echo "goalforge-test-design.test.sh: $PASS passed, $FAIL failed"
[[ "$FAIL" -eq 0 ]]
