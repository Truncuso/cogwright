#!/usr/bin/env bash
# evals/run.sh — goalforge-capture static-contract checks
# All checks are static-contract (skill transforms markdown via model;
# behavioral output cannot be asserted without a model call).
set -euo pipefail

SKILL_DIR="$(cd "$(dirname "$0")/.." && pwd)"
SKILL_MD="$SKILL_DIR/SKILL.md"
PASS=0
FAIL=0

check() {
  local desc="$1"
  local pattern="$2"
  if grep -qF "$pattern" "$SKILL_MD"; then
    echo "  PASS: $desc"
    PASS=$((PASS+1))
  else
    echo "  FAIL: $desc"
    echo "        expected to find: $pattern"
    FAIL=$((FAIL+1))
  fi
}

# strict <desc> <literal> <sed edit>: the check on whitespace-joined text, so the
# rule may wrap. The edit breaks the rule and leaves its loose words; the same
# check must then fail.
STRICT="$(mktemp -d)"
trap 'rm -rf "$STRICT"' EXIT
strict() {
  tr -s '[:space:]' ' ' < "$SKILL_MD" > "$STRICT/good.md"
  sed "$3" "$SKILL_MD" | tr -s '[:space:]' ' ' > "$STRICT/bad.md"
  SKILL_MD="$STRICT/good.md" check "$1" "$2"
  case "$(SKILL_MD="$STRICT/bad.md" check "$1" "$2")" in
    *"  FAIL: "*) echo "  PASS: known-bad: $1"; PASS=$((PASS+1)) ;;
    *) echo "  FAIL: known-bad: $1 (the check stayed green)"; FAIL=$((FAIL+1)) ;;
  esac
}

# Ordering-aware check: assert $2 (first) appears on an earlier line than $3
# (second) in SKILL.md — a bare substring match cannot catch a step landing in
# the wrong order. Fails if either pattern is missing.
check_order() {
  local desc="$1"
  local first="$2"
  local second="$3"
  local ln_first ln_second
  ln_first=$(grep -m1 -nF "$first" "$SKILL_MD" | cut -d: -f1)
  ln_second=$(grep -m1 -nF "$second" "$SKILL_MD" | cut -d: -f1)
  if [ -n "$ln_first" ] && [ -n "$ln_second" ] && [ "$ln_first" -lt "$ln_second" ]; then
    echo "  PASS: $desc"
    PASS=$((PASS+1))
  else
    echo "  FAIL: $desc (first@${ln_first:-none} must precede second@${ln_second:-none})"
    FAIL=$((FAIL+1))
  fi
}

# Absence check: $2 must NOT appear in SKILL.md (a retired claim stays retired).
check_absent() {
  local desc="$1"
  local pattern="$2"
  if grep -qF "$pattern" "$SKILL_MD"; then
    echo "  FAIL: $desc"
    echo "        must not contain: $pattern"
    FAIL=$((FAIL+1))
  else
    echo "  PASS: $desc"
    PASS=$((PASS+1))
  fi
}

# Regex-aware check: the archived-collision guard is prose whose exact wording is
# not pinned by the contract — assert its load-bearing tokens, not a sentence.
check_re() {
  local desc="$1"
  local pattern="$2"
  if grep -qE "$pattern" "$SKILL_MD"; then
    echo "  PASS: $desc"
    PASS=$((PASS+1))
  else
    echo "  FAIL: $desc"
    echo "        expected to match: $pattern"
    FAIL=$((FAIL+1))
  fi
}

echo "=== goalforge-capture: static-contract checks ==="

# Identity
check "skill name declared" "name: capture"

# Output contract
check "overview.md output declared" "plans/<feature>/overview.md"
check "overview.md is the whole output contract (no todo.md rollup)" "Write only \`overview.md\`"
check "overview.md initial status is draft" "status: draft"
check "feature-overview template referenced" "feature-overview.md"

# Template marker
check "template marker present" "<!-- Template: feature-overview v4 (frontmatter-first, flat layout) -->"

# Idempotency
check "idempotency: folder present + overview present = update in place" "Folder present, \`overview.md\` present"

# Idempotency — archived-collision branch. A slug absent from the ACTIVE root may
# still exist ARCHIVED; stamping a fresh `status: draft` then yields two nodes for
# one slug (okf-substrate duplicate stub, 2026-08-03).
check_re "idempotency probes plans/_archived/ for the slug" "_archived/(<feature>|<slug>)/"
check_re "idempotency probes ideas/_archived/<slug>.md" "ideas/_archived/(<feature>|<slug>)\\.md"
check_re "archived collision HALTs instead of stamping a fresh draft" "HALT"
check_re "archived collision presents restore vs new slug" "[Rr]estore"

# FIXTURE: the tree shape Step 2 must probe (slug absent live, present archived)
FIX="$SKILL_DIR/evals/fixtures/plans-archived-collision"
for f in "$FIX/_archived/okf-substrate/overview.md" \
         "$FIX/ideas/_archived/okf-substrate.md" \
         "$FIX/live-feature/overview.md"; do
  if [ -f "$f" ]; then
    echo "  PASS: fixture present: ${f#"$FIX/"}"
    PASS=$((PASS+1))
  else
    echo "  FAIL: fixture missing: $f"
    FAIL=$((FAIL+1))
  fi
done
if [ ! -e "$FIX/okf-substrate" ] && [ -d "$FIX/_archived/okf-substrate" ]; then
  echo "  PASS: fixture pins the defect shape (slug absent live, present archived)"
  PASS=$((PASS+1))
else
  echo "  FAIL: fixture must carry okf-substrate ONLY under _archived/"
  FAIL=$((FAIL+1))
fi

# Guardrails
strict "never create WP folders guardrail" "**Never** create WP folders or \`spec.md\`" \
  '/\*\*Never\*\* create WP folders/d'
strict "stage_updated not applicable to feature overview" "\`stage_updated:\` is not applicable to feature \`overview.md\`" \
  's/is not applicable to feature/is required in feature/'

# Slugification
check "slugification example documented" "user-auth-revamp"

# Route classification (Step 4c) + fast path
check "route classifier invoked (goalforge-route.sh)" "goalforge-route.sh"
strict "route is never written to the frontmatter" "**Never** write \`route:\` to frontmatter" \
  's/\*\*Never\*\* write `route:`/**Always** write `route:`/'
strict "borderline verdict confirms with the human" \
  "**\`confidence: borderline\`** (weak/keyword-only or unclassifiable) — confirm with the human via" \
  's/unclassifiable) — confirm$/unclassifiable) — go on, do not check/'
check "fast-path runbook present" "Fast path"
check "fast path delegates WP authoring to add-wp" "Add-WP mode"
check "fast path never skips verification" "never skips verification"
check "fast path records goal hash (reconciles wp-01 ready-gate)" "goalforge-goal-hash.sh\" --record"
check_order "fast path records goal hash BEFORE spec->ready --mode auto" \
  "goalforge-goal-hash.sh\" --record" "goalforge-transition.sh\" <wp> ready"
check "fast path advance: exit 2 refusal leaves the WP at spec" "failed one with exit 2, leaving the WP at \`spec\`"
check "fast path escalates an exit 2 to full harden" "an exit 2 from the advance"
check_absent "fast path no longer calls spec->ready a non-human-gated edge" "non-human-gated edge"

# Route classifier self-test (deterministic regression)
if bash "$SKILL_DIR/../scripts/goalforge-route.sh" --self-test >/dev/null 2>&1; then
  echo "  PASS: goalforge-route.sh --self-test green"
  PASS=$((PASS+1))
else
  echo "  FAIL: goalforge-route.sh --self-test failed"
  FAIL=$((FAIL+1))
fi

echo ""
echo "Results: $PASS passed, $FAIL failed"
if [ "$FAIL" -gt 0 ]; then
  exit 1
fi
exit 0
