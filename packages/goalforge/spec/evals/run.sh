#!/usr/bin/env bash
# evals/run.sh — goalforge-spec static-contract checks
# All checks are static-contract (design pass + spec writing requires model).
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

echo "=== goalforge-spec: static-contract checks ==="

# Identity
check "skill name declared" "name: spec"

# Input contract
check "input is overview.md with status draft" "status: draft"

# Output contract
check "spec.md output declared" "plans/<feature>/spec.md"
check "spec.md template is feature-spec.md" "feature-spec.md"
check "overview.md status advances to ready" "status: ready"

# Human gate
check "human-gated transition documented" "human-gated"
check "spec → ready single spec-approval gate documented" "spec → ready is the single human-gated spec-approval transition"
# Negative: the retired gate claims must not reappear (ground truth:
# state-machine.md human-gates spec→ready only; draft→spec is the ungated
# proposal edge and no draft→ready row exists)
RETIRED=0
for claim in '(the feature gate) is one of two human-gated' 'draft → ready' 'draft -> ready' 'draft → spec` is one of two human-gated'; do
  if grep -qF -- "$claim" "$SKILL_MD"; then
    echo "  FAIL: retired human-gate claim present: $claim"
    RETIRED=1
  fi
done
if [ "$RETIRED" -eq 0 ]; then
  echo "  PASS: retired human-gate claims absent"
  PASS=$((PASS+1))
else
  FAIL=$((FAIL+1))
fi
check "skill must present the proposal before ratifying" "present the proposal to the user"

# Template marker
check "feature-spec template marker documented" "<!-- Template: feature-spec v4 (frontmatter-first, flat layout) -->"

# Guardrails (no WP files)
NO_WPS="**Never** create WP folders or task files"
check "no WP creation guardrail" "$NO_WPS"
BAD_MD="$(mktemp)"; grep -vF -- "$NO_WPS" "$SKILL_MD" > "$BAD_MD"  # its other Never lines stay
case "$(SKILL_MD="$BAD_MD" check "no WP creation guardrail" "$NO_WPS")" in
  *"  FAIL: "*) echo "  PASS: known-bad: no WP creation guardrail"; PASS=$((PASS+1)) ;;
  *) echo "  FAIL: known-bad: no WP creation guardrail (the check stayed green)"; FAIL=$((FAIL+1)) ;;
esac
rm -f "$BAD_MD"

# Fixture existence
FIXTURE="$SKILL_DIR/evals/fixtures/overview.md"
if [ -f "$FIXTURE" ]; then
  echo "  PASS: fixture overview.md exists"
  PASS=$((PASS+1))
  # Verify fixture has required frontmatter
  if grep -q "status: draft" "$FIXTURE"; then
    echo "  PASS: fixture has status: draft"
    PASS=$((PASS+1))
  else
    echo "  FAIL: fixture missing status: draft"
    FAIL=$((FAIL+1))
  fi
else
  echo "  FAIL: fixture overview.md missing"
  FAIL=$((FAIL+1))
fi


# ── BEHAVIORAL (via validator): the frontmatter goalforge-spec writes is legal
# The fixture checks above only assert that the fixture CONTAINS `status:
# draft`. They cannot tell a schema-valid feature overview from a malformed
# one. These runs execute goalforge-validate.sh — the schema oracle — over the
# green fixture and over a deliberately broken copy carrying a non-enum status.
VALIDATE="$(cd "$SKILL_DIR/.." && pwd)/scripts/goalforge-validate.sh"
BAD_FIXTURE="$SKILL_DIR/evals/fixtures/invalid-status"

SPEC_TMP="$(mktemp -d)"
cp "$FIXTURE" "$SPEC_TMP/overview.md"
if bash "$VALIDATE" --strict "$SPEC_TMP" >/dev/null 2>&1; then
  echo "  PASS: draft fixture validates clean against the schema"
  PASS=$((PASS+1))
else
  echo "  FAIL: draft fixture should validate clean against the schema"
  bash "$VALIDATE" --strict "$SPEC_TMP" 2>&1 | sed 's/^/        /' || true
  FAIL=$((FAIL+1))
fi
rm -rf "$SPEC_TMP"

if [ -f "$BAD_FIXTURE/overview.md" ]; then
  echo "  PASS: invalid-status fixture exists"
  PASS=$((PASS+1))
else
  echo "  FAIL: invalid-status fixture missing: $BAD_FIXTURE/overview.md"
  FAIL=$((FAIL+1))
fi
if bash "$VALIDATE" --strict "$BAD_FIXTURE" >/dev/null 2>&1; then
  echo "  FAIL: a non-enum status must be rejected (validator must exit non-zero)"
  FAIL=$((FAIL+1))
else
  echo "  PASS: a non-enum status is rejected by the validator"
  PASS=$((PASS+1))
fi

# ── wp-04 b2/b3: spec.md carries no status ─────────────────────────────────
# The feature overview.md is the only status carrier. pin_spec_no_status reads
# the template FRONTMATTER (between the first two ---) for ^status: and
# SKILL.md for the literals that wrote or named spec.md's own status; a
# repo-wide negative pin finds none of those literals in the package outside
# evals/fixtures (the respec known-bad snapshots keep them by design) and
# outside this file. Each pin passes on the shipped files and must fail on a
# sabotage copy under mktemp.
PKG_DIR="$(cd "$SKILL_DIR/.." && pwd)"
SPEC_TEMPLATE="$PKG_DIR/references/templates/feature-spec.md"
SCHEMA_MD="$PKG_DIR/references/schema.md"
SELF="$SKILL_DIR/evals/run.sh"
SPEC_STATUS_LITS=(
  'spec.md carries its own `status: spec`'
  '`spec.md` carries its own `status: spec`'
  "spec.md's own \`status: spec\`"
  '(status: spec; first spec)'
)
SCHEMA_SENTENCE='The feature `overview.md` is the only status carrier; `spec.md` has no `status:` field.'

frontmatter_of() { awk 'NR==1 && /^---$/ {f=1; next} f && /^---$/ {exit} f' "$1"; }

# pin_absent <file> <grep-mode: -F|-E> <pattern> [label] — 0 when absent, else 1 + the hit
pin_absent() {
  if grep -q "$2" -- "$3" "$1"; then
    echo "        present in ${4:-$1}: $3"
    return 1
  fi
  return 0
}

pin_spec_no_status() { # $1 template $2 spec SKILL.md
  local fm rc=0 l
  fm="$(mktemp)"; frontmatter_of "$1" > "$fm"
  [ -s "$fm" ] || { echo "        no frontmatter read from $1"; rc=1; }
  pin_absent "$fm" -E '^status:' "$1 (frontmatter)" || rc=1
  rm -f "$fm"
  pin_absent "$2" -E '^  status: spec$' || rc=1
  for l in "${SPEC_STATUS_LITS[@]}"; do pin_absent "$2" -F "$l" || rc=1; done
  return "$rc"
}

pin_repo_no_spec_status() { # $1 package root
  local l hits rc=0
  for l in "${SPEC_STATUS_LITS[@]}"; do
    hits="$(grep -rlF -- "$l" "$1" 2>/dev/null | grep -v '/evals/fixtures/' | grep -vxF "$SELF" || true)"
    [ -z "$hits" ] || { echo "        $l found in: $hits"; rc=1; }
  done
  return "$rc"
}

pin_schema_status_carrier() { # $1 schema.md
  grep -qF -- "$SCHEMA_SENTENCE" "$1" || { echo "        $1 lacks: $SCHEMA_SENTENCE"; return 1; }
}

expect_pass() { # $1 desc, rest = command
  local d="$1"; shift
  if "$@"; then echo "  PASS: $d"; PASS=$((PASS+1)); else echo "  FAIL: $d"; FAIL=$((FAIL+1)); fi
}
expect_fail() { # $1 desc, rest = command (its diagnostics are the expected red)
  local d="$1"; shift
  if "$@" >/dev/null; then echo "  FAIL: $d (sabotage not caught)"; FAIL=$((FAIL+1)); else echo "  PASS: $d"; PASS=$((PASS+1)); fi
}

expect_pass "pin_spec_no_status: template and SKILL.md give spec.md no status" \
  pin_spec_no_status "$SPEC_TEMPLATE" "$SKILL_MD"
expect_pass "pin_repo_no_spec_status: no spec.md-status literal in the package" \
  pin_repo_no_spec_status "$PKG_DIR"
expect_pass "pin_schema_status_carrier: schema.md names overview.md the only status carrier" \
  pin_schema_status_carrier "$SCHEMA_MD"

SAB="$(mktemp -d)"
awk 'NR>1 && !d && /^---$/ {print "status: draft"; d=1} {print}' "$SPEC_TEMPLATE" > "$SAB/feature-spec.md"
cp "$SKILL_MD" "$SAB/SKILL.md"
printf '%s\n' "(spec.md carries its own \`status: spec\`; don't conflate the two.)" >> "$SAB/SKILL.md"
expect_fail "sabotage: template frontmatter re-gains status: draft" \
  pin_spec_no_status "$SAB/feature-spec.md" "$SKILL_MD"
expect_fail "sabotage: SKILL.md re-gains spec.md's own status literal" \
  pin_spec_no_status "$SPEC_TEMPLATE" "$SAB/SKILL.md"
mkdir -p "$SAB/pkg/references"; cp "$SAB/SKILL.md" "$SAB/pkg/references/x.md"
expect_fail "sabotage: a package file re-gains a spec.md-status literal" \
  pin_repo_no_spec_status "$SAB/pkg"
grep -vF -- "$SCHEMA_SENTENCE" "$SCHEMA_MD" > "$SAB/schema.md" || true
expect_fail "sabotage: schema.md loses the status-carrier sentence" \
  pin_schema_status_carrier "$SAB/schema.md"
rm -rf "$SAB"
echo ""
echo "Results: $PASS passed, $FAIL failed"
if [ "$FAIL" -gt 0 ]; then
  exit 1
fi
exit 0
