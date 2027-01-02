#!/usr/bin/env bash
# goalforge-evals-runner.test.sh — how evals/run.sh runs its test files, and
# the pool helper evals/lib/pool.sh that it uses.
#
# b4   same results with 1 and 8 jobs, no lost verdict; TERM and INT stop the jobs
#      and name only the files that were running
# b5   time line, slowest files, WARN for a file over the limit
# b9   strict mode: absent tools, unlisted gap and SKIP lines, stale list;
#      no Python bytecode in the package
# b13  log folder; a test file sees neither the strict switch nor the folder
# b14  the names test runs no child suite; no test starts the real evals/run.sh
#      or a whole child suite of the real package
# b16  cases of one test file as jobs: same lines with 1 and 8, none lost;
#      pool.sh in a caller with set -e
# b17  the wayfind mutation runner reports each mutation in the order of its list
# b20  a skipped or repeated file and an empty search are a FAIL
#
# Every run is in a package of stubs in a temp dir, never in the real package:
# the runner starts this file too, so that would recurse. Expected results are
# written by hand. A missing anchor line in evals/run.sh is a FAIL of its own.
set -uo pipefail

PKG="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
RUNNER="$PKG/evals/run.sh"
NAMES=scripts/tests/goalforge-names.test.sh
COVERAGE=scripts/tests/goalforge-evals-coverage.test.sh
unset GOALFORGE_EVAL_STRICT GOALFORGE_EVAL_LOG_DIR GOALFORGE_EVAL_JOBS GOALFORGE_EVAL_FILE_LIMIT SKILL_EVAL_EMIT
W="$(mktemp -d "${TMPDIR:-/tmp}/goalforge-evals-runner.XXXXXX")"
trap 'rm -rf "$W"' EXIT
PASS=0; FAIL=0
# verdict <status> <label> [output file, shown on a FAIL]
verdict() {
  if [ "$1" -eq 0 ]; then echo "  PASS: $2"; PASS=$((PASS + 1)); return; fi
  echo "  FAIL: $2"; FAIL=$((FAIL + 1))
  [ -z "${3:-}" ] || { echo "exit code: $(rc "$3")"; cat "$3.err" "$3"; } 2>/dev/null | head -n 40 | sed 's/^/        /'
}

# ── tools and packages ──────────────────────────────────────────────────────
# NO_TOOLS: a PATH without ruff and pyright. TOOLS: the same plus empty ones.
NO_TOOLS=/usr/bin:/bin
if PATH="$NO_TOOLS" command -v ruff >/dev/null || PATH="$NO_TOOLS" command -v pyright >/dev/null; then
  NO_TOOLS="$W/base"
  mkdir "$NO_TOOLS"
  ln -s /usr/bin/* /bin/* "$NO_TOOLS" 2>/dev/null # a name in both folders is linked once
  rm -f "$NO_TOOLS/ruff" "$NO_TOOLS/pyright"
fi
for f in ruff pyright; do install -D -m 755 /dev/null "$W/tools/$f"; done
TOOLS="$W/tools:$NO_TOOLS"

# stub <package> <path> [line of bash]...: a test file that names itself in its
# output and in the file STUB_RAN, then runs the lines; it passes without lines.
stub() {
  local f="$1/$2"
  mkdir -p "$(dirname "$f")"
  printf '%s\n' '#!/usr/bin/env bash' "[ -z \"\${STUB_RAN:-}\" ] || echo '$2' >>\"\$STUB_RAN\"" "echo 'stub $2'" "${@:3}" >"$f"
}
# make_fixture <package>: one test file for each search of --suites-only, the
# coverage test, and the excluded file, which fails if it runs.
make_fixture() {
  local f
  for f in alpha/evals/run.sh evals/sib/run.sh evals/x.test.sh "$COVERAGE"; do stub "$1" $f; done
  stub "$1" evals/convert-canonical.test.sh 'exit 1'
  cp "$RUNNER" "$1/evals/run.sh"
  [ ! -d "$PKG/evals/lib" ] || cp -r "$PKG/evals/lib" "$1/evals/lib"
}
# with_listed <package>: adds the two files that GAPS_ALLOWED names, with their lines
with_listed() {
  stub "$1" evals/pass-rate-row.test.sh 'echo "  gap: b7 baseline comparison skipped (no ref)"'
  stub "$1" evals/retrospective/run.sh 'echo "gap: no installed handoff skill at /some/path -- not gated"'
}
# capture <output file> <command...>: output, stderr and exit code go to <file>, .err and .rc
capture() { "${@:2}" >"$1" 2>"$1.err" </dev/null; echo $? >"$1.rc"; }
rc() { cat "$1.rc"; }
# run <output file> <package> [VAR=value]...: evals/run.sh --suites-only
run() { capture "$1" env PATH="$TOOLS" "${@:3}" timeout 60 bash "$2/evals/run.sh" --suites-only; }
# The Results line counts exactly the result lines that were printed.
counts_ok() { grep -qxF "=== Results: $(grep -c '^  PASS: ' "$1") passed, $(grep -c '^  FAIL: ' "$1") failed ===" "$1"; }
is_green() { [ "$(rc "$1")" = 0 ] && counts_ok "$1" && ! grep -q '^  FAIL: ' "$1"; }
# only_fails <output file> <label>...: exactly these FAIL lines, exit code 1
only_fails() {
  [ "$(rc "$1")" = 1 ] && counts_ok "$1" \
    && diff <(printf '  FAIL: %s\n' "${@:2}" | sort) <(grep '^  FAIL: ' "$1" | sort) >/dev/null
}
# change_runner <package> <anchor line> <sed script>: changes the copy of run.sh in the package
change_runner() {
  sed "$3" "$RUNNER" >"$1/evals/run.sh"
  ! cmp -s "$RUNNER" "$1/evals/run.sh" && return 0
  verdict 1 "anchor line missing in evals/run.sh: $2"
  return 1
}

echo "=== goalforge-evals-runner.test.sh ==="
# ── b4: results, order, exit codes ──────────────────────────────────────────
B="$W/b4"
make_fixture "$B"
with_listed "$B"
stub "$B" alpha/evals/run.sh 'sleep 0.5' # ends last with 8 jobs, is printed first
cp -r "$B" "$W/b4-clean"
stub "$B" beta/evals/run.sh 'echo "beta broke"' 'exit 3'
stub "$B" delta/evals/run.sh 'kill -KILL "$PPID"'
stub "$B" gamma/evals/run.sh 'kill -KILL $$'
cat >"$W/b4.want" <<'EOF'
[ discovered eval suites (child, sibling, evals/*.test.sh) ]
  EXCLUDED: evals/convert-canonical.test.sh (needs external SKILL_TRIGGER_RUNNER)
  PASS: alpha/evals/run.sh
  FAIL: beta/evals/run.sh
        stub beta/evals/run.sh
        beta broke
  FAIL: delta/evals/run.sh
        no verdict: the job ended without an exit code
        stub delta/evals/run.sh
  FAIL: gamma/evals/run.sh
        stub gamma/evals/run.sh
  PASS: evals/retrospective/run.sh
        gap: no installed handoff skill at /some/path -- not gated
  PASS: evals/sib/run.sh
  PASS: evals/pass-rate-row.test.sh
        gap: b7 baseline comparison skipped (no ref)
  PASS: evals/x.test.sh
[ eval coverage test ]
  PASS: scripts/tests/goalforge-evals-coverage.test.sh
  PASS: every discovered file has one verdict
=== Results: 7 passed, 3 failed ===
EOF
# Result lines, details and the two headings; bash's own "Killed" line has a pid.
result_lines() { grep -E '^(  |\[ (discovered|eval coverage) |=== Results)' "$1" | grep -v 'Killed'; }
for jobs in 1 8; do
  run "$W/b4.$jobs" "$B" GOALFORGE_EVAL_JOBS=$jobs
  [ "$(rc "$W/b4.$jobs")" = 1 ] && diff "$W/b4.want" <(result_lines "$W/b4.$jobs") >/dev/null
  verdict $? "b4: $jobs job(s): the expected list, a FAIL for the killed job and for the one without exit code, exit 1" "$W/b4.$jobs"
done
run "$W/b4.clean" "$W/b4-clean" GOALFORGE_EVAL_JOBS=8
is_green "$W/b4.clean"
verdict $? "b4: control: the same package without the bad stubs exits 0" "$W/b4.clean"
# Two files that wait for each other pass only when they run side by side.
M="$W/meet"
make_fixture "$M"
meet() { echo ": >'$M/$1'; for _ in \$(seq \$((MEET_LIMIT * 20))); do [ ! -e '$M/$2' ] || exit 0; sleep 0.05; done; exit 1"; }
stub "$M" alpha/evals/run.sh "$(meet a b)"
stub "$M" evals/x.test.sh "$(meet b a)"
run "$W/meet.2" "$M" GOALFORGE_EVAL_JOBS=2 MEET_LIMIT=10
is_green "$W/meet.2"
verdict $? "b4: with 2 jobs two files run at the same time" "$W/meet.2"
rm -f "$M/a" "$M/b"
run "$W/meet.1" "$M" GOALFORGE_EVAL_JOBS=1 MEET_LIMIT=1
grep -qx 1 "$W/meet.1.rc" && grep -qx 1 < <(grep -c '^  FAIL: ' "$W/meet.1")
verdict $? "b4: control: with 1 job the first of the two waits in vain" "$W/meet.1"
# ── b4: pool.sh on its own ──────────────────────────────────────────────────
cat >"$W/pool-driver.sh" <<'EOF'
set -uo pipefail
DIR="$2"
. "$1" && mkdir "$DIR" && pool_init 2 "$DIR" || exit 9
# started out of order; key 10 comes last only when keys are sorted as numbers
pool_run 10 seven bash -c 'exit 7'
for job in "4 good" "3 text" "2 empty" "1 missing"; do pool_run ${job% *} ${job#* } true; done
pool_wait
rm "$DIR/1.rc" && : >"$DIR/2.rc" && echo oops >"$DIR/3.rc" || exit 9
show() { echo "$1 $2 ${4#"$DIR"/}"; [ "$2" = none ] || [[ "$3" =~ ^[0-9]+([.][0-9]+)?$ ]] || echo "bad seconds: $3"; }
pool_each show
: >"$DIR/file"
pool_init 2 "$DIR/file/sub" 2>/dev/null
echo "init in a folder that cannot be written: $?"
EOF
capture "$W/pool.out" timeout 30 bash "$W/pool-driver.sh" "$PKG/evals/lib/pool.sh" "$W/pool"
diff - "$W/pool.out" >/dev/null <<'EOF'
missing none 1.out
empty none 2.out
text none 3.out
good 0 4.out
seven 7 10.out
init in a folder that cannot be written: 1
EOF
verdict $? "b4: pool_each gives none for a missing, an empty and a non-numeric .rc file, and the code of two good jobs" "$W/pool.out"
make_fixture "$W/noinit"
echo 'pool_init() { return 1; }' 2>/dev/null >>"$W/noinit/evals/lib/pool.sh"
run "$W/noinit.out" "$W/noinit"
[ "$(rc "$W/noinit.out")" = 2 ] && ! grep -q '^=== Results' "$W/noinit.out"
verdict $? "b4: run.sh exits 2 without a Results line when pool_init fails" "$W/noinit.out"
# ── b4: TERM and INT ────────────────────────────────────────────────────────
until_ok() { local _; for _ in $(seq "$1"); do "${@:2}" && return 0; sleep 0.05; done; return 1; }
gone() { ! grep -qv '^Z' < <(ps -o stat= -p "$1"); } # <pid,pid>: a zombie counts as gone
# start_full <package> <seconds the stub sleeps>: full mode in the background, its pid in RUN_PID
start_full() {
  make_fixture "$1"
  stub "$1" alpha/evals/run.sh "sleep $2 & echo \"\$\$,\$!\" >'$1.new'; mv '$1.new' '$1.pids'; wait"
  printf '#!/bin/sh\n: >"$0.ran"\n' >"$1.emit" && chmod +x "$1.emit"
  # A background job ignores INT and hands that on; python sets it back before exec.
  python3 -c 'import os, signal, sys; signal.signal(signal.SIGINT, signal.SIG_DFL); os.execvp(sys.argv[1], sys.argv[1:])' \
    env PATH="$NO_TOOLS" SKILL_EVAL_EMIT="$1.emit" bash "$1/evals/run.sh" >"$1.out" 2>"$1.out.err" </dev/null &
  RUN_PID=$!
}
for sig in TERM:143 INT:130; do
  S="$W/${sig%:*}"
  start_full "$S" 60 # never ends by itself while the test looks
  until_ok 400 test -e "$S.pids" && kill -s "${sig%:*}" "$RUN_PID"
  until_ok 400 gone "$RUN_PID" || kill -KILL "$RUN_PID" # a runner that hangs is a FAIL, not a hang here
  wait "$RUN_PID" 2>/dev/null
  echo $? >"$S.out.rc"
  [ -e "$S.pids" ] && until_ok 20 gone "$(cat "$S.pids")"
  verdict $? "b4: after ${sig%:*} the sleeping stub and its child are gone" "$S.out"
  [ "$(rc "$S.out")" = "${sig#*:}" ] && [ ! -e "$S.emit.ran" ] && ! grep -qE '^=== Results|^\{"skill"' "$S.out"
  verdict $? "b4: after ${sig%:*} exit ${sig#*:}, no Results line, no JSON row, no emitter call" "$S.out"
  grep -qx 'stopped without a verdict: alpha/evals/run.sh' "$S.out.err"
  verdict $? "b4: after ${sig%:*} the file that was running is named" "$S.out"
done
# With 1 job the files run one by one, the biggest first: beta has ended, alpha
# sleeps, and all others still wait. Only alpha explains why the run hangs.
S="$W/one-job"
stub "$S" beta/evals/run.sh "# $(printf '%04000d' 0)"
STUB_RAN="$S.ran" GOALFORGE_EVAL_JOBS=1 start_full "$S" 60
until_ok 400 test -e "$S.pids" && kill -s TERM "$RUN_PID"
until_ok 400 gone "$RUN_PID" || kill -KILL "$RUN_PID"
wait "$RUN_PID" 2>/dev/null
echo $? >"$S.out.rc"
diff <(printf '%s\n' beta/evals/run.sh alpha/evals/run.sh) "$S.ran" >/dev/null
verdict $? "b4: control: with 1 job beta ended, alpha was running and no other file had started" "$S.out"
grep '^stopped without a verdict: ' "$S.out.err" >"$S.named"
diff <(echo 'stopped without a verdict: alpha/evals/run.sh') "$S.named" >/dev/null
verdict $? "b4: after TERM with 1 job only the running file is named, not the ended one and not the waiting ones" "$S.named"
S="$W/nosignal"
start_full "$S" 0
wait "$RUN_PID"
echo $? >"$S.out.rc"
[ -e "$S.emit.ran" ] && grep -q '^=== Results' < <(tail -n 2 "$S.out" | head -n 1) && grep -q '^{"skill"' < <(tail -n 1 "$S.out")
verdict $? "b4: control: without a signal: Results line, JSON row and emitter call" "$S.out"

# ── b5: time, slowest files, limit ──────────────────────────────────────────
P="$W/b5"
make_fixture "$P"
stub "$P" alpha/evals/run.sh 'sleep 2'
run "$W/b5.low" "$P" GOALFORGE_EVAL_JOBS=2 GOALFORGE_EVAL_FILE_LIMIT=1 &
run "$W/b5.high" "$P" GOALFORGE_EVAL_JOBS=2 GOALFORGE_EVAL_FILE_LIMIT=100 &
wait
sed -nE 's/^slowest: [0-9.]+ //p' "$W/b5.high" >"$W/b5.slowest"
[ "$(head -n 1 "$W/b5.slowest")" = alpha/evals/run.sh ] \
  && diff <(printf '%s\n' alpha/evals/run.sh evals/sib/run.sh evals/x.test.sh "$COVERAGE" | sort) <(sort "$W/b5.slowest") >/dev/null
verdict $? "b5: four files give one slowest line each, the slow file first" "$W/b5.high"
grep -qx 5 < <(grep -c '^slowest: ' "$W/b4.clean")
verdict $? "b5: six files give five slowest lines" "$W/b4.clean"
timed() { is_green "$1" && [ "$(grep -cE '^time: [0-9]+ s, 2 jobs$' "$1")" = 1 ] && grep -q '^=== Results' < <(tail -n 1 "$1"); }
timed "$W/b5.low" && [ "$(grep -c 'WARN:' "$W/b5.low")" = 1 ] \
  && grep -qE '^WARN: alpha/evals/run\.sh took [0-9.]+ s \(limit 1 s\)$' "$W/b5.low"
verdict $? "b5: low limit: exit 0, one time line, one WARN line that names the slow file, the Results line is last" "$W/b5.low"
timed "$W/b5.high" && ! grep -q 'WARN:' "$W/b5.high"
verdict $? "b5: control: the high limit gives the same without a WARN line" "$W/b5.high"

# ── b9: strict mode ─────────────────────────────────────────────────────────
Q="$W/b4-clean" # holds both listed lines
stub "$Q" alpha/evals/run.sh
run "$W/b9.listed" "$Q" GOALFORGE_EVAL_STRICT=1
is_green "$W/b9.listed"
verdict $? "b9: control: only listed lines and both tools: strict exits 0" "$W/b9.listed"
# strict_case <name> <package> <PATH> <FAIL label>...: red with strict, green without
strict_case() {
  local out="$W/b9.$1"
  run "$out" "$2" PATH="$3" GOALFORGE_EVAL_STRICT=1
  only_fails "$out" "${@:4}"
  verdict $? "b9: $1: strict exits 1 with exactly the expected FAIL lines" "$out"
  run "$out.off" "$2" PATH="$3"
  is_green "$out.off"
  verdict $? "b9: $1: exits 0 without strict" "$out.off"
}
strict_case tools "$Q" "$NO_TOOLS" "strict: ruff is not installed" "strict: pyright is not installed"
cp -r "$Q" "$W/b9-stale"
rm -r "$W/b9-stale/evals/retrospective"
strict_case stale-list "$W/b9-stale" "$TOOLS" "strict: GAPS_ALLOWED names a missing file: evals/retrospective/run.sh"
U="$W/b9-unlisted"
cp -r "$Q" "$U"
stub "$U" alpha/evals/run.sh 'echo "    gap: alpha is not measured"'
stub "$U" evals/x.test.sh 'echo "  SKIP: x needs another user"'
stub "$U" evals/sib/run.sh 'echo "gap: b7 baseline comparison skipped (listed for another file)"'
stub "$U" evals/pass-rate-row.test.sh 'echo "  gap: b7 baseline comparison skipped (no ref)"' 'echo "  gap: b8 skipped"'
strict_case unlisted "$U" "$TOOLS" \
  "strict: alpha/evals/run.sh: gap: alpha is not measured" "strict: evals/x.test.sh: SKIP: x needs another user" \
  "strict: evals/sib/run.sh: gap: b7 baseline comparison skipped (listed for another file)" "strict: evals/pass-rate-row.test.sh: gap: b8 skipped"
grep -qxF '        SKIP: x needs another user' "$W/b9.unlisted.off"
verdict $? "b9: the SKIP line of a passing file is shown like a gap line" "$W/b9.unlisted.off"

# ── b9: no Python bytecode in the package ───────────────────────────────────
# A cache folder in the package is a change that the next check of the package
# sees. The stub imports a module that lies beside it and writes down what it saw.
K="$W/bytecode"
make_fixture "$K"
stub "$K" alpha/evals/run.sh 'cd "$(dirname "$0")" && python3 -c "import helper" || exit 1' \
  'printf "%s\n" "${PYTHONDONTWRITEBYTECODE-unset}" "${PYTHONPYCACHEPREFIX-unset}" >"$SEEN"'
echo 'VALUE = 1' >"$K/alpha/evals/helper.py"
cp -r "$K" "$W/bytecode-set"
cp -r "$K" "$W/bytecode-direct"
no_bytecode() { find "$1" -name __pycache__ -o -name '*.pyc' >"$1.found" && cmp -s /dev/null "$1.found"; }
# The suite that starts this file sets these variables too; then a run.sh that
# does nothing about bytecode would pass.
(
  unset PYTHONDONTWRITEBYTECODE PYTHONPYCACHEPREFIX
  SEEN="$W/b9.direct.seen" capture "$W/b9.direct" bash "$W/bytecode-direct/alpha/evals/run.sh"
  run "$W/b9.bytecode" "$K" SEEN="$W/b9.bytecode.seen"
  run "$W/b9.bytecode-set" "$W/bytecode-set" SEEN="$W/b9.bytecode-set.seen" PYTHONDONTWRITEBYTECODE=1
)
[ "$(rc "$W/b9.direct")" = 0 ] && ! no_bytecode "$W/bytecode-direct"
verdict $? "b9: control: the stub on its own, without run.sh, leaves bytecode" "$W/b9.direct"
is_green "$W/b9.bytecode" && [ -s "$W/b9.bytecode.seen" ] && no_bytecode "$K"
verdict $? "b9: run.sh leaves no bytecode in the package" "$K.found"
# Both variables together make every start of Python about four times slower.
{ read -r dont_write && read -r prefix; } <"$W/b9.bytecode-set.seen"
is_green "$W/b9.bytecode-set" && no_bytecode "$W/bytecode-set" && [ "$dont_write" = unset ] \
  && [[ "$prefix" == /* && "$prefix/" != "$W/bytecode-set/"* ]]
verdict $? "b9: the same when the caller sets PYTHONDONTWRITEBYTECODE=1: a test file sees it unset, and a cache folder outside the package" "$W/b9.bytecode-set.seen"

# ── b13: log folder ─────────────────────────────────────────────────────────
L="$W/b13"
make_fixture "$L"
with_listed "$L"
stub "$L" alpha/evals/run.sh 'env | grep ^GOALFORGE_EVAL_ | cut -d= -f1'
logs_ok() { # <log folder>: one log per test file with its output, and the log of run.sh
  local f
  for f in alpha/evals/run.sh evals/{pass-rate-row,x}.test.sh evals/{retrospective,sib}/run.sh "$COVERAGE"; do
    grep -qxF "stub $f" "$1/${f//\//__}.out" || return 1
  done
  grep -qxF '  PASS: every discovered file has one verdict' "$1/evals__run.sh.out" && [ "$(find "$1" -name '*.out' | wc -l)" = 7 ]
}
mkdir "$W/log-empty" "$W/log-old"
echo old >"$W/log-old/x.out"
log_run() { run "$W/b13.$1" "$L" GOALFORGE_EVAL_STRICT=1 GOALFORGE_EVAL_LOG_DIR="$W/log-$1" STUB_RAN="$W/b13.$1.ran"; }
for d in missing empty; do
  log_run $d
  is_green "$W/b13.$d" && logs_ok "$W/log-$d" 2>/dev/null
  verdict $? "b13: log folder $d: one log per test file and evals__run.sh.out" "$W/b13.$d"
done
log_run old
[ "$(rc "$W/b13.old")" = 2 ] && grep -qxF "log folder holds old logs: $W/log-old" "$W/b13.old.err" \
  && [ ! -e "$W/b13.old.ran" ] && [ "$(cat "$W/log-old"/*)" = old ] && [ "$(wc -l <"$W/b13.empty.ran")" = 6 ]
verdict $? "b13: with an old log: exit 2, names the folder, runs nothing (with an empty folder six files ran)" "$W/b13.old"
sees() { grep -cxE 'GOALFORGE_EVAL_(STRICT|LOG_DIR)' "$1/alpha__evals__run.sh.out" 2>/dev/null || true; }
grep -qx 0 < <(sees "$W/log-empty")
verdict $? "b13: a test file sees neither the strict switch nor the log folder" "$W/b13.empty"
UNSET='unset GOALFORGE_EVAL_STRICT GOALFORGE_EVAL_LOG_DIR'
if change_runner "$L" "$UNSET" "/^ *$UNSET/d"; then
  log_run nounset
  grep -qx 2 < <(sees "$W/log-nounset")
  verdict $? "b13: known-bad: without the unset line the test file sees both" "$W/b13.nounset"
fi

# ── b14: nothing runs twice ─────────────────────────────────────────────────
R="$W/b14"
stub "$R/packages/goalforge" alpha/evals/run.sh
mkdir -p "$R/packages/goalforge/scripts/tests" "$R/scripts"
echo 'exit 0' >"$R/scripts/goalforge-generate.sh"
echo 'raise SystemExit(0)' >"$W/validator.py"
names_run() { # <copy of the names test> <tag>: 0 when it ran to its end; child suites leave marks in <tag>.ran
  cp "$1" "$R/packages/goalforge/$NAMES"
  capture "$W/$2" env GOALFORGE_VALIDATE_SKILL="$W/validator.py" STUB_RAN="$W/$2.ran" timeout 60 bash "$R/packages/goalforge/$NAMES"
  grep -q '^Results: ' "$W/$2"
}
names_run "$PKG/$NAMES" b14.names && [ ! -e "$W/b14.names.ran" ]
verdict $? "b14: the names test runs to its end and starts no child suite" "$W/b14.names"
sed '/^echo "Results: /i for suite in "$PKG"/*/evals/run.sh; do bash "$suite"; done' "$PKG/$NAMES" >"$W/names.loop.sh"
names_run "$W/names.loop.sh" b14.loop && [ -s "$W/b14.loop.ran" ]
verdict $? "b14: known-bad: the names test with the old loop starts one" "$W/b14.loop"
# starts_real_runner <test file>...: prints each line that starts evals/run.sh or a
# child suite of the package that holds the test file, by path or by a variable
# with that path. Two suites read --case and then run one case: that command is
# allowed, and only that one, not the rest of its line.
CASE_SUITES='(trace-substrate|retrospective)/'
starts_real_runner() {
  local f roots path runners allowed
  # suite_vars <suite folder>: the variables of $f that hold the path of such a run.sh
  suite_vars() {
    sed -nE "s#^ *(\w+=|for \w+ in )\"?\\$\{?$path/$1run\.sh\"?(; *do.*)?\$#\1#p" "$f" | sed -E 's/^for //; s/( in |=)$//' | paste -sd '|'
  }
  for f in "$@"; do
    roots="$(grep -v mktemp "$f" | sed -nE 's/^ *(\w+)="?\$\(cd .*/\1/p' | paste -sd '|')"
    path="(${roots:-none})\}?\"?(/[^ \";]+)?/evals"
    runners="$(suite_vars '([^ ";/]+/)?')"
    allowed="$(suite_vars "$CASE_SUITES")"
    sed -E "s#\"?\\$\{?($path/${CASE_SUITES}run\.sh|(${allowed:-none})\}?)\"? +--case #one_case #g" "$f" \
      | grep -nE "^[^#]*\b(bash|sh|exec|source) +([-+][^ ]+ +([a-z]+ +)?)*\"?\\$\{?($path/([^ \"/]+/)?run\.sh|(${runners:-none})\}?(\"|[ ;)]|\$))" \
      | sed "s#^#$f:#" || true
  done
}
# scan_package <package>: every file that evals/run.sh starts
scan_package() { starts_real_runner "$1"/{evals,hooks/tests,scripts/tests}/*.test.sh "$1"/*/evals/run.sh "$1"/evals/*/run.sh 2>&1; }
scan_package "$PKG" >"$W/b14.scan"
cmp -s /dev/null "$W/b14.scan"
verdict $? "b14: no test file starts the evals/run.sh or a child suite of the real package" "$W/b14.scan"
# The same small test file with three starts; %s keeps them out of the scan of this file.
SAMPLE='PKG="$(cd "$(dirname "$0")/../.." && pwd)"\nRUNNER="$PKG/evals/run.sh"\nT="$(mktemp -d)"\n%s\n'
sample() { printf "$SAMPLE" "bash $*" >"$W/sample"; starts_real_runner "$W/sample" 2>&1 | wc -l; }
# sample_is <number> <word>...: sample finds that many starts. Stored first, because each call writes the same file.
sample_is() { local n; n="$(sample "${@:2}")" && grep -qx "$1" <<<"$n"; }
sample_is 1 '"$PKG/evals/run.sh"' && sample_is 1 '"$RUNNER" --suites-only'
verdict $? "b14: known-bad: a start by path and one by variable are found"
sample_is 1 '"$PKG/spec/evals/run.sh"' && sample_is 1 '"$PKG/evals/sib/run.sh" >"$T/out"' \
  && sample_is 1 $':\nfor s in "$PKG"/*/evals/run.sh; do bash "$s"; done'
verdict $? "b14: known-bad: a start of a child suite by path and one in a loop are found"
sample_is 1 '-x "$PKG/evals/run.sh"' && sample_is 1 '-euo pipefail "$RUNNER"'
verdict $? "b14: known-bad: a start with bash options is found"
sample_is 1 '"$PKG/evals/run.sh" --case e' && sample_is 1 '"$RUNNER" --case e' \
  && sample_is 1 '"$PKG/evals/sib/run.sh" --case e'
verdict $? "b14: known-bad: --case does not excuse evals/run.sh or a suite that does not read it"
sample_is 1 '"$PKG/evals/trace-substrate/run.sh" --case e; bash' '"$RUNNER"' \
  && sample_is 1 '"$RUNNER"; bash' '"$PKG/evals/retrospective/run.sh" --case e' \
  && sample_is 1 '"$PKG/evals/trace-substrate/run.sh"; echo --case e'
verdict $? "b14: known-bad: --case excuses no other command of its line"
sample_is 0 '"$PKG/evals/trace-substrate/run.sh" --case e' && sample_is 0 '-x "$PKG/evals/retrospective/run.sh" --case e' \
  && sample_is 0 $':\nSUITE="$PKG/evals/trace-substrate/run.sh"\nbash "$SUITE" --case e'
verdict $? "b14: control: one case of a child suite is allowed"
sample_is 0 '"$T/pkg/evals/run.sh"'
verdict $? "b14: control: a start in a copy in a temp dir is allowed"
make_fixture "$W/b14-child"
stub "$W/b14-child" hooks/tests/x.test.sh
sample '"$PKG/evals/run.sh"' >/dev/null
for f in alpha/evals/run.sh evals/sib/run.sh; do cp "$W/sample" "$W/b14-child/$f"; done
scan_package "$W/b14-child" >"$W/b14.child"
diff <(printf "$W/b14-child/%s\n" alpha/evals/run.sh evals/sib/run.sh) <(cut -d: -f1 "$W/b14.child") >/dev/null
verdict $? "b14: known-bad: a start in each kind of child suite is found" "$W/b14.child"

# ── b16: cases of one test file as jobs ─────────────────────────────────────
cat >"$W/small.test.sh" <<'EOF'
# small.test.sh <pool.sh> <empty folder> <case>...
set -uo pipefail
PASS=0; FAIL=0; STARTED=0; SEEN=0
POOL_PASS=0; POOL_FAIL=0; POOL_LOST=0
ok()  { echo "  PASS: $1"; PASS=$((PASS+1)); }
bad() { echo "  FAIL: $1"; FAIL=$((FAIL+1)); }
why() { echo "      - $1"; }
slow()   { sleep 0.5; ok "slow ends last and is printed first"; }
mixed()  { ok "mixed, first line"; why "a detail"; bad "mixed, second line"; }
killed() { ok "killed, before its end"; kill -KILL $BASHPID; }
silent() { echo "no result line"; }
code()   { ok "code, before its end"; return 3; }
good()   { ok "good"; }
. "$1" && pool_init "$GOALFORGE_CASE_JOBS" "$2" || exit 9
ok "a check of the caller"
for c in "${@:3}"; do STARTED=$((STARTED+1)); pool_run "$STARTED" "case $c" "$c"; done
pool_wait
show() { SEEN=$((SEEN+1)); pool_print_checks "$@"; }
pool_each show
if [ "$POOL_LOST" -eq 0 ] && [ "$SEEN" -eq "$STARTED" ]; then ok "every started case gave a result"
else bad "every started case gave a result ($STARTED started, $SEEN reported, $POOL_LOST lost)"; fi
echo "Results: $((PASS+POOL_PASS)) passed, $((FAIL+POOL_FAIL)) failed"
[ "$((FAIL+POOL_FAIL))" -eq 0 ]
EOF
cat >"$W/small.want" <<'EOF'
  PASS: a check of the caller
  PASS: slow ends last and is printed first
  PASS: mixed, first line
      - a detail
  FAIL: mixed, second line
  PASS: killed, before its end
  FAIL: case killed: no result (exit none)
no result line
  FAIL: case silent: no result (exit 0)
  PASS: code, before its end
  FAIL: case code: no result (exit 3)
  PASS: good
  FAIL: every started case gave a result (6 started, 6 reported, 3 lost)
Results: 6 passed, 5 failed
EOF
small() { # <jobs> <tag> <case>...
  capture "$W/small.$2" env GOALFORGE_CASE_JOBS="$1" timeout 30 bash "$W/small.test.sh" "$PKG/evals/lib/pool.sh" "$W/small.$2.d" "${@:3}"
}
for jobs in 1 8; do
  small $jobs $jobs slow mixed killed silent code good
  [ "$(rc "$W/small.$jobs")" = 1 ] && diff "$W/small.want" "$W/small.$jobs" >/dev/null
  verdict $? "b16: $jobs job(s): the lines of the cases in their order, a FAIL for each case without a result, exit 1" "$W/small.$jobs"
done
small 8 clean slow good
[ "$(rc "$W/small.clean")" = 0 ] && diff - "$W/small.clean" >/dev/null <<'EOF'
  PASS: a check of the caller
  PASS: slow ends last and is printed first
  PASS: good
  PASS: every started case gave a result
Results: 4 passed, 0 failed
EOF
verdict $? "b16: control: the same file without the bad cases exits 0" "$W/small.clean"
cat >"$W/set-e-driver.sh" <<'EOF'
set -euo pipefail
. "$1"
pool_init 2 "$2"
killed() { sleep 0.3; kill -KILL $BASHPID; }
pool_run 1 seven bash -c 'sleep 1; exit 7'
pool_run 2 killed killed # ends first: only its shell itself fails, that of seven may write 7 and end with 0
pool_run 3 good true # waits for the end of killed
pool_wait
show() { echo "$1 $2"; }
pool_each show
pool_run 4 sleeper sleep 30
kill() { builtin kill "$@"; return 1; } # as for a process that has just ended
pool_stop
echo "the caller is still running"
EOF
capture "$W/set-e" timeout 5 bash "$W/set-e-driver.sh" "$PKG/evals/lib/pool.sh" "$W/set-e.d"
[ "$(rc "$W/set-e")" = 0 ] && diff - "$W/set-e" >/dev/null <<'EOF'
seven 7
killed none
good 0
the caller is still running
EOF
verdict $? "b16: pool.sh in a caller with set -e: failed jobs keep their codes and do not end the caller" "$W/set-e"

# ── b17: the wayfind mutation runner ────────────────────────────────────────
Y="$W/wayfind/evals"
mkdir -p "$Y" "$W/evals"
cp -r "$PKG/evals/lib" "$W/evals/lib"
cp "$PKG/wayfind/evals/mutate.sh" "$Y/mutate.sh"
sed -n "/^MUTATIONS=(/,/^)/s/^  '\([^|]*\)|.*/\1/p" "$Y/mutate.sh" >"$W/mutations"
# This run.sh finds every mutation but $MISSED. Its first call ends last, so a
# report in the order of the ends is not the order of the list.
cat >"$Y/run.sh" <<'EOF'
mkdir "$FIRST" 2>/dev/null && sleep 0.5
sed 's/.*/FAIL [&]/' "$LIST" | grep -vxF "FAIL [${MISSED:-}]"
exit 1
EOF
mutate() { # <tag> <script> [VAR=value]...
  capture "$W/b17.$1" env -u WAYFIND_MUTATE_JOBS FIRST="$W/b17.$1.first" LIST="$W/mutations" \
    SKILL_MD="$PKG/wayfind/SKILL.md" "${@:3}" timeout 60 bash "$Y/$2"
}
# mutate_is <output file> <exit code> [failed mutation]...: all others are ok, in the order of the list
mutate_is() {
  local failed
  failed="$(printf '%s\n' "${@:3}")"
  [ "$(rc "$1")" = "$2" ] && [ "$(sed -nE 's/^FAIL \[mutate:([^]]*)\]:.*/\1/p' "$1" "$1.err")" = "$failed" ] \
    && diff <(grep -vxF "$failed" "$W/mutations") <(sed -nE 's/^ok +\[mutate:(.*)\]$/\1/p' "$1") >/dev/null
}
mutate one mutate.sh WAYFIND_MUTATE_JOBS=1
[ "$(wc -l <"$W/mutations")" = 29 ] && mutate_is "$W/b17.one" 0
verdict $? "b17: 1 job: the 29 mutations are ok in the order of the list" "$W/b17.one"
mutate default mutate.sh
mutate_is "$W/b17.default" 0 && cmp -s "$W/b17.one" "$W/b17.default"
verdict $? "b17: the default number of jobs gives the same lines" "$W/b17.default"
sed '/^run_one() {$/a [ "$1" != doc-fog-precision ] || kill -KILL $BASHPID' "$Y/mutate.sh" >"$Y/mutate-killed.sh"
if cmp -s "$Y/mutate.sh" "$Y/mutate-killed.sh"; then verdict 1 "anchor line missing in wayfind/evals/mutate.sh: run_one() {"; fi
mutate killed mutate-killed.sh
mutate_is "$W/b17.killed" 1 doc-fog-precision
verdict $? "b17: a killed job: exit 1, its mutation failed, the 28 others are ok" "$W/b17.killed"
grep -vF 'No pre-slicing' "$PKG/wayfind/SKILL.md" >"$W/no-marker.md"
mutate vacuous mutate.sh SKILL_MD="$W/no-marker.md" MISSED=doc-fog-precision
mutate_is "$W/b17.vacuous" 1 doc-fog-precision doc-no-pre-slicing \
  && grep -q '^FAIL \[mutate:doc-no-pre-slicing\]:.*vacuous' < <(cat "$W/b17.vacuous" "$W/b17.vacuous.err")
verdict $? "b17: an undetected mutation and one without its marker line: exit 1, both failed, the second is called vacuous" "$W/b17.vacuous"

# ── b20: every file once, no empty search ───────────────────────────────────
V="$W/b20"
make_fixture "$V"
run "$W/b20.same" "$V"
is_green "$W/b20.same" && grep -qxF '  PASS: every discovered file has one verdict' "$W/b20.same"
verdict $? "b20: control: the unchanged package exits 0" "$W/b20.same"
empty_search() { # <tag> <folder without a test file> <pattern>
  cp -r "$V" "$W/$1"
  mv "$W/$1/$2" "$W/$1.gone"
  run "$W/$1.out" "$W/$1"
  only_fails "$W/$1.out" "search found no file: $3"
  verdict $? "b20: no file for $3: exit 1, the search is named" "$W/$1.out"
}
empty_search b20-child alpha '*/evals/run.sh'
empty_search b20-sibling evals/sib 'evals/*/run.sh'
if change_runner "$V" 'start_test_file "$rel"' \
  's|^\( *\)start_test_file "$rel"$|\1case "$rel" in alpha/*) ;; evals/x.test.sh) start_test_file "$rel"; start_test_file "$rel" ;; *) start_test_file "$rel" ;; esac|'; then
  run "$W/b20.skip" "$V"
  only_fails "$W/b20.skip" "every discovered file has one verdict (missing: alpha/evals/run.sh; twice: evals/x.test.sh)"
  verdict $? "b20: one file skipped and one run twice: exit 1, both are named" "$W/b20.skip"
fi
echo "=== Results: $PASS passed, $FAIL failed ==="
[ "$FAIL" -eq 0 ]
