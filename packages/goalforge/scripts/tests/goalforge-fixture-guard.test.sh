#!/usr/bin/env bash
# goalforge-fixture-guard.test.sh — wp-01-fixture-trace-guard b1-b6, b8-b10.
#
# b1  block: an emit whose --feature-dir resolves under a path component named
#     fixtures (literal, relative-with-cwd, symlink) exits 2 with the
#     "goalforge-trace-emit: rejected:" line naming the resolved path, and
#     creates no directory, log or lock.
# b2  direct-call: emit() imported as a module (the CLI's .resolve() bypassed)
#     rejects a relative and a symlink path, and allows a dotdot path whose
#     literal fixtures component does not survive resolution.
# b3  allow: whole-component match only (fixtures-plans, myfixtures, dotdot).
# b4  sabotage: an emitter copy with the guard removed writes into fixtures,
#     so the block arm is load-bearing.
# b5  integration: goalforge-section-lint.sh on a temp-tree fixture keeps exit
#     0 and leaves no trace-events.* behind.
# b6  callers: goalforge-stage-report.sh and goalforge-gate-budget.sh exit 2
#     with the rejected: line on a fixtures feature dir.
# b8-b10  goalforge-generate.sh --check ignores __pycache__/ and *.pyc but
#     still reports real drift; a copy without the exclusion drifts on a pyc.
#
# Hermetic: every arm runs under a mktemp root; the checked-in evals/fixtures
# tree and the real plugins/goalforge tree are only ever READ.
set -uo pipefail

SD="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SCRIPTS="$(cd "$SD/.." && pwd)"
PKG="$(cd "$SCRIPTS/.." && pwd)"
REPO="$(cd "$PKG/../.." && pwd)"
EMIT="$SCRIPTS/goalforge-trace-emit"

TMP_ROOT="$(mktemp -d)"
# Clean up the temp root by its own name only.
trap 'rm -rf "$TMP_ROOT"' EXIT
TMP="$(cd -P "$TMP_ROOT" && pwd)"
PASS=0; FAIL=0

ok()  { echo "  PASS: $1"; PASS=$((PASS+1)); }
bad() { echo "  FAIL: $1"; FAIL=$((FAIL+1)); }
chk() { if [ "$2" = pass ]; then ok "$1"; else bad "$1"; fi; }

EVENT='{"type":"gate.result","wp":"wp-guard","gate":"guard-test","result":"pass","reason":"fixture guard"}'

# block_case <emitter> <base> <cwd> <feature-dir-arg> <resolved-dir>
# Prints "pass" when exit 2, the rejected: line names the resolved dir, and
# the resolved dir, log and lock are all absent.
block_case() {
    local emitter="$1" cwd="$2" arg="$3" resolved="$4" err rc
    err="$(cd "$cwd" && python3 "$emitter" --feature-dir "$arg" --event "$EVENT" 2>&1 >/dev/null)"; rc=$?
    if [ "$rc" -eq 2 ] \
       && printf '%s\n' "$err" | grep -F 'goalforge-trace-emit: rejected:' | grep -qF "$resolved" \
       && [ ! -e "$resolved" ] && [ ! -e "$resolved/trace-events.jsonl" ] \
       && [ ! -e "$resolved/trace-events.lock" ]; then
        echo pass
    else
        echo "fail(rc=$rc err=$err)"
    fi
}

# Block inputs live under one base so the sabotage arm can reuse them.
mk_block_tree() {
    local base="$1"
    mkdir -p "$base/evals/fixtures" "$base/plans"
    ln -s "$base/evals/fixtures" "$base/plans/link"
}

run_block_arm() {  # run_block_arm <emitter> <base> <label>
    local emitter="$1" base="$2" label="$3" r
    r="$(block_case "$emitter" "$base" "$base/evals/fixtures/feat" "$base/evals/fixtures/feat")"
    chk "$label literal fixtures path -> exit 2, rejected:, nothing created [$r]" "$r"
    r="$(block_case "$emitter" "$base/evals/fixtures" "feat" "$base/evals/fixtures/feat")"
    chk "$label relative path with cwd in fixtures -> exit 2, rejected:, nothing created [$r]" "$r"
    r="$(block_case "$emitter" "$base" "$base/plans/link/feat" "$base/evals/fixtures/feat")"
    chk "$label symlink path resolving into fixtures -> exit 2, rejected:, nothing created [$r]" "$r"
}

echo "=== b1 block arm ==="
mk_block_tree "$TMP/b1"
run_block_arm "$EMIT" "$TMP/b1" "b1"

echo "=== b2 direct-call arm ==="
mkdir -p "$TMP/b2"
mk_block_tree "$TMP/b2"
cat > "$TMP/direct.py" <<'PY'
import importlib.util
import os
import sys
from importlib.machinery import SourceFileLoader
from pathlib import Path

emit_path, base = sys.argv[1], Path(sys.argv[2])
loader = SourceFileLoader("goalforge_trace_emit", emit_path)
mod = importlib.util.module_from_spec(importlib.util.spec_from_loader("goalforge_trace_emit", loader))
loader.exec_module(mod)
schema = mod.load_schema()
event = {"type": "gate.result", "wp": "wp-guard", "gate": "guard-test", "result": "pass"}
target = base / "evals" / "fixtures" / "feat"
results = []

def blocked(label, path, cwd):
    old = os.getcwd()
    os.chdir(cwd)
    try:
        mod.emit(path, event, schema=schema)
        results.append(f"FAIL {label}: no EmitReject")
    except mod.EmitReject:
        if target.exists():
            results.append(f"FAIL {label}: EmitReject but {target} created")
        else:
            results.append(f"PASS {label}: EmitReject, tree untouched")
    finally:
        os.chdir(old)

blocked("(a) relative Path('feat') with cwd in fixtures", Path("feat"), base / "evals" / "fixtures")
blocked("(b) symlink path plans/link/feat", base / "plans" / "link" / "feat", base)

dotdot = Path(str(base) + "/fixtures/../plans/feat2")
try:
    row = mod.emit(dotdot, event, schema=schema)
    ok = row.get("seq") == 0 and not (base / "fixtures").exists() \
        and (base / "plans" / "feat2" / "trace-events.jsonl").exists()
    results.append(("PASS" if ok else "FAIL")
                   + f" dotdot fixtures/../plans/feat2: seq={row.get('seq')} "
                   + f"fixtures_exists={(base / 'fixtures').exists()}")
except Exception as exc:  # noqa: BLE001 — any failure is a test failure
    results.append(f"FAIL dotdot fixtures/../plans/feat2: {type(exc).__name__}: {exc}")
print("\n".join(results))
PY
while IFS= read -r line; do
    case "$line" in
        PASS\ *) ok "b2 ${line#PASS }" ;;
        FAIL\ *) bad "b2 ${line#FAIL }" ;;
        *) bad "b2 unexpected output: $line" ;;
    esac
done < <(python3 "$TMP/direct.py" "$EMIT" "$TMP/b2" 2>&1)

echo "=== b3 allow arm ==="
mkdir -p "$TMP/b3"
for rel in plans/feat fixtures-plans/feat plans/myfixtures/feat fixtures/../plans/feat3; do
    arg="$TMP/b3/$rel"
    real="$(python3 - "$arg" <<'PY'
import sys
from pathlib import Path
print(Path(sys.argv[1]).resolve())
PY
)"
    python3 "$EMIT" --feature-dir "$arg" --event "$EVENT" >/dev/null 2>"$TMP/b3.err"; rc=$?
    rows="$(wc -l < "$real/trace-events.jsonl" 2>/dev/null || echo 0)"
    seq="$(python3 - "$real/trace-events.jsonl" <<'PY' 2>/dev/null
import json, sys
print(json.loads(open(sys.argv[1]).readline())["seq"])
PY
)"
    if [ "$rc" -eq 0 ] && [ "$rows" -eq 1 ] && [ "$seq" = 0 ] && [ -e "$real/trace-events.lock" ]; then
        ok "b3 $rel -> exit 0, one row seq 0, lock present"
    else
        bad "b3 $rel -> rc=$rc rows=$rows seq=$seq ($(cat "$TMP/b3.err"))"
    fi
done
if [ ! -e "$TMP/b3/fixtures" ]; then
    ok "b3 dotdot case left no literal fixtures dir"
else
    bad "b3 dotdot case created $TMP/b3/fixtures"
fi

echo "=== b4 sabotage arm ==="
SAB="$TMP/sab"
mkdir -p "$SAB/scripts"
cp "$EMIT" "$SAB/scripts/goalforge-trace-emit"
cp -R "$PKG/references" "$SAB/references"
sed -i '/if "fixtures" in feature_dir.parts:/,+1d' "$SAB/scripts/goalforge-trace-emit"
if cmp -s "$EMIT" "$SAB/scripts/goalforge-trace-emit"; then
    bad "b4 sabotage copy differs from the real emitter (sed matched nothing)"
else
    ok "b4 sabotage copy differs from the real emitter"
fi
mk_block_tree "$TMP/b4"
python3 "$SAB/scripts/goalforge-trace-emit" --feature-dir "$TMP/b4/evals/fixtures/feat" --event "$EVENT" >/dev/null 2>&1; rc=$?
if [ "$rc" -eq 0 ] && python3 - "$TMP/b4/evals/fixtures/feat/trace-events.jsonl" <<'PY' >/dev/null 2>&1
import json, sys
json.loads(open(sys.argv[1]).readline())
PY
then
    ok "b4 guardless copy exits 0 and writes a parseable row into fixtures"
else
    bad "b4 guardless copy exits 0 and writes a parseable row into fixtures (rc=$rc)"
fi
r="$(block_case "$SAB/scripts/goalforge-trace-emit" "$TMP/b4" "$TMP/b4/evals/fixtures/feat2" "$TMP/b4/evals/fixtures/feat2")"
if [ "$r" != pass ]; then
    ok "b4 block assertions do not hold against the guardless copy"
else
    bad "b4 block assertions hold against the guardless copy (arm not load-bearing)"
fi

echo "=== b5 integration arm (temp tree only) ==="
INT="$TMP/b5/packages/goalforge/evals/fixtures/section-lint"
mkdir -p "$INT"
cp "$PKG/evals/fixtures/section-lint/good-overview.md" "$INT/good-overview.md"
bash "$SCRIPTS/goalforge-section-lint.sh" "$INT/good-overview.md" >"$TMP/b5.out" 2>&1; rc=$?
left="$(find "$TMP/b5" -name 'trace-events.*' | wc -l)"
if [ "$rc" -eq 0 ] && [ "$left" -eq 0 ]; then
    ok "b5 section-lint on a fixtures path -> exit 0, no trace-events.* in the temp tree"
else
    bad "b5 section-lint on a fixtures path -> rc=$rc, trace-events.* files=$left"
fi

echo "=== b6 caller arm ==="
mkdir -p "$TMP/home"
SRREPO="$TMP/b6/repo"
mkdir -p "$SRREPO"
git -C "$SRREPO" init -q
SR_DIR="$TMP/b6/evals/fixtures/sr"
env HOME="$TMP/home" GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null \
    GOALFORGE_READER=reader-fixture \
    bash "$SCRIPTS/goalforge-stage-report.sh" harden wp-guard \
    --json "$PKG/evals/fixtures/stage-report/good-harden.json" --repo "$SRREPO" \
    --feature-dir "$SR_DIR" >/dev/null 2>"$TMP/b6-sr.err"; rc=$?
if [ "$rc" -eq 2 ] && grep -qF 'goalforge-trace-emit: rejected:' "$TMP/b6-sr.err" \
   && [ ! -e "$SR_DIR/trace-events.lock" ] && [ ! -e "$SR_DIR/trace-events.jsonl" ]; then
    ok "b6 stage-report on a fixtures feature dir -> exit 2, rejected:, no lock or log"
else
    bad "b6 stage-report on a fixtures feature dir -> rc=$rc ($(head -3 "$TMP/b6-sr.err"))"
fi
GB_DIR="$TMP/b6/evals/fixtures/gb"
mkdir -p "$GB_DIR"
cp "$PKG/evals/fixtures/gate-budget/two-block-no-commit/trace-events.jsonl" "$GB_DIR/trace-events.jsonl"
cp "$GB_DIR/trace-events.jsonl" "$TMP/gb-seed.jsonl"
bash "$SCRIPTS/goalforge-gate-budget.sh" example-gate --feature-dir "$GB_DIR" --session guard-test \
    >/dev/null 2>"$TMP/b6-gb.err"; rc=$?
if [ "$rc" -eq 2 ] && grep -qF 'goalforge-trace-emit: rejected:' "$TMP/b6-gb.err" \
   && [ ! -e "$GB_DIR/trace-events.lock" ] && cmp -s "$GB_DIR/trace-events.jsonl" "$TMP/gb-seed.jsonl"; then
    ok "b6 gate-budget on a fixtures feature dir -> exit 2, rejected:, no lock, log unchanged"
else
    bad "b6 gate-budget on a fixtures feature dir -> rc=$rc ($(head -3 "$TMP/b6-gb.err"))"
fi

echo "=== b8-b10 generate --check arms (temp repo root) ==="
G="$TMP/gen"
mkdir -p "$G/scripts" "$G/packages" "$G/.claude-plugin"
cp "$REPO/scripts/goalforge-generate.sh" "$REPO/scripts/goalforge_refs.py" "$G/scripts/"
cp -R "$PKG" "$G/packages/goalforge"
rm -rf "$G/packages/goalforge/evals"
cp "$REPO/.claude-plugin/marketplace.json" "$G/.claude-plugin/marketplace.json"
if [ -f "$REPO/scripts/lint-baselines/reference-ignore.txt" ]; then
    mkdir -p "$G/scripts/lint-baselines"
    cp "$REPO/scripts/lint-baselines/reference-ignore.txt" "$G/scripts/lint-baselines/"
fi
GEN="$G/scripts/goalforge-generate.sh"
GP="$G/plugins/goalforge"
bash "$GEN" >"$TMP/gen.out" 2>&1 || bad "plain generate in the temp root failed: $(tail -3 "$TMP/gen.out")"
mkdir -p "$GP/scripts/__pycache__" "$GP/hooks/__pycache__"
printf 'pyc' > "$GP/scripts/__pycache__/x.cpython-311.pyc"
# A pyc outside any __pycache__ makes the *.pyc exclusion load-bearing too.
printf 'pyc' > "$GP/scripts/x.pyc"
printf 'pyc' > "$GP/hooks/__pycache__/y.cpython-311.pyc"
PYCS=("$GP/scripts/__pycache__/x.cpython-311.pyc" "$GP/hooks/__pycache__/y.cpython-311.pyc" "$GP/scripts/x.pyc")

bash "$GEN" --check >/dev/null 2>"$TMP/b8.err"; rc=$?
pyc_ok=pass; for p in "${PYCS[@]}"; do [ -e "$p" ] || pyc_ok=fail; done
if [ "$rc" -eq 0 ] && ! grep -q 'DRIFT' "$TMP/b8.err" && [ "$pyc_ok" = pass ]; then
    ok "b8 --check with pycache at two depths and a loose pyc -> exit 0, no DRIFT, pyc kept"
else
    bad "b8 --check with pycache at two depths and a loose pyc -> rc=$rc pyc=$pyc_ok ($(head -4 "$TMP/b8.err"))"
fi

no_pyc_named() { ! grep -qE '__pycache__|\.pyc' "$1"; }
# drift_case <generated file> <label>: append one line, expect exit 2 and a
# DRIFT line naming the file (no pycache named), then restore the file. A .py
# and a hooks/ case keep a widened exclusion (*.py*, hooks) from hiding drift.
drift_case() {
    local f="$1" label="$2" base err rc
    base="$(basename "$f")"; err="$TMP/b9-$base.err"
    cp "$f" "$TMP/drift.bak"
    echo "# drift" >> "$f"
    bash "$GEN" --check >/dev/null 2>"$err"; rc=$?
    if [ "$rc" -eq 2 ] && grep -q 'DRIFT:' "$err" && grep -qF "$base" "$err" && no_pyc_named "$err"; then
        ok "b9 $label -> exit 2, DRIFT names $base, no pycache named"
    else
        bad "b9 $label -> rc=$rc ($(head -4 "$err"))"
    fi
    cp "$TMP/drift.bak" "$f"
}
drift_case "$GP/scripts/goalforge-trace-emit" "(a) edited extensionless script"
drift_case "$GP/scripts/goalforge-pick-agent.py" "(c) edited generated .py file"
drift_case "$GP/hooks/goalforge-session-start.sh" "(d) edited generated hooks/ file"
echo stray > "$GP/scripts/stray.txt"
bash "$GEN" --check >/dev/null 2>"$TMP/b9b.err"; rc=$?
if [ "$rc" -eq 2 ] && grep -q 'DRIFT:' "$TMP/b9b.err" && grep -q 'stray.txt' "$TMP/b9b.err" \
   && no_pyc_named "$TMP/b9b.err"; then
    ok "b9 (b) stray non-pyc file -> exit 2, DRIFT names it, no pycache named"
else
    bad "b9 (b) stray non-pyc file -> rc=$rc ($(head -4 "$TMP/b9b.err"))"
fi
rm -f "$GP/scripts/stray.txt"

cp "$GEN" "$TMP/gen.orig"
sed -i -e 's/ --exclude=__pycache__//' -e "s/ --exclude='\*\.pyc'//" "$GEN"
if cmp -s "$GEN" "$TMP/gen.orig"; then
    bad "b10 sabotage copy differs from the original generator (sed matched nothing)"
else
    ok "b10 sabotage copy differs from the original generator"
fi
bash "$GEN" --check >/dev/null 2>"$TMP/b10.err"; rc=$?
if [ "$rc" -eq 2 ] && grep -q '__pycache__' "$TMP/b10.err"; then
    ok "b10 generator without the exclusion -> exit 2 naming the pycache"
else
    bad "b10 generator without the exclusion -> rc=$rc ($(head -4 "$TMP/b10.err"))"
fi

echo
echo "goalforge-fixture-guard: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
