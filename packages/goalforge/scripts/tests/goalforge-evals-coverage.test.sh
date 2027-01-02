#!/usr/bin/env bash
# goalforge-evals-coverage.test.sh — evals/run.sh suite discovery (L0-4, D4).
#
# b7  every <child>/evals/run.sh, evals/<suite>/run.sh and evals/*.test.sh is
#     run by evals/run.sh or on its EXCLUDED list; strays are reported; an
#     EXCLUDED entry naming a missing file fails.
# b8  validate-plugins.yml runs the full suite in strict mode as a real step, on
#     every push; a copy with a partial or switched-off step fails.
# b15 that step is stopped after 8 minutes and can turn the run red; a copy
#     without this limit, or one that hides a red step, fails. Every message
#     names what is wrong.
# b27 --suites-only runs the discovered suites plus this test and skips the
#     scripts/tests and hooks/tests globs; a sabotaged copy that stops skipping
#     them fails the case; a failing stub suite makes the run exit non-zero.
#
# Never runs --suites-only on the real tree: that mode runs this test, so the
# call would recurse. Every run below is in a temp tree whose copy of this test
# is a stub. Hermetic: temp dirs under $TMPDIR, removed by the EXIT trap.
set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PKG="$(cd "$HERE/../.." && pwd)"
REPO="$(cd "$PKG/../.." && pwd)"
RUNNER="$PKG/evals/run.sh"
WORKFLOW="$REPO/.github/workflows/validate-plugins.yml"

WORK="$(mktemp -d "${TMPDIR:-/tmp}/goalforge-evals-coverage.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT

PASS=0
FAIL=0
pass() { echo "  PASS: $1"; PASS=$((PASS + 1)); }
fail() { echo "  FAIL: $1"; FAIL=$((FAIL + 1)); }

# Suite paths a run reports on a PASS/FAIL line, sorted and unique.
reported_suites() {
  sed -nE 's/^  (PASS|FAIL): ([^ ]+(run\.sh|\.test\.sh))$/\2/p' "$1" | sort -u
}

stub() { # <path> <exit code>
  mkdir -p "$(dirname "$1")"
  printf '#!/usr/bin/env bash\necho "stub %s"\nexit %s\n' "$1" "$2" > "$1"
  chmod +x "$1"
}

# A fixture package: a copy of evals/run.sh and evals/lib plus stub suites for the three
# discovery globs, the two strays, the excluded file (a stub that would fail if
# run), one stub per gate-test glob, and the stub coverage test.
make_fixture() {
  local t="$1"
  mkdir -p "$t/evals"
  cp "${2:-$RUNNER}" "$t/evals/run.sh"
  cp -R "$PKG/evals/lib" "$t/evals/lib"
  stub "$t/alpha/evals/run.sh" 0
  stub "$t/beta/evals/run.sh" 0
  stub "$t/evals/sib/run.sh" 0
  stub "$t/evals/sel.test.sh" 0
  stub "$t/stray/evals/run.sh" 0
  stub "$t/evals/x.test.sh" 0
  stub "$t/evals/convert-canonical.test.sh" 1
  stub "$t/scripts/tests/x.test.sh" 0
  stub "$t/hooks/tests/y.test.sh" 0
  stub "$t/scripts/tests/goalforge-evals-coverage.test.sh" 0
}

FIXTURE_SUITES="alpha/evals/run.sh beta/evals/run.sh evals/sib/run.sh evals/sel.test.sh stray/evals/run.sh evals/x.test.sh scripts/tests/goalforge-evals-coverage.test.sh"

# 0 iff a --suites-only output names every fixture suite (strays included) and
# neither gate-test stub nor the excluded file.
suites_only_contract() {
  local out="$1" s got
  got="$(reported_suites "$out")"
  for s in $FIXTURE_SUITES; do
    grep -qxF "$s" <<<"$got" || { echo "missing $s"; return 1; }
  done
  for s in scripts/tests/x.test.sh hooks/tests/y.test.sh evals/convert-canonical.test.sh; do
    grep -qxF "$s" <<<"$got" && { echo "ran $s"; return 1; }
  done
  return 0
}

echo "=== goalforge-evals-coverage.test.sh ==="

# ── b27 + b7: --suites-only in the fixture tree ─────────────────────────────
F="$WORK/fixture"
make_fixture "$F"
bash "$F/evals/run.sh" --suites-only > "$WORK/fixture.out" 2>&1
rc=$?
if [ "$rc" -eq 0 ] && why="$(suites_only_contract "$WORK/fixture.out")"; then
  pass "--suites-only runs every discovered suite (both strays included) and the coverage test, skips scripts/tests and hooks/tests and the excluded file"
else
  fail "--suites-only contract in the fixture tree (rc=$rc, ${why:-})"
  sed 's/^/        /' "$WORK/fixture.out"
fi

# Sabotage: a copy whose --suites-only also runs the gate-test globs.
S="$WORK/sabotage"
sed 's/^  run_discovered_suites   # suites-only$/  run_discovered_suites; run_gate_tests/' "$RUNNER" > "$WORK/run.sabotaged.sh"
if cmp -s "$RUNNER" "$WORK/run.sabotaged.sh"; then
  fail "known-bad: sabotage anchor '  run_discovered_suites   # suites-only' not found in evals/run.sh"
else
  make_fixture "$S" "$WORK/run.sabotaged.sh"
  bash "$S/evals/run.sh" --suites-only > "$WORK/sabotage.out" 2>&1
  if suites_only_contract "$WORK/sabotage.out" >/dev/null; then
    fail "known-bad: a --suites-only that runs the gate-test globs should fail the contract"
  else
    pass "known-bad: a --suites-only that runs the gate-test globs fails the contract"
  fi
fi

# A failing stub suite makes the run exit non-zero and names it.
R="$WORK/red"
make_fixture "$R"
stub "$R/gamma/evals/run.sh" 1
bash "$R/evals/run.sh" --suites-only > "$WORK/red.out" 2>&1
rc=$?
if [ "$rc" -ne 0 ] && grep -qxF '  FAIL: gamma/evals/run.sh' "$WORK/red.out"; then
  pass "a failing stub suite makes --suites-only exit non-zero naming gamma/evals/run.sh"
else
  fail "a failing stub suite should exit non-zero naming gamma/evals/run.sh (rc=$rc)"
  sed 's/^/        /' "$WORK/red.out"
fi

# ── b7: a stale EXCLUDED entry fails, naming the missing path ──────────────
X="$WORK/stale"
make_fixture "$X"
rm -f "$X/evals/convert-canonical.test.sh"
bash "$X/evals/run.sh" --suites-only > "$WORK/stale.out" 2>&1
rc=$?
if [ "$rc" -ne 0 ] && grep -q '^  FAIL: .*evals/convert-canonical.test.sh' "$WORK/stale.out"; then
  pass "an EXCLUDED entry naming a missing file fails, naming evals/convert-canonical.test.sh"
else
  fail "a stale EXCLUDED entry should fail naming evals/convert-canonical.test.sh (rc=$rc)"
  sed 's/^/        /' "$WORK/stale.out"
fi

# ── b7: real tree — reported suites equal an independent find enumeration ──
# The package is mirrored into a temp dir; every run.sh / *.test.sh in the
# mirror except evals/run.sh itself becomes a passing stub (this test included,
# which stops the recursion; the real suites' own results are the job of the
# real --suites-only run, not of this name comparison).
# Oracle: every run.sh / *.test.sh in the mirror, minus the known non-suite
# locations (scripts/tests, hooks/tests, any cases/ dir, evals/run.sh) and the
# EXCLUDED paths read from the mirrored evals/run.sh, plus this test.
mirror_names_match() { # <mirror dir> <tag>; 0 iff reported == enumeration
  local m="$1" tag="$2" rc
  find "$m" -type f \( -name run.sh -o -name '*.test.sh' \) ! -path "$m/evals/run.sh" -print0 \
    | while IFS= read -r -d '' f; do stub "$f" 0; done
  bash "$m/evals/run.sh" --suites-only > "$WORK/$tag.out" 2>&1
  rc=$?
  sed -n '/^EXCLUDED=(/,/^)/s/^ *"\([^|"]*\)|.*/\1/p' "$m/evals/run.sh" > "$WORK/$tag.excluded"
  ( cd "$m" && find . -type f \( -name run.sh -o -name '*.test.sh' \) ) \
    | sed 's|^\./||' \
    | grep -vE '^(scripts/tests|hooks/tests)/|(^|/)cases/|^evals/run\.sh$' \
    | grep -vxF -f "$WORK/$tag.excluded" \
    | { cat; echo scripts/tests/goalforge-evals-coverage.test.sh; } | sort -u > "$WORK/$tag.want"
  reported_suites "$WORK/$tag.out" > "$WORK/$tag.got"
  [ "$rc" -eq 0 ] && diff -u "$WORK/$tag.want" "$WORK/$tag.got" > "$WORK/$tag.diff"
}

M="$WORK/mirror"
cp -R "$PKG" "$M"
if mirror_names_match "$M" mirror; then
  pass "real-tree mirror: --suites-only reports exactly the find enumeration ($(wc -l < "$WORK/mirror.want") suites)"
else
  fail "real-tree mirror: reported suites differ from the find enumeration"
  sed 's/^/        /' "$WORK/mirror.diff"
fi

# Known-bad: a suite in a fourth shape that no discovery glob matches.
M4="$WORK/mirror4"
cp -R "$PKG" "$M4"
stub "$M4/wayfind/evals/frontier.test.sh" 0
if mirror_names_match "$M4" mirror4; then
  fail "known-bad: an undiscovered wayfind/evals/frontier.test.sh should fail the name comparison"
elif grep -qxF -- '-wayfind/evals/frontier.test.sh' "$WORK/mirror4.diff"; then
  pass "known-bad: an undiscovered wayfind/evals/frontier.test.sh fails the name comparison, naming it"
else
  fail "known-bad: name comparison failed without naming wayfind/evals/frontier.test.sh"
  sed 's/^/        /' "$WORK/mirror4.diff"
fi

# ── b8, b15: the CI step that runs the full suite ──────────────────────────
# check_workflow <file>: prints one line per thing that is wrong; 0 when nothing
# is. It parses the YAML, because a text search also finds a comment or a key of
# another step. Keys are compared with a fixed set: "if", "shell" and
# "continue-on-error" can each hide a red suite.
check_workflow() {
  python3 - "$1" <<'EOF'
import sys

import yaml

SUITE = "packages/goalforge/evals/run.sh"
COMMAND = f"GOALFORGE_EVAL_STRICT=1 bash {SUITE}"
MINUTES = 8
problems = []


def step_name(step):
    return f"step '{step.get('name', step.get('run') or step.get('uses'))}'"


def check_command(where, run):
    have, want = run.split(), COMMAND.split()
    extra = [word for word in have if word not in want]
    lacking = [word for word in want if word not in have]
    if extra:
        problems.append(f"{where}: the command has the extra {' '.join(extra)}")
    if lacking:
        problems.append(f"{where}: the command lacks {' '.join(lacking)}")
    if run != COMMAND and not extra and not lacking:
        problems.append(f"{where}: the command is {run!r}, not {COMMAND!r}")


def check_limit(where, step, steps):
    if "timeout-minutes" in step:
        if step["timeout-minutes"] != MINUTES:
            problems.append(f"{where}: timeout-minutes is {step['timeout-minutes']}, not {MINUTES}")
        return
    others = [step_name(other) for other in steps if "timeout-minutes" in other]
    problems.append(f"{where}: has no timeout-minutes" + (f", but {', '.join(others)} has" if others else ""))


def check_start(workflow):
    # PyYAML reads the key "on" as True
    events = workflow.get(True, workflow.get("on"))
    if not isinstance(events, dict):
        events = dict.fromkeys(events if isinstance(events, list) else [events])
    if "push" not in events:
        problems.append("the workflow does not start on push")
    elif events["push"]:
        problems.append(f"push has a filter: {', '.join(events['push'])}")


with open(sys.argv[1], encoding="utf-8") as f:
    workflow = yaml.safe_load(f)
check_start(workflow)
if "defaults" in workflow:
    problems.append("the workflow has the key defaults")
found = [
    (job_name, job, step)
    for job_name, job in workflow["jobs"].items()
    for step in job.get("steps", [])
    if SUITE in step.get("run", "")
]
if not found:
    problems.append(f"no step runs {SUITE}")
if len(found) > 1:
    problems.append(f"more than one step runs {SUITE}: {', '.join(step_name(step) for _, _, step in found)}")
for job_name, job, step in found:
    where = step_name(step)
    for key in ("if", "continue-on-error", "defaults"):
        if key in job:
            problems.append(f"job '{job_name}': has the key {key}")
    if "name" not in step:
        problems.append(f"{where}: has no name")
    for key in step:
        if key not in ("name", "run", "timeout-minutes"):
            problems.append(f"{where}: has the key {key}")
    check_command(where, step["run"])
    check_limit(where, step, job["steps"])
print("\n".join(problems))
sys.exit(1 if problems else 0)
EOF
}

if why="$(check_workflow "$WORKFLOW" 2>&1)"; then
  pass "validate-plugins.yml runs the full suite in strict mode with a limit of 8 minutes"
else
  fail "validate-plugins.yml does not run the full suite as agreed"
  sed 's/^/        /' <<<"$why"
fi

# The copies come from this correct text and not from the shipped file, so each
# differs from a passing workflow in its one defect, whatever the shipped file says.
GOOD="$WORK/workflow.good.yml"
cat > "$GOOD" <<'EOF'
name: Example
on:
  push:
  pull_request:
jobs:
  validate:
    runs-on: ubuntu-latest
    steps:
      - name: other step
        run: echo other
      - name: full suite
        run: GOALFORGE_EVAL_STRICT=1 bash packages/goalforge/evals/run.sh
        timeout-minutes: 8
EOF
if why="$(check_workflow "$GOOD" 2>&1)"; then
  pass "control: the correct workflow text passes the check"
else
  fail "control: the correct workflow text should pass the check"
  sed 's/^/        /' <<<"$why"
fi

# bad_workflow <defect> <sed script> <message>: the copy is rejected with exactly this message
bad_workflow() {
  local copy="$WORK/workflow.bad.yml" why rc
  sed "$2" "$GOOD" > "$copy"
  why="$(check_workflow "$copy" 2>&1)"
  rc=$?
  if [ "$rc" -ne 0 ] && [ "$why" = "$3" ]; then
    pass "known-bad: $1: $3"
  else
    fail "known-bad: $1: should be rejected with '$3' (rc=$rc)"
    sed 's/^/        /' <<<"$why"
  fi
}
bad_workflow "step commented out" '/name: full suite/,$s/^/#/' \
  "no step runs packages/goalforge/evals/run.sh"
bad_workflow "only the eval suites" 's/run\.sh$/& --suites-only/' \
  "step 'full suite': the command has the extra --suites-only"
bad_workflow "no strict switch" 's/GOALFORGE_EVAL_STRICT=1 //' \
  "step 'full suite': the command lacks GOALFORGE_EVAL_STRICT=1"
bad_workflow "no limit" '/timeout-minutes/d' \
  "step 'full suite': has no timeout-minutes"
bad_workflow "a higher limit" 's/minutes: 8$/minutes: 60/' \
  "step 'full suite': timeout-minutes is 60, not 8"
bad_workflow "the limit on another step" '/timeout-minutes/d; s/^\( *\)run: echo other$/&\n\1timeout-minutes: 8/' \
  "step 'full suite': has no timeout-minutes, but step 'other step' has"
bad_workflow "a red step is ignored" 's/^\( *\)timeout-minutes: 8$/&\n\1continue-on-error: true/' \
  "step 'full suite': has the key continue-on-error"
bad_workflow "a step that never runs" 's/^\( *\)timeout-minutes: 8$/&\n\1if: false/' \
  "step 'full suite': has the key if"
bad_workflow "a shell that hides the exit code" 's/^\( *\)timeout-minutes: 8$/&\n\1shell: bash -e {0} || true/' \
  "step 'full suite': has the key shell"
bad_workflow "a red job is ignored" 's/^\( *\)runs-on: .*$/&\n\1continue-on-error: true/' \
  "job 'validate': has the key continue-on-error"
bad_workflow "push for one branch only" 's/^  push:$/&\n    branches: [main]/' \
  "push has a filter: branches"

echo ""
echo "=== Results: $PASS passed, $FAIL failed ==="
[ "$FAIL" -eq 0 ]
