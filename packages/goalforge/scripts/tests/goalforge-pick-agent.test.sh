#!/usr/bin/env bash
# goalforge-pick-agent.test.sh — sabotage pairs for the execute/SKILL.md §3
# dispatch invocation and for wp-03/T2's dispatch.yaml resolution (b1, b2).
#
#   known-good: a schema-6 fixture overview.md with NO `complexity:` key
#               -> exit 0, stdout is JSON with `model` + `effort`.
#   known-bad:  a fixture missing the required `register:` C2 field on a
#               `by_register` stage row -> exit 2.
#
# Provider fall-through is driven by `--simulate-leaf "<exit>[:<reason>]"`
# (repeatable, one per provider attempt) against
# scripts/tests/fixtures/dispatch/dispatch-default.yaml, whose preference
# order is anthropic (native) -> stub-a (local) -> stub-b (foreign). No leaf
# is ever executed here, and GOALFORGE_DISPATCH_LEDGER is pinned to a
# mktemp -d root so no run touches the live propose-only ledger.
set -uo pipefail

SD="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PKG="$(cd "$SD/../.." && pwd)"
SCRIPT="$PKG/scripts/goalforge-pick-agent.py"
FIXTURES="$PKG/evals/fixtures/pick-agent"
DISPATCH_FIXTURES="$SD/fixtures/dispatch"
DISPATCH="$DISPATCH_FIXTURES/dispatch-default.yaml"
SKILL_MD="$PKG/execute/SKILL.md"
WP="$FIXTURES/schema6-no-complexity.md"
PASS=0; FAIL=0

ok()  { echo "  PASS: $1"; PASS=$((PASS+1)); }
bad() { echo "  FAIL: $1"; FAIL=$((FAIL+1)); }

T="$(mktemp -d)"
trap 'rm -rf "$T"' EXIT
export GOALFORGE_DISPATCH_LEDGER="$T/ledger/dispatch-decisions.jsonl"

# jq-free JSON field read: prints .<key> of one JSON object on stdin.
jget() { python3 -c 'import json,sys; print(json.load(sys.stdin).get(sys.argv[1],""))' "$1"; }

# derive the flag set from execute/SKILL.md's fenced invocation line itself,
# instead of hardcoding it, so drift between the doc and this test cannot go
# unnoticed (wp-01 round 2, gate B LOW finding).
DOC_LINE="$(grep -m1 'goalforge-pick-agent.py' "$SKILL_MD")"
if [[ -z "$DOC_LINE" ]]; then
    bad "execute/SKILL.md names goalforge-pick-agent.py (no fenced invocation found)"
else
    ok "execute/SKILL.md names goalforge-pick-agent.py"
fi
DOC_FLAGS="$(printf '%s\n' "$DOC_LINE" | grep -oE -- '--[a-zA-Z-]+' | sort -u)"
if printf '%s\n' "$DOC_FLAGS" | grep -qx -- '--task' \
   && printf '%s\n' "$DOC_FLAGS" | grep -qx -- '--role'; then
    ok "execute/SKILL.md's invocation carries --task and --role (flags: $(printf '%s' "$DOC_FLAGS" | tr '\n' ' '))"
else
    bad "execute/SKILL.md's invocation missing --task/--role (flags: $(printf '%s' "$DOC_FLAGS" | tr '\n' ' '))"
fi
if printf '%s\n' "$DOC_LINE" | grep -qE -- '--role[[:space:]]+implement\b'; then
    ok "execute/SKILL.md's invocation pins --role implement"
else
    bad "execute/SKILL.md's invocation does not pin --role implement (line: $DOC_LINE)"
fi

# known-good — run with the flags DOC_LINE just proved (not a hardcoded
# duplicate): --task <fixture> --role implement.
OUT="$(python3 "$SCRIPT" --task "$WP" --role implement 2>"$T/err")"
RC=$?
if [[ "$RC" -eq 0 ]] \
   && echo "$OUT" | python3 -c 'import json,sys; d=json.load(sys.stdin); assert "model" in d and "effort" in d' 2>/dev/null; then
    ok "no-complexity-key fixture: exit 0, JSON with model+effort (out=$OUT)"
else
    bad "no-complexity-key fixture: exit 0, JSON with model+effort (rc=$RC, out=$OUT, err=$(cat "$T/err"))"
fi

# the resolution names ONE roster agent and carries the dispatch.yaml keys.
OUT="$(python3 "$SCRIPT" --task "$WP" --role implement --dispatch "$DISPATCH" 2>"$T/err")"
RC=$?
AGENT="$(printf '%s' "$OUT" | jget agent 2>/dev/null)"
if [[ "$RC" -eq 0 ]] && [[ -f "$PKG/agents/implementer.md" ]] \
   && grep -qx "name: $AGENT" "$PKG/agents/implementer.md"; then
    ok "resolution names a roster agent from agents/ (agent=$AGENT)"
else
    bad "resolution names a roster agent from agents/ (rc=$RC, agent=$AGENT, out=$OUT)"
fi
MISSING=""
for k in agent expertise provider endpoint egress propose_only model effort role; do
    printf '%s' "$OUT" | python3 -c 'import json,sys; sys.exit(0 if sys.argv[1] in json.load(sys.stdin) else 1)' "$k" \
        || MISSING="$MISSING $k"
done
if [[ -z "$MISSING" ]]; then
    ok "resolution carries every contracted key (agent/expertise/provider/endpoint/egress/propose_only/model/effort/role)"
else
    bad "resolution missing key(s):$MISSING (out=$OUT)"
fi

# known-bad ---------------------------------------------------------------
OUT2="$(python3 "$SCRIPT" --task "$FIXTURES/no-register.md" --role implement 2>&1)"
RC2=$?
if [[ "$RC2" -eq 2 ]]; then
    ok "missing register: exit 2 (out=$OUT2)"
else
    bad "missing register: exit 2 (rc=$RC2, out=$OUT2)"
fi

# ── row-equality (b1) ────────────────────────────────────────────────────
# The resolution's model/effort/endpoint equal the fixture's stage row.
WANT="$(python3 -c '
import sys, yaml
row = yaml.safe_load(open(sys.argv[1]))["stages"][sys.argv[2]]
print(row["model"], row["effort"], row["endpoint"])' "$DISPATCH" judge)"
GOT="$(python3 "$SCRIPT" --task "$WP" --role judge --dispatch "$DISPATCH" 2>"$T/err" \
       | python3 -c 'import json,sys; d=json.load(sys.stdin); print(d["model"], d["effort"], d["endpoint"])')"
if [[ "$GOT" == "$WANT" ]]; then
    ok "row-equality: --role judge resolves to the fixture stage row ($GOT)"
else
    bad "row-equality: --role judge got '$GOT', want '$WANT'"
fi

# ── provider fall-through (b1) ───────────────────────────────────────────
PROV="$(python3 "$SCRIPT" --task "$WP" --role judge --dispatch "$DISPATCH" \
        --simulate-leaf 1 --simulate-leaf 0 2>"$T/err" | jget provider)"
if [[ "$PROV" == "stub-a" ]]; then
    ok "leaf exit 1 falls through to the next configured provider (provider=$PROV)"
else
    bad "leaf exit 1 falls through to the next configured provider (got '$PROV', want stub-a)"
fi

PROV="$(python3 "$SCRIPT" --task "$WP" --role judge --dispatch "$DISPATCH" \
        --simulate-leaf 4:plan_quota_exhausted --simulate-leaf 0 2>"$T/err" | jget provider)"
if [[ "$PROV" == "stub-a" ]]; then
    ok "exit 4 plan_quota_exhausted falls through (no inner envelope) (provider=$PROV)"
else
    bad "exit 4 plan_quota_exhausted falls through (got '$PROV', want stub-a)"
fi

# ── keep-on-overspend (b1) ───────────────────────────────────────────────
OUT="$(python3 "$SCRIPT" --task "$WP" --role judge --dispatch "$DISPATCH" \
       --simulate-leaf 4:budget_exceeded 2>"$T/err")"
PROV="$(printf '%s' "$OUT" | jget provider)"
if [[ "$PROV" == "anthropic" ]] && grep -q '"type": *"dispatch.warn"' "$T/err"; then
    ok "exit 4 budget_exceeded keeps the provider and prints a dispatch.warn row"
else
    bad "exit 4 budget_exceeded keeps the provider + WARN (provider='$PROV', err=$(cat "$T/err"))"
fi

# ── escalation when the preference order is exhausted (b1) ───────────────
OUT="$(python3 "$SCRIPT" --task "$WP" --role judge --dispatch "$DISPATCH" \
       --simulate-leaf 1 --simulate-leaf 1 --simulate-leaf 1 2>&1)"
RC=$?
if [[ "$RC" -eq 1 ]] && grep -q 'ESCALATION REQUIRED' <<<"$OUT"; then
    ok "every provider exhausted: exit 1 + ESCALATION REQUIRED"
else
    bad "every provider exhausted: exit 1 + ESCALATION REQUIRED (rc=$RC, out=$OUT)"
fi

# ── propose-only ledger row (b1) ─────────────────────────────────────────
rm -rf "$T/ledger"
OUT="$(python3 "$SCRIPT" --task "$WP" --role second_opinion --wp wp-99-fixture \
       --dispatch "$DISPATCH" 2>"$T/err")"
RC=$?
PO="$(printf '%s' "$OUT" | jget propose_only)"
if [[ "$RC" -eq 0 ]] && [[ "$PO" == "True" ]] \
   && [[ -f "$GOALFORGE_DISPATCH_LEDGER" ]] \
   && grep -q '"decision": *"propose-only"' "$GOALFORGE_DISPATCH_LEDGER" \
   && grep -q '"provider": *"stub-a"' "$GOALFORGE_DISPATCH_LEDGER"; then
    ok "non-native provider resolves propose-only and appends one ledger row"
else
    bad "non-native provider propose-only + ledger row (rc=$RC, propose_only='$PO', ledger=$(cat "$GOALFORGE_DISPATCH_LEDGER" 2>&1))"
fi
# the live ledger default must never be the path a test wrote to.
if [[ "$GOALFORGE_DISPATCH_LEDGER" == "$T"/* ]]; then
    ok "ledger pinned under the test's mktemp root (live ledger untouched)"
else
    bad "ledger pinned under the test's mktemp root (got $GOALFORGE_DISPATCH_LEDGER)"
fi

# ── b2: no provider is named in any SKILL.md or roster agent ─────────────
# Exactly that file set — references/dispatch.yaml is DATA and is not in it.
PROVIDER_HITS="$(find "$PKG" -name SKILL.md -print0 2>/dev/null \
                 | xargs -0 grep -rlE 'ollama|deepseek|codex|zai|openrouter|moonshot|nvidia' 2>/dev/null || true)"
AGENT_HITS="$(grep -rlE 'ollama|deepseek|codex|zai|openrouter|moonshot|nvidia' "$PKG"/agents/*.md 2>/dev/null || true)"
HITS="$(printf '%s\n%s' "$PROVIDER_HITS" "$AGENT_HITS" | grep -v '^$' || true)"
if [[ -z "$HITS" ]]; then
    ok "no provider name in any SKILL.md or agents/*.md (b2)"
else
    bad "provider name leaked into: $(printf '%s' "$HITS" | tr '\n' ' ')"
fi

# retired input: specialist-map.yaml must be gone (wp-03/T2).
if [[ ! -f "$PKG/references/specialist-map.yaml" ]]; then
    ok "references/specialist-map.yaml retired by wp-03"
else
    bad "references/specialist-map.yaml retired by wp-03 (still present)"
fi

# ── wp-08 b4: --test-tiers applies the EXISTENTIAL admission rule ────────
# --test-tiers has no WP and so no task class: a non-native implement row
# passes iff SOME admission row, for ANY task class, binds its (provider,
# model, leaf, current leaf_sha256, max_egress >= egress). Run in process
# through fixtures/admission/tiers_seam.py, which patches the dispatch
# loader's path and goalforge_admission.ADMITTED_PATH — no CLI flag.
TIERS="$SD/fixtures/admission/tiers_seam.py"
ADM_FX="$SD/fixtures/admission"
# The fixture predates the capture/spec/decompose stage rows; --test-tiers
# requires dispatch.yaml stage keys == ROLE_TIER keys, so graft the live rows
# onto a mktemp copy (fixture itself untouched).
D_ADM="$T/dispatch-admitted-with-stage-rows.yaml"
python3 - "$DISPATCH_FIXTURES/dispatch-admitted.yaml" "$PKG/references/dispatch.yaml" "$D_ADM" <<'PY'
import re, sys
fx = open(sys.argv[1], encoding="utf-8").read()
live = open(sys.argv[2], encoding="utf-8").read()
rows = "".join(
    m.group(0) for r in ("capture", "spec", "decompose")
    for m in [re.search(rf"(?m)^  {r}:.*\n(?:    .*\n)+", live)]
)
assert all(f"  {r}:" in rows for r in ("capture", "spec", "decompose")), "live rows not found"
out, n = re.subn(r"(?m)^(?=rollup:)", rows + "\n", fx, count=1)
assert n == 1, "no rollup: anchor in fixture"
open(sys.argv[3], "w", encoding="utf-8").write(out)
PY
export CLAUDE_CONFIG_DIR="$T/cfg"
LEAF_REL="skills/agent-dispatch/ollama/scripts/headless_dispatch"
mkdir -p "$CLAUDE_CONFIG_DIR/$(dirname "$LEAF_REL")"
cp -r "$ADM_FX/leaf/." "$CLAUDE_CONFIG_DIR/$(dirname "$LEAF_REL")/"

tiers() { # <name> <dispatch|-> <table|-> -> RC; $T/<name>.out (stdout+stderr)
    python3 "$TIERS" "$SCRIPT" "$2" "$3" >"$T/$1.out" 2>&1
    RC=$?
}
impl_fails() { grep "FAIL: .*stage 'implement'" "$T/$1.out" || true; }

tiers b4-i - -
if [[ "$RC" -eq 0 ]] && grep -q "all role→tier invariants pass" "$T/b4-i.out"; then
    ok "b4(i) shipped dispatch.yaml + shipped (empty) table: --test-tiers passes (native implement row)"
else
    bad "b4(i) shipped config (rc=$RC): $(cat "$T/b4-i.out")"
fi
tiers b4-ii "$D_ADM" "$ADM_FX/admitted-ok/references/admitted-providers.yaml"
if [[ "$RC" -eq 0 && -z "$(impl_fails b4-ii)" ]]; then
    ok "b4(ii) a foreign implement row + an admitting table: no implement failure"
else
    bad "b4(ii) admitted row flagged: $(impl_fails b4-ii)"
fi
tiers b4-iii "$D_ADM" "$ADM_FX/admitted-leaf-stale-hash.yaml"
if [[ "$RC" -ne 0 ]] && impl_fails b4-iii | grep -q "hashes to"; then
    ok "b4(iii) a stale leaf_sha256 FLAGS the implement row naming the leaf hash mismatch"
else
    bad "b4(iii) stale hash (rc=$RC): $(impl_fails b4-iii)"
fi
tiers b4-iv "$D_ADM" "$ADM_FX/admitted-empty.yaml"
if [[ "$RC" -ne 0 ]] && impl_fails b4-iv | grep -qF "(*, ollama, glm-5.3:cloud)" \
   && ! grep -q "not 'native'" "$T/b4-iv.out"; then
    ok "b4(iv) an empty table FLAGS the row naming the missing (*, provider, model) — not the pre-wp-08 \"not 'native'\" text"
else
    bad "b4(iv) empty table (rc=$RC): $(cat "$T/b4-iv.out")"
fi
tiers b4-v "$D_ADM" "$ADM_FX/admitted-other-model.yaml"
if [[ "$RC" -ne 0 ]] && impl_fails b4-v | grep -qF "(*, ollama, glm-5.3:cloud)"; then
    ok "b4(v) the same provider admitted for another model only FLAGS the row"
else
    bad "b4(v) other model (rc=$RC): $(impl_fails b4-v)"
fi
tiers b4-vi "$D_ADM" "$ADM_FX/admitted-code-sh.yaml"
if [[ "$RC" -eq 0 && -z "$(impl_fails b4-vi)" ]]; then
    ok "b4(vi) an admission for another task class only (code/sh) suffices — existential rule"
else
    bad "b4(vi) other task class flagged: $(impl_fails b4-vi)"
fi
tiers b4-vii "$D_ADM" "$ADM_FX/admitted-egress-diff-only/references/admitted-providers.yaml"
if [[ "$RC" -ne 0 ]] && impl_fails b4-vii | grep -q "egress incoherent"; then
    ok "b4(vii) max_egress below the row's egress FLAGS the row naming the egress incoherence"
else
    bad "b4(vii) egress (rc=$RC): $(impl_fails b4-vii)"
fi
# (viii) known-good (v14): the (ii) pair in a REPOSITORY-FREE replica (no .git
# above it), run as that replica's own --test-tiers subprocess — the T13 table
# binding is compile-only, so --test-tiers needs no git work tree.
NOGIT_REP="$T/nogit-replica"
mkdir -p "$NOGIT_REP"
cp -r "$PKG/." "$NOGIT_REP/"
find "$NOGIT_REP" -name __pycache__ -type d -prune -exec rm -rf {} +
cp "$D_ADM" "$NOGIT_REP/references/dispatch.yaml"
cp "$ADM_FX/admitted-ok/references/admitted-providers.yaml" "$NOGIT_REP/references/admitted-providers.yaml"
case_b4_viii() {
    python3 "$NOGIT_REP/scripts/goalforge-pick-agent.py" --test-tiers >"$T/b4-viii.out" 2>&1
    RC=$?
    if [[ "$RC" -eq 0 && -z "$(impl_fails b4-viii)" ]]; then
        ok "b4(viii) a repository-free replica's own --test-tiers: no implement failure, no git work tree needed"
    else
        bad "b4(viii) repository-free --test-tiers (rc=$RC): $(tail -5 "$T/b4-viii.out")"
    fi
}
if [[ -z "$(git -C "$NOGIT_REP" rev-parse --show-toplevel 2>/dev/null)" ]]; then
    case_b4_viii
    # known-bad (g): the T13 binding placed in the shared resolve_admitted_path.
    PICK_REP="$NOGIT_REP/scripts/goalforge-pick-agent.py"
    cp "$PICK_REP" "$T/pick.orig"
    if python3 "$ADM_FX/mutate.py" bind-in-resolve-admitted-path "$T/pick.orig" "$PICK_REP"; then
        OUT="$( (case_b4_viii) 2>&1 )"
        # Red for the stated reason only: the binding fails CLOSED outside a
        # git work tree (a crashing mutant also prints "FAIL: b4(viii)").
        if ! grep -q "FAIL: b4(viii)" <<<"$OUT"; then
            bad "known-bad stays green: b4(g) the T13 binding in resolve_admitted_path"
        elif ! grep -q "outside a git work tree" <<<"$OUT"; then
            bad "known-bad red, but not for 'outside a git work tree': b4(g)"; printf '%s\n' "$OUT" | sed 's/^/    /'
        else
            ok "known-bad red: b4(g) the T13 binding in resolve_admitted_path (why: outside a git work tree)"
        fi
    else
        bad "known-bad b4(g): mutation bind-in-resolve-admitted-path did not apply"
    fi
    cp "$T/pick.orig" "$PICK_REP"
else
    bad "b4(viii) setup: $NOGIT_REP sits inside a git work tree"
fi

# ── legacy register default (b20) ────────────────────────────────────────
# A schema-5 or unversioned WP without `register:` resolves as production:
# the expected band is read from schema6-no-complexity.md (register:
# production) in this run, never hardcoded. Schema 6 without a register
# still exits 2 for implement and resolves for judge (regression guards).
band() { python3 "$SCRIPT" --task "$1" --role "$2" 2>"$T/err" \
         | python3 -c 'import json,sys; d=json.load(sys.stdin); print(d["model"], d["effort"])'; }
WANT_PROD="$(band "$WP" implement)"
for fx in schema5-no-register unversioned-no-register; do
    GOT="$(band "$FIXTURES/$fx.md" implement)"
    if [[ -n "$WANT_PROD" && "$GOT" == "$WANT_PROD" ]]; then
        ok "b20 $fx: implement resolves as production ($GOT)"
    else
        bad "b20 $fx: implement resolves as production (got='$GOT', want='$WANT_PROD', err=$(cat "$T/err"))"
    fi
done
# Above 6 or not an integer (string, bool, float, empty string) still refuses.
for fx in schema-7 schema-six schema-true schema-5-9 schema-empty; do
    OUT="$(python3 "$SCRIPT" --task "$FIXTURES/$fx-no-register.md" --role implement 2>&1)"
    RC=$?
    if [[ "$RC" -eq 2 ]] && grep -q "has no 'register:'" <<<"$OUT"; then
        ok "b20 $fx-no-register: implement exits 2"
    else
        bad "b20 $fx-no-register: implement exits 2 (rc=$RC, out=$OUT)"
    fi
done
python3 "$SCRIPT" --task "$FIXTURES/no-register.md" --role judge >"$T/b20-judge.out" 2>&1
RC=$?
if [[ "$RC" -eq 0 ]]; then
    ok "b20 schema-6 no register: judge resolves without a register"
else
    bad "b20 schema-6 no register: judge resolves (rc=$RC, out=$(cat "$T/b20-judge.out"))"
fi
# In-process: the compiler path calls resolve_stage directly, never main().
if python3 - "$SCRIPT" "$FIXTURES" >"$T/b20-inproc.out" 2>&1 <<'PY'
import importlib.util, sys
from pathlib import Path
spec = importlib.util.spec_from_file_location("pick_agent", sys.argv[1])
m = importlib.util.module_from_spec(spec); spec.loader.exec_module(m)
fx = Path(sys.argv[2])
fm = lambda n: m._parse_frontmatter((fx / n).read_text(encoding="utf-8"))
d, e = m.load_dispatch(), m.load_expertise_map()
def band(name):
    r = m.resolve_stage("implement", fm(name), [], d, e)
    return r["model"], r["effort"]
want = band("schema6-no-complexity.md")
got = band("schema5-no-register.md")
assert got == want, f"schema-5 no register: got {got}, want {want}"
try:
    band("no-register.md")
except m.EscalationRequired:
    pass
else:
    raise AssertionError("schema-6 no register: resolve_stage did not raise EscalationRequired")
PY
then
    ok "b20 in-process resolve_stage: schema-5 = production band, schema-6 raises EscalationRequired"
else
    bad "b20 in-process resolve_stage: $(tail -3 "$T/b20-inproc.out")"
fi

# ── gate B / gate C personas (b14) ───────────────────────────────────────
for pair in "wp-verify goalforge-reviewer" "judge goalforge-evaluation-expert"; do
    set -- $pair
    GOT="$(python3 "$SCRIPT" --task "$WP" --role "$1" 2>"$T/err" | jget agent 2>/dev/null)"
    if [[ "$GOT" == "$2" ]]; then
        ok "b14 --role $1 resolves to $2"
    else
        bad "b14 --role $1 resolves to $2 (got='$GOT', err=$(cat "$T/err"))"
    fi
done
# known-bad: a replica whose wp-verify persona equals judge's must fail
# --test-tiers with the pinned label.
PERSONA_REP="$T/persona-replica"
mkdir -p "$PERSONA_REP"
cp -r "$PKG/." "$PERSONA_REP/"
find "$PERSONA_REP" -name __pycache__ -type d -prune -exec rm -rf {} +
if python3 - "$PERSONA_REP/scripts/goalforge-pick-agent.py" <<'PY'
import sys
p = sys.argv[1]
s = open(p, encoding="utf-8").read()
anchor = '    "wp-verify":          "goalforge-reviewer",\n'
assert s.count(anchor) == 1, f"anchor count {s.count(anchor)} != 1"
open(p, "w", encoding="utf-8").write(
    s.replace(anchor, '    "wp-verify":          "goalforge-evaluation-expert",\n'))
PY
then
    python3 "$PERSONA_REP/scripts/goalforge-pick-agent.py" --test-tiers >"$T/b14-rep.out" 2>&1
    RC=$?
    if [[ "$RC" -eq 1 ]] && grep -q "FAIL: gate B/gate C persona distinct" "$T/b14-rep.out"; then
        ok "known-bad red: b14 equal gate B/gate C personas (why: gate B/gate C persona distinct)"
    else
        bad "known-bad b14 (rc=$RC): $(tail -5 "$T/b14-rep.out")"
    fi
else
    bad "known-bad b14: wp-verify anchor substitution did not apply"
fi

# wp-01 b1: capture/spec/decompose stage rows resolve from the live dispatch.yaml.
for spec in "capture:sonnet:low" "spec:opus:low" "decompose:opus:medium"; do
    IFS=: read -r role want_model want_effort <<<"$spec"
    OUT="$(python3 "$SCRIPT" --task "$WP" --role "$role" 2>"$T/err")"; RC=$?
    GOT="$(printf '%s' "$OUT" | python3 -c 'import json,sys; d=json.load(sys.stdin); print(d.get("model"),d.get("effort"),d.get("provider"),d.get("endpoint"),d.get("egress"))' 2>/dev/null)"
    if [[ "$RC" -eq 0 && "$GOT" == "$want_model $want_effort anthropic session none" ]]; then
        ok "b1 stage row: --role $role -> $want_model/$want_effort anthropic session none"
    else
        bad "b1 stage row: --role $role (rc=$RC, got '$GOT'): $(cat "$T/err")"
    fi
done

# wp-01 b2: a dispatch copy lacking the decompose row still escalates (exit 1).
NOROW="$T/dispatch-no-decompose.yaml"
python3 - "$PKG/references/dispatch.yaml" "$NOROW" <<'PY'
import re, sys
s = open(sys.argv[1], encoding="utf-8").read()
out, n = re.subn(r"(?m)^  decompose:\n(?:    .*\n)+", "", s)
assert n == 1, n
open(sys.argv[2], "w", encoding="utf-8").write(out)
PY
python3 "$SCRIPT" --task "$WP" --role decompose --dispatch "$NOROW" >"$T/norow.out" 2>&1; RC=$?
if [[ "$RC" -eq 1 ]] && grep -q 'No stage row for' "$T/norow.out"; then
    ok "b2 missing decompose row escalates: exit 1, 'No stage row for'"
else
    bad "b2 missing decompose row (rc=$RC): $(tail -3 "$T/norow.out")"
fi

# wp-01 b3: tier-map.md drift is caught. Work on a mktemp copy; the live
# tier-map.md is never modified.
DRIFT="$T/drift-replica"
mkdir -p "$DRIFT"
cp -r "$PKG/." "$DRIFT/"
find "$DRIFT" -name __pycache__ -type d -prune -exec rm -rf {} +
if python3 - "$DRIFT/references/tier-map.md" <<'PY'
import sys
p = sys.argv[1]
lines = open(p, encoding="utf-8").read().splitlines(keepends=True)
keep = [l for l in lines if not l.startswith("| decompose |")]
assert len(keep) == len(lines) - 1, "decompose row not found"
open(p, "w", encoding="utf-8").write("".join(keep))
PY
then
    python3 "$DRIFT/scripts/goalforge-pick-agent.py" --test-tiers >"$T/drift.out" 2>&1; RC=$?
    if [[ "$RC" -eq 1 ]] && grep -q 'tier-map.md drift' "$T/drift.out"; then
        ok "b3 tier-map drift: copy missing a new row exits 1 naming 'tier-map.md drift'"
    else
        bad "b3 tier-map drift (rc=$RC): $(tail -3 "$T/drift.out")"
    fi
else
    bad "b3 tier-map drift: could not delete the decompose row from the copy"
fi
if python3 "$SCRIPT" --test-tiers >/dev/null 2>&1; then
    ok "b3 live --test-tiers green (live tier-map.md untouched)"
else
    bad "b3 live --test-tiers red"
fi

echo
echo "goalforge-pick-agent.test.sh: $PASS passed, $FAIL failed"
[[ "$FAIL" -eq 0 ]]
