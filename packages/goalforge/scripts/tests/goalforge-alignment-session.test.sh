#!/usr/bin/env bash
# goalforge-alignment-session.test.sh — oracle for wp-08-alignment-session.
#
# Asserts the alignment-session wiring in the LIVE spec/SKILL.md, capture/SKILL.md
# and commands/spec.md, section by section. Every facet also builds a one-edit
# known-bad copy under a mktemp root (a needle stripped, a literal replaced, two
# lines swapped, a bash block injected); the same check must turn red on it. A
# facet whose known-bad copy still passes is a check that cannot fail and is
# reported as a FAIL. A check with several parts reads the live file once and
# has one known-bad copy per part.
#
# Sections are cut with awk (heading to the next heading, headings inside a
# fenced block ignored), the way goalforge-stage-wiring.test.sh scopes them.
# Fenced bash blocks use the bash_blocks idiom of evals/run.sh.
set -uo pipefail

SD="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PKG="$(cd "$SD/../.." && pwd)"
SPEC="$PKG/spec/SKILL.md"
CAPTURE="$PKG/capture/SKILL.md"
CMD="$PKG/commands/spec.md"

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

PASS=0; FAIL=0
ok()  { echo "  PASS: $1"; PASS=$((PASS+1)); }
bad() { echo "  FAIL: $1"; FAIL=$((FAIL+1)); }

for f in "$SPEC" "$CAPTURE" "$CMD"; do
    [[ -f "$f" ]] || { echo "  FAIL: missing ${f#"$PKG"/}"; echo "goalforge-alignment-session.test.sh: 0 passed, 1 failed"; exit 1; }
done

# sec <file> <heading prefix>: the lines after the matching heading up to the next
# heading of any level; "#" lines inside a fenced block are not headings.
sec() {
    awk -v h="$2" '
        /^ *```/ { if (inside) print; fence = !fence; next }
        !fence && /^#+ / { inside = (index($0, h) == 1); next }
        inside' "$1"
}
bash_blocks() { awk '/^ *```bash$/ {f=1; next} /^ *```$/ {f=0} f' ; }
flat() { tr '\n' ' ' | sed 's/  */ /g'; }
# para <needle>: the blank-line-delimited paragraph holding the needle (flattened)
para() { awk -v n="$1" 'BEGIN{RS=""} index($0, n) {gsub(/\n/, " "); print; exit}'; }

# mutators: print the file with ONE edit
m_sub()  { local c; c="$(cat "$3")"; printf '%s\n' "${c//"$1"/"$2"}"; }   # m_sub FROM TO FILE
m_strip() { grep -vF -- "$1" "$2"; }                                       # m_strip NEEDLE FILE
m_swap_approve() {   # put the line after the approve line in front of it
    awk '/goalforge-alignment\.sh" approve/ { held = $0; next }
         held != "" { print; print held; held = ""; next } { print }' "$1"
}
m_inject_unattended() {   # an approve call inside the unattended section
    awk '{ print } /^## Unattended mode/ {
        print ""; print "```bash"
        print "bash \"${CLAUDE_PLUGIN_ROOT}/scripts/goalforge-alignment.sh\" approve <feature-dir> --reply \"x\""
        print "```"; print "" }' "$1"
}

# facet <label> <check fn> <live file> <mutator and its args, file last>
#   the check must pass on the live file and fail on the mutated copy.
facet() {
    if "$2" "$3"; then ok "$1"; else bad "$1 — live file fails the check"; return; fi
    mutant "$@"
}
# mutant <the same arguments>: only the copy, for one more part of a check that
#   a facet has run on the live file. The copy must differ from the live file.
N=0
mutant() {
    local label="$1" check="$2" file="$3"; shift 3
    local copy="$TMP/bad-$((N+=1)).md"
    "$@" "$file" > "$copy" 2>/dev/null
    if cmp -s <(cat "$file"; echo) "$copy" || cmp -s "$file" "$copy"; then
        bad "$label — known-bad copy equals the live file (mutation is a no-op)"; return
    fi
    if "$check" "$copy"; then bad "$label — known-bad copy still passes (check cannot fail)"
    else ok "$label — known-bad copy turns red"; fi
}
# Mutators take the file as the LAST argument; wrap the ones whose file comes first.
sub()   { m_sub "$1" "$2" "$3"; }
strip() { m_strip "$1" "$2"; }

has() { grep -qF -- "$1" <<<"$2"; }   # has <needle> <text>

# ---- spec/SKILL.md: the alignment-session step (b1) -------------------------
S2A() { sec "$1" '### Step 2a'; }
S3()  { sec "$1" '### Step 3 '; }
S5()  { sec "$1" '### Step 5'; }
UNATT() { sec "$1" '## Unattended mode'; }

nonempty() { # nonempty <label> <text>
    if [[ -n "$2" ]]; then ok "section present: $1"; else bad "section present: $1 (every facet below is vacuous)"; fi
}
nonempty "spec Step 2a" "$(S2A "$SPEC")"
nonempty "spec Step 3" "$(S3 "$SPEC")"
nonempty "spec Step 5" "$(S5 "$SPEC")"
nonempty "spec Unattended mode" "$(UNATT "$SPEC")"
nonempty "commands/spec Routing" "$(sec "$CMD" '## Routing')"
nonempty "capture Step 3b" "$(sec "$CAPTURE" '#### Step 3b')"

echo
echo "spec/SKILL.md Step 2a — what the session writes (b1)"
c_template() { has '${CLAUDE_PLUGIN_ROOT}/references/templates/alignment.md' "$(S2A "$1")"; }
facet "alignment.md is written from the shipped template" c_template "$SPEC" sub 'templates/alignment.md' 'templates/other.md'

human_seg() { S2A "$1" | flat | sed 's/.*The human decides://; s/You write:.*//'; }
agent_seg() { S2A "$1" | flat | sed 's/.*You write://; s/Run the validator.*//'; }
for term in work_mode room.covers budget.level delivery Why 'What good looks like'; do
    c_human() { has "$term" "$(human_seg "$1")"; }
    facet "human asks: $term" c_human "$SPEC" sub "$term" 'zzz'
done
c_agent() { has 'budget.estimate' "$(agent_seg "$1")" && has 'budget.pace' "$(agent_seg "$1")" \
    && ! has 'budget.estimate' "$(human_seg "$1")" && ! has 'budget.pace' "$(human_seg "$1")"; }
facet "estimate and pace are agent-written, not asked" c_agent "$SPEC" \
    sub 'You write:' 'The human also decides:'

c_validate() { has 'goalforge-validate.sh' "$(S2A "$1" | bash_blocks)"; }
facet "the design pass runs goalforge-validate.sh in a bash block" c_validate "$SPEC" sub 'goalforge-validate.sh' 'zz-validate.sh'

c_respec_skip() { has 'A respec of a feature without `alignment.md` skips this step and keeps today' "$(S2A "$1" | flat)"; }
facet "a respec of a feature without alignment.md keeps today's path (Step 2a)" c_respec_skip "$SPEC" \
    sub 'skips this step and keeps today' 'runs this step and changes today'

echo
echo "spec/SKILL.md Step 3 — the gate (b1, b5)"
c_terms() { local t; t="$(S3 "$1" | flat)"; [[ "$t" == *"then the alignment terms"* && "${t%%then the alignment terms*}" == *"goal block first"* ]]; }
facet "changed[] carries the alignment terms after the goal block" c_terms "$SPEC" sub 'then the alignment terms' 'then the aligned terms'
mutant "changed[] still opens with the goal block" c_terms "$SPEC" \
    sub 'carries the goal block first' 'carries the alignment terms first, then the goal block'

c_widen() { local t; t="$(S3 "$1" | flat)"
    [[ "$t" == *'gains a value over the newest `alignment.approved` row'* ]] \
    && [[ "$t" == *'names each added value and requires the reply to quote it'* ]]; }
facet "a widening names each added value in the ask" c_widen "$SPEC" sub 'the gate ask names each added' 'the gate ask names nothing'
mutant "a widening names the newest alignment.approved row" c_widen "$SPEC" sub 'gains a value over the newest' 'gains a value over the oldest'

echo
echo "spec/SKILL.md Step 5 — approve before the transition (b1)"
gate_blocks() { { S3 "$1"; sec "$1" '### Step 4'; S5 "$1"; } | bash_blocks; }
c_order() { local b a t
    b="$(gate_blocks "$1")"
    a="$(printf '%s\n' "$b" | grep -n 'goalforge-alignment\.sh" approve' | head -1 | cut -d: -f1)"
    t="$(printf '%s\n' "$b" | grep -n 'goalforge-transition\.sh".* ready' | head -1 | cut -d: -f1)"
    [[ -n "$a" && -n "$t" && "$a" -lt "$t" ]]; }
facet "the approve line precedes the transition ... ready line" c_order "$SPEC" \
    sub 'bash "${CLAUDE_PLUGIN_ROOT}/scripts/goalforge-alignment.sh" approve <PLANS_ROOT>/<feature> --reply "$REPLY"' \
        'bash "${CLAUDE_PLUGIN_ROOT}/scripts/goalforge-transition.sh" <PLANS_ROOT>/<feature> ready'

c_chained() { grep -q 'approve.*&&.*goalforge-transition\.sh' < <(S5 "$1" | bash_blocks | tr '\n' ' '); }
facet "transition is chained on approve success (&&)" c_chained "$SPEC" \
    sub '&& bash "${CLAUDE_PLUGIN_ROOT}/scripts/goalforge-transition.sh" <PLANS_ROOT>/<feature> ready \
         --from spec' \
        $'\n  bash "${CLAUDE_PLUGIN_ROOT}/scripts/goalforge-transition.sh" <PLANS_ROOT>/<feature> ready \\\n         --from spec'

c_approve_before_apply() { grep -q 'approve.*&&.*RATIFIED.*&&.*goalforge-respec-apply\.sh' < <(sec "$1" '### Step 4' | bash_blocks | tr '\n' ' '); }
facet "approve before respec-apply on the revision path (Step 4)" c_approve_before_apply "$SPEC" \
    sub '&& { echo "ratified_by: human' $'\n  { echo "ratified_by: human'

c_stop() { has 'A non-zero exit from `approve` is a refusal: report it and stop at `spec`' "$(S5 "$1" | flat)"; }
facet "a non-zero approve stops at spec" c_stop "$SPEC" sub 'and stop at `spec`' 'and carry on'

# Every one of them: in an unquoted heredoc the shell expands the human's reply.
c_heredoc() { local b; b="$({ sec "$1" '### Step 4'; S5 "$1"; } | bash_blocks)"
    grep -qE "<<'[A-Z_]+'" <<<"$b" && ! grep -qE '<<-?[[:space:]]*[A-Za-z_]' <<<"$b"; }
m_unquote_last() { tac "$1" | sed "0,/<<'REPLY_EOF'/s//<<REPLY_EOF/" | tac; }
facet "the reply is read through a single-quoted heredoc" c_heredoc "$SPEC" m_unquote_last

c_reply_self_contained() {
    # Extract individual bash blocks, check each one that has $REPLY also has REPLY_EOF
    local text; text="$({ sec "$1" '### Step 4'; S5 "$1"; })"
    local in_bash=0 current_block="" fail=0
    while IFS= read -r line; do
        if [[ "$line" =~ ^[[:space:]]*\`\`\`bash$ ]]; then
            in_bash=1
            current_block=""
        elif [[ "$line" =~ ^[[:space:]]*\`\`\`$ ]] && [[ $in_bash -eq 1 ]]; then
            in_bash=0
            if [[ "$current_block" == *'$REPLY'* ]] && [[ "$current_block" != *'REPLY_EOF'* ]]; then
                fail=1
                break
            fi
        elif [[ $in_bash -eq 1 ]]; then
            current_block="$current_block$line"
        fi
    done <<<"$text"
    [[ $fail -eq 0 ]]
}
m_remove_first_reply_def() {
    # Remove just the REPLY= lines from the first Step 5 bash block, keeping the rest
    awk '
    {
        if (/### Step 5/) in_step5 = 1
        if (in_step5 && !found && /^  REPLY="\$\(cat/) {
            found = 1
            skip = 1
            next
        }
        if (skip && /^  REPLY_EOF$/) next
        if (skip && /^  \)$/) {
            skip = 0
            next
        }
        print
    }
    ' "$1"
}
facet "every bash block with \$REPLY also has REPLY_EOF" c_reply_self_contained "$SPEC" m_remove_first_reply_def

c_var_twice() { local b; b="$(S5 "$1" | bash_blocks)"
    has 'approve <PLANS_ROOT>/<feature> --reply "$REPLY"' "$b" \
    && has 'spec ratified: $REPLY' "$b"; }
facet "the same variable goes to approve --reply" c_var_twice "$SPEC" sub '--reply "$REPLY"' '--reply "typed again"'
mutant "the same variable goes to the transition --reason" c_var_twice "$SPEC" sub 'spec ratified: $REPLY' 'spec ratified: typed again'

c_when() { local t; t="$(S5 "$1" | flat)"
    [[ "$t" == *'only on a first spec or when'* ]] \
    && [[ "$t" == *'A respec of a feature without `alignment.md` keeps today'* ]]; }
facet "approve runs only on a first spec or when alignment.md exists" c_when "$SPEC" sub 'Run `approve` only on a first' 'Run `approve` always and also on a first'
mutant "a respec without alignment.md keeps today's path (Step 5)" c_when "$SPEC" sub '`alignment.md` keeps today' '`alignment.md` drops today'

echo
echo "spec/SKILL.md fallback paragraph (b2)"
FB() { S2A "$1" | para 'preset: alignment'; }
c_fb() { local p; p="$(FB "$1")"; [[ -n "$p" ]] || return 1
    local n; for n in 'preset: alignment' 'preset: spec-grill' 'unknown preset' 'same turn' \
        'without asking the human' 'one line' 'AskUserQuestion' 'skill listing' \
        'No fallback advances status'; do
        [[ "$p" == *"$n"* ]] || return 1; done; }
facet "one paragraph names: preset: spec-grill" c_fb "$SPEC" sub 'preset: spec-grill' 'zzz'
for n in 'unknown preset' 'same turn' 'without asking the human' 'one line' \
         'AskUserQuestion' 'skill listing' 'No fallback advances status'; do
    mutant "one paragraph names: $n" c_fb "$SPEC" sub "$n" 'zzz'
done
mutant "the fallback is ONE paragraph (a split turns red)" c_fb "$SPEC" sub 'If it is present, delegate' $'\n\nIf it is present, delegate'

c_preset_order() { local p; p="$(FB "$1" | flat)"
    local a; a="$(printf '%s\n' "$p" | grep -o 'preset: [a-z-]*' | head -2 | tr '\n' ' ')"
    [[ "$a" == "preset: alignment preset: spec-grill "* ]]; }
facet "preset order: alignment before spec-grill" c_preset_order "$SPEC" sub 'preset: alignment' 'preset: other-preset'

echo
echo "spec/SKILL.md ## Unattended mode (b3)"
c_unatt() { local t; t="$(UNATT "$1")"
    has 'it never runs `goalforge-alignment.sh approve`' "$(flat <<<"$t")" \
    && has 'the alignment-session step asks nothing: no interview, no AskUserQuestion' "$(flat <<<"$t")" \
    && ! has 'goalforge-alignment.sh' "$(bash_blocks <<<"$t")"; }
facet "unattended: it never runs approve" c_unatt "$SPEC" sub 'it never runs' 'it sometimes runs'
mutant "unattended: the step asks nothing" c_unatt "$SPEC" sub 'step asks nothing: no interview' 'step asks questions: an interview'
mutant "unattended: no bash block runs approve" c_unatt "$SPEC" m_inject_unattended

echo
echo "commands/spec.md and capture/SKILL.md (b4, b2)"
c_cmd() { local t; t="$(sec "$1" '## Routing' | flat)"
    [[ "$t" == *'one alignment session: no stop between them'* ]] \
    && [[ "$t" == *'preset: spec-grill'* ]]; }
facet "/spec routes capture -> spec as one session, no stop between" c_cmd "$CMD" sub 'no stop between' 'a stop between'
mutant "/spec names the spec-grill fallback" c_cmd "$CMD" sub 'preset: spec-grill' 'preset: other'
c_cap() { local t; t="$(sec "$1" '#### Step 3b' | flat)"
    [[ "$t" == *'preset: capture-intake'* && "$t" == *'folded into the alignment session'* ]]; }
facet "capture folds its intake grill into the alignment session" c_cap "$CAPTURE" sub 'folded into' 'kept apart from'

echo
echo "goalforge-alignment-session.test.sh: $PASS passed, $FAIL failed"
[[ "$FAIL" -eq 0 ]]
