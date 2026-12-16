#!/usr/bin/env bash
# goalforge-harden-stop.test.sh — sabotage pair for goalforge-harden-stop.sh
# (b6 / ticket-74 shape: known-bad exits 3 [park], known-good exits 0).
# Fixtures live under packages/goalforge/evals/fixtures/harden-stop/ — a
# <feature>/<wp>/ tree each carrying its own trace-events.jsonl at feature
# altitude, never inline here.
set -uo pipefail

SD="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
STOP="$SD/../goalforge-harden-stop.sh"
FIX="$SD/../../evals/fixtures/harden-stop"
DFIX="$SD/fixtures/dispatch"
DISP_NULL="$DFIX/dispatch-default.yaml"      # harden.token_ceiling: null
DISP_300K="$DFIX/dispatch-ceiling-300k.yaml" # harden.token_ceiling: 300000
PASS=0; FAIL=0

ok()  { echo "  PASS: $1"; PASS=$((PASS+1)); }
bad() { echo "  FAIL: $1"; FAIL=$((FAIL+1)); }

# mkfeat <name> <trace fixture> -> prints a writable feature dir under $WORK
# holding a copy of fixtures/dispatch/wp-harden-high/ plus that trace.
mkfeat() {
    local dir="$WORK/$1"
    mkdir -p "$dir"
    cp -r "$DFIX/wp-harden-high" "$dir/wp-harden-high"
    cp "$DFIX/$2" "$dir/trace-events.jsonl"
    printf '%s' "$dir"
}

# Work on throwaway copies so a run that appends findings.md never mutates
# the checked-in fixture tree.
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
cp -r "$FIX/two-rounds-feature"   "$WORK/two-rounds-feature"
cp -r "$FIX/one-round-feature"    "$WORK/one-round-feature"
cp -r "$FIX/token-ceiling-feature" "$WORK/token-ceiling-feature"

# ── known-bad: 2 harden.round rows recorded, ceiling=2 -> round 3 parks ─────
WP="$WORK/two-rounds-feature/wp-two-rounds"
OUT="$(bash "$STOP" "$WP" 2>&1)"; rc=$?
if [ "$rc" -eq 3 ]; then
    ok "2 rounds recorded -> exit 3 (park)"
else
    bad "2 rounds recorded -> exit 3 (park) (rc=$rc)"
    printf '%s\n' "$OUT" | sed 's/^/        /'
fi
if [ -f "$WP/findings.md" ] && grep -q 'harden: ceiling-breached, rounds=2, reason: round-cap' "$WP/findings.md"; then
    ok "park appends the findings.md ceiling-breached row"
else
    bad "park appends the findings.md ceiling-breached row"
    [ -f "$WP/findings.md" ] && sed 's/^/        /' "$WP/findings.md"
fi

# ── known-good: 1 harden.round row recorded -> round 2 may run ─────────────
WP2="$WORK/one-round-feature/wp-one-round"
OUT2="$(bash "$STOP" "$WP2" 2>&1)"; rc2=$?
if [ "$rc2" -eq 0 ]; then
    ok "1 round recorded -> exit 0 (round may run)"
else
    bad "1 round recorded -> exit 0 (round may run) (rc=$rc2)"
    printf '%s\n' "$OUT2" | sed 's/^/        /'
fi
if [ ! -f "$WP2/findings.md" ]; then
    ok "no park -> no findings.md row written"
else
    bad "no park -> no findings.md row written"
fi

# ── soft sensor: 1 round, 70000 tokens, NO configured ceiling -> WARN, exit 0
# (was a park before wp-03 T7: with `harden.token_ceiling: null` and
# SDD_HARDEN_TOKEN_CEILING unset the token budget is a sensor, not a gate.)
WP3="$WORK/token-ceiling-feature/wp-token-ceiling"
bash "$STOP" "$WP3" --dispatch "$DISP_NULL" >/dev/null 2>&1; rc3=$?
if [ "$rc3" -eq 0 ] && [ ! -f "$WP3/findings.md" ]; then
    ok "70000 tokens, no configured ceiling -> exit 0 (soft sensor, no park)"
else
    bad "70000 tokens, no configured ceiling -> exit 0 (rc=$rc3)"
fi

# ── SDD_HARDEN_TOKEN_CEILING=<N> keeps its meaning: a hard ceiling -> park
SDD_HARDEN_TOKEN_CEILING=60000 bash "$STOP" "$WP3" --dispatch "$DISP_NULL" >/dev/null 2>&1; rc4=$?
if [ "$rc4" -eq 3 ]; then
    ok "SDD_HARDEN_TOKEN_CEILING=60000 (70000 > 60000) -> exit 3 (hard park)"
else
    bad "SDD_HARDEN_TOKEN_CEILING=60000 -> exit 3 (hard park) (rc=$rc4)"
fi
rm -f "$WP3/findings.md"

# mktrace <feature-dir> <wp> <tokens...> -> one harden.round row per token
# value (rounds 1..n), written under the mktemp root (C1 band cases).
mktrace() {
    local dir="$1" wp="$2" i=0 t; shift 2
    : > "$dir/trace-events.jsonl"
    for t in "$@"; do
        i=$((i+1))
        printf '{"seq":%d,"ts":"2026-12-16T10:0%d:00Z","type":"harden.round","schema_version":1,"wp":"%s","round":%d,"tokens":%d}\n' \
            "$((i-1))" "$i" "$wp" "$i" "$t" >> "$dir/trace-events.jsonl"
    done
}
# bandfeat <name> <single|panel> <tokens> -> feature dir with one round
bandfeat() {
    local dir="$WORK/$1"
    mkdir -p "$dir"
    cp -r "$DFIX/wp-harden-high" "$dir/wp-harden-high"
    [ "$2" = single ] && sed -i 's/^severity: HIGH$/severity: MEDIUM/' "$dir/wp-harden-high/overview.md"
    mktrace "$dir" wp-harden-high "$3"
    printf '%s' "$dir"
}
warn_rows() { grep -c '"type":"harden.warn"' "$1/trace-events.jsonl" 2>/dev/null || true; }

# ── b1 (C1): soft bands 275000 single / 1150000 panel ────────────────────────
grep -q '^readonly SOFT_SINGLE=275000$' "$STOP" && grep -q '^readonly SOFT_PANEL=1150000$' "$STOP" \
    && ok "b1: constants SOFT_SINGLE=275000 SOFT_PANEL=1150000" \
    || bad "b1: constants SOFT_SINGLE=275000 SOFT_PANEL=1150000"
for spec in "single 280000 1" "single 270000 0" "panel 1200000 1" "panel 1100000 0"; do
    read -r tier tok want <<<"$spec"
    D="$(bandfeat "b1-$tier-$tok" "$tier" "$tok")"
    ERR="$(bash "$STOP" "$D/wp-harden-high" --dispatch "$DISP_NULL" 2>&1 >/dev/null)"; rc=$?
    got="$(warn_rows "$D")"
    if [ "$rc" -eq 0 ] && [ "$got" -eq "$want" ]; then
        ok "b1: $tier total $tok -> exit 0, harden.warn rows=$want"
    else
        bad "b1: $tier total $tok -> exit 0, harden.warn rows=$want (rc=$rc rows=$got: $ERR)"
    fi
done

# ── b2 (C2): WARN once per WP with the measured total; reset re-arms ─────────
D="$(bandfeat b2-once single 300000)"
E1="$(bash "$STOP" "$D/wp-harden-high" --dispatch "$DISP_NULL" 2>&1 >/dev/null)"; r1=$?
n1="$(warn_rows "$D")"
E2="$(bash "$STOP" "$D/wp-harden-high" --dispatch "$DISP_NULL" 2>&1 >/dev/null)"; r2=$?
n2="$(warn_rows "$D")"
if [ "$r1" -eq 0 ] && [ "$n1" -eq 1 ] && grep -q 'total=300000 band=275000 tier=single' <<<"$E1" \
   && grep -q '"tier":"single"' "$D/trace-events.jsonl"; then
    ok "b2: first call over the band -> WARN total=300000 band=275000 tier=single + one row"
else
    bad "b2: first call over the band (rc=$r1 rows=$n1: $E1)"
fi
if [ "$r2" -eq 0 ] && [ "$n2" -eq 1 ] && [ -z "$E2" ]; then
    ok "b2: second call for the same WP -> silent, no new row, exit 0"
else
    bad "b2: second call for the same WP -> silent (rc=$r2 rows=$n2: $E2)"
fi
# an honoured reset (cites the park seq right after a park) re-arms the WARN
{
    printf '%s\n' '{"seq":5,"ts":"2026-12-16T11:00:00Z","type":"harden.parked","schema_version":1,"wp":"wp-harden-high","reason":"round-cap","rounds":2}'
    printf '%s\n' '{"seq":6,"ts":"2026-12-16T11:01:00Z","type":"harden.reset","schema_version":1,"wp":"wp-harden-high","reason":"ruling park-seq=5","rounds_cleared":2}'
    printf '%s\n' '{"seq":7,"ts":"2026-12-16T11:02:00Z","type":"harden.round","schema_version":1,"wp":"wp-harden-high","round":1,"tokens":290000}'
} >> "$D/trace-events.jsonl"
E3="$(bash "$STOP" "$D/wp-harden-high" --dispatch "$DISP_NULL" 2>&1 >/dev/null)"; r3=$?
n3="$(warn_rows "$D")"
if [ "$r3" -eq 0 ] && [ "$n3" -eq 2 ] && grep -q 'total=290000' <<<"$E3"; then
    ok "b2: after an honoured reset -> WARN again (total=290000), exit 0"
else
    bad "b2: after an honoured reset -> WARN again (rc=$r3 rows=$n3: $E3)"
fi

# ── b3 (C3, cut-C8): park reason split and the side-effect-free --check ──────
D="$(bandfeat b3-ceiling single 70000)"
E="$(SDD_HARDEN_TOKEN_CEILING=60000 bash "$STOP" "$D/wp-harden-high" --dispatch "$DISP_NULL" 2>&1)"; rc=$?
if [ "$rc" -eq 3 ] && grep -q 'reason: token-ceiling' <<<"$E" \
   && grep -q 'harden: ceiling-breached, rounds=1, reason: token-ceiling' "$D/wp-harden-high/findings.md" \
   && grep -q '"type":"harden.parked".*"reason":"token-ceiling"' "$D/trace-events.jsonl"; then
    ok "b3: SDD_HARDEN_TOKEN_CEILING below the total -> park reason: token-ceiling (row, findings, event)"
else
    bad "b3: token-ceiling park reason (rc=$rc: $E)"
fi
D="$(bandfeat b3-check single 1000)"
mktrace "$D" wp-harden-high 1000 1000
cp "$D/trace-events.jsonl" "$WORK/b3-trace.before"; cp "$D/wp-harden-high/overview.md" "$WORK/b3-ov.before"
E="$(bash "$STOP" "$D/wp-harden-high" --dispatch "$DISP_NULL" --check 2>&1)"; rcc=$?
if [ "$rcc" -eq 3 ] && cmp -s "$D/trace-events.jsonl" "$WORK/b3-trace.before" \
   && cmp -s "$D/wp-harden-high/overview.md" "$WORK/b3-ov.before" && [ ! -f "$D/wp-harden-high/findings.md" ] \
   && grep -q 'reason: round-cap' <<<"$E"; then
    ok "b3: --check on a would-park state -> exit 3, trace and WP byte-identical, no findings.md"
else
    bad "b3: --check side-effect free (rc=$rcc: $E)"
fi
E="$(bash "$STOP" "$D/wp-harden-high" --dispatch "$DISP_NULL" 2>&1)"; rcp=$?
if [ "$rcp" -eq "$rcc" ] && grep -q '"type":"harden.parked".*"reason":"round-cap"' "$D/trace-events.jsonl"; then
    ok "b3: the parking run matches the --check exit code and records reason: round-cap"
else
    bad "b3: parking run after --check (rc=$rcp vs $rcc: $E)"
fi

# ── b7 (1): a panel total above 1150000, severity HIGH + register production,
#            ceiling null, SDD_HARDEN_TOKEN_CEILING unset -> exit 0 + one
#            harden.warn row naming the 1150000 panel band.
B1="$WORK/b7-warn"; mkdir -p "$B1"; cp -r "$DFIX/wp-harden-high" "$B1/wp-harden-high"
mktrace "$B1" wp-harden-high 1200000
bash "$STOP" "$B1/wp-harden-high" --dispatch "$DISP_NULL" >/dev/null 2>&1; rcb1=$?
WARN_ROW="$(grep '"type":"harden.warn"' "$B1/trace-events.jsonl" 2>/dev/null)"
if [ "$rcb1" -eq 0 ] && [ -n "$WARN_ROW" ] && \
   printf '%s' "$WARN_ROW" | grep -q '"threshold":1150000' && \
   printf '%s' "$WARN_ROW" | grep -q '"tokens":1200000'; then
    ok "b7(1): 1.2M panel + ceiling null + env unset -> exit 0 + harden.warn threshold=1150000"
else
    bad "b7(1): 1.2M panel + ceiling null + env unset -> exit 0 + harden.warn threshold=1150000 (rc=$rcb1)"
    printf '%s\n' "$WARN_ROW" | sed 's/^/        /'
fi
if [ ! -f "$B1/wp-harden-high/findings.md" ]; then
    ok "b7(1): soft WARN writes no findings.md park row"
else
    bad "b7(1): soft WARN writes no findings.md park row"
fi

# ── b7 (2): same trace, SDD_HARDEN_TOKEN_CEILING=300000 -> hard park.
B2="$(mkfeat b7-env-park trace-b7-320k.jsonl)"
SDD_HARDEN_TOKEN_CEILING=300000 bash "$STOP" "$B2/wp-harden-high" --dispatch "$DISP_NULL" >/dev/null 2>&1; rcb2=$?
if [ "$rcb2" -eq 3 ] && grep -q '"type":"harden.parked"' "$B2/trace-events.jsonl" 2>/dev/null; then
    ok "b7(2): 320k + SDD_HARDEN_TOKEN_CEILING=300000 -> exit 3 + harden.parked"
else
    bad "b7(2): 320k + SDD_HARDEN_TOKEN_CEILING=300000 -> exit 3 + harden.parked (rc=$rcb2)"
fi

# ── b7 (3): the round cap is the only DEFAULT hard park: 2 rounds, 2k tokens.
B3="$(mkfeat b7-rounds trace-b7-rounds2.jsonl)"
bash "$STOP" "$B3/wp-harden-high" --dispatch "$DISP_NULL" >/dev/null 2>&1; rcb3=$?
PARK_ROW="$(grep '"type":"harden.parked"' "$B3/trace-events.jsonl" 2>/dev/null)"
if [ "$rcb3" -eq 3 ] && printf '%s' "$PARK_ROW" | grep -q '"reason":"round-cap"' \
   && printf '%s' "$PARK_ROW" | grep -q '"rounds":2'; then
    ok "b7(3): rounds-2 fixture -> exit 3 + harden.parked reason round-cap, rounds 2"
else
    bad "b7(3): rounds-2 fixture -> exit 3 + harden.parked reason round-cap, rounds 2 (rc=$rcb3)"
    printf '%s\n' "$PARK_ROW" | sed 's/^/        /'
fi

# ── b7 (4): 320k against a dispatch file with harden.token_ceiling: 300000.
B4="$(mkfeat b7-config-park trace-b7-320k.jsonl)"
bash "$STOP" "$B4/wp-harden-high" --dispatch "$DISP_300K" >/dev/null 2>&1; rcb4=$?
if [ "$rcb4" -eq 3 ] && grep -q '"type":"harden.parked"' "$B4/trace-events.jsonl" 2>/dev/null; then
    ok "b7(4): 320k + --dispatch harden.token_ceiling=300000 -> exit 3 + harden.parked"
else
    bad "b7(4): 320k + --dispatch harden.token_ceiling=300000 -> exit 3 + harden.parked (rc=$rcb4)"
fi

# ── sabotage: jq masked off PATH -> harden.parked row still written ─────────
cp -r "$FIX/two-rounds-feature" "$WORK/two-rounds-jqmask"
JQ_STUB_DIR="$WORK/jq-stub"; mkdir -p "$JQ_STUB_DIR"
cat > "$JQ_STUB_DIR/jq" <<'EOF'
#!/usr/bin/env bash
echo "jq: masked for test" >&2
exit 127
EOF
chmod +x "$JQ_STUB_DIR/jq"
WP7="$WORK/two-rounds-jqmask/wp-two-rounds"
PATH="$JQ_STUB_DIR:$PATH" bash "$STOP" "$WP7" >"$WORK/hs-jqmask.out" 2>&1; rc7=$?
TRACE7="$WORK/two-rounds-jqmask/trace-events.jsonl"
if [ "$rc7" -eq 3 ] && [ -f "$TRACE7" ] && grep -q '"type":"harden.parked"' "$TRACE7" 2>/dev/null; then
    ok "jq masked off PATH -> harden.parked row still written (python3, no jq dependency)"
else
    bad "jq masked off PATH -> harden.parked row still written (rc=$rc7)"
    [ -f "$TRACE7" ] && sed 's/^/        /' "$TRACE7"
    sed 's/^/        /' "$WORK/hs-jqmask.out"
fi


# ── internal error: nonexistent wp-dir -> exit 2 ─────────────────────────────
bash "$STOP" "$WORK/does-not-exist" >/dev/null 2>/dev/null; rc5=$?
if [ "$rc5" -eq 2 ]; then
    ok "nonexistent wp-dir -> exit 2 (internal error)"
else
    bad "nonexistent wp-dir -> exit 2 (internal error) (rc=$rc5)"
fi

# ── usage error: no argument -> exit 2 ───────────────────────────────────────
bash "$STOP" >/dev/null 2>/dev/null; rc6=$?
if [ "$rc6" -eq 2 ]; then
    ok "no argument -> exit 2 (usage error)"
else
    bad "no argument -> exit 2 (usage error) (rc=$rc6)"
fi

echo ""
echo "goalforge-harden-stop.test.sh: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ] && exit 0 || exit 1
