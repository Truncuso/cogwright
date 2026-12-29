# shellcheck shell=bash
# pool.sh — run jobs side by side and report them in a fixed order. Source it;
# loading it does nothing. Needs bash 5 and ps.
#
#   pool_jobs <cap>                   print the default number of jobs: the CPU count, at most <cap>
#   pool_init <jobs> <dir>            start an empty pool; 1 when <dir> cannot be written
#   pool_run <key> <label> <cmd...>   wait for a free place, then start the job; <key> is a number
#   pool_wait                         wait for all jobs
#   pool_each <function>              call <function> <label> <exit code|none> <seconds> <output file>
#                                     for each job, in the order of the keys
#   pool_print_checks <label> <code> <seconds> <output file>
#                                     a <function> for pool_each when a job prints lines
#                                     "  PASS: ..." and "  FAIL: ...": prints them and counts
#                                     them in POOL_PASS and POOL_FAIL. A job that failed or
#                                     has no such line is a FAIL and is counted in POOL_LOST
#   pool_stop                         end all running jobs and everything they started
#
# The output of a job is <dir>/<key>.out, its exit code <dir>/<key>.rc. A job must
# not call pool_run itself: it would wait for a place that it holds.
#
# Only a number in the .rc file is an exit code. The file is missing when the job
# was killed and empty when the disk is full; both are "none", never a success.
#
# The caller may use set -e: a failed job does not end it. In the job set -e has
# no effect, so the job must check its own commands.

pool_jobs() {
  local n
  n="$(nproc 2>/dev/null || getconf _NPROCESSORS_ONLN 2>/dev/null || echo 1)"
  echo $((n < $1 ? n : $1))
}

pool_init() {
  POOL_JOBS="$1"
  POOL_DIR="$2"
  POOL_KEYS=()
  POOL_LABELS=()
  POOL_PIDS=()
  POOL_PASS=0
  POOL_FAIL=0
  POOL_LOST=0
  # a full disk still creates files, so look whether the text arrived
  mkdir -p "$POOL_DIR" && echo ok >"$POOL_DIR/probe" && [ -s "$POOL_DIR/probe" ] && rm "$POOL_DIR/probe" || return 1
}

pool_run() {
  local key="$1" label="$2"
  shift 2
  # no <(...) here: in bash 5.3 "wait -n" returns at once for it, and the loop spins
  while [ "$(jobs -pr | wc -l)" -ge "$POOL_JOBS" ]; do
    wait -n 2>/dev/null || true
  done
  rm -f "$POOL_DIR/$key.rc" "$POOL_DIR/$key.time"
  # The shell of the caller starts the job, so the job is its child and a trap
  # of the caller can find it. The job must not read the input of the caller.
  (
    start="${EPOCHREALTIME//[!0-9]/}"
    code=0
    "$@" || code=$?
    tenths=$(((${EPOCHREALTIME//[!0-9]/} - start) / 100000))
    echo "$((tenths / 10)).$((tenths % 10))" >"$POOL_DIR/$key.time"
    echo "$code" >"$POOL_DIR/$key.rc"
  ) >"$POOL_DIR/$key.out" 2>&1 </dev/null &
  POOL_PIDS+=("$!")
  POOL_KEYS+=("$key")
  POOL_LABELS[key]="$label"
}

pool_wait() {
  local pid
  for pid in "${POOL_PIDS[@]}"; do wait "$pid" 2>/dev/null || true; done
}

pool_each() {
  local key keys code seconds
  mapfile -t keys < <(printf '%s\n' "${POOL_KEYS[@]}" | sort -n)
  for key in "${keys[@]}"; do
    code="$(cat "$POOL_DIR/$key.rc" 2>/dev/null)" || true
    [[ "$code" =~ ^[0-9]+$ ]] || code=none
    seconds="$(cat "$POOL_DIR/$key.time" 2>/dev/null)" || true
    "$1" "${POOL_LABELS[key]}" "$code" "${seconds:-0.0}" "$POOL_DIR/$key.out"
  done
}

pool_print_checks() {
  local passed failed
  cat "$4"
  passed="$(grep -c '^  PASS: ' "$4")" || true
  failed="$(grep -c '^  FAIL: ' "$4")" || true
  if [ "$2" != 0 ] || [ $((passed + failed)) -eq 0 ]; then
    echo "  FAIL: $1: no result (exit $2)"
    failed=$((failed + 1))
    POOL_LOST=$((POOL_LOST + 1))
  fi
  POOL_PASS=$((POOL_PASS + passed))
  POOL_FAIL=$((POOL_FAIL + failed))
}

# Prints the given process ids and those of all their descendants.
pool_tree() {
  ps -Ao pid=,ppid= | awk -v roots="$*" '
    { kids[$2] = kids[$2] " " $1 }
    END {
      n = split(roots, queue, " ")
      for (i = 1; i <= n; i++) {
        print queue[i]
        m = split(kids[queue[i]], found, " ")
        for (j = 1; j <= m; j++) queue[++n] = found[j]
      }
    }'
}

# Ending only the job would leave its children running, and a process group does
# not hold them all: timeout(1) makes its own. TERM lets tests remove their temp
# dirs. There is no plain wait here: a job that ignores TERM would block it.
pool_stop() {
  local pids
  mapfile -t pids < <(jobs -pr)
  [ "${#pids[@]}" -gt 0 ] || return 0
  mapfile -t pids < <(pool_tree "${pids[@]}")
  kill -TERM "${pids[@]}" 2>/dev/null || true
  for _ in {1..20}; do
    kill -0 "${pids[@]}" 2>/dev/null || return 0
    sleep 0.1
  done
  mapfile -t pids < <(pool_tree "${pids[@]}")
  kill -KILL "${pids[@]}" 2>/dev/null || true
}
