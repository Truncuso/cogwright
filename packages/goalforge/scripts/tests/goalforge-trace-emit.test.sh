#!/usr/bin/env bash
# goalforge-trace-emit.test.sh — ticket-74 sabotage pair for goalforge-trace-emit
# (wp-14 validating single-writer emitter), driven via its CLI over throwaway
# mktemp feature dirs (never a live plans/ tree).
#
#   known-bad  : an event with an unknown `type` (or missing a required field)
#                is rejected exit 2, and the log is left byte-unchanged.
#   known-good : a valid `gate.result` event (wp/gate/result all present, per
#                references/trace-events.md) is accepted exit 2->0, appended.
set -uo pipefail

SD="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
EMIT="$SD/../goalforge-trace-emit"
PASS=0; FAIL=0

ok()  { echo "  PASS: $1"; PASS=$((PASS+1)); }
bad() { echo "  FAIL: $1"; FAIL=$((FAIL+1)); }

T="$(mktemp -d)"
trap 'rm -rf "$T"' EXIT

# ── known-bad: unknown event type -> exit 2, no log file created ────────────
FD1="$T/unknown-type"; mkdir -p "$FD1"
OUT="$("$EMIT" --feature-dir "$FD1" --event '{"type":"no.such.type","wp":"wp-1"}' 2>&1)"
RC=$?
if [[ "$RC" -eq 2 ]] && [[ ! -f "$FD1/trace-events.jsonl" ]]; then
    ok "known-bad: unknown event type -> exit 2, log byte-unchanged (never created)"
else
    bad "known-bad: unknown event type -> exit 2, log byte-unchanged (rc=$RC)"
    echo "$OUT" | sed 's/^/        /'
fi

# ── known-bad: missing required field (gate.result needs wp/gate/result) ────
FD2="$T/missing-field"; mkdir -p "$FD2"
OUT2="$("$EMIT" --feature-dir "$FD2" --event '{"type":"gate.result","wp":"wp-1"}' 2>&1)"
RC2=$?
if [[ "$RC2" -eq 2 ]] && [[ ! -f "$FD2/trace-events.jsonl" ]]; then
    ok "known-bad: missing required field -> exit 2, log byte-unchanged"
else
    bad "known-bad: missing required field -> exit 2, log byte-unchanged (rc=$RC2)"
    echo "$OUT2" | sed 's/^/        /'
fi

# ── known-good: a valid gate.result event is accepted and appended ──────────
FD3="$T/valid-gate-result"; mkdir -p "$FD3"
OUT3="$("$EMIT" --feature-dir "$FD3" --print-row \
    --event '{"type":"gate.result","wp":"wp-01-x","gate":"verify","result":"pass"}' 2>&1)"
RC3=$?
if [[ "$RC3" -eq 0 ]] \
   && [[ -f "$FD3/trace-events.jsonl" ]] \
   && grep -q '"type":"gate.result"' "$FD3/trace-events.jsonl" \
   && grep -q '"seq":0' "$FD3/trace-events.jsonl"; then
    ok "known-good: valid gate.result -> exit 0, appended with seq 0"
else
    bad "known-good: valid gate.result -> exit 0, appended with seq 0 (rc=$RC3)"
    echo "$OUT3" | sed 's/^/        /'
fi

# ── known-bad: dispatch.completed without tokens/tool_uses (wp-03 b4) ───────
FD4="$T/dispatch-completed-no-sizing"; mkdir -p "$FD4"
OUT4="$("$EMIT" --feature-dir "$FD4" \
    --event '{"type":"dispatch.completed","wp":"wp-01-x","agent":"goalforge-implementer","outcome":"success","exit_code":0}' 2>&1)"
RC4=$?
if [[ "$RC4" -eq 2 ]] && [[ ! -f "$FD4/trace-events.jsonl" ]]; then
    ok "known-bad: dispatch.completed without tokens/tool_uses -> exit 2, no log bytes"
else
    bad "known-bad: dispatch.completed without tokens/tool_uses -> exit 2, no log bytes (rc=$RC4)"
    echo "$OUT4" | sed 's/^/        /'
fi

# ── known-good: dispatch.completed with both sizing fields (wp-03 b4) ───────
FD5="$T/dispatch-completed-sized"; mkdir -p "$FD5"
OUT5="$("$EMIT" --feature-dir "$FD5" \
    --event '{"type":"dispatch.completed","wp":"wp-01-x","agent":"goalforge-implementer","outcome":"success","exit_code":0,"tokens":1234,"tool_uses":5}' 2>&1)"
RC5=$?
if [[ "$RC5" -eq 0 ]] \
   && grep -q '"tokens":1234' "$FD5/trace-events.jsonl" \
   && grep -q '"tool_uses":5' "$FD5/trace-events.jsonl"; then
    ok "known-good: dispatch.completed with tokens+tool_uses -> exit 0, appended"
else
    bad "known-good: dispatch.completed with tokens+tool_uses -> exit 0, appended (rc=$RC5)"
    echo "$OUT5" | sed 's/^/        /'
fi

# ── working-agreement wp-01: three schema_version-2 types (b1-b4) ────────────
READ="$SD/../goalforge-trace-read"
TRANSITION="$SD/../goalforge-transition.sh"
FX="$SD/fixtures/trace-types"
unset GOALFORGE_TRACE_EMIT
SHA64="0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"

# One valid row per new type (every field of its branch) + one version-1 type.
B1_ROWS=(
  '{"type":"alignment.approved","feature":"feat-x","sha256":"'"$SHA64"'","alignment_version":1,"covers":["hardened->ready"],"reply":"yes","session":"fixture-session"}'
  '{"type":"decision.recorded","wp":"wp-01-x","kind":"choice","what":"use flat branches","why":"simpler","reversible":true,"session":"fixture-session"}'
  '{"type":"come_back.raised","wp":"wp-01-x","kind":"stuck","summary":"two approaches failed","report_ref":"feat-x/wp-01-x/realign-2026-12-17.md"}'
  '{"type":"wp.status_changed","wp":"wp-01-x","from":"spec","to":"hardened"}'
)

# emit_rc <feature-dir> <event-json> -> prints the emitter's exit code
emit_rc() { "$EMIT" --feature-dir "$1" --event "$2" >/dev/null 2>&1; echo $?; }
sha_of() { sha256sum "$1" | cut -d' ' -f1; }

# ── b1 allow: four rows land, every one stamped schema_version exactly 2 ─────
FD6="$T/v2-allow"; mkdir -p "$FD6"
rcs=""
for row in "${B1_ROWS[@]}"; do rcs+="$(emit_rc "$FD6" "$row")"; done
SV="$(python3 -c 'import json,sys; r=[json.loads(l) for l in open(sys.argv[1]) if l.strip()]; print(len(r), sorted({x["schema_version"] for x in r}))' "$FD6/trace-events.jsonl" 2>&1)"
if [[ "$rcs" == "0000" && "$SV" == "4 [2]" ]]; then
    ok "b1 allow: 3 new types + wp.status_changed exit 0, all rows schema_version 2"
else
    bad "b1 allow: expected rcs 0000 and '4 [2]' (rcs=$rcs, rows/versions=$SV)"
fi

# ── b3 allow: wp null and wp string on decision.recorded and come_back.raised
FD7="$T/v2-null"; mkdir -p "$FD7"
B3_ROWS=(
  '{"type":"decision.recorded","wp":null,"kind":"scope","what":"w","why":"y","reversible":false,"session":"fixture-session"}'
  '{"type":"decision.recorded","wp":"wp-02-y","kind":"assumption","what":"w","why":"y","reversible":true,"session":"fixture-session"}'
  '{"type":"come_back.raised","wp":null,"kind":"done","summary":"s","report_ref":"feat-x/done-report.md"}'
  '{"type":"come_back.raised","wp":"wp-02-y","kind":"new-dependency","summary":"s","report_ref":"feat-x/h.md"}'
)
for row in "${B3_ROWS[@]}"; do
    OUTN="$("$EMIT" --feature-dir "$FD7" --event "$row" 2>&1)"; RCN=$?
    if [[ "$RCN" -eq 0 ]] && ! grep -q 'Traceback' <<<"$OUTN"; then
        ok "b3 allow: $(cut -c1-70 <<<"$row") -> exit 0"
    else
        bad "b3 allow: $row (rc=$RCN)"; echo "$OUTN" | sed 's/^/        /'
    fi
done

# ── b2 block: each malformed row exits 2 and leaves the log byte-identical ──
FD8="$T/v2-block"; mkdir -p "$FD8"
"$EMIT" --feature-dir "$FD8" --event "${B1_ROWS[3]}" >/dev/null 2>&1
# Derived per type: drop the last field (missing required) and add "extra":1.
mapfile -t B2_DERIVED < <(python3 - "${B1_ROWS[@]:0:3}" <<'PY'
import json, sys
for raw in sys.argv[1:]:
    row = json.loads(raw)
    missing = dict(row); missing.pop(list(row)[-1])
    print(json.dumps(missing))
    print(json.dumps(dict(row, extra=1)))
PY
)
B2_ROWS=(
  "${B2_DERIVED[@]}"
  '{"type":"come_back.raised","wp":"wp-01-x","kind":"unsure","summary":"s","report_ref":"r.md"}'
  # removed types (wp-04), in the shape valid before their removal
  '{"type":"review.depth","wp":"wp-01-x","depth":"light","signals":{"protected_checks":"ok","mutation":0.85,"risk":"low","revert":"armed"}}'
  '{"type":"review.depth_reset","reply":"reset it","session":"fixture-session"}'
  '{"type":"decision.recorded","wp":"wp-01-x","kind":"other","what":"w","why":"y","reversible":true,"session":"fixture-session"}'
  '{"type":"alignment.approved","feature":"feat-x","sha256":"abc","alignment_version":1,"covers":["hardened->ready"],"reply":"yes","session":"fixture-session"}'
  '{"type":"alignment.approved","feature":"feat-x","sha256":"'"$SHA64"'","alignment_version":"1","covers":["hardened->ready"],"reply":"yes","session":"fixture-session"}'
  '{"type":"decision.recorded","wp":5,"kind":"choice","what":"w","why":"y","reversible":true,"session":"fixture-session"}'
)
if [[ "${#B2_DERIVED[@]}" -ne 6 ]]; then bad "b2 block: expected 6 derived rows, got ${#B2_DERIVED[@]}"; fi
for row in "${B2_ROWS[@]}"; do
    before="$(sha_of "$FD8/trace-events.jsonl")"
    rc="$(emit_rc "$FD8" "$row")"
    after="$(sha_of "$FD8/trace-events.jsonl")"
    if [[ "$rc" -eq 2 && "$before" == "$after" ]]; then
        ok "b2 block: $(cut -c1-70 <<<"$row") -> exit 2, log unchanged"
    else
        bad "b2 block: $row (rc=$rc, log changed: $([[ "$before" == "$after" ]] && echo no || echo yes))"
    fi
done

# ── wp-04 b4: the removed type leaves nothing behind in the schema doc ───────
if grep -q 'review\.depth' "$SD/../../references/trace-events.md"; then
    bad "b4 removal: review.depth still occurs in references/trace-events.md"
else
    ok "b4 removal: review.depth occurs nowhere in references/trace-events.md"
fi

# ── b4 replay: archived version-1 rows validate and read, alone and mixed ───
# validate_all <log> -> "OK <n>" when every row passes _validate(row, load_schema())
validate_all() {
    python3 - "$EMIT" "$1" <<'PY'
import sys, json, importlib.util
from importlib.machinery import SourceFileLoader
loader = SourceFileLoader("emit", sys.argv[1])
mod = importlib.util.module_from_spec(importlib.util.spec_from_loader("emit", loader))
loader.exec_module(mod)
schema = mod.load_schema()
rows = [json.loads(l) for l in open(sys.argv[2], encoding="utf-8") if l.strip()]
bad = [(r.get("seq"), mod._validate(r, schema)) for r in rows if mod._validate(r, schema)]
print("BAD %s" % bad[:2] if bad else "OK %d" % len(rows))
PY
}
# read_counts <log> -> per-type counts (sorted JSON) of goalforge-trace-read's output
read_counts() {
    "$READ" "$1" | python3 -c 'import sys,json,collections; c=collections.Counter(json.loads(l)["type"] for l in sys.stdin if l.strip()); print(json.dumps(dict(sorted(c.items()))))'
    return "${PIPESTATUS[0]}"
}

# archived-v1.jsonl is the first 325 rows (a contiguous prefix, under the 100KB
# commit limit) of a real archived feature log, session and reader values scrubbed.
# archived-v1.counts.json holds the per-type counts goalforge-trace-read gave on
# this fixture before the version-2 change (the pre-change oracle).
ARCH="$FX/archived-v1.jsonl"
V="$(validate_all "$ARCH")"
[[ "$V" == "OK 325" ]] && ok "b4 replay: all 325 archived v1 rows validate" || bad "b4 replay: archived rows ($V)"
GOT="$(read_counts "$ARCH")"; RCR=$?
WANT="$(python3 -c 'import json,sys; print(json.dumps(dict(sorted(json.load(open(sys.argv[1])).items()))))' "$FX/archived-v1.counts.json")"
if [[ "$RCR" -eq 0 && "$GOT" == "$WANT" ]]; then
    ok "b4 replay: trace-read exits 0 on the archived log, per-type counts unchanged"
else
    bad "b4 replay: trace-read archived (rc=$RCR) got $GOT want $WANT"
fi

# Fixture feature whose trace-events.jsonl is the mixed log (archived + b1 rows).
MF="$T/mixed/feat-mixed"; MWP="$MF/wp-01-mixed"; mkdir -p "$MWP"
cat > "$MF/overview.md" <<'EOF'
---
name: feat-mixed
title: mixed-log replay fixture
status: ready
created: 2026-12-17
feature: feat-mixed
work_packages: [wp-01-mixed]
---

# fixture feature
EOF
cat > "$MWP/overview.md" <<'EOF'
---
name: wp-01-mixed
title: mixed-log replay WP
status: spec
stage_updated: 2026-12-17
severity: LOW
parallel: false
depends_on: []
plan: feat-mixed
---

# fixture wp
EOF
cp "$ARCH" "$MF/trace-events.jsonl"
rcs=""
for row in "${B1_ROWS[@]}"; do rcs+="$(emit_rc "$MF" "$row")"; done
MIXV="$(python3 -c 'import json,sys; r=[json.loads(l) for l in open(sys.argv[1]) if l.strip()]; print(sorted({x["schema_version"] for x in r}), r[-1]["seq"])' "$MF/trace-events.jsonl")"
V="$(validate_all "$MF/trace-events.jsonl")"
if [[ "$rcs" == "0000" && "$MIXV" == "[1, 2] 328" && "$V" == "OK 329" ]]; then
    ok "b4 replay: mixed v1+v2 log (329 rows) validates, seq continues to 328"
else
    bad "b4 replay: mixed log (rcs=$rcs, versions/last-seq=$MIXV, validate=$V)"
fi
"$READ" "$MF/trace-events.jsonl" >/dev/null 2>&1 && ok "b4 replay: trace-read exits 0 on the mixed log" \
    || bad "b4 replay: trace-read on the mixed log failed"
OUTT="$(bash "$TRANSITION" "$MWP" hardened --reason "mixed-log replay" 2>&1)"; RCT=$?
if [[ "$RCT" -eq 0 ]] && grep -q '^status: hardened' "$MWP/overview.md" \
   && "$READ" "$MF/trace-events.jsonl" >/dev/null 2>&1; then
    ok "b4 replay: goalforge-transition.sh spec -> hardened on the mixed-log feature exits 0"
else
    bad "b4 replay: transition on the mixed-log feature (rc=$RCT)"; echo "$OUTT" | sed 's/^/        /'
fi

echo
echo "goalforge-trace-emit.test.sh: $PASS passed, $FAIL failed"
[[ "$FAIL" -eq 0 ]]
