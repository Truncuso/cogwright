#!/usr/bin/env bash
# Eval harness for the goalforge package — the single entrypoint (ticket-23).
# Asserts the spec.md goal.verification.behaviors (b1-b8) plus the surviving
# structural checks on the package's own SKILL.md files. Exit 0 = all pass.
#
# Usage: run.sh                  the full harness (local and feature gate)
#        run.sh --suites-only    only the discovered eval suites plus
#                                scripts/tests/goalforge-evals-coverage.test.sh
#                                (CI runs this; skips the hooks/tests and
#                                scripts/tests globs)
#
# Default mode ends with one 6-key JSON row (skill, skill_name, last_pass_rate,
# harness_sha, ts, commit_sha) as its last stdout line. When SKILL_EVAL_EMIT
# names an executable, the row's fields are also passed to it (its output goes
# to stderr, its exit code is ignored). --suites-only prints no row.
#
# The test files run side by side (evals/lib/pool.sh), the biggest first; the
# results are printed in the order of discovery. Before the Results line stand
# the time and the slowest files. A file without a verdict and a search that
# finds no file are a FAIL. TERM and INT stop all jobs: exit 143 and 130, no
# Results line and no row. Exit 2: the run could not start. Needs bash 5.
#
#   GOALFORGE_EVAL_JOBS        files at a time; default: CPU count, at most 12
#   GOALFORGE_EVAL_FILE_LIMIT  seconds after which a file gets a WARN line; default 180
#   GOALFORGE_EVAL_STRICT      1: an absent ruff or pyright is a FAIL, and so is a
#                              gap: or SKIP line that GAPS_ALLOWED does not list
#   GOALFORGE_EVAL_LOG_DIR     folder that keeps the output of every test file and
#                              the check lines of this file; must hold no old logs
#   SKILL_EVAL_EMIT_TIMEOUT    seconds for SKILL_EVAL_EMIT; default 30

set -uo pipefail

# SKILL_EVAL_EMIT is read once and unset, so no child process (a nested run.sh
# in a copied package) inherits it and forwards a second row for the same run.
EMIT_BIN="${SKILL_EVAL_EMIT:-}"
unset SKILL_EVAL_EMIT

# The same for these two: a nested run.sh would turn red or overwrite the logs.
STRICT="${GOALFORGE_EVAL_STRICT:-}"
LOG_DIR="${GOALFORGE_EVAL_LOG_DIR:-}"
unset GOALFORGE_EVAL_STRICT GOALFORGE_EVAL_LOG_DIR

SKILL_DIR="$(cd "$(dirname "$0")/.." && pwd)"
SKILL_MD="$SKILL_DIR/SKILL.md"
PASS=0
FAIL=0

# shellcheck source=/dev/null
source "$SKILL_DIR/evals/lib/pool.sh" || exit 2
JOBS="${GOALFORGE_EVAL_JOBS:-$(pool_jobs 12)}"
FILE_LIMIT="${GOALFORGE_EVAL_FILE_LIMIT:-180}"
EMIT_TIMEOUT="${SKILL_EVAL_EMIT_TIMEOUT:-30}"
for number in "$JOBS" "$FILE_LIMIT" "$EMIT_TIMEOUT"; do
  [[ "$number" =~ ^[1-9][0-9]*$ ]] && continue
  echo "GOALFORGE_EVAL_JOBS, GOALFORGE_EVAL_FILE_LIMIT and SKILL_EVAL_EMIT_TIMEOUT must be whole numbers above 0, got: $number" >&2
  exit 2
done

if [ -n "$LOG_DIR" ]; then
  mkdir -p "$LOG_DIR" || exit 2
  if compgen -G "$LOG_DIR/*.out" >/dev/null; then
    echo "log folder holds old logs: $LOG_DIR" >&2
    exit 2
  fi
fi

RUN_TMP="$(mktemp -d "${TMPDIR:-/tmp}/goalforge-run-sh.XXXXXX")" || exit 2
trap 'rm -rf "$RUN_TMP"' EXIT
stop_run() {
  local rel
  trap '' TERM INT
  # Results are printed at the end, so this is the only trace of a file that hangs.
  for rel in "${QUEUE[@]}"; do
    [ -s "$RUN_TMP/jobs/${KEY[$rel]}.rc" ] || echo "stopped without a verdict: $rel" >&2
  done
  pool_stop
  exit "$1"
}
trap 'stop_run 143' TERM
trap 'stop_run 130' INT
if ! pool_init "$JOBS" "$RUN_TMP/jobs"; then
  echo "cannot write to $RUN_TMP" >&2
  exit 2
fi

check() {
  local desc="$1"
  local result="$2"
  local line
  if [ "$result" = "pass" ]; then
    line="  PASS: $desc"
    PASS=$((PASS + 1))
  else
    line="  FAIL: $desc"
    FAIL=$((FAIL + 1))
  fi
  echo "$line"
  [ -z "$LOG_DIR" ] || echo "$line" >>"$LOG_DIR/evals__run.sh.out"
}

# ── test files: queue, start, report ────────────────────────────────────────
# The run_* functions below only fill the queue; run_queue starts the files and
# prints. So all files share one pool, and a slow file of one section does not
# hold up the next section. Each file is named by its path below the package.
QUEUE=()          # in the order of discovery
declare -A KEY    # path -> place in QUEUE
REPORTED=()       # paths with a printed verdict
TIMES=()          # "<seconds> <path>"
EMPTY_SEARCHES=()
NEXT_TEXT=0

queue_file() {
  [ -z "${KEY[$1]:-}" ] || return 0  # two patterns can find the same file
  KEY[$1]=${#QUEUE[@]}
  QUEUE+=("$1")
}

# Queues what a pattern finds below the package, without the EXCLUDED files.
queue_search() {
  local f rel before=${#QUEUE[@]}
  for f in "$SKILL_DIR"/$1; do
    [ -f "$f" ] || continue  # a glob with no match stays literal
    rel="${f#"$SKILL_DIR"/}"
    is_excluded "$rel" || queue_file "$rel"
  done
  [ "${#QUEUE[@]}" -gt "$before" ] || EMPTY_SEARCHES+=("$1")
}

# Text that belongs in front of the result of the file queued next.
text_file() { echo "$RUN_TMP/text.${#QUEUE[@]}"; }

# Prints the kept text up to the given place in the queue.
print_text() {
  while [ "$NEXT_TEXT" -le "$1" ]; do
    [ ! -f "$RUN_TMP/text.$NEXT_TEXT" ] || cat "$RUN_TMP/text.$NEXT_TEXT"
    NEXT_TEXT=$((NEXT_TEXT + 1))
  done
}

start_test_file() {
  local shell=bash
  [[ "$1" != *.py ]] || shell=python3
  pool_run "${KEY[$1]}" "$1" "$shell" "$SKILL_DIR/$1"
}

report_test_file() { # called by pool_each
  local rel="$1" code="$2" seconds="$3" out="$4" line
  print_text "${KEY[$rel]}"
  REPORTED+=("$rel")
  TIMES+=("$seconds $rel")
  [ -z "$LOG_DIR" ] || cp "$out" "$LOG_DIR/${rel//\//__}.out"
  # a passing suite's ungated checks stay visible
  grep -E '^[[:space:]]*(gap:|SKIP)' "$out" | sed 's/^[[:space:]]*//; s/[[:space:]]*$//' >"$RUN_TMP/gaps"
  if [ "$code" = 0 ]; then
    check "$rel" "pass"
    sed 's/^/        /' "$RUN_TMP/gaps"
  else
    check "$rel" "fail"
    [ "$code" != none ] || echo "        no verdict: the job ended without an exit code"
    sed 's/^/        /' "$out"
  fi
  [ "$STRICT" = 1 ] || return 0
  while IFS= read -r line; do
    gap_allowed "$rel" "$line" || check "strict: $rel: $line" "fail"
  done <"$RUN_TMP/gaps"
}

# The biggest files start first: a long one that starts last would run alone.
run_queue() {
  local rel
  for rel in "${QUEUE[@]}"; do
    printf '%s %s\n' "$(wc -c 2>/dev/null <"$SKILL_DIR/$rel" || echo 0)" "$rel"
  done | sort -k1,1nr >"$RUN_TMP/order"
  while read -r _ rel; do
    start_test_file "$rel"
  done <"$RUN_TMP/order"
  pool_wait
  pool_each report_test_file
  print_text "${#QUEUE[@]}"
}

# A lost job must not look like a green run. The paths are compared, not their
# number: one file lost and another run twice gives the right number.
check_discovery() {
  local pattern want got missing twice why
  for pattern in "${EMPTY_SEARCHES[@]}"; do
    check "search found no file: $pattern" "fail"
  done
  want="$(printf '%s\n' "${QUEUE[@]}" | sort)"
  got="$(printf '%s\n' "${REPORTED[@]}" | sort)"
  if [ -n "$want" ] && [ "$want" = "$got" ]; then
    check "every discovered file has one verdict" "pass"
    return
  fi
  missing="$(comm -23 <(echo "$want") <(echo "$got") | paste -sd ' ')"
  twice="$(comm -13 <(echo "$want") <(echo "$got") | sort -u | paste -sd ' ')"
  why="${missing:+missing: $missing}${missing:+${twice:+; }}${twice:+twice: $twice}"
  check "every discovered file has one verdict ($why)" "fail"
}

print_times() {
  local entry seconds rel
  echo "time: $SECONDS s, $JOBS jobs"
  printf '%s\n' "${TIMES[@]}" | LC_ALL=C sort -rn | head -n 5 | sed 's/^/slowest: /'
  for entry in "${TIMES[@]}"; do
    seconds="${entry%% *}"
    rel="${entry#* }"
    # seconds have one decimal, so without the point they are tenths
    [ "$((10#${seconds/./}))" -le $((FILE_LIMIT * 10)) ] \
      || echo "WARN: $rel took $seconds s (limit $FILE_LIMIT s)"
  done
}

# ── strict mode ──────────────────────────────────────────────────────────────
# Lines that strict mode accepts: `<path>|<text>|<reason>`. The text is a fixed
# part of the line, because some lines hold a temporary path.
GAPS_ALLOWED=(
  "evals/pass-rate-row.test.sh|b7 baseline comparison skipped|compared only when a baseline is asked for"
  "evals/retrospective/run.sh|no installed handoff skill|that skill is not part of this package"
)

gap_allowed() { # <path> <line>
  local entry text
  for entry in "${GAPS_ALLOWED[@]}"; do
    text="${entry#*|}"
    [ "${entry%%|*}" = "$1" ] && [[ "$2" == *"${text%%|*}"* ]] && return 0
  done
  return 1
}

check_strict() {
  local tool entry
  [ "$STRICT" = 1 ] || return 0
  for tool in ruff pyright; do
    command -v "$tool" >/dev/null 2>&1 || check "strict: $tool is not installed" "fail"
  done
  for entry in "${GAPS_ALLOWED[@]}"; do
    [ -f "$SKILL_DIR/${entry%%|*}" ] || check "strict: GAPS_ALLOWED names a missing file: ${entry%%|*}" "fail"
  done
}

# ── eval suite discovery (L0-4) ──────────────────────────────────────────────
# The ONE discovery of hermetic eval suites: <child>/evals/run.sh,
# evals/<suite>/run.sh and evals/*.test.sh, minus this file and EXCLUDED.
# Each EXCLUDED entry is `<path>|<reason>`; an entry naming a missing file FAILs.
EXCLUDED=(
  "evals/convert-canonical.test.sh|needs external SKILL_TRIGGER_RUNNER"
)

is_excluded() {
  local entry
  for entry in "${EXCLUDED[@]}"; do
    [ "${entry%%|*}" = "$1" ] && return 0
  done
  return 1
}

run_discovered_suites() {
  local entry path
  {
    echo "[ discovered eval suites (child, sibling, evals/*.test.sh) ]"
    for entry in "${EXCLUDED[@]}"; do
      path="${entry%%|*}"
      if [ -f "$SKILL_DIR/$path" ]; then
        echo "  EXCLUDED: $path (${entry#*|})"
      else
        check "EXCLUDED entry names a missing file: $path" "fail"
      fi
    done
  } >>"$(text_file)"
  queue_search '*/evals/run.sh'
  queue_search 'evals/*/run.sh'
  queue_search 'evals/*.test.sh'
  echo "" >>"$(text_file)"
}

# b3: every gate sabotage-test pair (hooks/tests, scripts/tests), by glob.
run_gate_tests() {
  echo "[ b3: gate sabotage-test pairs (hooks/tests, scripts/tests) ]" >>"$(text_file)"
  queue_search 'hooks/tests/*.test.sh'
  queue_search 'scripts/tests/*.test.sh'
  queue_file scripts/tests/test_goalforge_archive_sweep.py
  echo "" >>"$(text_file)"
}

if [ "${1:-}" = "--suites-only" ]; then
  echo "=== goalforge package eval harness (--suites-only) ==="
  echo ""
  run_discovered_suites   # suites-only
  echo "[ eval coverage test ]" >>"$(text_file)"
  queue_file scripts/tests/goalforge-evals-coverage.test.sh
  run_queue
  check_strict
  check_discovery
  echo ""
  print_times
  echo "=== Results: $PASS passed, $FAIL failed ==="
  [ "$FAIL" -eq 0 ] && exit 0 || exit 1
fi

echo "=== goalforge package eval harness ==="
echo ""

# ── b4: fixture immutability manifest (taken first, compared last) ──────────
# No test may write into the checked-in evals/fixtures/ tree; the lint tests
# emit gate.result rows and must copy their fixtures to a temp dir first.
FIXTURE_DIR="$SKILL_DIR/evals/fixtures"
FIXTURE_MANIFEST_BEFORE="$RUN_TMP/fixtures.before"
fixture_manifest() {
  ( cd "$FIXTURE_DIR" 2>/dev/null && find . -type f | sort | xargs -r sha256sum ) 2>/dev/null
}
fixture_manifest > "$FIXTURE_MANIFEST_BEFORE"

# ── Trigger tests ────────────────────────────────────────────────────────────
echo "[ Trigger tests ]"

grep -q "explain SDD" "$SKILL_MD" \
  && check "description includes 'explain SDD' trigger" "pass" \
  || check "description includes 'explain SDD' trigger" "fail"

# Anti-trigger for chain execution — phrasing has drifted from the original
# "Do NOT" pin (SKILL.md now reads "Not for RUNNING the chain"); either form
# satisfies the intent this check guards.
grep -Eq 'Do NOT|Not for RUNNING' "$SKILL_MD" \
  && check "description includes anti-trigger for chain execution" "pass" \
  || check "description includes anti-trigger for chain execution" "fail"

grep -q "^name: goalforge$" "$SKILL_MD" \
  && check "name field is 'goalforge'" "pass" \
  || check "name field is 'goalforge'" "fail"

echo ""

# ── Functional tests ─────────────────────────────────────────────────────────
echo "[ Functional tests ]"

ALIAS_MAP="$SKILL_DIR/references/alias-map.md"
STEPS="sdd-capture sdd-spec sdd-decompose sdd-harden sdd-execute sdd-verify"

STEPS_OK="pass"
for step in $STEPS; do
  grep -q "$step" "$SKILL_MD" "$ALIAS_MAP" 2>/dev/null || STEPS_OK="fail"
done
check "all 6 chain step names covered by redirect stub/alias-map" "$STEPS_OK"

MAP_OK="pass"
for step in $STEPS; do
  new="goalforge-${step#sdd-}"
  grep -q "$new" "$SKILL_MD" "$ALIAS_MAP" 2>/dev/null || MAP_OK="fail"
done
check "alias map carries goalforge-* targets for all 6 steps" "$MAP_OK"

grep -Eq 'LOCAL authority|authoritative' "$SKILL_MD" \
  && check "SKILL.md states local authority" "pass" \
  || check "SKILL.md states local authority" "fail"

grep -q "references/schema.md" "$SKILL_MD" \
  && check "references/schema.md mentioned" "pass" \
  || check "references/schema.md mentioned" "fail"

SHIM_OK="pass"
for shim in "$SKILL_DIR"/scripts/goalforge-*.sh; do
  [ -x "$shim" ] || SHIM_OK="fail"
done
check "all goalforge-*.sh scripts are executable" "$SHIM_OK"

REFS_OK="pass"
for ref in \
  "$SKILL_DIR/references/schema.md" \
  "$SKILL_DIR/references/templates" \
  "$SKILL_DIR/references/dispatch.yaml" \
  "$SKILL_DIR/references/expertise-map.yaml" \
  "$SKILL_DIR/scripts/goalforge-validate.sh" \
  "$SKILL_DIR/scripts/goalforge-goal-eval.py" \
  "$SKILL_DIR/scripts/goalforge-pick-agent.py"
do
  [ -e "$ref" ] || REFS_OK="fail"
done
check "all referenced bundled files exist on disk" "$REFS_OK"

# retired skill-measure hook must be ABSENT (measurement is global via
# skill-usage.sh + ledger/events streams)
grep -q "skill-measure.sh" "$SKILL_MD" \
  && check "retired skill-measure hook absent" "fail" \
  || check "retired skill-measure hook absent" "pass"

if python3 "$SKILL_DIR/scripts/goalforge-pick-agent.py" --test-tiers >/dev/null 2>&1; then
  check "role→tier map invariants pass (goalforge-pick-agent --test-tiers)" "pass"
else
  check "role→tier map invariants pass (goalforge-pick-agent --test-tiers)" "fail"
fi

if bash "$SKILL_DIR/scripts/goalforge-preharden-lint.sh" --self-test >/dev/null 2>&1; then
  check "preharden-lint self-test passes (scripts/goalforge-preharden-lint.sh)" "pass"
else
  check "preharden-lint self-test passes (scripts/goalforge-preharden-lint.sh)" "fail"
fi

echo ""

# ── Fidelity ladder tests ────────────────────────────────────────────────────
echo "[ Fidelity ladder tests ]"

FIDELITY_MD="$SKILL_DIR/references/fidelity.md"

[ -f "$FIDELITY_MD" ] \
  && check "references/fidelity.md exists" "pass" \
  || check "references/fidelity.md exists" "fail"

if [ -f "$FIDELITY_MD" ] \
  && grep -qE '^1\. \*\*Discussion' "$FIDELITY_MD" \
  && grep -qE '^2\. \*\*Interview' "$FIDELITY_MD" \
  && grep -qE '^3\. \*\*Prototype' "$FIDELITY_MD"; then
  check "fidelity.md names all three rungs (discussion/interview/prototype)" "pass"
else
  check "fidelity.md names all three rungs (discussion/interview/prototype)" "fail"
fi

{ [ -f "$FIDELITY_MD" ] && grep -qE '^## Trigger' "$FIDELITY_MD"; } \
  && check "fidelity.md carries a ## Trigger section" "pass" \
  || check "fidelity.md carries a ## Trigger section" "fail"

# Only capture/spec still link the ladder in prose; the slimmed
# decompose/harden/execute/verify skills route gates through code (C3), not a
# fidelity-ladder cross-reference — checking them here would pin a shape wp-01
# deliberately removed.
for STAGE in capture spec; do
  grep -q "fidelity.md" "$SKILL_DIR/$STAGE/SKILL.md" \
    && check "$STAGE/SKILL.md links references/fidelity.md" "pass" \
    || check "$STAGE/SKILL.md links references/fidelity.md" "fail"
done

[ "$(grep -c 'fidelity.md' "$SKILL_DIR/spec/SKILL.md" || true)" -ge 2 ] \
  && check "spec/SKILL.md carries both fidelity hooks (>=2 links)" "pass" \
  || check "spec/SKILL.md carries both fidelity hooks (>=2 links)" "fail"

echo ""

# ── slim-core skill-metadata conformance tests ──────────────────────────────
# Labelled by CONTENT (was "wp-07 conformance tests", a DIFFERENT plan's wp-07).
echo "[ slim-core skill-metadata conformance tests ]"

WAYFIND_MD="$SKILL_DIR/wayfind/SKILL.md"

[ -f "$WAYFIND_MD" ] \
  && check "wayfind/SKILL.md exists" "pass" \
  || check "wayfind/SKILL.md exists" "fail"

SKILL_KIND_COUNT="$(grep -lE '^  skill-kind: (capability|preference)$' "$SKILL_DIR"/*/SKILL.md 2>/dev/null | wc -l || true)"
[ "$SKILL_KIND_COUNT" -eq 13 ] \
  && check "all 13 child SKILL.md files declare metadata.skill-kind" "pass" \
  || check "all 13 child SKILL.md files declare metadata.skill-kind (got $SKILL_KIND_COUNT)" "fail"

{ [ -f "$WAYFIND_MD" ] && grep -q '^metadata:$' "$WAYFIND_MD" \
    && grep -qE '^  version: [0-9]+\.[0-9]+\.[0-9]+$' "$WAYFIND_MD"; } \
  && check "wayfind/SKILL.md has metadata: with nested semver version:" "pass" \
  || check "wayfind/SKILL.md has metadata: with nested semver version:" "fail"

{ [ -f "$WAYFIND_MD" ] && grep -q '^## Gotchas$' "$WAYFIND_MD"; } \
  && check "wayfind/SKILL.md has a ## Gotchas section" "pass" \
  || check "wayfind/SKILL.md has a ## Gotchas section" "fail"

# Co-tenancy note names both non-chain tenants (wording drifted from the
# original "Note: ..." pin to a plain sentence — match the surviving phrase).
grep -qF '`prototype/` and `wayfind/` are non-chain tenants' "$SKILL_MD" \
  && check "parent SKILL.md co-tenancy note names prototype/ and wayfind/" "pass" \
  || check "parent SKILL.md co-tenancy note names prototype/ and wayfind/" "fail"

# NEGATIVE -- non-chain tenants must NOT appear as Children-table rows
grep -qE '^\| *`?(prototype|wayfind)`? *\|' "$SKILL_MD" \
  && check "parent SKILL.md Children table has no prototype/wayfind row" "fail" \
  || check "parent SKILL.md Children table has no prototype/wayfind row" "pass"

CHILD_ROW_COUNT="$(grep -c '^| `goalforge-' "$SKILL_MD" || true)"
[ "$CHILD_ROW_COUNT" -eq 11 ] \
  && check "parent SKILL.md Children table has exactly 11 chain-stage rows" "pass" \
  || check "parent SKILL.md Children table has exactly 11 chain-stage rows (got $CHILD_ROW_COUNT)" "fail"

echo ""

# ── b5: core stage SKILL.md size budget ─────────────────────────────────────
echo "[ b5: SKILL.md line budgets ]"

for STAGE in decompose harden execute verify; do
  LC="$(wc -l < "$SKILL_DIR/$STAGE/SKILL.md" 2>/dev/null || echo 999999)"
  [ "$LC" -le 125 ] \
    && check "$STAGE/SKILL.md <= 125 lines (got $LC)" "pass" \
    || check "$STAGE/SKILL.md <= 125 lines (got $LC)" "fail"
done

# b5: name: equals the directory basename (ticket-79 option 1) for the three
# stage children wp-02 renames. wp-04 lands the remainder.
for STAGE in harden verify capture; do
  if grep -q "^name: ${STAGE}$" "$SKILL_DIR/$STAGE/SKILL.md" 2>/dev/null; then
    check "$STAGE/SKILL.md name: == directory basename" "pass"
  else
    check "$STAGE/SKILL.md name: == directory basename (got $(grep -m1 '^name:' "$SKILL_DIR/$STAGE/SKILL.md" 2>/dev/null))" "fail"
  fi
done

# b5: C6 retired the feature todo.md rollup — capture may not cite it anywhere,
# frontmatter description included.
TODO_HITS="$(grep -c 'todo\.md' "$SKILL_DIR/capture/SKILL.md" 2>/dev/null || true)"
[ "${TODO_HITS:-1}" -eq 0 ] \
  && check "capture/SKILL.md carries zero todo.md citations" "pass" \
  || check "capture/SKILL.md carries zero todo.md citations (got $TODO_HITS)" "fail"

echo ""

# ── stage-report conformance tests (wp-07-stage-reports, b2) ────────────────
# Every C7 touchpoint INVOKES the emitter, and the invocation must sit inside a
# fenced ```bash block — a citation in prose is not a call. Known-bads: a
# copy of each stage file with its bash fences demoted to prose, and a copy of
# each `<= 125` assertion site with the ceiling raised by one.
echo "[ stage-report conformance tests ]"

SR_TMP="$RUN_TMP/stage-report"
mkdir "$SR_TMP"

# Extract ONLY the fenced bash blocks of a markdown file.
bash_blocks() {
  awk '/^ *```bash$/ {f=1; next} /^ *```$/ {f=0} f' "$1"
}

# <stage>:<script>:<expected touchpoint call count>
for spec_row in \
  "spec:goalforge-stage-report.sh:2" \
  "harden:goalforge-stage-report.sh:2" \
  "execute:goalforge-stage-report.sh:2" \
  "verify:goalforge-stage-report.sh:2" \
  "capture:goalforge-reader.sh:1"
do
  STAGE="${spec_row%%:*}"; REST="${spec_row#*:}"
  SCRIPT="${REST%%:*}"; WANT="${REST##*:}"
  SF="$SKILL_DIR/$STAGE/SKILL.md"
  GOT="$(bash_blocks "$SF" | grep -c "scripts/$SCRIPT" || true)"
  [ "$GOT" -ge "$WANT" ] \
    && check "$STAGE/SKILL.md invokes $SCRIPT in a fenced bash block (>= $WANT)" "pass" \
    || check "$STAGE/SKILL.md invokes $SCRIPT in a fenced bash block (want >= $WANT, got $GOT)" "fail"

  # KNOWN-BAD: demote every ```bash fence to ```text, so each call survives
  # only as prose; the same fenced-block count must then fall below WANT.
  sed 's/^\( *\)```bash$/\1```text/' "$SF" > "$SR_TMP/$STAGE.prose.md"
  SAB="$(bash_blocks "$SR_TMP/$STAGE.prose.md" | grep -c "scripts/$SCRIPT" || true)"
  if ! cmp -s "$SF" "$SR_TMP/$STAGE.prose.md" && [ "$SAB" -lt "$WANT" ]; then
    check "known-bad: $STAGE/SKILL.md with its calls demoted to prose fails the check" "pass"
  else
    check "known-bad: $STAGE/SKILL.md with its calls demoted to prose fails the check (got $SAB)" "fail"
  fi
done

# spec's revise round renders the DIFF, not the whole draft again (C7).
grep -q -- "--previous" < <(bash_blocks "$SKILL_DIR/spec/SKILL.md") \
  && check "spec/SKILL.md revise round passes --previous in a fenced bash block" "pass" \
  || check "spec/SKILL.md revise round passes --previous in a fenced bash block" "fail"

# NEGATIVE: no stage invents a report heading of its own — the template is the
# only human format (C7).
SR_HEAD_OK="pass"
for STAGE in capture spec harden execute verify; do
  grep -qE '^#+ .*(Report|Stage report)$' "$SKILL_DIR/$STAGE/SKILL.md" && SR_HEAD_OK="fail"
done
check "no stage SKILL.md carries a report heading of its own" "$SR_HEAD_OK"

# The three `<= 125` assertion sites still assert the LITERAL 125, so a future
# ceiling raise cannot land in the SKILL.md size alone. The pin text is built
# from CEIL, so no line of this file other than the real site can match it.
CEIL=125
CEIL_PIN="[ \"\$LC\" -le $CEIL ]"
pins_ceiling() { [ "$(grep -cF -- "$CEIL_PIN" "$1" || true)" -eq 1 ]; }
for SITE in "evals/run.sh" "harden/evals/run.sh" "verify/evals/run.sh"; do
  pins_ceiling "$SKILL_DIR/$SITE" \
    && check "$SITE asserts the literal $CEIL" "pass" \
    || check "$SITE asserts the literal $CEIL" "fail"
  # KNOWN-BAD (executed mutation): a copy of the site with the ceiling + 1.
  sed "s/-le $CEIL\b/-le $((CEIL + 1))/" "$SKILL_DIR/$SITE" > "$SR_TMP/ceiling.sh"
  if ! cmp -s "$SKILL_DIR/$SITE" "$SR_TMP/ceiling.sh" && ! pins_ceiling "$SR_TMP/ceiling.sh"; then
    check "known-bad: $SITE with the ceiling raised to $((CEIL + 1)) fails the check" "pass"
  else
    check "known-bad: $SITE with the ceiling raised to $((CEIL + 1)) fails the check" "fail"
  fi
done

# The wayfind `<= 418` site asserts the LITERAL 418 the same way (M2; 409 until
# wayfind 0.4.0 raised its ceiling by 9, ratified by the owner 2026-12-15). The pin
# is a text match: it catches a bump of that one literal (the PR #15 failure),
# not a rewrite of the site around it.
WF_CEIL=418
WF_SITE="wayfind/evals/run.sh"
WF_PIN="[ \"\$sk_lines\" -le $WF_CEIL ]"
pins_wf_ceiling() { [ "$(grep -cF -- "$WF_PIN" "$1" || true)" -eq 1 ]; }
pins_wf_ceiling "$SKILL_DIR/$WF_SITE" \
  && check "$WF_SITE asserts the literal $WF_CEIL" "pass" \
  || check "$WF_SITE asserts the literal $WF_CEIL" "fail"
# KNOWN-BAD (executed mutation): a copy of the site with the ceiling + 1.
sed "s/-le $WF_CEIL\b/-le $((WF_CEIL + 1))/" "$SKILL_DIR/$WF_SITE" > "$SR_TMP/wf-ceiling.sh"
if ! cmp -s "$SKILL_DIR/$WF_SITE" "$SR_TMP/wf-ceiling.sh" && ! pins_wf_ceiling "$SR_TMP/wf-ceiling.sh"; then
  check "known-bad: $WF_SITE with the ceiling raised to $((WF_CEIL + 1)) fails the check" "pass"
else
  check "known-bad: $WF_SITE with the ceiling raised to $((WF_CEIL + 1)) fails the check" "fail"
fi

# The template, the payload schema and the two prose homes are on disk.
SR_REFS_OK="pass"
for f in \
  "$SKILL_DIR/references/templates/stage-report.md" \
  "$SKILL_DIR/references/schema/stage-report.schema.json" \
  "$SKILL_DIR/references/reader-profile.md" \
  "$SKILL_DIR/scripts/goalforge-stage-report.sh" \
  "$SKILL_DIR/scripts/goalforge-reader.sh"
do
  [ -e "$f" ] || SR_REFS_OK="fail"
done
check "stage-report template, payload schema, reader docs and scripts exist" "$SR_REFS_OK"

# The template states the overflow rule the renderer implements (b6).
grep -q '^## Overflow rule$' "$SKILL_DIR/references/templates/stage-report.md" \
  && check "references/templates/stage-report.md states the overflow rule" "pass" \
  || check "references/templates/stage-report.md states the overflow rule" "fail"

echo ""

# ── discovered eval suites and gate sabotage-test pairs ─────────────────────
# A red suite must turn this top-level harness red too.
run_discovered_suites
run_gate_tests
run_queue

# ── b3: package-level lint/type/compile gates ────────────────────────────────
GATE_OUT="$RUN_TMP/gate.out"

run_gates() {
  echo "[ b3: package lint/type/compile gates ]"

  if python3 -m py_compile "$SKILL_DIR/scripts/goalforge-pick-agent.py" "$SKILL_DIR/scripts/goalforge-plan-index.py" "$SKILL_DIR/scripts/goalforge-admission.py" 2>"$GATE_OUT"; then
    check "python3 -m py_compile goalforge-pick-agent.py goalforge-plan-index.py goalforge-admission.py" "pass"
  else
    check "python3 -m py_compile goalforge-pick-agent.py goalforge-plan-index.py goalforge-admission.py" "fail"
    sed 's/^/        /' "$GATE_OUT"
  fi

  if bash -n "$SKILL_DIR/scripts/goalforge-status.sh" 2>"$GATE_OUT"; then
    check "bash -n goalforge-status.sh" "pass"
  else
    check "bash -n goalforge-status.sh" "fail"
    sed 's/^/        /' "$GATE_OUT"
  fi

  if python3 "$SKILL_DIR/scripts/goalforge-pick-agent.py" --test-tiers >"$GATE_OUT" 2>&1; then
    check "python3 goalforge-pick-agent.py --test-tiers" "pass"
  else
    check "python3 goalforge-pick-agent.py --test-tiers" "fail"
    sed 's/^/        /' "$GATE_OUT"
  fi

  if command -v ruff >/dev/null 2>&1; then
    if ruff check --select F,E9,B "$SKILL_DIR/scripts/goalforge-pick-agent.py" "$SKILL_DIR/scripts/goalforge-admission.py" >"$GATE_OUT" 2>&1; then
      check "ruff check --select F,E9,B goalforge-pick-agent.py goalforge-admission.py" "pass"
    else
      check "ruff check --select F,E9,B goalforge-pick-agent.py goalforge-admission.py" "fail"
      sed 's/^/        /' "$GATE_OUT"
    fi
  else
    echo "  WARN: ruff not installed -- skipping ruff gate"
  fi

  if command -v pyright >/dev/null 2>&1; then
    PYRIGHT_CFG="$RUN_TMP/pyrightconfig.json"
    cat > "$PYRIGHT_CFG" <<'EOF'
{
  "reportUnreachable": "warning",
  "reportUnusedVariable": "warning"
}
EOF
    if pyright -p "$PYRIGHT_CFG" "$SKILL_DIR/scripts/goalforge-pick-agent.py" "$SKILL_DIR/scripts/goalforge-admission.py" >"$GATE_OUT" 2>&1; then
      check "pyright (reportUnreachable/reportUnusedVariable=warning) goalforge-pick-agent.py goalforge-admission.py" "pass"
    else
      check "pyright (reportUnreachable/reportUnusedVariable=warning) goalforge-pick-agent.py goalforge-admission.py" "fail"
      sed 's/^/        /' "$GATE_OUT"
    fi
  else
    echo "  WARN: pyright not installed -- skipping pyright gate"
  fi

  echo ""
}
run_gates

# ── b1/b2: trace replay BUILT at test time, not a static fixture ────────────
# A static JSONL fixture never exercises goalforge-execute / goalforge-verify —
# sabotaging either SKILL.md would leave the harness green. Instead drive the
# REAL emitters (goalforge-trace-emit + the hook helper
# goalforge_emit_gate_result from hooks/goalforge-plans-root.sh) against a
# throwaway temp feature dir, then assert over the PRODUCED file.
echo "[ b1/b2: execute+verify trace replay (built at test time) ]"

TMP_TRACE_DIR="$RUN_TMP/trace"
B_FEATURE_DIR="$TMP_TRACE_DIR/plans/wp01-trace-check"
B_WP_DIR="$B_FEATURE_DIR/wp-01-example"
mkdir -p "$B_WP_DIR"
cat > "$B_WP_DIR/overview.md" <<'EOF'
---
name: wp-01-example
schema_version: 6
status: spec
---
EOF

(
  export SDD_PLANS_DIR="$TMP_TRACE_DIR/plans"
  export HOOK_DIR="$SKILL_DIR/hooks"
  emit() { python3 "$SKILL_DIR/scripts/goalforge-trace-emit" --feature-dir "$B_FEATURE_DIR" --event "$1" >/dev/null; }
  emit '{"type":"dispatch.launched","wp":"wp-01-example","model":"sonnet","provider":"anthropic","agent":"implement","effort":"medium"}'
  emit '{"type":"dispatch.completed","wp":"wp-01-example","agent":"implement","outcome":"ok","exit_code":0,"tokens":1234,"tool_uses":5,"session":"test"}'
  ( source "$SKILL_DIR/hooks/goalforge-plans-root.sh"; goalforge_emit_gate_result A pass "deterministic gate green" "$B_WP_DIR/overview.md" )
  ( source "$SKILL_DIR/hooks/goalforge-plans-root.sh"; goalforge_emit_gate_result B pass "review clean" "$B_WP_DIR/overview.md" )
  ( source "$SKILL_DIR/hooks/goalforge-plans-root.sh"; goalforge_emit_gate_result C pass "goal judge: all facets met, no shim" "$B_WP_DIR/overview.md" )
  emit '{"type":"commit.linked","wp":"wp-01-example","commit":"deadbee","actor":"goalforge-execute"}'
  emit '{"type":"second_opinion.skipped","wp":"wp-01-example","reason":"headless_dispatch not present"}'
  emit '{"type":"wp.verified","wp":"wp-01-example","reason":"Gates A/B/C passed"}'
) >"$RUN_TMP/trace.out" 2>&1 || true

B_TRACE="$B_FEATURE_DIR/trace-events.jsonl"

if [ -f "$B_TRACE" ] && "$SKILL_DIR/scripts/goalforge-trace-read" "$B_TRACE" >"$RUN_TMP/trace.out" 2>&1; then
  check "produced trace-events.jsonl reads clean (strict schema_version parse)" "pass"
else
  check "produced trace-events.jsonl reads clean (strict schema_version parse)" "fail"
  sed 's/^/        /' "$RUN_TMP/trace.out" 2>/dev/null
fi

COMMIT_LINKED_COUNT="$(grep -c '"type":"commit.linked"' "$B_TRACE" 2>/dev/null || echo 0)"
[ "$COMMIT_LINKED_COUNT" -eq 1 ] \
  && check "exactly one commit.linked row in the produced trace" "pass" \
  || check "exactly one commit.linked row in the produced trace (got $COMMIT_LINKED_COUNT)" "fail"

DISPATCH_OK="pass"
grep -q '"type":"dispatch.launched"' "$B_TRACE" 2>/dev/null || DISPATCH_OK="fail"
grep -q '"type":"dispatch.completed"' "$B_TRACE" 2>/dev/null || DISPATCH_OK="fail"
check "produced trace carries dispatch.launched/dispatch.completed rows" "$DISPATCH_OK"

GATE_OK="pass"
for G in A B C; do
  N="$(grep -c "\"type\":\"gate.result\".*\"gate\":\"$G\"" "$B_TRACE" 2>/dev/null || echo 0)"
  [ "$N" -eq 1 ] || GATE_OK="fail"
done
check "exactly one gate.result per gate A, B, C in the produced trace" "$GATE_OK"

SO_COUNT="$(grep -cE '"type":"second_opinion\.(ok|skipped)"' "$B_TRACE" 2>/dev/null || echo 0)"
if [ "$SO_COUNT" -eq 1 ] && grep -qE '"type":"second_opinion\.(ok|skipped)".*"reason":"[^"]+"' "$B_TRACE" 2>/dev/null; then
  check "exactly one second_opinion.{ok|skipped} row carrying a reason" "pass"
else
  check "exactly one second_opinion.{ok|skipped} row carrying a reason (got $SO_COUNT)" "fail"
fi

if [ -n "$(find "$TMP_TRACE_DIR" -name 'task-*.md' 2>/dev/null)" ]; then
  check "no task-*.md files under the temp plan dir" "fail"
else
  check "no task-*.md files under the temp plan dir" "pass"
fi

# b1 oracle over the LIVE (non-archived) plan tree, per spec.md: `! find plans
# -name task-*.md` excluding plans/_archived and plans/archive.
LIVE_TASK_FILES="$(find "$SKILL_DIR/../.." -path '*/plans/*' -name 'task-*.md' 2>/dev/null \
  | grep -v '/plans/_archived/' | grep -v '/plans/archive/' || true)"
if [ -z "$LIVE_TASK_FILES" ]; then
  check "no task-*.md under the live (non-archived) plans tree" "pass"
else
  check "no task-*.md under the live (non-archived) plans tree" "fail"
  printf '%s\n' "$LIVE_TASK_FILES" | sed 's/^/        /'
fi

echo ""

# ── b4: fixture manifest comparison ────────────────────────────────────────
echo "[ b4: evals/fixtures/ immutability ]"
FIXTURE_MANIFEST_AFTER="$RUN_TMP/fixtures.after"
fixture_manifest > "$FIXTURE_MANIFEST_AFTER"
if diff -u "$FIXTURE_MANIFEST_BEFORE" "$FIXTURE_MANIFEST_AFTER" > "$RUN_TMP/fixtures.diff" 2>&1; then
  check "evals/fixtures/ unchanged across the run (sha256 manifest)" "pass"
else
  check "evals/fixtures/ unchanged across the run (sha256 manifest)" "fail"
  echo "        a fixture file changed, appeared, or vanished:"
  sed 's/^/        /' "$RUN_TMP/fixtures.diff"
fi

echo ""
check_strict
check_discovery
echo ""
print_times
echo "=== Results: $PASS passed, $FAIL failed ==="

# ── pass-rate row (default mode only) ───────────────────────────────────────
# harness_sha: sha256 of "<path> <blob>" lines for the tracked stage-0 files of
# evals/, paths rewritten to packages/goalforge/evals/ so the value is the same
# in a dev checkout and an installed copy; "" outside a git work tree.
ROW_RATE="$(LC_ALL=C awk -v p="$PASS" -v f="$FAIL" 'BEGIN { t = p + f; printf "%.4f", (t ? p / t : 0) }')"
ROW_TS="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
ROW_HSHA=""
ROW_COMMIT=""
if git -C "$SKILL_DIR" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  ROW_LSF="$(git -C "$SKILL_DIR" ls-files -s -- evals/ 2>/dev/null)"
  ROW_HSHA="$(printf '%s' "$ROW_LSF" \
    | awk -F'\t' '{ split($1, a, " "); if (a[3] == "0") print "packages/goalforge/" substr($0, index($0, "\t") + 1), a[2] }' \
    | LC_ALL=C sort | sha256sum | cut -c1-12)"
  # An enclosing repo that tracks no evals/ file yields the emitter's "no tracked
  # harness files" constant (e3b0c44298fc), and its HEAD says nothing about this
  # harness, so commit_sha stays "".
  [ -n "$ROW_LSF" ] && ROW_COMMIT="$(git -C "$SKILL_DIR" rev-parse --verify -q HEAD 2>/dev/null || true)"
fi

# Forward before the row prints; the emitter's output goes to stderr so its
# RATCHET-RAISE line cannot land after the row, and its exit code is ignored.
# A hung emitter is cut off (when timeout(1) exists) so a reporting side channel
# can never block the eval run.
if [ -n "$EMIT_BIN" ] && [ -f "$EMIT_BIN" ] && [ -x "$EMIT_BIN" ]; then
  ROW_TMO=()
  command -v timeout >/dev/null 2>&1 && ROW_TMO=(timeout "$EMIT_TIMEOUT")
  ${ROW_TMO[@]+"${ROW_TMO[@]}"} "$EMIT_BIN" --skill packages/goalforge --pass-rate "$ROW_RATE" \
    --harness-sha "$ROW_HSHA" --skill-name goalforge --commit-sha "$ROW_COMMIT" >&2 2>&1 || true
fi

printf '{"skill":"packages/goalforge","skill_name":"goalforge","last_pass_rate":%s,"harness_sha":"%s","ts":"%s","commit_sha":"%s"}\n' \
  "$ROW_RATE" "$ROW_HSHA" "$ROW_TS" "$ROW_COMMIT"

[ "$FAIL" -eq 0 ] && exit 0 || exit 1
