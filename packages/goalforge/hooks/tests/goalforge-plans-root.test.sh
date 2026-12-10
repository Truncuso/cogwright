#!/usr/bin/env bash
# goalforge-plans-root.test.sh — sabotage pair for the SOURCED helper
# goalforge-plans-root.sh, focused on goalforge_emit_gate_result /
# goalforge_wp_for (T22: gate.result now carries wp/gate/result/reason, wp
# derived from the plan file path — the fix this test pins). Fixtures live
# under packages/goalforge/evals/fixtures/hooks/goalforge-plans-root/ — never
# inline here. Hermetic: everything happens in a mktemp dir; nothing is ever
# written into a real plans/ tree.
#
# DEVIATION FROM THE LITERAL ticket-74 exit-2/exit-0 PAIR SHAPE: this file is
# a sourced bash library, not a standalone hook invoked by the tool harness —
# it is documented ZERO-BREAKAGE ("no function here exits, blocks, or writes
# outside stdout"), so it never has an exit-2 path of its own to sabotage-test.
# The pair here instead tests goalforge_emit_gate_result's ONE observable
# effect — did a schema-valid gate.result row land in trace-events.jsonl —
# against a case that SHOULD emit (a file resolved under a plans root, inside
# a WP dir) and one that SHOULD NOT (a file outside every plans root, where
# emission must degrade to a silent no-op rather than erroring).
set -uo pipefail

HD="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
HELPER="$HD/goalforge-plans-root.sh"
FIX="$HD/../evals/fixtures/hooks/goalforge-plans-root"
PASS=0; FAIL=0
ok()  { echo "  PASS: $1"; PASS=$((PASS+1)); }
bad() { echo "  FAIL: $1"; FAIL=$((FAIL+1)); }

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

# shellcheck disable=SC1090
. "$HELPER"
HOOK_DIR="$HD"   # goalforge_emit_gate_result locates goalforge-trace-emit via $HOOK_DIR

# ── known-good: file inside a WP dir under a resolved plans root -> row emitted,
#    wp derived as the WP dir basename, schema-valid ────────────────────────
good_root="$WORK/good/plans"
mkdir -p "$good_root/feat/wp-03"
good_file="$good_root/feat/wp-03/overview.md"
cp "$FIX/wp-overview.md" "$good_file"

SDD_PLANS_DIR="$good_root" goalforge_emit_gate_result "plans-root-test" "pass" "smoke" "$good_file"
trace="$good_root/feat/trace-events.jsonl"
if [ -f "$trace" ] && command jq -e \
    'select(.type=="gate.result" and .gate=="plans-root-test" and .result=="pass" and .wp=="wp-03" and .reason=="smoke")' \
    "$trace" >/dev/null 2>&1; then
    ok "known-good (WP-scoped file) -> gate.result{wp:wp-03} emitted, schema-valid"
else
    bad "known-good -> row missing/malformed ($(cat "$trace" 2>/dev/null))"
fi

# ── known-good, feature-level: file directly in the feature dir -> wp is the
#    feature slug (mirrors goalforge-transition.sh's FEATURE_DIR basename) ──
featlvl_root="$WORK/featlvl/plans"
mkdir -p "$featlvl_root/feat2"
featlvl_file="$featlvl_root/feat2/overview.md"
cp "$FIX/wp-overview.md" "$featlvl_file"
SDD_PLANS_DIR="$featlvl_root" goalforge_emit_gate_result "plans-root-test" "fail" "smoke2" "$featlvl_file"
trace2="$featlvl_root/feat2/trace-events.jsonl"
if [ -f "$trace2" ] && command jq -e \
    'select(.type=="gate.result" and .result=="fail" and .wp=="feat2")' \
    "$trace2" >/dev/null 2>&1; then
    ok "known-good (feature-level file) -> gate.result{wp:feat2} emitted, schema-valid"
else
    bad "known-good (feature-level) -> row missing/malformed ($(cat "$trace2" 2>/dev/null))"
fi

# ── known-bad: file outside every plans root -> no feature dir resolvable ->
#    degrade-not-block: function returns 0, no trace file created anywhere ──
outside_dir="$WORK/outside"
mkdir -p "$outside_dir"
outside_file="$outside_dir/overview.md"
cp "$FIX/wp-overview.md" "$outside_file"
rc=0
( SDD_PLANS_DIR="$WORK/good/plans" goalforge_emit_gate_result "plans-root-test" "fail" "smoke3" "$outside_file" ) || rc=$?
if [ "$rc" -eq 0 ] && [ ! -e "$outside_dir/trace-events.jsonl" ]; then
    ok "known-bad (file outside every plans root) -> no-op, no trace file, no error"
else
    bad "known-bad (outside plans root) -> unexpected rc=$rc or stray trace file"
fi

# ── sabotage: jq masked off PATH -> gate.result row still written via python3
jqmask_root="$WORK/jqmask/plans"
mkdir -p "$jqmask_root/feat3/wp-05"
jqmask_file="$jqmask_root/feat3/wp-05/overview.md"
cp "$FIX/wp-overview.md" "$jqmask_file"
JQ_STUB_DIR="$(mktemp -d)"
cat > "$JQ_STUB_DIR/jq" <<'EOF'
#!/usr/bin/env bash
echo "jq: masked for test" >&2
exit 127
EOF
chmod +x "$JQ_STUB_DIR/jq"
( PATH="$JQ_STUB_DIR:$PATH" SDD_PLANS_DIR="$jqmask_root" goalforge_emit_gate_result "plans-root-test" "pass" "smoke4" "$jqmask_file" )
trace4="$jqmask_root/feat3/trace-events.jsonl"
if [ -f "$trace4" ] && grep -q '"gate":"plans-root-test"' "$trace4" 2>/dev/null && grep -q '"wp":"wp-05"' "$trace4" 2>/dev/null; then
    ok "jq masked off PATH -> gate.result row still written (python3, no jq dependency)"
else
    bad "jq masked off PATH -> gate.result row still written ($(cat "$trace4" 2>/dev/null))"
fi
rm -rf "$JQ_STUB_DIR"

# ── regression: an early-returning root lookup must not EPIPE its producer.
#    A match on the FIRST root ($SDD_PLANS_DIR) returns before the producer has
#    printed the $HOME leg. Streamed through `< <(...)`, that last printf hits a
#    closed pipe; with SIGPIPE inherited as ignored (as on the CI runner) bash
#    prints "printf: write error: Broken pipe" instead of dying silently. The
#    child bash inherits SIG_IGN from `trap '' PIPE` and cannot un-ignore it, so
#    this reproduces the CI condition on any machine.
epipe_root="$WORK/epipe/plans"
mkdir -p "$epipe_root/feat4/wp-01"
epipe_file="$epipe_root/feat4/wp-01/overview.md"
epipe_err="$( (trap '' PIPE; HOME="$WORK/epipe-home" SDD_PLANS_DIR="$epipe_root" bash -c '
    . "$1" || exit 9
    goalforge_under_plans_root "$2" || exit 3
    goalforge_feature_dir_for "$2" >/dev/null || exit 4
' _ "$HELPER" "$epipe_file") 2>&1 >/dev/null)"; epipe_rc=$?
if [ "$epipe_rc" -eq 0 ] && [ -z "$epipe_err" ]; then
    ok "SIGPIPE ignored + first-root match -> resolves, stderr empty (no EPIPE)"
else
    bad "SIGPIPE ignored + first-root match -> rc=$epipe_rc stderr='$epipe_err'"
fi

# ══ wp-04 T4/T8 — the one fail-closed resolver, its --print CLI form, the
#    silent hook path, and the call-site listing check (b11, b14; rulings R17,
#    R29, R60, R62b-e, R64, R67). Fixtures: the sibling-repo builder under
#    scripts/tests/fixtures/sibling-repo/, built into $WORK. ════════════════
BUILDER="$HD/../scripts/tests/fixtures/sibling-repo/build.sh"
SIB="$WORK/sib"
EMPTY_HOME="$WORK/empty-home"; mkdir -p "$EMPTY_HOME"
if ! bash "$BUILDER" "$SIB" >/dev/null 2>&1; then
    bad "sibling-repo fixture builder failed"
fi

# cli <stdout-file> <stderr-file> <args...> — the CLI form, SDD_PLANS_DIR unset,
# HOME empty; prints the exit code.
cli() {
    local o="$1" e="$2"; shift 2
    env -u SDD_PLANS_DIR HOME="$EMPTY_HOME" bash "$HELPER" "$@" >"$o" 2>"$e"
    printf '%s' "$?"
}
refused_ok() { # $1 label $2 rc $3 stdout $4 stderr — exit 2, empty stdout, one stderr line naming SDD_PLANS_DIR
    if [ "$2" -eq 2 ] && [ ! -s "$3" ] && [ "$(wc -l <"$4")" -eq 1 ] && grep -q 'SDD_PLANS_DIR' "$4"; then
        ok "$1 -> refused: exit 2, one stderr line naming SDD_PLANS_DIR"
    else
        bad "$1 -> rc=$2 stdout='$(cat "$3")' stderr='$(cat "$4")'"
    fi
}
O="$WORK/cli.out"; E="$WORK/cli.err"

# block: sibling repos (b11) — plans repo has no plans/, code repo an empty one
for d in plans-repo code-repo code-wt; do
    rc="$(cli "$O" "$E" --print --from "$SIB/$d")"
    refused_ok "--print --from $d (SDD_PLANS_DIR unset)" "$rc" "$O" "$E"
done
# block: plans/ with no feature directory counts as empty (b14; R29, R62b)
for d in ideas-only empty-plans archive-only underscore-archive dot-only; do
    rc="$(cli "$O" "$E" --print --from "$SIB/$d")"
    refused_ok "--print --from $d" "$rc" "$O" "$E"
done
# block: R64 — a subdirectory's own plans/ is not taken when <git-root>/plans is absent
rc="$(cli "$O" "$E" --print --from "$SIB/subdir-plans/sub")"
refused_ok "--print --from subdir-plans/sub (R64: sub/plans not taken)" "$rc" "$O" "$E"
rc="$( (cd "$SIB/subdir-plans/sub" && env -u SDD_PLANS_DIR HOME="$EMPTY_HOME" bash "$HELPER" --print >"$O" 2>"$E"); printf '%s' "$?")"
refused_ok "--print from cwd subdir-plans/sub (R64, cwd anchor)" "$rc" "$O" "$E"

# allow: a plans/ holding a feature directory resolves without the variable
rc="$(cli "$O" "$E" --print --from "$SIB/feature-plans")"
if [ "$rc" -eq 0 ] && [ "$(cat "$O")" = "$SIB/feature-plans/plans" ] && [ ! -s "$E" ]; then
    ok "--print --from feature-plans -> <git-root>/plans, exit 0, stderr empty"
else bad "--print --from feature-plans -> rc=$rc out='$(cat "$O")' err='$(cat "$E")'"; fi
# allow: leg 2b — a git root named plans is the plans root (R62c)
rc="$(cli "$O" "$E" --print --from "$SIB/root-named/plans/feat")"
if [ "$rc" -eq 0 ] && [ "$(cat "$O")" = "$SIB/root-named/plans" ]; then
    ok "--print leg 2b: git root named plans is the plans root"
else bad "--print leg 2b -> rc=$rc out='$(cat "$O")' err='$(cat "$E")'"; fi
# allow: SDD_PLANS_DIR keeps first priority (b11/b14 with the variable set)
for d in plans-repo ideas-only; do
    out="$(SDD_PLANS_DIR="$SIB/plans-repo" HOME="$EMPTY_HOME" bash "$HELPER" --print --from "$SIB/$d" 2>"$E")"; rc=$?
    if [ "$rc" -eq 0 ] && [ "$out" = "$SIB/plans-repo" ]; then
        ok "--print --from $d with SDD_PLANS_DIR set -> the named root"
    else bad "--print --from $d with SDD_PLANS_DIR -> rc=$rc out='$out' err='$(cat "$E")'"; fi
done
# CLI usage contract (R62d)
rc="$(cli "$O" "$E")"
if [ "$rc" -eq 2 ] && grep -q 'usage' "$E"; then ok "no argument -> usage, exit 2"
else bad "no argument -> rc=$rc err='$(cat "$E")'"; fi
for h in -h --help; do
    rc="$(cli "$O" "$E" "$h")"
    if [ "$rc" -eq 0 ] && grep -q 'usage' "$O"; then ok "$h -> usage, exit 0"
    else bad "$h -> rc=$rc out='$(cat "$O")'"; fi
done
rc="$(cli "$O" "$E" --print --from)"
[ "$rc" -eq 2 ] && ok "--print --from without a dir -> exit 2" || bad "--print --from without a dir -> rc=$rc"

# sourcing runs no CLI and prints nothing (R62e)
src_out="$(env -u SDD_PLANS_DIR HOME="$EMPTY_HOME" bash -c '. "$1"' _ "$HELPER" 2>&1)"; rc=$?
if [ "$rc" -eq 0 ] && [ -z "$src_out" ]; then ok "sourcing the helper prints nothing, rc 0"
else bad "sourcing the helper -> rc=$rc out='$src_out'"; fi

# the sourced function itself (in-process, as the five bash sites call it)
fn_err="$WORK/fn.err"
fn_out="$(env -u SDD_PLANS_DIR HOME="$EMPTY_HOME" bash -c '. "$1"; goalforge_resolve_plans_root "$2"' _ "$HELPER" "$SIB/ideas-only" 2>"$fn_err")"; rc=$?
if [ "$rc" -ne 0 ] && [ -z "$fn_out" ] && grep -q SDD_PLANS_DIR "$fn_err"; then
    ok "goalforge_resolve_plans_root (sourced) ideas-only -> non-zero, names SDD_PLANS_DIR"
else bad "goalforge_resolve_plans_root (sourced) ideas-only -> rc=$rc out='$fn_out' err='$(cat "$fn_err")'"; fi

# silence: the four sourced hook functions in the sibling-repo case, SDD_PLANS_DIR
# unset — keep their rc, stderr byte-empty, never block (R62e, Interface Contract 9)
plan_file="$SIB/plans-repo/feat/wp-01-code/overview.md"
silent() { # $1 fn $2 want-rc
    local err="$WORK/silent.err" rc
    ( cd "$SIB/plans-repo" && env -u SDD_PLANS_DIR HOME="$EMPTY_HOME" bash -c '. "$1"; "$2" "$3" >/dev/null' _ "$HELPER" "$1" "$plan_file" ) 2>"$err"; rc=$?
    if [ "$rc" -eq "$2" ] && [ ! -s "$err" ]; then ok "$1 sibling-repo -> rc $2, stderr byte-empty"
    else bad "$1 sibling-repo -> rc=$rc (want $2) stderr='$(cat "$err")'"; fi
}
silent goalforge_plans_roots 0
silent goalforge_under_plans_root 1
silent goalforge_feature_dir_for 1
silent goalforge_wp_for 1

# ── T8 call-site listing check (R60, R67) ────────────────────────────────────
SCR="$HD/../scripts"
BASH_SITES="goalforge-validate.sh goalforge-status.sh goalforge-archive.sh goalforge-archive-batch.sh goalforge-doctor.sh"
PY_SITES="goalforge-plan-index.py goalforge-plan-index-json"
# Fallback forms banned outside the helper, on non-comment lines only.
BANNED='(\$HOME|\$\{HOME\}|~)/\.claude/plans|Path\.home\(\)[[:space:]]*/[[:space:]]*["'"'"']\.claude|\$\(pwd\)/plans|\$\{?PWD\}?/plans|cwd\(\)[[:space:]]*/[[:space:]]*["'"'"']plans|/[[:space:]]*["'"'"']plans["'"'"'][[:space:]]*\)\.is_dir|-d[[:space:]]+"?\$\{?[A-Za-z_][A-Za-z0-9_]*\}?/plans"?([[:space:]]|\]|$)'
noncomment() { grep -v -E '^[[:space:]]*#' "$1"; }
violations() { # files... -> prints file:line of every banned non-comment line
    local f
    for f in "$@"; do
        grep -n -E "$BANNED" "$f" | grep -v -E '^[0-9]+:[[:space:]]*#' | sed "s|^|$(basename "$f"):|"
    done
}
# A site sources the helper when, on non-comment lines, it names
# hooks/goalforge-plans-root.sh, has a `.`/`source` statement and calls the
# fail-closed resolver.
# (Read into a variable first: `noncomment | grep -q` under pipefail turns the
# producer's SIGPIPE into a false negative.)
sources_helper() {
    local body; body="$(noncomment "$1")"
    grep -q 'hooks/goalforge-plans-root\.sh' <<<"$body" &&
        grep -q -E '(^|[;&|[:space:]])(\.|source)[[:space:]]+"' <<<"$body" &&
        grep -q 'goalforge_resolve_plans_root' <<<"$body"
}
n_src=0
for s in $BASH_SITES; do sources_helper "$SCR/$s" && n_src=$((n_src+1)); done
all_src="$(for s in "$SCR"/goalforge-*.sh; do sources_helper "$s" && basename "$s"; done | tr '\n' ' ')"
if [ "$n_src" -eq 5 ] && [ "$all_src" = "goalforge-archive-batch.sh goalforge-archive.sh goalforge-doctor.sh goalforge-status.sh goalforge-validate.sh " ]; then
    ok "listing: exactly the five bash sites source the helper"
else bad "listing: bash sites sourcing the helper = '$all_src'"; fi
if ! sources_helper "$SCR/goalforge-smoke.sh" && grep -q 'bare mode needs SDD_PLANS_DIR' <<<"$(noncomment "$SCR/goalforge-smoke.sh")"; then
    ok "listing: goalforge-smoke.sh keeps its SDD_PLANS_DIR-only guard, does not source the helper"
else bad "listing: goalforge-smoke.sh guard/sourcing"; fi
n_py=0
for s in $PY_SITES; do
    body="$(noncomment "$SCR/$s")"
    grep -q 'goalforge-plans-root\.sh' <<<"$body" && grep -q -- '"--print"' <<<"$body" && n_py=$((n_py+1))
done
[ "$n_py" -eq 2 ] && ok "listing: both Python sites call the --print CLI form" || bad "listing: Python sites calling --print = $n_py/2"
v="$(cd "$SCR" && violations $BASH_SITES goalforge-smoke.sh $PY_SITES)"
[ -z "$v" ] && ok "listing: no site keeps a fallback chain of its own" || bad "listing: fallback forms found: $v"
# mutant: re-insert a ~/.claude/plans fallback into one site -> red
mut="$WORK/mutant-archive.sh"
{ cat "$SCR/goalforge-archive.sh"; printf '%s\n' '        else ROOT="$HOME/.claude/plans"; fi'; } >"$mut"
[ -n "$(violations "$mut")" ] && ok "listing mutant: re-inserted ~/.claude/plans fallback turns the check red" \
    || bad "listing mutant: the check stayed green on a re-inserted fallback"
mutpy="$WORK/mutant-plan-index.py"
{ cat "$SCR/goalforge-plan-index.py"; printf '%s\n' '    root = str(Path.home() / ".claude" / "plans")'; } >"$mutpy"
[ -n "$(violations "$mutpy")" ] && ok "listing mutant (Python): Path.home() / \".claude\" turns the check red" \
    || bad "listing mutant (Python): stayed green"
# allow: archive-batch's REPO line, doctor's git-hook arm and doctor's comment stay green
allow="$WORK/allow.sh"
{ grep -F 'REPO="$(git -C "$ROOT" rev-parse --show-toplevel' "$SCR/goalforge-archive-batch.sh"
  grep -F 'repo="$(git -C "$PWD" rev-parse --show-toplevel' "$SCR/goalforge-doctor.sh"
  grep -E '^[[:space:]]*#.*~/\.claude/plans' "$SCR/goalforge-doctor.sh"; } >"$allow"
if [ "$(wc -l <"$allow")" -ge 3 ] && [ -z "$(violations "$allow")" ]; then
    ok "listing allow: archive-batch REPO line, doctor git-hook arm and comment stay green"
else bad "listing allow: lines=$(wc -l <"$allow") violations='$(violations "$allow")'"; fi

echo ""
echo "Results: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ] && exit 0 || exit 1
