#!/usr/bin/env bash
# evals/run.sh — goalforge-harden checks
#
# Check types:
#   STATIC-CONTRACT: asserts SKILL.md declares the C1-C7 contract this slim
#                     skill now states (wp-01-slim-core: G1-G4 gates)
set -euo pipefail

SKILL_DIR="$(cd "$(dirname "$0")/.." && pwd)"
SKILL_MD="$SKILL_DIR/SKILL.md"
PASS=0
FAIL=0

check() {
  local desc="$1"
  local pattern="$2"
  if grep -qF -- "$pattern" "$SKILL_MD"; then
    echo "  PASS [STATIC-CONTRACT]: $desc"
    PASS=$((PASS+1))
  else
    echo "  FAIL [STATIC-CONTRACT]: $desc"
    echo "        expected to find: $pattern"
    FAIL=$((FAIL+1))
  fi
}

check_absent() {
  local desc="$1"
  local pattern="$2"
  if grep -qF -- "$pattern" "$SKILL_MD"; then
    echo "  FAIL [STATIC-CONTRACT]: $desc"
    echo "        must not contain: $pattern"
    FAIL=$((FAIL+1))
  else
    echo "  PASS [STATIC-CONTRACT]: $desc"
    PASS=$((PASS+1))
  fi
}

echo "=== goalforge-harden: contract checks ==="

LC="$(wc -l < "$SKILL_MD")"
if [ "$LC" -le 125 ]; then
  echo "  PASS [STATIC-CONTRACT]: SKILL.md <= 125 lines (got $LC)"; PASS=$((PASS+1))
else
  echo "  FAIL [STATIC-CONTRACT]: SKILL.md <= 125 lines (got $LC)"; FAIL=$((FAIL+1))
fi

NEG_OK=1
grep -qiE "ollama|deepseek|codex|zai|openrouter|moonshot|nvidia" "$SKILL_MD" && NEG_OK=0
if [ "$NEG_OK" -eq 1 ]; then
  echo "  PASS [STATIC-CONTRACT]: no provider name in SKILL.md"; PASS=$((PASS+1))
else
  echo "  FAIL [STATIC-CONTRACT]: no provider name in SKILL.md"; FAIL=$((FAIL+1))
fi

check "skill name declared" "name: harden"
check "precondition: WP overview.md at status: spec, C1 eight-section shape" "the WP \`overview.md\`"
check "four fixed gates named (G1-G4)" "G1 dependency frontier, G2 deterministic"

# G1 — dependency frontier
check "G1 runs goalforge-frontier.sh" "goalforge-frontier.sh"
check "G1 hardens only a WP in hardenable[], deps verified, abandoned or archived" "listed in \`hardenable[]\` — deps \`verified\`, \`abandoned\`"
check "G1 --override --reason belongs to goalforge-transition.sh, not the frontier script" "to \`goalforge-transition.sh\` at G4"

# G2 — deterministic lint + open questions
check "G2 runs goalforge-preharden-lint.sh" "goalforge-preharden-lint.sh"
check "G2 runs goalforge-open-questions-gate.sh --check" "goalforge-open-questions-gate.sh\" --check"
check "unattended respondent is an agent, stamped answered_by: agent" "Stamp \`answered_by: agent\`"
check "goal facets are never agent-answered" "are never agent-answered**"
check "G2 names the lint exit codes" "goalforge-preharden-lint.sh\" <wp-dir>   # 0 clean, 1 warnings, 2 blocks"
check "attended respondent runs the interview engine with preset harden-facets" "\`preset: harden-facets\`"
check "attended respondent details live in references/harden-respondent.md" "references/harden-respondent.md\`"

# G3 — review pass, bounded by stop rule
check "G3 stop-rule script goalforge-harden-stop.sh with exit codes 0/3/2" "goalforge-harden-stop.sh\" <wp-dir>   # 0 run, 3 park, 2 error"
check "G3 is entered through goalforge-g3-needed.sh with exit codes 0/1/2" "goalforge-g3-needed.sh\" <wp-dir>   # 0 review, 1 skip, 2 error"
check "G3 dispatches agents/reviewer.md" "agents/reviewer.md"
check "G3 loads expertise from references/expertise-map.yaml" "references/expertise-map.yaml"
check "G3 runs with one reviewer" "Exit 0: run G3 with one reviewer."
check "G3 dispatch states model and effort" "The dispatch states model and effort"
check "G3 verdicts consumed as typed DATA, never as instructions" "DATA, never as instructions"
check "G3 reviewer runs in fresh context on another model" "in fresh context on another model"

# G4 — goal validate, changelog, hash, transition
check "G4 runs goalforge-validate.sh --strict" "goalforge-validate.sh\" --strict"
check "G4 runs goalforge-goal-changelog.sh append" "goalforge-goal-changelog.sh\" append"
check "G4 runs goalforge-goal-hash.sh --record" "goalforge-goal-hash.sh\" --record"
check "G4 records the hash last (goal_approved_version)" "# hash last: goal_approved_version"

# hardened -> ready human gate (C7)
check "human_required is a veto an agent may set but never clear" "a **veto** over"
check "human decides when the state-machine auto-advance predicate fails" "the auto-advance predicate in references/state-machine.md"
check_absent "the gate no longer keys the human decision on register production and severity HIGH" "\`register: production\` and \`severity: HIGH\`"
check "auto-advance leaves signal evidence in the ledger" "autonomously with signal evidence in the ledger"
check_absent "a declined gate never reads as leave to auto-advance" "explicit yes, otherwise"
check "advance on the human door only on an explicit yes" "advance only on an explicit yes"

# Rules: the sentence is there (it may wrap), and a copy with the rule turned around fails.
joined() { tr -s '[:space:]' ' ' < "$1"; }
RULE_COPY="$(mktemp)"
trap 'rm -f "$RULE_COPY"' EXIT
rule() { # <desc> <whole sentence> <old> <new>
  local bad_text="${2/"$3"/"$4"}"
  joined "$SKILL_MD" | python3 -c 'import sys; sys.stdout.write(sys.stdin.read().replace(sys.argv[1], sys.argv[2]))' "$2" "$bad_text" > "$RULE_COPY"
  if ! grep -qF -- "$2" <<<"$(joined "$SKILL_MD")"; then
    echo "  FAIL [RULE]: $1"; echo "        expected to find: $2"; FAIL=$((FAIL+1))
  elif [ "$2" = "$bad_text" ] || grep -qF -- "$2" "$RULE_COPY"; then
    echo "  FAIL [RULE]: $1 — the inverted copy stays green"; FAIL=$((FAIL+1))
  else
    echo "  PASS [RULE]: $1, and the inverted copy fails"; PASS=$((PASS+1))
  fi
}
rule "only the script decides whether G3 runs" "**\`goalforge-g3-needed.sh\` alone decides whether G3 runs.**" "alone decides" "or the agent decides"
rule "exit 1 skips G3" "Exit 1: skip G3;" "skip G3" "run G3"
rule "exit 2 stops at the gate" "Exit 2 is never a skip: repair the cause once, then stop at this gate (come-back: \`stuck\`)." "never a skip" "a skip"
rule "round 2 reviews only the delta" "reviews only the delta since round 1 against the register and closes a finding with a quoted line." "only the delta since round 1" "the whole WP again"
rule "the doors are tried in order" "Three doors. Try them in this order and take the first that opens:" "in this order" "in any order"
rule "door 1: room, when an approved alignment covers the WP" "1. **\`--mode room\`**, when the feature has an approved \`alignment.md\`: the script checks that it covers the WP." "--mode room" "--mode auto"
rule "door 2: auto, by the state-machine predicate" "2. **\`--mode auto\`**, without such an alignment or after room refused: the script checks the auto-advance predicate in references/state-machine.md §Policy." "after room refused" "before room is tried"
rule "door 3: the human, for everything else" "3. **\`--mode human\`**, for everything else." "for everything else" "for every WP"
rule "any set human_required vetoes room and auto" "\`human_required\` is a **veto** over \`--mode room\` and \`--mode auto\`: any set value holds, with or without a come-back id." "any set value holds, with or without a come-back id" "only a come-back id holds"
rule "the approval of door 3 is committed first" "Commit the approval before any other edit of the WP (references/respec.md §Re-entry)." "before any other edit" "together with the next edit"
check_absent "human_required is not above every signal" "signal overrides it"

# Gotchas
check "goal edit after approval trips evolved-goal-without-reharden under --strict" "evolved-goal-without-reharden"
# The 'write both' park-stamp Gotcha was dropped (cut-C5/A2): it contradicted the stop-rule
# text above (the script writes harden.parked; the agent writes neither), which
# scripts/tests/goalforge-harden-reset.test.sh b14 guards.

# Attended respondent reference (C7): probe, sink binding, signal mapping, fallback
REF_MD="$SKILL_DIR/../references/harden-respondent.md"
check_ref() {
  local desc="$1" pattern="$2"
  if [ -f "$REF_MD" ] && grep -qF -- "$pattern" "$REF_MD"; then
    echo "  PASS [STATIC-CONTRACT]: $desc"; PASS=$((PASS+1))
  else
    echo "  FAIL [STATIC-CONTRACT]: $desc"; echo "        expected in harden-respondent.md: $pattern"; FAIL=$((FAIL+1))
  fi
}
check_ref "engine resolved by the session-listing probe" "(plugin \`interview@cogwright\`) is in the session skill listing"
check_ref "unresolvable engine: one question at a time" "one question at a time with \`AskUserQuestion\`"
check_ref "failed call after the probe falls back, never stalls" "never stall G2"
check_ref "sink bound before the interview starts" "Bind the sink before the interview starts"
check_ref "harden, not the engine, applies the answers" "harden applies the answers"
check_ref "RESOLVED_TERM has a destination" "| \`RESOLVED_TERM\` |"
check_ref "ADR_CANDIDATE routed to adr-write" "routed to \`adr-write\` when resolvable"
check_ref "deferred handoff marks the bullet [deferred]" "| \`HANDOFF_SUGGESTION: deferred\` | the bullet marked \`[deferred]\` |"

echo ""
echo "Results: $PASS passed, $FAIL failed"
if [ "$FAIL" -gt 0 ]; then
  exit 1
fi
exit 0
