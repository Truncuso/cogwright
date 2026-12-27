#!/usr/bin/env bash
# evals/run.sh — goalforge-execute checks
#
# Check types:
#   STATIC-CONTRACT: asserts SKILL.md declares the C1-C7 contract this slim
#                     skill now states (wp-01-slim-core: one build, one
#                     commit, ready -> executing -> implemented)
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

echo "=== goalforge-execute: contract checks ==="

check "skill name declared" "name: execute"
check "drives ready -> executing -> implemented" "\`ready → executing →"
check "verified is written only by goalforge-verify, never here" "written only by"
check "re-entry: already executing skips the transition, resumes at step 2" "Already \`executing\` ⇒ re-entry"
check "status advance goes through the single writer, never hand-edited" "never hand-edit \`status:\`"
check "register production: deterministic gate mandatory, tests from behaviors[]" "\`goal.verification.behaviors[]\`, \`goal.verification.command\` must pass first"
check "register spike: spike code never merged, findings.md is the deliverable" "spike code is never merged"

# C5 — ownership decision
check "delegate when it pays: the session builds the WP itself, or dispatches" "Build the WP in this session from the goal"
check "a dispatch goes to one owner, when that pays" "**one owner** when that pays"
check "split only when owned_files > 8 or disjoint {files:} AND parallel: true" "more than 8 entries"
check "batches never commit — the one WP commit is execute's" "never commit**: the one WP commit is yours"
check "dispatch resolved via goalforge-pick-agent.py" "goalforge-pick-agent.py"
check "dispatch role is implement" "--role implement"
check "blast radius escalates the tier" "blast radius"
check "brief states model AND effort explicitly, not the agent default" "never the agent default"

# The WP brief
check "one brief per dispatch, written in-session, no brief/task files" "No brief files, no task files"
check "off-limits edit outside owned set is a BLOCKED return" "a needed edit outside the set is a BLOCKED"
check "premise-check: unmet premise is a first-class BLOCKED return" "Premise check"

# After each finished attempt
check "one gate A row per finished attempt, reason starting execute:" "\"gate\":\"A\",\"result\":\"pass|fail\",\"reason\":\"execute: <text>\""
check "a test-first red run and a worker's inner runs get no row" "own inner runs, get no row"
check "goalforge-stuck.sh runs after every fail row" "scripts/goalforge-stuck.sh\" <wp>   # after every fail row"
check "<wp-id> is defined as the WP directory name" "\`<wp-id>\` is the name of the WP directory"
check "stuck rule exit 3 is the stuck come-back" "exit 3 means stop (come-back: \`stuck\`)"
check "an approach switch is recorded before the next approach is built" "record an \`approach-switch\` with \`goalforge-decision.sh\` before you build the next"
check "choices and assumptions are recorded, not asked" "record a \`choice\` or an \`assumption\` the same way"
check "an open stuck keeps execute from starting" "scripts/goalforge-stuck.sh\" --open <wp>\` and start only on exit 0."
check "only an answer other than stop opens the WP again" "do not start before an answer other than \`stop\` is recorded (come-back: \`stuck\`"
check "the human's answer to a stuck come-back is recorded as step 5 of the procedure says" "Record the human's answer to a \`stuck\` as step 5 of that procedure says, and go on only when \`goalforge-stuck.sh --open\` exits 0."
check "a needed file outside owned_files is a goal-change, not a tier hop" "no edit, no stronger model; stop (come-back: \`goal-change\`)"
check "the token ceiling is a boundary come-back" "(default \`400000\`):** stop (come-back: \`boundary\`)"
check "strategy: human waits for the verdict as a done come-back" "wait for the verdict first (come-back: \`done\`)"
check "no human gate at execute entry" "There is no human gate"
check "the seven come-backs are cited" "references/come-backs.md"
check "SDD_WP_TOKEN_CEILING default 400000" "SDD_WP_TOKEN_CEILING\` (default \`400000\`)"
check "on stop, findings.md gets the reason and finding.recorded emits" "emit \`finding.recorded\`"
check "the come-back procedure also holds unattended" "SDD_AUTONOMY=unattended"

# Step 6 — deterministic eval, one commit
check "run goal.verification.command exactly as written, plus lint/typecheck" "exactly as written, plus"
check "lint and type check are part of the recorded gate A run" "repo lint and type check, and record the run as one gate A row"
check "exactly one conventional commit per WP" "make **exactly one** conventional"
check "commit emits commit.linked with its sha" "emit \`commit.linked\` with its sha"
check "advance to implemented, hand off to goalforge-verify" "hand off to \`goalforge-verify\`"

# Gotchas
check "verified is never written here — sole authority is goalforge-verify" "sole authority"
check "batches never commit: verify gate A checks diff paths subset owned_files" "diff paths ⊆ owned_files"

# Retired rules stay out of the skill. carries() is the one check: it runs on the
# skill, and on a sabotaged copy with the old text wrapped over two lines, where
# it must find it. A check that reads line by line fails that second run.
SAB="$(mktemp -d)"
trap 'rm -rf "$SAB"' EXIT
carries() { [[ "$(tr -s '[:space:]' ' ' <"$1")" == *"$2"* ]]; } # <file> <old text>
absent() {
  local desc="$1" old="$2"
  { cat "$SKILL_MD"; printf '%s\n  %s\n' "${old%% *}" "${old#* }"; } >"$SAB/skill.md"
  if carries "$SKILL_MD" "$old"; then
    echo "  FAIL [RETIRED]: $desc"; FAIL=$((FAIL+1))
  elif carries "$SAB/skill.md" "$old"; then
    echo "  PASS [RETIRED]: $desc"; PASS=$((PASS+1))
  else
    echo "  FAIL [RETIRED]: $desc (the sabotaged copy passes)"; FAIL=$((FAIL+1))
  fi
}
absent "no attempts counter of its own" "attempts >= 2"
absent "no mandatory single owner" "One agent owns the whole WP"
absent "not every answer to a stuck is an approach-switch" "Record the human's answer to a \`stuck\` as an \`approach-switch\`"
absent "no execute-entry gate render" "is a human gate (C7)"

LC="$(wc -l < "$SKILL_MD")"
if [ "$LC" -le 125 ]; then
  echo "  PASS [STATIC-CONTRACT]: SKILL.md <= 125 lines (got $LC)"; PASS=$((PASS+1))
else
  echo "  FAIL [STATIC-CONTRACT]: SKILL.md <= 125 lines (got $LC)"; FAIL=$((FAIL+1))
fi

echo ""
echo "Results: $PASS passed, $FAIL failed"
if [ "$FAIL" -gt 0 ]; then
  exit 1
fi
exit 0
