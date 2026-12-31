#!/usr/bin/env bash
# pass-rate-row.test.sh -- the pass-rate row of packages/goalforge/evals/run.sh
# (feature goalforge-eval-pass-rate, wp-01).
#
# b1  default mode ends in one 6-key JSON row; rate matches the Results line
# b2  --suites-only prints no row; the Results line stays last
# b3  exit code is identical across SKILL_EVAL_EMIT unset / ok / failing+noisy /
#     non-executable; the row stays the last stdout line
# b4  forward argv matches the row; no call when unset, empty or non-executable;
#     emitter output never reaches stdout
# b5  harness_sha / commit_sha match an independent recompute in a git fixture;
#     both empty outside git; inside a repo that tracks no evals/ file,
#     harness_sha is e3b0c44298fc and commit_sha is empty
# b6  one forward per top-level run with a nested run.sh; a sabotage copy
#     without the consume-and-unset records two
# b7  stdout is unchanged apart from the trailing row line, against the run.sh at
#     the merge-base with --baseline <ref> (a trailing row in the baseline output
#     is stripped too, so the check keeps working after the row has merged);
#     without --baseline it prints a gap and counts neither PASS nor FAIL
# b8  a hanging emitter is cut off: the run still ends in the row, same exit
#
# Usage: pass-rate-row.test.sh [--baseline <ref>]
#
# Never runs run.sh on the real package tree (the harness discovers this file,
# so that would recurse): every run is on a mktemp fixture at
# <tmp>/<name>/repo/packages/goalforge (>= 2 levels below the mktemp root, so
# run.sh's plans scan of $SKILL_DIR/../.. stays inside the fixture). Fixture
# default-mode runs FAIL most structural checks (no real SKILL.md files); that
# is irrelevant here, the row is compared with the Results line of the same run.
set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PKG="$(cd "$HERE/.." && pwd)"
RUNNER="$PKG/evals/run.sh"

BASELINE=""
while [ $# -gt 0 ]; do
  case "$1" in
    --baseline) BASELINE="${2:-}"; [ -n "$BASELINE" ] || { echo "usage: --baseline needs a ref" >&2; exit 2; }; shift 2 ;;
    *) echo "usage: $0 [--baseline <ref>]" >&2; exit 2 ;;
  esac
done

WORK="$(mktemp -d "${TMPDIR:-/tmp}/goalforge-pass-rate-row.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
# a non-git fixture must not find a git repo above the mktemp root
export GIT_CEILING_DIRECTORIES="$WORK"

PASS=0
FAIL=0
pass() { echo "  PASS: $1"; PASS=$((PASS + 1)); }
fail() { echo "  FAIL: $1"; FAIL=$((FAIL + 1)); }

if ! command -v jq >/dev/null 2>&1; then
  echo "=== pass-rate-row.test.sh ==="
  fail "jq is required by this test"
  echo ""
  echo "=== Results: $PASS passed, $FAIL failed ==="
  exit 1
fi

NOISE_OUT="stub-emitter-stdout-noise"
NOISE_ERR="stub-emitter-stderr-noise"
RESULTS_RE='^=== Results: [0-9]+ passed, [0-9]+ failed ===$'

stub() { # <path> <exit code>
  mkdir -p "$(dirname "$1")"
  printf '#!/usr/bin/env bash\necho "stub %s"\nexit %s\n' "$1" "$2" > "$1"
  chmod +x "$1"
}

pk() { echo "$1/repo/packages/goalforge"; }

# A fixture package: <root>/repo/packages/goalforge with a copy of run.sh, its
# lib and stub suites, one for each folder that run.sh searches; the EXCLUDED file
# must exist or the run FAILs on it.
make_pkg() { # <root> [run.sh to copy]
  local p; p="$(pk "$1")"
  mkdir -p "$p/evals"
  cp "${2:-$RUNNER}" "$p/evals/run.sh"
  cp -R "$PKG/evals/lib" "$p/evals/lib"
  stub "$p/evals/a.test.sh" 0
  stub "$p/evals/convert-canonical.test.sh" 0
  stub "$p/alpha/evals/run.sh" 0
  stub "$p/evals/sib/run.sh" 0
  stub "$p/hooks/tests/y.test.sh" 0
  stub "$p/scripts/tests/goalforge-evals-coverage.test.sh" 0
}

git_commit_fixture() { # <root>: a git repo of the fixture, everything committed
  local r="$1/repo"
  GIT_CONFIG_GLOBAL=/dev/null git -C "$r" -c init.defaultBranch=main init -q
  GIT_CONFIG_GLOBAL=/dev/null git -C "$r" add packages
  GIT_CONFIG_GLOBAL=/dev/null git -C "$r" -c user.name=fixture -c user.email=fixture@example.invalid \
    -c commit.gpgsign=false -c core.hooksPath=/dev/null commit -q -m fixture
}

mk_emitter() { # <path> <exit> <argv file>: records argv, prints on both streams
  cat > "$1" <<EOF
#!/usr/bin/env bash
echo "\$*" >> "$3"
echo "$NOISE_OUT"
echo "$NOISE_ERR" >&2
exit $2
EOF
  chmod +x "$1"
}

# run_rs <fixture root> <stdout file> <stderr file> <emit mode> [args...]
# emit mode: "-" = SKILL_EVAL_EMIT unset, anything else (also "") = its value.
run_rs() {
  local d o e m
  d="$(pk "$1")"; o="$2"; e="$3"; m="$4"; shift 4
  if [ "$m" = "-" ]; then
    timeout 300 env -u SKILL_EVAL_EMIT bash "$d/evals/run.sh" "$@" </dev/null >"$o" 2>"$e"
  else
    timeout 300 env SKILL_EVAL_EMIT="$m" bash "$d/evals/run.sh" "$@" </dev/null >"$o" 2>"$e"
  fi
}

is_row() { # stdin: one line; 0 iff it is a valid C1 row
  jq -e '
    type == "object"
    and (keys_unsorted == ["skill","skill_name","last_pass_rate","harness_sha","ts","commit_sha"])
    and .skill == "packages/goalforge" and .skill_name == "goalforge"
    and (.last_pass_rate | type == "number") and .last_pass_rate >= 0 and .last_pass_rate <= 1
    and ([.harness_sha, .ts, .commit_sha] | all(type == "string"))
    and (.ts | test("^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$"))
  ' >/dev/null 2>&1
}

row_lines() { # <stdout file>: count of lines that parse as an object with a skill key
  jq -R -c 'fromjson? | select(type == "object" and has("skill"))' "$1" 2>/dev/null | wc -l
}

# Emitter recompute recipe (skill-eval-emit.sh header), rooted at the git toplevel.
recompute_harness_sha() { # <git repo root>
  git -C "$1" ls-files -s -- packages/goalforge/evals/ \
    | awk -F'\t' '{split($1,a," "); if (a[3]=="0") print substr($0, index($0,"\t")+1), a[2]}' \
    | LC_ALL=C sort | sha256sum | cut -c1-12
}

echo "=== pass-rate-row.test.sh ==="

# ── fixtures ───────────────────────────────────────────────────────────────
PLAIN="$WORK/plain";     make_pkg "$PLAIN"
FAILING="$WORK/failing"; make_pkg "$FAILING"; stub "$(pk "$FAILING")/evals/bad.test.sh" 1; git_commit_fixture "$FAILING"
OUT="$WORK/out"; mkdir -p "$OUT"

# ── b1: default-mode row ───────────────────────────────────────────────────
echo "[ b1: default mode ends in the row ]"
run_rs "$FAILING" "$OUT/b1.out" "$OUT/b1.err" "-"; b1_rc=$?
ROW="$(tail -n 1 "$OUT/b1.out")"
RES_LINE="$(tail -n 2 "$OUT/b1.out" | head -n 1)"
if [ "$b1_rc" -eq 1 ] && printf '%s\n' "$ROW" | is_row; then
  pass "b1: last stdout line is a valid 6-key row (exit $b1_rc)"
else
  fail "b1: last stdout line is not a valid 6-key row (exit $b1_rc): $ROW"
fi
if [[ "$RES_LINE" =~ ^===\ Results:\ ([0-9]+)\ passed,\ ([0-9]+)\ failed\ ===$ ]]; then
  rate="$(printf '%s\n' "$ROW" | jq -r '.last_pass_rate' 2>/dev/null)"
  if awk -v r="${rate:-x}" -v p="${BASH_REMATCH[1]}" -v f="${BASH_REMATCH[2]}" \
       'BEGIN { t = p + f; e = (t ? p / t : 0); d = r - e; if (d < 0) d = -d; exit !(r != "x" && d <= 0.0001) }'; then
    pass "b1: last_pass_rate $rate matches ${BASH_REMATCH[1]} passed / ${BASH_REMATCH[2]} failed"
  else
    fail "b1: last_pass_rate '$rate' differs from ${BASH_REMATCH[1]}/(${BASH_REMATCH[1]}+${BASH_REMATCH[2]})"
  fi
else
  fail "b1: the line before the row is not the Results line: $RES_LINE"
fi

# ── b2: --suites-only prints no row ────────────────────────────────────────
echo "[ b2: --suites-only prints no row ]"
run_rs "$PLAIN" "$OUT/b2.out" "$OUT/b2.err" "-" --suites-only; b2_rc=$?
n="$(row_lines "$OUT/b2.out")"
if [ "$n" -eq 0 ] && grep -Eq "$RESULTS_RE" < <(tail -n 1 "$OUT/b2.out"); then
  pass "b2: --suites-only prints no row and ends on the Results line (exit $b2_rc)"
else
  fail "b2: --suites-only printed $n row line(s) or does not end on the Results line"
fi

# ── b3: exit codes unchanged across emitter modes ──────────────────────────
echo "[ b3: exit code identical across emitter modes ]"
E_OK="$WORK/emit-ok.sh";   mk_emitter "$E_OK" 0 "$WORK/b3.argv"
E_BAD="$WORK/emit-bad.sh"; mk_emitter "$E_BAD" 1 "$WORK/b3.argv"
E_NX="$WORK/emit-nx.sh";   mk_emitter "$E_NX" 0 "$WORK/b3.argv"; chmod -x "$E_NX"
i=0; rcs=""; rowbad=""
for m in "-" "$E_OK" "$E_BAD" "$E_NX"; do
  i=$((i + 1))
  run_rs "$FAILING" "$OUT/b3f$i.out" "$OUT/b3f$i.err" "$m"; rcs="$rcs $?"
  tail -n 1 "$OUT/b3f$i.out" | is_row || rowbad="$rowbad $i"
done
[ "$rcs" = " 1 1 1 1" ] \
  && pass "b3: failing fixture exits 1 in all four emitter modes" \
  || fail "b3: failing fixture exit codes differ across emitter modes:$rcs"
[ -z "$rowbad" ] \
  && pass "b3: the row is the last stdout line in all four default-mode runs" \
  || fail "b3: the last stdout line is not a row in run(s):$rowbad"
i=0; rcs=""
for m in "-" "$E_OK" "$E_BAD" "$E_NX"; do
  i=$((i + 1))
  run_rs "$PLAIN" "$OUT/b3p$i.out" "$OUT/b3p$i.err" "$m" --suites-only; rcs="$rcs $?"
done
[ "$rcs" = " 0 0 0 0" ] \
  && pass "b3: passing fixture exits 0 in all four emitter modes (--suites-only)" \
  || fail "b3: passing fixture exit codes differ across emitter modes:$rcs"

# ── b4: the forward ────────────────────────────────────────────────────────
echo "[ b4: forward argv and isolation ]"
ARGV="$WORK/b4.argv"; : > "$ARGV"
E_REC="$WORK/emit-rec.sh"; mk_emitter "$E_REC" 0 "$ARGV"
run_rs "$FAILING" "$OUT/b4.out" "$OUT/b4.err" "$E_REC"
ROW4="$(tail -n 1 "$OUT/b4.out")"
rate_txt="$(printf '%s\n' "$ROW4" | sed -n 's/.*"last_pass_rate":\([0-9.]*\),.*/\1/p')"
hsha="$(printf '%s\n' "$ROW4" | jq -r '.harness_sha' 2>/dev/null)"
csha="$(printf '%s\n' "$ROW4" | jq -r '.commit_sha' 2>/dev/null)"
want="--skill packages/goalforge --pass-rate $rate_txt --harness-sha $hsha --skill-name goalforge --commit-sha $csha"
if [ "$(wc -l < "$ARGV")" -eq 1 ] && [ -n "$rate_txt" ] && [ "$(cat "$ARGV")" = "$want" ]; then
  pass "b4: exactly one forward with the D8 argv matching the row"
else
  fail "b4: want one invocation '$want', got: $(cat "$ARGV")"
fi
if ! grep -q "$NOISE_OUT" "$OUT/b4.out" && ! grep -q "$NOISE_ERR" "$OUT/b4.out" \
   && grep -q "$NOISE_OUT" "$OUT/b4.err" && grep -q "$NOISE_ERR" "$OUT/b4.err"; then
  pass "b4: emitter stdout and stderr land on run.sh stderr, none on stdout"
else
  fail "b4: emitter output is on run.sh stdout or missing from run.sh stderr"
fi
: > "$ARGV"
E_REC_NX="$WORK/emit-rec-nx.sh"; mk_emitter "$E_REC_NX" 0 "$ARGV"; chmod -x "$E_REC_NX"
i=0
for m in "-" "" "$E_REC_NX"; do
  i=$((i + 1))
  run_rs "$FAILING" "$OUT/b4n$i.out" "$OUT/b4n$i.err" "$m"
done
if [ "$(wc -l < "$ARGV")" -eq 0 ] && ! grep -q "stub-emitter" "$OUT"/b4n*.out "$OUT"/b4n*.err; then
  pass "b4: unset, empty and non-executable SKILL_EVAL_EMIT record no invocation"
else
  fail "b4: an invocation or emitter output appeared with unset/empty/non-executable SKILL_EVAL_EMIT"
fi

# ── b5: harness_sha and commit_sha ─────────────────────────────────────────
echo "[ b5: harness_sha and commit_sha ]"
want_h="$(recompute_harness_sha "$FAILING/repo")"
want_c="$(git -C "$FAILING/repo" rev-parse HEAD)"
got_h="$(printf '%s\n' "$ROW" | jq -r '.harness_sha' 2>/dev/null)"
got_c="$(printf '%s\n' "$ROW" | jq -r '.commit_sha' 2>/dev/null)"
if [ -n "$want_h" ] && [ "$got_h" = "$want_h" ] && [ "$got_c" = "$want_c" ]; then
  pass "b5: git fixture harness_sha $got_h and commit_sha match the independent recompute"
else
  fail "b5: git fixture harness_sha '$got_h' (want '$want_h'), commit_sha '$got_c' (want '$want_c')"
fi
run_rs "$PLAIN" "$OUT/b5.out" "$OUT/b5.err" "-"
ROW5="$(tail -n 1 "$OUT/b5.out")"
if printf '%s\n' "$ROW5" | is_row \
   && [ "$(printf '%s\n' "$ROW5" | jq -r '[.harness_sha, .commit_sha] | join("|")')" = "|" ]; then
  pass "b5: non-git fixture has both keys, both empty"
else
  fail "b5: non-git fixture row: $ROW5"
fi
UNTR="$WORK/untracked"; make_pkg "$UNTR"
GIT_CONFIG_GLOBAL=/dev/null git -C "$UNTR/repo" -c init.defaultBranch=main init -q
printf 'x\n' > "$UNTR/repo/unrelated.txt"
GIT_CONFIG_GLOBAL=/dev/null git -C "$UNTR/repo" add unrelated.txt
GIT_CONFIG_GLOBAL=/dev/null git -C "$UNTR/repo" -c user.name=fixture -c user.email=fixture@example.invalid \
  -c commit.gpgsign=false -c core.hooksPath=/dev/null commit -q -m unrelated
run_rs "$UNTR" "$OUT/b5u.out" "$OUT/b5u.err" "-"
ROW5U="$(tail -n 1 "$OUT/b5u.out")"
if printf '%s\n' "$ROW5U" | is_row \
   && [ "$(printf '%s\n' "$ROW5U" | jq -r '[.harness_sha, .commit_sha] | join("|")')" = "e3b0c44298fc|" ]; then
  pass "b5: repo tracking no evals/ file gives harness_sha e3b0c44298fc and an empty commit_sha"
else
  fail "b5: untracked-package fixture row: $ROW5U"
fi

# ── b6: one forward per top-level run ──────────────────────────────────────
echo "[ b6: nested run.sh forwards once ]"
NEST_B="$WORK/nestB"; make_pkg "$NEST_B"
mk_nest() { # <fixture root> <file for B's saved stdout>
  cat > "$(pk "$1")/evals/nest.test.sh" <<EOF
#!/usr/bin/env bash
bash "$(pk "$NEST_B")/evals/run.sh" > "$2" 2>/dev/null </dev/null
exit 0
EOF
  chmod +x "$(pk "$1")/evals/nest.test.sh"
}
ARGV6A="$WORK/b6a.argv"; : > "$ARGV6A"; E6A="$WORK/emit-6a.sh"; mk_emitter "$E6A" 0 "$ARGV6A"
NEST_A="$WORK/nestA"; make_pkg "$NEST_A"; mk_nest "$NEST_A" "$WORK/b6a.nested.out"
run_rs "$NEST_A" "$OUT/b6a.out" "$OUT/b6a.err" "$E6A"
if tail -n 1 "$WORK/b6a.nested.out" 2>/dev/null | is_row && [ "$(wc -l < "$ARGV6A")" -eq 1 ]; then
  pass "b6: nested run completed with a row and the outer run forwarded exactly once"
else
  fail "b6: nested row missing or forwards != 1 ($(wc -l < "$ARGV6A") invocations)"
fi
sed '/^unset SKILL_EVAL_EMIT$/d' "$RUNNER" > "$WORK/run.sabotaged.sh"
if cmp -s "$RUNNER" "$WORK/run.sabotaged.sh"; then
  fail "b6: known-bad: anchor 'unset SKILL_EVAL_EMIT' not found in evals/run.sh"
else
  ARGV6B="$WORK/b6b.argv"; : > "$ARGV6B"; E6B="$WORK/emit-6b.sh"; mk_emitter "$E6B" 0 "$ARGV6B"
  NEST_S="$WORK/nestS"; make_pkg "$NEST_S" "$WORK/run.sabotaged.sh"; mk_nest "$NEST_S" "$WORK/b6b.nested.out"
  run_rs "$NEST_S" "$OUT/b6b.out" "$OUT/b6b.err" "$E6B"
  [ "$(wc -l < "$ARGV6B")" -eq 2 ] \
    && pass "b6: known-bad: a run.sh without the unset forwards twice" \
    || fail "b6: known-bad: sabotage copy recorded $(wc -l < "$ARGV6B") invocations, want 2"
fi

# ── b7: output unchanged apart from the added row ──────────────────────────
echo "[ b7: baseline comparison ]"
if [ -z "$BASELINE" ]; then
  echo "  gap: b7 baseline comparison skipped (no --baseline <ref>; it is a verify-time check)"
else
  TOP="$(git -C "$HERE" rev-parse --show-toplevel 2>/dev/null)"
  MB="$(git -C "$TOP" merge-base HEAD "$BASELINE" 2>/dev/null)"
  if [ -z "$MB" ] || ! git -C "$TOP" show "$MB:packages/goalforge/evals/run.sh" > "$WORK/run.base.sh" 2>/dev/null; then
    fail "b7: cannot take run.sh from the merge-base of HEAD and '$BASELINE'"
  else
    # also mask bash's "run.sh: line N:" prefixes: the lines added to run.sh shift N;
    # the time, slowest and WARN lines differ from run to run
    mask() { sed -E -e '/^(time|slowest|WARN): /d' -e "s|$WORK|<TMP>|g" -e 's/run\.sh: line [0-9]*:/run.sh: line N:/' "$1"; }
    BP="$(pk "$PLAIN")/evals/run.sh"
    cp "$WORK/run.base.sh" "$BP"
    run_rs "$PLAIN" "$OUT/b7bd.out" "$OUT/b7.err" "-"; rc_bd=$?
    run_rs "$PLAIN" "$OUT/b7bs.out" "$OUT/b7.err" "-" --suites-only; rc_bs=$?
    cp "$RUNNER" "$BP"
    run_rs "$PLAIN" "$OUT/b7md.out" "$OUT/b7.err" "-"; rc_md=$?
    run_rs "$PLAIN" "$OUT/b7ms.out" "$OUT/b7.err" "-" --suites-only; rc_ms=$?
    # strip a trailing row line (the modified run must have one; a baseline
    # taken after the row merged has one too)
    body() { if tail -n 1 "$1" | is_row; then sed '$d' "$1"; else cat "$1"; fi; }
    body "$OUT/b7bd.out" > "$OUT/b7bd.body"
    body "$OUT/b7md.out" > "$OUT/b7md.body"
    if tail -n 1 "$OUT/b7md.out" | is_row \
       && diff <(mask "$OUT/b7bd.body") <(mask "$OUT/b7md.body") >/dev/null \
       && [ "$rc_bd" -eq "$rc_md" ]; then
      pass "b7: default mode equals the baseline output apart from the trailing row, same exit code"
    else
      fail "b7: default-mode output, trailing row or exit code differs from the baseline at ${MB:0:12}"
      diff <(mask "$OUT/b7bd.body") <(mask "$OUT/b7md.body") | head -n 10 | sed 's/^/        /'
    fi
    if diff <(mask "$OUT/b7bs.out") <(mask "$OUT/b7ms.out") >/dev/null && [ "$rc_bs" -eq "$rc_ms" ]; then
      pass "b7: --suites-only output and exit code equal the baseline"
    else
      fail "b7: --suites-only output or exit code differs from the baseline at ${MB:0:12}"
    fi
  fi
fi

# ── b8: a hanging emitter is cut off ───────────────────────────────────────
echo "[ b8: hanging emitter ]"
E8="$WORK/emit-hang.sh"
printf '#!/usr/bin/env bash\nsleep 120\n' > "$E8"; chmod +x "$E8"
run_rs "$PLAIN" "$OUT/b8ref.out" "$OUT/b8ref.err" "-"; rc8ref=$?
t8=$SECONDS
SKILL_EVAL_EMIT_TIMEOUT=2 run_rs "$PLAIN" "$OUT/b8.out" "$OUT/b8.err" "$E8"; rc8=$?
t8=$(( SECONDS - t8 ))
if ! command -v timeout >/dev/null 2>&1; then
  echo "  gap: b8 skipped (no timeout(1) on this host; run.sh then waits on the emitter)"
elif [ "$rc8" -eq "$rc8ref" ] && [ "$t8" -lt 25 ] && tail -n 1 "$OUT/b8.out" | is_row; then
  pass "b8: emitter cut off after ${t8}s; row still last, exit $rc8 unchanged"
else
  fail "b8: hanging emitter: exit $rc8 (want $rc8ref), ${t8}s, last line: $(tail -n 1 "$OUT/b8.out")"
fi
# Without the variable the limit is 30 s. A stand-in for timeout(1) writes it down,
# so the test need not wait for it.
mkdir "$WORK/fake"
printf '#!/bin/sh\necho "$1" >>"%s"\nshift\nexec "$@"\n' "$OUT/b8.limit" > "$WORK/fake/timeout"
printf '#!/bin/sh\nexit 0\n' > "$WORK/emit-quick.sh"; chmod +x "$WORK/fake/timeout" "$WORK/emit-quick.sh"
PATH="$WORK/fake:$PATH" run_rs "$PLAIN" "$OUT/b8def.out" "$OUT/b8.err" "$WORK/emit-quick.sh"
if grep -qx 30 "$OUT/b8.limit" 2>/dev/null; then pass "b8: without SKILL_EVAL_EMIT_TIMEOUT the emitter gets 30 s"
else fail "b8: without SKILL_EVAL_EMIT_TIMEOUT the emitter gets 30 s (got: $(cat "$OUT/b8.limit" 2>/dev/null))"; fi

echo ""
echo "=== Results: $PASS passed, $FAIL failed ==="
[ "$FAIL" -eq 0 ]
