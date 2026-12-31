#!/usr/bin/env bash
# goalforge-validate.test.sh — offline behavioral tests for the dependency
# readiness gates in goalforge-validate.sh (plus the matching frontier reading
# of the same fixture, so the two gates are asserted to agree).
#
# Drives the REAL goalforge-validate.sh / goalforge-frontier.sh over throwaway
# fixture trees (never the live plans root) and asserts on their ACTUAL emitted
# output — never on a restatement of their logic.
#
# Every "should be accepted" case asserts POSITIVELY (validator ran + reported
# zero errors + exited 0 under --strict). A bare grep for the ABSENCE of a
# diagnostic would also pass when the validator never ran at all, or when the
# diagnostic string is merely renamed — that is a tautological assertion.
#
# Cases:
#   ready-WP-with-archived-dep     A WP at `ready` whose depends_on target is at
#                                  `archived` must validate clean. `archived` is
#                                  the second WP terminal and is dep-satisfying
#                                  exactly as `verified`.
#   archived-dep-hardenable        The same fixture read through the frontier:
#                                  the `spec` WP depending on the `archived` WP
#                                  must appear in `hardenable[]`.
#   ready-WP-with-abandoned-dep    The same two readings for the third WP
#   abandoned-dep-hardenable       terminal, `abandoned`.
#   ready-WP-with-spec-dep         Negative control: the same WP with its dep at
#                                  `spec` MUST still raise the readiness ERROR
#                                  (the gate was widened, not removed).
#   task-dep-implemented-ok        Non-regression control on an UNCHANGED gate:
#                                  the TASK dep check keeps its own satisfied
#                                  set (READY_PLUS plus implemented/verified),
#                                  so a task at `in-progress` whose dep task is
#                                  `implemented` still validates clean. Green in
#                                  both trees by construction — it guards the
#                                  WP-level widening from leaking sideways, it
#                                  is not a red-before-green proof.
#   task-dep-pending-errors        Negative control for the TASK gate: a task at
#                                  `in-progress` whose dep task is `pending`
#                                  MUST still raise its task dep ERROR.
#   b12-*                          wp-04 b12: a WP dep at `implemented` is
#                                  satisfied (spec still errors); an
#                                  `implemented` WP with an evolved goal is
#                                  reported, an unchanged one is not.
#   plans-root-*                   wp-04 b11/b14: validate resolves through the
#                                  shared fail-closed resolver (sibling-repo
#                                  fixture; block + allow; --quiet one line).
#
# wp-01 T10: the commit-gate exemption cases (commit-exempt-accepted,
# commit-missing-still-errors, commit-exempt-empty-errors,
# commit-exempt-with-hash-errors) are retired along with the validator's
# `commit_exempt:` leg — schema-6 has no per-task `commit:` field.
set -uo pipefail

SD="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
VALIDATE="$SD/../goalforge-validate.sh"
FRONTIER="$SD/../goalforge-frontier.sh"
PASS=0; FAIL=0

ok()  { echo "  PASS: $1"; PASS=$((PASS+1)); }
bad() { echo "  FAIL: $1"; FAIL=$((FAIL+1)); }

ROOT="$(mktemp -d)"
trap 'rm -rf "$ROOT"' EXIT

mkfeature() { # $1=plans-root $2=feature
    mkdir -p "$1/$2"
    cat > "$1/$2/overview.md" <<EOF
---
name: $2
title: $2
status: active
created: 2026-08-03
feature: $2
work_packages: []
relationships: []
sources: []
---

# $2
EOF
}

mkwp() { # $1=plans-root $2=feature $3=wp-slug $4=status $5=depends_on-yaml
    mkdir -p "$1/$2/$3"
    cat > "$1/$2/$3/overview.md" <<EOF
---
name: $3
title: $3
status: $4
stage_updated: 2026-08-03
severity: LOW
parallel: false
depends_on: $5
plan: $2
relationships: []
sources: []
---

# $3
EOF
}

mktask() { # $1=plans-root $2=feature $3=wp-slug $4=task $5=status $6=deps $7=extra-body
    cat > "$1/$2/$3/$4.md" <<EOF
---
name: $4
title: $4
status: $5
depends_on: $6
---

# $4

${7:-}
EOF
}

# Positive assertion that a fixture validates clean.
#   --quiet ALWAYS prints its count-bearing summary line, so requiring that line
#     proves the validator actually RAN — an unlaunchable validator yields an
#     empty $OUT and this fails loudly instead of silently passing.
#   --strict is what makes an ERROR non-zero; plain runs exit 0 even with errors,
#     so an unqualified "exits 0" check would prove nothing.
#   (--quiet short-circuits to exit 0 before the strict gate, so the two flags
#    cannot be folded into one invocation — hence two runs.)
assert_clean() { # $1=label $2=plans-root
    local out rc
    out="$(bash "$VALIDATE" --quiet "$2" 2>&1)"
    if ! grep -q 'goalforge-validate.*: 0 error(s)' <<<"$out"; then
        bad "$1"
        echo "${out:-<no output — validator did not run>}" | sed 's/^/        /'
        bash "$VALIDATE" --show "$2" 2>&1 | grep '^ERROR' | sed 's/^/        /'
        return
    fi
    bash "$VALIDATE" --strict --show "$2" >/dev/null 2>&1; rc=$?
    if [ "$rc" -ne 0 ]; then
        bad "$1 (--strict exit $rc, expected 0)"
        return
    fi
    ok "$1"
}

# ── Fixture: a `ready` WP and a `spec` WP both depending on an `archived` WP ──
A="$ROOT/archived-dep"; mkfeature "$A" feat
mkwp "$A" feat wp-01-a archived "[]"
mkwp "$A" feat wp-02-b ready    "[wp-01-a]"
mkwp "$A" feat wp-03-c spec     "[wp-01-a]"

# ── Case: ready-WP-with-archived-dep ────────────────────────────────────────
assert_clean "ready-WP-with-archived-dep: validates clean (0 errors, --strict exit 0)" "$A"

# ── Case: archived-dep-hardenable ───────────────────────────────────────────
H="$(bash "$FRONTIER" "$A/feat" 2>/dev/null | jq -c '.hardenable' 2>/dev/null)"
if [ "$H" = '["wp-03-c"]' ]; then
    ok "archived-dep-hardenable: frontier lists wp-03-c as hardenable"
else
    bad "archived-dep-hardenable: frontier lists wp-03-c as hardenable (got hardenable=${H:-<none>})"
fi

# ── Cases: ready-WP-with-abandoned-dep, abandoned-dep-hardenable ────────────
B="$ROOT/abandoned-dep"; mkfeature "$B" feat
mkwp "$B" feat wp-01-a abandoned "[]"
mkwp "$B" feat wp-02-b ready "[wp-01-a]"
mkwp "$B" feat wp-03-c spec  "[wp-01-a]"
assert_clean "ready-WP-with-abandoned-dep: validates clean (0 errors, --strict exit 0)" "$B"
H="$(bash "$FRONTIER" "$B/feat" 2>/dev/null | jq -c '.hardenable' 2>/dev/null)"
if [ "$H" = '["wp-03-c"]' ]; then
    ok "abandoned-dep-hardenable: frontier lists wp-03-c as hardenable"
else
    bad "abandoned-dep-hardenable: frontier lists wp-03-c as hardenable (got hardenable=${H:-<none>})"
fi

# ── Case: ready-WP-with-spec-dep (negative control) ─────────────────────────
S="$ROOT/spec-dep"; mkfeature "$S" feat
mkwp "$S" feat wp-01-a spec  "[]"
mkwp "$S" feat wp-02-b ready "[wp-01-a]"
OUT="$(bash "$VALIDATE" --show "$S" 2>&1)"
if grep -q 'depends_on: wp-01-a.*is `spec`' <<<"$OUT"; then
    ok "ready-WP-with-spec-dep: readiness gate still fires"
else
    bad "ready-WP-with-spec-dep: readiness gate still fires"
fi

# ── Case: task-dep-implemented-ok ───────────────────────────────────────────
# `checkpoint:` in the body satisfies the unrelated executing-WP invariant, so
# the fixture is otherwise clean and the whole-tree assertion stays specific.
T="$ROOT/task-ok"; mkfeature "$T" feat
mkwp   "$T" feat wp-01-a executing "[]"
mktask "$T" feat wp-01-a task-01-first  implemented "[]" "checkpoint: 2026-08-03 fixture"
mktask "$T" feat wp-01-a task-02-second in-progress "[task-01-first]"
assert_clean "task-dep-implemented-ok: TASK gate unchanged, validates clean" "$T"

# ── Case: task-dep-pending-errors (negative control) ────────────────────────
P="$ROOT/task-bad"; mkfeature "$P" feat
mkwp   "$P" feat wp-01-a executing "[]"
mktask "$P" feat wp-01-a task-01-first  pending     "[]" "checkpoint: 2026-08-03 fixture"
mktask "$P" feat wp-01-a task-02-second in-progress "[task-01-first]"
OUT="$(bash "$VALIDATE" --show "$P" 2>&1)"
if grep -q 'depends_on: task-01-first.*`pending`' <<<"$OUT"; then
    ok "task-dep-pending-errors: TASK gate still fires"
else
    bad "task-dep-pending-errors: TASK gate still fires"
fi

# wp-01 T10: the commit-gate exemption fixtures (commit-exempt-accepted,
# commit-missing-still-errors, commit-exempt-empty-errors,
# commit-exempt-with-hash-errors) are retired along with goalforge-validate.sh's
# `commit_exempt:`/missing-`commit:` enforcement — schema-6 has no per-task
# `commit:` field to gate on (C1: no task-NN-*.md files).

# ── ticket-74 sabotage pair: schema_version:6 verification.command gate ─────
# known-bad: schema_version:6 WP with a goal: block but NO verification.command
# -> ERROR, --strict exit non-zero. known-good: same WP WITH verification.command
# -> --strict exit 0.
mkschema6wp() { # $1=plans-root $2=feature $3=wp-slug $4=command-line (or "") $5=check-line (default: legacy check: "true"; "" = none) $6=register-line (default: register: production; "" = none) $7=schema_version (default 6) $8=strategy (default deterministic)
    mkdir -p "$1/$2/$3"
    local check_line="${5-    check: \"true\"}"
    local register_line="${6-register: production}"
    cat > "$1/$2/$3/overview.md" <<EOF
---
name: $3
title: $3
status: hardened
stage_updated: 2026-08-03
severity: LOW
parallel: false
depends_on: []
plan: $2
schema_version: ${7:-6}
$register_line
task_type: code
goal:
  outcome: "the thing is done"
  verification:
    strategy: ${8:-deterministic}
$check_line
$4
  constraints: []
  boundaries: []
  iteration_policy: "retry until green"
  blocked_stop: "halt after 3 tries"
inherits_from: null
goal_approved_version: null
relationships: []
sources: []
---

# $3
EOF
}

# known-bad: no verification.command on a schema_version:6 WP
BAD6="$ROOT/schema6-missing-command"; mkfeature "$BAD6" feat
mkschema6wp "$BAD6" feat wp-01-a ""
OUT="$(bash "$VALIDATE" --strict --show "$BAD6" 2>&1)"; RC=$?
if [ "$RC" -ne 0 ] && grep -q 'goal.verification.command.*missing' <<<"$OUT"; then
    ok "schema6-missing-command: known-bad -- ERROR + --strict exit non-zero"
else
    bad "schema6-missing-command: known-bad -- ERROR + --strict exit non-zero (rc=$RC)"
    echo "${OUT:-<no output>}" | sed 's/^/        /'
fi

# known-good: verification.command present on a schema_version:6 WP
GOOD6="$ROOT/schema6-with-command"; mkfeature "$GOOD6" feat
mkschema6wp "$GOOD6" feat wp-01-a "    command: \"true\""
assert_clean "schema6-with-command: known-good -- validates clean, --strict exit 0" "$GOOD6"

# known-good (C2): schema_version:6 WP with verification.command and NO legacy
# check: alias -- command is the check; must validate clean (found 2026-09-09
# decomposing goalforge-overhaul wp-02..05).
GOOD6NC="$ROOT/schema6-command-no-check"; mkfeature "$GOOD6NC" feat
mkschema6wp "$GOOD6NC" feat wp-01-a "    command: \"true\"" ""
assert_clean "schema6-command-no-check: known-good -- command without check: alias validates clean" "$GOOD6NC"

# ── L0-2 (b4): register is required at schema_version >= 6 ──────────────────
# The two fixtures differ only in schema_version; both omit register and keep
# the helper's default legacy `check:` string.
REG6="$ROOT/schema6-no-register"; mkfeature "$REG6" feat
mkschema6wp "$REG6" feat wp-01-a "    command: \"true\"" "    check: \"true\"" ""
OUT="$(bash "$VALIDATE" --strict --show "$REG6" 2>&1)"; RC=$?
if [ "$RC" -ne 0 ] && grep -qF '`register:` is required at schema_version >= 6 (spike|production)' <<<"$OUT"; then
    ok "schema6-no-register: ERROR naming register + --strict exit non-zero"
else
    bad "schema6-no-register: ERROR naming register + --strict exit non-zero (rc=$RC)"
    echo "${OUT:-<no output>}" | sed 's/^/        /'
fi

REG5="$ROOT/schema5-no-register"; mkfeature "$REG5" feat
mkschema6wp "$REG5" feat wp-01-a "    command: \"true\"" "    check: \"true\"" "" 5
assert_clean "schema5-no-register: absent register = production below schema 6, --strict exit 0" "$REG5"

# A present schema_version that is not a clean integer counts as current: a
# missing register is the same ERROR (matches pick-agent _register_required).
for SVBAD in 5.9 true v6 "[6]"; do
    RB="$ROOT/schemabad-no-register-$(echo "$SVBAD" | tr -c 'a-z0-9' '_')"; mkfeature "$RB" feat
    mkschema6wp "$RB" feat wp-01-a "    command: \"true\"" "    check: \"true\"" "" "$SVBAD"
    OUT="$(bash "$VALIDATE" --strict --show "$RB" 2>&1)"; RC=$?
    if [ "$RC" -ne 0 ] && grep -qF '`register:` is required at schema_version >= 6 (spike|production)' <<<"$OUT"; then
        ok "schema_version ${SVBAD} (not a clean integer), no register: register ERROR + --strict exit non-zero"
    else
        bad "schema_version ${SVBAD} (not a clean integer), no register: register ERROR + --strict exit non-zero (rc=$RC)"
        echo "${OUT:-<no output>}" | sed 's/^/        /'
    fi
done

# A YAML-null schema_version stays legacy: absent register = production.
RNULL="$ROOT/schemanull-no-register"; mkfeature "$RNULL" feat
mkschema6wp "$RNULL" feat wp-01-a "    command: \"true\"" "    check: \"true\"" "" "null"
assert_clean "schema_version null, no register: legacy, --strict exit 0" "$RNULL"

# ── L0-12 (b16): judge goal shape = command + check {artifact, rubric, block_on}
JUDGE_CHECK='    check:
      artifact: "findings.md"
      rubric: "rubric.md"
      block_on: [HIGH]'

J1="$ROOT/schema6-judge-command-and-check"; mkfeature "$J1" feat
mkschema6wp "$J1" feat wp-01-a "    command: \"bash evals/judge.sh\"" "$JUDGE_CHECK" "register: production" 6 judge
assert_clean "schema6-judge-command-and-check: validates clean" "$J1"

J2="$ROOT/schema6-judge-command-only"; mkfeature "$J2" feat
mkschema6wp "$J2" feat wp-01-a "    command: \"bash evals/judge.sh\"" "" "register: production" 6 judge
OUT="$(bash "$VALIDATE" --strict --show "$J2" 2>&1)"; RC=$?
if [ "$RC" -ne 0 ] && grep -qF '`judge` goal `check` must be a mapping' <<<"$OUT"; then
    ok "schema6-judge-command-only: ERROR naming the judge check mapping + --strict exit non-zero"
else
    bad "schema6-judge-command-only: ERROR naming the judge check mapping + --strict exit non-zero (rc=$RC)"
    echo "${OUT:-<no output>}" | sed 's/^/        /'
fi

J3="$ROOT/schema5-judge-check-no-command"; mkfeature "$J3" feat
mkschema6wp "$J3" feat wp-01-a "" "$JUDGE_CHECK" "" 5 judge
assert_clean "schema5-judge-check-no-command: no new error at schema 5" "$J3"

# Judge mapping integrity: each malformed field raises its existing error.
judge_bad() { # $1=label $2=check-lines $3=expected error literal
    local d="$ROOT/judge-bad-$1"; mkfeature "$d" feat
    mkschema6wp "$d" feat wp-01-a "    command: \"bash evals/judge.sh\"" "$2" "register: production" 6 judge
    local out rc
    out="$(bash "$VALIDATE" --strict --show "$d" 2>&1)"; rc=$?
    if [ "$rc" -ne 0 ] && grep -qF -- "$3" <<<"$out"; then
        ok "schema6-judge-$1: ERROR + --strict exit non-zero"
    else
        bad "schema6-judge-$1: ERROR + --strict exit non-zero (rc=$rc)"
        echo "${out:-<no output>}" | sed 's/^/        /'
    fi
}
judge_bad block_on-string '    check:
      artifact: "findings.md"
      rubric: "rubric.md"
      block_on: HIGH' '`judge` goal `check.block_on` must be a non-empty list'
judge_bad block_on-empty '    check:
      artifact: "findings.md"
      rubric: "rubric.md"
      block_on: []' '`judge` goal `check.block_on` must be a non-empty list'
judge_bad rubric-empty '    check:
      artifact: "findings.md"
      rubric: ""
      block_on: [HIGH]' '`judge` goal `check.rubric` is empty'

# ── L0-12 (b16): schema.md and the WP template document the judge shape ─────
REFS="$SD/../../references"
SCHEMA_MD="$REFS/schema.md"
TEMPLATE_MD="$REFS/templates/wp-overview.md"
doc_absent() { # $1=label $2=fixed-string $3=file
    if [ -f "$3" ] && ! grep -qF -- "$2" "$3"; then ok "$1"; else bad "$1"; fi
}
doc_present_re() { # $1=label $2=ERE $3=file
    if grep -qE -- "$2" "$3" 2>/dev/null; then ok "$1"; else bad "$1"; fi
}
doc_absent "schema.md judge row no longer says the rubric is named in the command" \
    "named in the command's own rubric" "$SCHEMA_MD"
doc_present_re "schema.md judge row names check {artifact, rubric, block_on} and the block_on rule" \
    '^\| `judge` \|.*`check`.*`artifact`.*`rubric`.*`block_on`.*at or above a `block_on` severity' "$SCHEMA_MD"
doc_absent "schema.md goal-block check comment is no longer only a schema-5 alias" \
    "<schema-5 alias of command — WARN-only baseline compat>" "$SCHEMA_MD"
doc_present_re "schema.md goal-block check comment names the judge mapping" \
    '^ +check: .*\{artifact, rubric, block_on\}' "$SCHEMA_MD"
doc_present_re "schema.md integrity list carries the judge-mapping bullet" \
    '^- `strategy: judge` needs a `check` mapping `\{artifact, rubric, block_on\}`' "$SCHEMA_MD"
doc_present_re "schema.md register field comment: absent = production below schema 6" \
    '^register: spike\|production +# absent = production below schema 6; ERROR at$' "$SCHEMA_MD"
doc_present_re "schema.md register gate note: absent is an ERROR at schema_version >= 6" \
    '^ +# absent is an ERROR at schema_version >= 6\.$' "$SCHEMA_MD"
doc_present_re "template carries a judge comment line with {artifact, rubric, block_on}" \
    '^ *#.*judge.*\{artifact, rubric, block_on\}' "$TEMPLATE_MD"

# ── I4: WP-dir scan resolves sibling depends_on targets ─────────────────────
# Validating one WP dir must not report a sibling WP dep as "target not found";
# an unknown slug must still error.
I4="$ROOT/i4"
mkfeature "$I4" f
mkwp "$I4" f wp-01-a ready '[]'
mkwp "$I4" f wp-02-b spec '[wp-01-a]'
mkwp "$I4" f wp-03-c spec '[wp-99]'
out="$(bash "$VALIDATE" --show "$I4/f/wp-02-b" 2>&1)"; rc=$?
if [[ $rc -eq 0 ]] && grep -q 'overview.md' <<<"$out" && ! grep -qE '^ERROR|target not found' <<<"$out"; then
    ok "wp-dir-scan-resolves-sibling-dep"
else
    bad "wp-dir-scan-resolves-sibling-dep"; echo "$out" | sed 's/^/        /'
fi
out="$(bash "$VALIDATE" --show "$I4/f/wp-03-c" 2>&1)"
if grep -q '`depends_on: wp-99` — target not found' <<<"$out"; then
    ok "wp-dir-scan-unknown-dep-still-errors"
else
    bad "wp-dir-scan-unknown-dep-still-errors"; echo "$out" | sed 's/^/        /'
fi

# ══ wp-04 plans-root cases (b11, b14): validate resolves through the shared
#    fail-closed resolver. Fixtures: scripts/tests/fixtures/sibling-repo/ built
#    under $ROOT; HOME points at an empty directory. ═════════════════════════
SIB="$ROOT/sib"; PRHOME="$ROOT/prhome"; mkdir -p "$PRHOME"
bash "$SD/fixtures/sibling-repo/build.sh" "$SIB" >/dev/null 2>&1 || bad "sibling-repo builder failed"
vrun() { # $1 dir to run from, $2 SDD_PLANS_DIR ('' = unset), rest = args -> sets out, err, rc
    local d="$1" sdd="$2"; shift 2
    local ef="$ROOT/v.err"
    if [ -z "$sdd" ]; then
        out="$(cd "$d" && env -u SDD_PLANS_DIR HOME="$PRHOME" bash "$VALIDATE" "$@" 2>"$ef")"; rc=$?
    else
        out="$(cd "$d" && SDD_PLANS_DIR="$sdd" HOME="$PRHOME" bash "$VALIDATE" "$@" 2>"$ef")"; rc=$?
    fi
    err="$(cat "$ef")"
}
# block (b11, b14): no plans root resolvable -> non-zero, stderr names SDD_PLANS_DIR,
# no silent fallback to ~/.claude/plans (HOME is empty; the walked tree is never named)
for d in plans-repo code-repo ideas-only archive-only underscore-archive dot-only; do
    vrun "$SIB/$d" ""
    if [ "$rc" -ne 0 ] && grep -q SDD_PLANS_DIR <<<"$err" && ! grep -q '\.claude/plans' <<<"$out$err"; then
        ok "plans-root-refused-$d"
    else
        bad "plans-root-refused-$d (rc=$rc)"; printf '%s\n%s\n' "$out" "$err" | sed 's/^/        /'
    fi
done
# --quiet keeps its one-line exit-0 contract on a refusal (R42)
vrun "$SIB/plans-repo" "" --quiet
if [ "$rc" -eq 0 ] && [ "$(printf '%s\n' "$out$err" | wc -l)" -eq 1 ] && grep -q SDD_PLANS_DIR <<<"$out$err"; then
    ok "plans-root-refused-quiet-one-line-exit-0"
else
    bad "plans-root-refused-quiet-one-line-exit-0 (rc=$rc)"; printf '%s\n%s\n' "$out" "$err" | sed 's/^/        /'
fi
# allow (b11, b14): SDD_PLANS_DIR set -> every run resolves the named root
for d in plans-repo code-repo ideas-only; do
    vrun "$SIB/$d" "$SIB/plans-repo" --quiet
    if [ "$rc" -eq 0 ] && grep -qF "plans tree: $SIB/plans-repo" <<<"$out"; then
        ok "plans-root-sdd-set-from-$d"
    else
        bad "plans-root-sdd-set-from-$d (rc=$rc)"; printf '%s\n%s\n' "$out" "$err" | sed 's/^/        /'
    fi
done
# allow (b14): a plans/ holding a feature directory resolves without the variable
vrun "$SIB/feature-plans" "" --quiet
if [ "$rc" -eq 0 ] && grep -qF "plans tree: $SIB/feature-plans/plans" <<<"$out"; then
    ok "plans-root-feature-plans-resolves-unset"
else
    bad "plans-root-feature-plans-resolves-unset (rc=$rc)"; printf '%s\n%s\n' "$out" "$err" | sed 's/^/        /'
fi

# ── wp-04 b12: `implemented` satisfies a WP dependency; evolved goal checked at implemented ──
# block: a ready WP depending on a WP at `implemented` must validate clean (it errored
# before T9); allow/negative control: the same dependency at `spec` still errors.
I="$ROOT/impl-dep"; mkfeature "$I" feat
mkwp "$I" feat wp-01-a implemented "[]"
mkwp "$I" feat wp-02-b ready       "[wp-01-a]"
assert_clean "b12-dep-at-implemented-satisfied: validates clean (0 errors, --strict exit 0)" "$I"
I2="$ROOT/impl-dep-spec"; mkfeature "$I2" feat
mkwp "$I2" feat wp-01-a spec  "[]"
mkwp "$I2" feat wp-02-b ready "[wp-01-a]"
OUT="$(bash "$VALIDATE" --show "$I2" 2>&1)"
if grep -q 'depends_on: wp-01-a.*is `spec`' <<<"$OUT"; then
    ok "b12-dep-at-spec-still-errors"
else
    bad "b12-dep-at-spec-still-errors"
fi
# block: an `implemented` WP whose goal no longer matches goal_approved_version is
# reported as evolved-goal-without-reharden (R21); allow: the same WP stamped with
# the current hash (via the single hash authority) is not.
mkgoalwp() { # $1=plans-root $2=feature $3=wp-slug $4=status $5=stamp
    mkdir -p "$1/$2/$3"
    cat > "$1/$2/$3/overview.md" <<EOF
---
name: $3
title: $3
status: $4
stage_updated: 2026-08-03
severity: LOW
parallel: false
depends_on: []
plan: $2
relationships: []
sources: []
goal_approved_version: $5
goal:
  outcome: "the evolved-goal fixture outcome"
  verification:
    strategy: deterministic
    command: "true"
    check: "true"
---

# $3
EOF
}
E="$ROOT/impl-evolved"; mkfeature "$E" feat
mkgoalwp "$E" feat wp-01-a implemented abcdefabcdef
OUT="$(bash "$VALIDATE" --show "$E" 2>&1)"
if grep -q 'evolved-goal-without-reharden' <<<"$OUT"; then
    ok "b12-implemented-evolved-goal-reported"
else
    bad "b12-implemented-evolved-goal-reported"; echo "$OUT" | grep -E '^(ERROR|WARN)' | sed 's/^/        /'
fi
E2="$ROOT/impl-unchanged"; mkfeature "$E2" feat
mkgoalwp "$E2" feat wp-01-a implemented abcdefabcdef
H12="$(bash "$SD/../goalforge-goal-hash.sh" "$E2/feat/wp-01-a/overview.md" 2>/dev/null)"
sed -i "s/^goal_approved_version: .*/goal_approved_version: $H12/" "$E2/feat/wp-01-a/overview.md"
OUT="$(bash "$VALIDATE" --show "$E2" 2>&1)"
QUIET="$(bash "$VALIDATE" --quiet "$E2" 2>&1)"; QUIET_RC=$?
if [ -n "$H12" ] && [ "$QUIET_RC" -eq 0 ] && grep -q ': 0 error(s)' <<<"$QUIET" && ! grep -q 'evolved-goal' <<<"$OUT"; then
    ok "b12-implemented-unchanged-goal-clean"
else
    bad "b12-implemented-unchanged-goal-clean (hash=${H12:-<none>})"; echo "$OUT" | grep -E '^(ERROR|WARN)' | sed 's/^/        /'
fi

# ── D-04: supersedes target living under plans/_archived/ counts as found ───
P4="$ROOT/d04"
mkfeature "$P4" feat-a; mkfeature "$P4" feat-b
mkdir -p "$P4/_archived/gone-feat"
printf -- '---\nname: gone-feat\ntitle: gone-feat\nstatus: archived\n---\n' > "$P4/_archived/gone-feat/overview.md"
sed -i 's/^relationships: \[\]/relationships:\n  - supersedes: "[[gone-feat]]"/' "$P4/feat-a/overview.md"
OUT="$(bash "$VALIDATE" --show "$P4" 2>&1)"
if grep -q 'plan file(s) validated' <<<"$OUT" && ! grep -q 'supersedes: gone-feat' <<<"$OUT"; then
    ok "d04-supersedes-archived-target-found"
else
    bad "d04-supersedes-archived-target-found"; echo "$OUT" | grep -E '^(ERROR|WARN)' | sed 's/^/        /'
fi
sed -i 's/gone-feat/missing-feat/' "$P4/feat-a/overview.md"
OUT="$(bash "$VALIDATE" --show "$P4" 2>&1)"
if grep -q 'supersedes: missing-feat.*target not found' <<<"$OUT"; then
    ok "d04-supersedes-missing-target-still-errors"
else
    bad "d04-supersedes-missing-target-still-errors"; echo "$OUT" | sed 's/^/        /'
fi

# ── D-03: abandoned WP is terminal (no stale WARN); a spec WP still warns ───
P3="$ROOT/d03"
mkfeature "$P3" feat-s
mkwp "$P3" feat-s wp-01-old abandoned "[]"
mkwp "$P3" feat-s wp-02-old spec "[]"
sed -i 's/^stage_updated: .*/stage_updated: 2020-01-01/' "$P3"/feat-s/wp-0*/overview.md
OUT="$(bash "$VALIDATE" --show "$P3" 2>&1)"
if grep -q 'wp-02-old.*may be stale' <<<"$OUT" && ! grep -q 'wp-01-old.*may be stale' <<<"$OUT"; then
    ok "d03-abandoned-not-stale-spec-still-stale"
else
    bad "d03-abandoned-not-stale-spec-still-stale"; echo "$OUT" | grep -E '^(ERROR|WARN)' | sed 's/^/        /'
fi

# ── D-02: one missing verify path named 3x yields ONE ERROR line ────────────
P2="$ROOT/d02"
mkfeature "$P2" feat-v
mkwp "$P2" feat-v wp-01-v spec "[]"
mktask "$P2" feat-v wp-01-v task-01 verified "[]"
sed -i 's|^depends_on: \[\]$|depends_on: []\nverify: "grep -q a docs/nope-xyz.md \&\& grep -q b docs/nope-xyz.md \&\& grep -q c docs/nope-xyz.md"|' "$P2/feat-v/wp-01-v/task-01.md"
OUT="$(bash "$VALIDATE" --show "$P2" 2>&1)"
N="$(echo "$OUT" | grep -c 'verify-path .docs/nope-xyz.md. does not exist')"
if [ "$N" -eq 1 ]; then
    ok "d02-duplicate-verify-path-deduped"
else
    bad "d02-duplicate-verify-path-deduped (count=$N)"; echo "$OUT" | grep -E '^(ERROR|WARN)' | sed 's/^/        /'
fi

# ══ wp-02: owned_files base directory (R121) — schema sentence, validate WARN,
#    --code-root. Every WARN-line assertion runs with --show. ══════════════════
SENT='Paths are relative to the git toplevel of the repository the WP changes (repo-root relative), the same base the verify gate A diff paths use; entries ending in / match by prefix.'
if grep -qF -- "$SENT" "$SD/../../references/schema.md"; then
    ok "owned-files-schema-sentence"
else
    bad "owned-files-schema-sentence"
fi

OWN_MSG='missing (new file, or wrong base directory: owned_files are repo-root relative)'
WRONG_MSG='wrong base directory: owned_files are repo-root relative'
mkowned() { # $1=plans-root $2=feature $3=wp $4=status $5=schema_version; rest = owned_files entries
    local pr="$1" f="$2" w="$3" st="$4" sv="$5"; shift 5
    [ -f "$pr/$f/overview.md" ] || mkfeature "$pr" "$f"
    mkschema6wp "$pr" "$f" "$w" "    command: \"true\"" "" "register: production" "$sv"
    local ov="$pr/$f/$w/overview.md" ol="owned_files:" e
    for e in "$@"; do ol+=$'\n'"  - $e"; done
    sed -i "s/^status: .*/status: $st/; s/^stage_updated: .*/stage_updated: $(date +%F)/" "$ov"
    awk -v ol="$ol" '{print} /^plan: /{print ol}' "$ov" > "$ov.new" && mv "$ov.new" "$ov"
}
gcommit() { git -C "$1" add -A && git -C "$1" -c user.name=t -c user.email=t@example.invalid -c commit.gpgsign=false commit -qm "$2"; }
nwarn() { grep -c '^WARN' <<<"$1"; }
nerr()  { grep -c '^ERROR' <<<"$1"; }

# code repository: src/a.sh and tools/ at the toplevel, sub/dir/b.sh only below pkg/
OWC="$ROOT/ow-code"; mkdir -p "$OWC/src" "$OWC/tools" "$OWC/pkg/sub/dir"
git -C "$OWC" init -q; echo a >"$OWC/src/a.sh"; echo t >"$OWC/tools/t.sh"; echo b >"$OWC/pkg/sub/dir/b.sh"
gcommit "$OWC" init

# b2: --code-root, wrong-base path warns once, present path is silent
OW2="$ROOT/ow-b2"; mkowned "$OW2" feat wp-01-a hardened 6 src/a.sh sub/dir/b.sh
OUT="$(cd "$ROOT" && bash "$VALIDATE" --show --code-root "$OWC" "$OW2" 2>&1)"; RC=$?
if [ "$RC" -eq 0 ] && [ "$(nwarn "$OUT")" -eq 1 ] && [ "$(nerr "$OUT")" -eq 0 ] \
   && grep -qF "sub/dir/b.sh" < <(grep '^WARN' <<<"$OUT") && grep -qF "$OWN_MSG" < <(grep '^WARN' <<<"$OUT") \
   && grep -qF "$OWC" < <(grep '^WARN' <<<"$OUT") && ! grep -qF "src/a.sh" < <(grep '^WARN' <<<"$OUT"); then
    ok "owned-files-missing-warns"
else
    bad "owned-files-missing-warns (rc=$RC)"; echo "$OUT" | sed 's/^/        /'
fi
OW2OK="$ROOT/ow-b2ok"; mkowned "$OW2OK" feat wp-01-a hardened 6 src/a.sh tools/
OUT="$(cd "$ROOT" && bash "$VALIDATE" --show --code-root "$OWC" "$OW2OK" 2>&1)"; RC=$?
if [ "$RC" -eq 0 ] && [ "$(nwarn "$OUT")" -eq 0 ] && [ "$(nerr "$OUT")" -eq 0 ]; then
    ok "owned-files-present-silent"
else
    bad "owned-files-present-silent (rc=$RC)"; echo "$OUT" | sed 's/^/        /'
fi
OUT="$(cd "$ROOT" && bash "$VALIDATE" --show --strict --code-root "$OWC" "$OW2" 2>&1)"; RC=$?
if [ "$RC" -eq 0 ] && [ "$(nwarn "$OUT")" -eq 1 ] && grep -qF "$OWN_MSG" < <(grep '^WARN' <<<"$OUT"); then
    ok "owned-files-warn-never-errors"
else
    bad "owned-files-warn-never-errors (rc=$RC)"; echo "$OUT" | sed 's/^/        /'
fi
OUT="$(cd "$ROOT" && bash "$VALIDATE" --quiet --code-root "$OWC" "$OW2" 2>&1)"; RC=$?
if [ "$RC" -eq 0 ] && [ "$(grep -c . <<<"$OUT")" -eq 1 ] && grep -q '1 warning' <<<"$OUT"; then
    ok "owned-files-quiet-counts-warning"
else
    bad "owned-files-quiet-counts-warning (rc=$RC)"; echo "$OUT" | sed 's/^/        /'
fi

# b3: new-file path warns; implemented / schema-5 / existing directory entry do not
OW3="$ROOT/ow-b3"; mkowned "$OW3" feat wp-01-new executing 6 src/new-file.sh
OUT="$(cd "$ROOT" && bash "$VALIDATE" --show --code-root "$OWC" "$OW3" 2>&1)"
if [ "$(nwarn "$OUT")" -eq 1 ] && grep -qF "src/new-file.sh" < <(grep '^WARN' <<<"$OUT") && grep -qF "$OWN_MSG" < <(grep '^WARN' <<<"$OUT"); then
    ok "owned-files-new-file-warns"
else
    bad "owned-files-new-file-warns"; echo "$OUT" | sed 's/^/        /'
fi
for variant in implemented schema5; do
    OW3S="$ROOT/ow-b3-$variant"
    case "$variant" in
        implemented) mkowned "$OW3S" feat wp-01-a implemented 6 sub/dir/b.sh ;;
        schema5)     mkowned "$OW3S" feat wp-01-a hardened 5 sub/dir/b.sh ;;
    esac
    OUT="$(cd "$ROOT" && bash "$VALIDATE" --show --code-root "$OWC" "$OW3S" 2>&1)"
    if ! grep -qF 'owned_files' <<<"$(grep '^WARN' <<<"$OUT")" && grep -qE 'validated|^ERROR|^WARN' <<<"$OUT"; then
        ok "owned-files-$variant-skipped"
    else
        bad "owned-files-$variant-skipped"; echo "$OUT" | sed 's/^/        /'
    fi
done
OW3D="$ROOT/ow-b3-dir"; mkowned "$OW3D" feat wp-01-a hardened 6 tools/
OUT="$(cd "$ROOT" && bash "$VALIDATE" --show --code-root "$OWC" "$OW3D" 2>&1)"
if [ "$(nwarn "$OUT")" -eq 0 ] && [ "$(nerr "$OUT")" -eq 0 ]; then ok "owned-files-dir-entry-silent"; else bad "owned-files-dir-entry-silent"; echo "$OUT" | sed 's/^/        /'; fi
OW3F="$ROOT/ow-b3-filedir"; mkowned "$OW3F" feat wp-01-a hardened 6 src/a.sh/
OUT="$(cd "$ROOT" && bash "$VALIDATE" --show --code-root "$OWC" "$OW3F" 2>&1)"
if [ "$(nwarn "$OUT")" -eq 1 ] && grep -qF "$OWN_MSG" < <(grep '^WARN' <<<"$OUT"); then ok "owned-files-dir-entry-on-file-warns"; else bad "owned-files-dir-entry-on-file-warns"; echo "$OUT" | sed 's/^/        /'; fi
OUT="$(cd "$ROOT" && bash "$VALIDATE" --show --code-root "$ROOT/not-a-repo" "$OW2" 2>&1)"; RC=$?
if [ "$RC" -eq 0 ] && grep -qF "$ROOT/not-a-repo" <<<"$(grep -i '^WARN' <<<"$OUT")" && ! grep -qF 'owned_files' <<<"$(grep '^WARN.*wp-01' <<<"$OUT")"; then
    ok "owned-files-bad-code-root"
else
    bad "owned-files-bad-code-root (rc=$RC)"; echo "$OUT" | sed 's/^/        /'
fi

# b3 no-flag arm: only the wrong-base signature warns
OWS="$ROOT/ow-sib"; bash "$SD/fixtures/sibling-repo/build.sh" "$OWS" >/dev/null 2>&1 || bad "sibling-repo builder failed (owned-files)"
stamp6() { # $1=copy dest plans-root, $2=source feature dir, $3=wp -> copy WP, stamp schema_version 6 at status spec
    mkdir -p "$1/feat"; cp -r "$2/overview.md" "$1/feat/overview.md"; cp -r "$2/$3" "$1/feat/$3"
    sed -i 's/^status: .*/status: spec/; s/^plan: feat$/plan: feat\nschema_version: 6/' "$1/feat/$3/overview.md"
    grep -q '^schema_version: 6' "$1/feat/$3/overview.md"
}
# (i) sibling repo: src/a.sh only in the code repo; cwd = plans repository
OWI="$ROOT/ow-i"; stamp6 "$OWI" "$OWS/plans-repo/feat" wp-01-code; PRE=$?
OUT="$(cd "$OWS/plans-repo" && bash "$VALIDATE" --show "$OWI/feat" 2>&1)"; RC=$?
if [ "$PRE" -eq 0 ] && [ "$RC" -eq 0 ] && ! grep -qF 'owned_files are repo-root relative' <<<"$OUT"; then ok "owned-files-sibling-repo-silent"; else bad "owned-files-sibling-repo-silent (pre=$PRE rc=$RC)"; echo "$OUT" | sed 's/^/        /'; fi
# the plans tree must sit INSIDE the plans repository for the candidate to exist: rerun in place
OWIP="$OWS/plans-repo/feat/wp-01-code/overview.md"; cp "$OWIP" "$ROOT/ow-i.bak"
sed -i 's/^status: .*/status: spec/; s/^plan: feat$/plan: feat\nschema_version: 6/' "$OWIP"
OUT="$(cd "$OWS/plans-repo" && bash "$VALIDATE" --show "$OWS/plans-repo/feat" 2>&1)"; RC=$?
if grep -q '^schema_version: 6' "$OWIP" && [ "$RC" -eq 0 ] && ! grep -qF 'owned_files are repo-root relative' <<<"$OUT"; then ok "owned-files-sibling-repo-silent-in-repo"; else bad "owned-files-sibling-repo-silent-in-repo (rc=$RC)"; echo "$OUT" | sed 's/^/        /'; fi
cp "$ROOT/ow-i.bak" "$OWIP"

# (ii) dotfiles-like: toplevel T, plans T/claude/plans/feat, x/y.sh only at T/claude/x/y.sh
OWT="$ROOT/ow-dot"; mkdir -p "$OWT/claude/x" "$OWT/claude/plans"; git -C "$OWT" init -q; echo y >"$OWT/claude/x/y.sh"
mkowned "$OWT/claude/plans" feat wp-01-a hardened 6 x/y.sh; gcommit "$OWT" init
OWTR="$(git -C "$OWT" rev-parse --show-toplevel)"
OUT="$(cd "$OWT" && bash "$VALIDATE" --show "$OWT/claude/plans/feat" 2>&1)"; RC=$?
if [ "$RC" -eq 0 ] && [ "$(nwarn "$OUT")" -eq 1 ] && grep -qF "x/y.sh" < <(grep '^WARN' <<<"$OUT") \
   && grep -qF "$OWTR/claude/x/y.sh" < <(grep '^WARN' <<<"$OUT") && grep -qF "$WRONG_MSG" < <(grep '^WARN' <<<"$OUT"); then
    ok "owned-files-wrong-base-signature"
else
    bad "owned-files-wrong-base-signature (rc=$RC)"; echo "$OUT" | sed 's/^/        /'
fi
# (ii-b) the plans directory reached through a symlink
ln -s "$OWT/claude/plans" "$ROOT/ow-dot-link"
OUT="$(cd "$OWT" && bash "$VALIDATE" --show "$ROOT/ow-dot-link/feat" 2>&1)"; RC=$?
if [ "$RC" -eq 0 ] && [ "$(nwarn "$OUT")" -eq 1 ] && grep -qF "$OWTR/claude/x/y.sh" < <(grep '^WARN' <<<"$OUT") && grep -qF "$WRONG_MSG" < <(grep '^WARN' <<<"$OUT"); then
    ok "owned-files-wrong-base-symlinked-plans"
else
    bad "owned-files-wrong-base-symlinked-plans (rc=$RC)"; echo "$OUT" | sed 's/^/        /'
fi
# (iii) no git anywhere
OWN="$ROOT/ow-nogit"; mkdir -p "$ROOT/ow-nogit-cwd"; stamp6 "$OWN" "$OWS/nogit/feat" wp-02-owned; PRE=$?
OUT="$(cd "$ROOT/ow-nogit-cwd" && bash "$VALIDATE" --show "$OWN/feat" 2>&1)"; RC=$?
if [ "$PRE" -eq 0 ] && [ "$RC" -eq 0 ] && ! grep -qF 'owned_files are repo-root relative' <<<"$OUT"; then ok "owned-files-no-git-silent"; else bad "owned-files-no-git-silent (pre=$PRE rc=$RC)"; echo "$OUT" | sed 's/^/        /'; fi
# (iv) cwd in git, plans dir outside git, path absent everywhere (cwd repo must lack the owned path)
OWE="$ROOT/ow-empty-git"; mkdir -p "$OWE"; git -C "$OWE" init -q
OWE_TOP="$(git -C "$OWE" rev-parse --show-toplevel)"
if [ ! -e "$OWE_TOP/src/a.sh" ]; then PRE4=0; else PRE4=1; fi
OUT="$(cd "$OWE" && bash "$VALIDATE" --show "$OWN/feat" 2>&1)"; RC=$?
if [ "$PRE" -eq 0 ] && [ "$PRE4" -eq 0 ] && [ "$RC" -eq 0 ] && ! grep -qF 'owned_files are repo-root relative' <<<"$OUT"; then ok "owned-files-plans-outside-git-silent"; else bad "owned-files-plans-outside-git-silent (pre=$PRE pre4=$PRE4 rc=$RC)"; echo "$OUT" | sed 's/^/        /'; fi

# ══ wp-04 b1: spec.md carries no status — validate WARNs (never errors) on a
#    leftover `status:` in spec.md frontmatter. Every WARN assertion runs with
#    --show; the WARN must not change the exit code. ═══════════════════════════
SS_MSG='the feature overview.md is the only status carrier'
mkspec() { # $1=plans-root $2=feature $3=extra frontmatter line ('' = none)
    cat > "$1/$2/spec.md" <<EOF
---
name: $2-spec
title: $2 — spec
${3:+$3
}created: 2026-12-17
feature: $2
---

# $2 spec
EOF
}
nss() { grep '^WARN' <<<"$1" | grep -F 'spec.md' | grep -cF "$SS_MSG"; }
SSW="$ROOT/spec-status-warn"; mkfeature "$SSW" f; mkspec "$SSW" f 'status: draft'
OUT="$(bash "$VALIDATE" --show --feature f "$SSW" 2>&1)"; RC=$?
if [ "$RC" -eq 0 ] && [ "$(nss "$OUT")" -eq 1 ]; then
    ok "spec-status-warn"
else
    bad "spec-status-warn (rc=$RC)"; echo "$OUT" | sed 's/^/        /'
fi
OUT="$(bash "$VALIDATE" --show --strict --feature f "$SSW" 2>&1)"; RC=$?
if [ "$RC" -eq 0 ] && [ "$(nss "$OUT")" -eq 1 ]; then
    ok "spec-status-warn-strict-exit-0"
else
    bad "spec-status-warn-strict-exit-0 (rc=$RC)"; echo "$OUT" | sed 's/^/        /'
fi
SSA="$ROOT/spec-status-absent"; mkfeature "$SSA" f; mkspec "$SSA" f ''
OUT="$(bash "$VALIDATE" --show --feature f "$SSA" 2>&1)"; RC=$?
if [ "$RC" -eq 0 ] && [ "$(nss "$OUT")" -eq 0 ] && grep -qF '2 plan file(s) validated' <<<"$OUT" \
   && ! grep -q '^status:' "$SSA/f/spec.md" && grep -q '^feature: f$' "$SSA/f/spec.md"; then
    ok "spec-status-absent"
else
    bad "spec-status-absent (rc=$RC)"; echo "$OUT" | sed 's/^/        /'
fi

# ── alignment.md (working-agreement wp-02, b4/b5) ────────────────────────────
# Fixtures under fixtures/alignment/<case>/ are copied into $ROOT first; the
# approved-alignment cases run the real goalforge-alignment.sh approve on the copy.
FXA="$SD/fixtures/alignment"
ALIGN_SH="$SD/../goalforge-alignment.sh"
TPL_ALIGN="$REFS/templates/alignment.md"
astage() { cp -R "$FXA/$1" "$ROOT/al-$2" && echo "$ROOT/al-$2"; }   # $1=case $2=tag -> plans root
aerrors() { grep '^ERROR' <<<"$1" | grep -F 'alignment.md'; }

A="$(astage valid clean)"
OUT="$(bash "$VALIDATE" --show --strict --feature feature-x "$A" 2>&1)"; RC=$?
if [ "$RC" -eq 0 ] && grep -qF '1 plan file(s) validated' <<<"$OUT" && ! grep -q '^ERROR' <<<"$OUT"; then
    ok "b4: a C1-conformant alignment.md validates clean"
else
    bad "b4: a C1-conformant alignment.md validates clean (rc=$RC)"; echo "$OUT" | sed 's/^/        /'
fi

A="$(astage missing-budget budget)"
OUT="$(bash "$VALIDATE" --show --feature feature-x "$A" 2>&1)"
if grep -qF 'missing required field `budget`' < <(aerrors "$OUT"); then
    ok "b4: missing budget is an ERROR naming the field"
else
    bad "b4: missing budget is an ERROR naming the field"; echo "$OUT" | sed 's/^/        /'
fi
A="$(astage bad-work-mode mode)"
OUT="$(bash "$VALIDATE" --show --feature feature-x "$A" 2>&1)"
if grep -qF 'work_mode: hack' < <(aerrors "$OUT"); then
    ok "b4: work_mode 'hack' is an ERROR naming the value"
else
    bad "b4: work_mode 'hack' is an ERROR naming the value"; echo "$OUT" | sed 's/^/        /'
fi
A="$(astage approved-by approvedby)"
OUT="$(bash "$VALIDATE" --show --feature feature-x "$A" 2>&1)"
if grep -qF 'approval field' < <(aerrors "$OUT" | grep -F 'approved_by'); then
    ok "b4: approved_by is an ERROR naming the forbidden approval field"
else
    bad "b4: approved_by is an ERROR naming the forbidden approval field"; echo "$OUT" | sed 's/^/        /'
fi
A="$(astage unknown-key unknownkey)"
OUT="$(bash "$VALIDATE" --show --feature feature-x "$A" 2>&1)"
if grep -qF 'not an alignment field' < <(aerrors "$OUT" | grep -F 'owner'); then
    ok "b4: any key outside the C1 set is an ERROR"
else
    bad "b4: any key outside the C1 set is an ERROR"; echo "$OUT" | sed 's/^/        /'
fi

# the template with its placeholders filled validates clean and carries the v4 marker
TP="$ROOT/al-template"; mkdir -p "$TP/feature-x"
sed -e 's/<feature>/feature-x/' -e 's/YYYY-MM-DD/2026-12-17/' "$TPL_ALIGN" > "$TP/feature-x/alignment.md"
OUT="$(bash "$VALIDATE" --show --strict --feature feature-x "$TP" 2>&1)"; RC=$?
MARKER="$(awk 'c>=2 && NF {print; exit} /^---$/ {c++}' "$TP/feature-x/alignment.md")"
if [ "$RC" -eq 0 ] && ! grep -q '^ERROR' <<<"$OUT" \
   && [ "$MARKER" = '<!-- Template: alignment v4 (frontmatter-first, flat layout) -->' ]; then
    ok "b4: filled template validates clean and its first body line is the alignment v4 marker"
else
    bad "b4: filled template validates clean with the v4 marker (rc=$RC, marker=$MARKER)"; echo "$OUT" | sed 's/^/        /'
fi

# b5: the human_required WARN is scoped to features with an approved alignment
HR_MSG='human_required holds the gate, but names no come-back id; the form is "<come-back id>: <reason>"'
nhr() { grep '^WARN' <<<"$1" | grep -cF "$HR_MSG"; }
A="$(astage wp-human-required approved)"
env -u SDD_AUTONOMY bash "$ALIGN_SH" approve "$A/feature-x" --reply yes >/dev/null 2>&1
OUT="$(bash "$VALIDATE" --show --feature feature-x "$A" 2>&1)"; RC=$?
if [ "$RC" -eq 0 ] && [ "$(nhr "$OUT")" -eq 1 ]; then
    ok "b5: approved alignment + free-text human_required prints the WARN once"
else
    bad "b5: approved alignment + free-text human_required prints the WARN once (rc=$RC)"; echo "$OUT" | sed 's/^/        /'
fi
# a value that names a come-back id has the form, and an unset one holds nothing
# <value>|<WARN lines>
while IFS='|' read -r v n; do
    sed -i "s/^human_required: .*/human_required: $v/" "$A/feature-x/wp-01-a/overview.md"
    OUT="$(bash "$VALIDATE" --show --feature feature-x "$A" 2>&1)"
    if [ "$(nhr "$OUT")" -eq "$n" ] && { [ "$n" -gt 0 ] || grep -qF 'plan file(s) validated' <<<"$OUT"; }; then
        ok "b5: human_required: $v draws $n WARN"
    else
        bad "b5: human_required: $v draws $n WARN"; echo "$OUT" | sed 's/^/        /'
    fi
done <<'VALUES'
stuck|0
"taste: which palette fits"|0
null|0
""|0
false|1
[]|1
["taste: palette", "check with user"]|1
VALUES

A="$(astage wp-human-required noalign)"; rm "$A/feature-x/alignment.md"
OUT="$(bash "$VALIDATE" --show --feature feature-x "$A" 2>&1)"
if [ "$(nhr "$OUT")" -eq 0 ] && grep -qF 'plan file(s) validated' <<<"$OUT" && ! grep -q '^WARN' <<<"$OUT"; then
    ok "b5: the same WP in a feature without alignment prints no new line"
else
    bad "b5: the same WP in a feature without alignment prints no new line"; echo "$OUT" | sed 's/^/        /'
fi

A="$(astage wp-human-required edited)"
env -u SDD_AUTONOMY bash "$ALIGN_SH" approve "$A/feature-x" --reply yes >/dev/null 2>&1
echo "Edited after approval." >> "$A/feature-x/alignment.md"
OUT="$(bash "$VALIDATE" --show --feature feature-x "$A" 2>&1)"
if [ "$(nhr "$OUT")" -eq 0 ] && ! grep -q '^WARN' <<<"$OUT"; then
    ok "b5: alignment.md edited after approval prints no new line"
else
    bad "b5: alignment.md edited after approval prints no new line"; echo "$OUT" | sed 's/^/        /'
fi

echo ""
echo "Results: $PASS passed, $FAIL failed"
if [ "$FAIL" -gt 0 ]; then
  exit 1
fi
exit 0
