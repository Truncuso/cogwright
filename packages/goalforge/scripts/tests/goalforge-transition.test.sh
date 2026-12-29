#!/usr/bin/env bash
# goalforge-transition.test.sh — ticket-74 sabotage pair for the generic
# edge-legality gate in goalforge-transition.sh (state-machine.md `## Edges`
# lookup). Complements goalforge-transition-evidence.test.sh, which covers
# only the evidence-gated ready<->hardened revert edge, not a plain illegal
# `from -> to` pair.
#
#   known-bad  : an illegal transition (target not in the Edges table for the
#                current status) is rejected: non-zero exit, status untouched.
#   known-good : the matching legal forward edge succeeds: exit 0, status
#                updated on disk, a ledger row written.
set -uo pipefail

SD="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TRANSITION="$SD/../goalforge-transition.sh"
PASS=0; FAIL=0

ok()  { echo "  PASS: $1"; PASS=$((PASS+1)); }
bad() { echo "  FAIL: $1"; FAIL=$((FAIL+1)); }

status_of() { grep -m1 '^status:' "$1/overview.md" | sed 's/^status:[[:space:]]*//'; }

mkwp() { # $1=feat_dir $2=wp_name $3=status -> prints the WP dir path
    local feat="$1" wp="$1/$2" status="$3"
    local fname; fname="$(basename "$feat")"
    mkdir -p "$wp"
    cat > "$feat/overview.md" <<EOF
---
name: $fname
title: transition sabotage-pair fixture
status: ready
created: 2026-09-09
feature: $fname
work_packages: [$2]
---

# fixture feature
EOF
    cat > "$wp/overview.md" <<EOF
---
name: $2
title: transition sabotage-pair WP
status: $status
stage_updated: 2026-09-09
severity: LOW
parallel: false
depends_on: []
plan: $fname
---

# fixture wp
EOF
    printf '%s' "$wp"
}

# shellcheck source=/dev/null
source "$SD/../../evals/lib/pool.sh" || exit 2
T="$(mktemp -d)"
trap 'pool_stop; rm -rf "$T"' EXIT

# ── known-bad: illegal transition (draft is not a legal target from spec) ────
WPB="$(mkwp "$T/bad/feat-bad" wp-01-bad spec)"
set +e
OUT="$(bash "$TRANSITION" "$WPB" not-a-real-status --reason "sabotage" 2>&1)"
RC=$?
set -e
if [[ "$RC" -ne 0 ]] && echo "$OUT" | grep -qi 'illegal transition'; then
    ok "known-bad: illegal transition rejected (non-zero exit)"
else
    bad "known-bad: illegal transition rejected (non-zero exit) (rc=$RC)"
    echo "$OUT" | sed 's/^/        /'
fi
if [[ "$(status_of "$WPB")" == "spec" ]]; then
    ok "known-bad: status left untouched on illegal transition"
else
    bad "known-bad: status left untouched on illegal transition (got $(status_of "$WPB"))"
fi

# ── known-good: legal forward edge spec -> hardened ───────────────────────────
WPG="$(mkwp "$T/good/feat-good" wp-01-good spec)"
bash "$TRANSITION" "$WPG" hardened --reason "sabotage-pair legal edge" >/dev/null 2>&1
RC=$?
if [[ "$RC" -eq 0 ]]; then
    ok "known-good: legal forward edge exits 0"
else
    bad "known-good: legal forward edge exits 0 (rc=$RC)"
fi
if [[ "$(status_of "$WPG")" == "hardened" ]]; then
    ok "known-good: status updated on disk"
else
    bad "known-good: status updated on disk (got $(status_of "$WPG"))"
fi
LEDGER="$T/good/feat-good/.sdd-transitions.jsonl"
if [[ -f "$LEDGER" ]] && grep -q '"to": "hardened"' "$LEDGER"; then
    ok "known-good: ledger row written"
else
    bad "known-good: ledger row written"
fi

# ── commit.linked carries the FULL 40-char sha (not the short form) ──────────
# Implementers emit commit.linked with the full sha; a short sha here makes the
# same commit appear twice to any consumer doing `sort -u` over linked shas.
# commit.linked is written only on the edge into implemented, with a code root
# (spec Interface Contract 9, R37, R62g): --code-root names the git repository.
WPC="$(mkwp "$T/sha/feat-sha" wp-01-sha executing)"
command git -C "$T/sha/feat-sha" init -q
command git -C "$T/sha/feat-sha" -c user.name=t -c user.email=t@example.invalid \
    commit -q --allow-empty -m "fixture"
FULL_SHA="$(command git -C "$T/sha/feat-sha" rev-parse HEAD)"
bash "$TRANSITION" "$WPC" implemented --code-root "$T/sha/feat-sha" --reason "full-sha commit.linked" >/dev/null 2>&1
LINKED="$(grep '"type":"commit.linked"' "$T/sha/feat-sha/trace-events.jsonl" 2>/dev/null | tail -n1)"
LINKED_SHA="$(printf '%s' "$LINKED" | sed -n 's/.*"commit":"\([^"]*\)".*/\1/p')"
if [[ "$LINKED_SHA" =~ ^[0-9a-f]{40}$ && "$LINKED_SHA" == "$FULL_SHA" ]]; then
    ok "commit.linked: commit field is the full 40-char sha"
else
    bad "commit.linked: commit field is the full 40-char sha (got '$LINKED_SHA', want '$FULL_SHA')"
    echo "$LINKED" | sed 's/^/        /'
fi

# ══ Schema-6 gates: the human gate and the auto-advance predicate ═══════════
# Every case runs a transition SUT (env TRANSITION_SUT, default the shipped
# script) inside a throwaway package copy, so a sabotaged copy still finds its
# state-machine table and helper scripts. A failing check prints a `- <id>:`
# line; an arm runs a case on a one-edit mutant and asserts which ids go red.
set +e
PKG="$(cd "$SD/../.." && pwd)"
GOAL_HASH="$PKG/scripts/goalforge-goal-hash.sh"
TRANSITION_SUT="${TRANSITION_SUT:-$TRANSITION}"

why() { echo "      - $1"; }

# The cases run side by side. job keeps a call; the calls start at the end of the
# file, when the mutant files are made. Each has its own T, so none share a file.
CALLS=()
job() { CALLS+=("${*@Q}"); }
own_t() { T="$(mktemp -d "$T/job.XXXXXX")" && mkdir "$T/home" || return 1; OUT="$T/gate.err"; "$@"; }
live() {  # $1 FAIL text, $2 PASS text, rest = the case command
    local failed="$1" passed="$2"; shift 2
    if "$@"; then ok "$passed"; else bad "$failed"; fi
}

mirror() {  # $1 transition SUT -> prints its path inside a fresh package copy
    local c; c="$(mktemp -d "$T/pkg.XXXXXX")"
    cp -a "$PKG/scripts" "$PKG/references" "$PKG/hooks" "$c/"
    cp "$1" "$c/scripts/goalforge-transition.sh"
    printf '%s\n' "$c/scripts/goalforge-transition.sh"
}
gfeat() {  # $1 schema_version ('' = no key), $2 status -> prints a new feature dir
    local f; f="$(mktemp -d "$T/plans.XXXXXX")/feat"; mkdir -p "$f"
    { printf -- '---\nname: feat\ntitle: gate fixture\nstatus: %s\ncreated: 2026-11-12\nfeature: feat\nwork_packages: [wp-01-a]\n' "$2"
      [[ -z "$1" ]] || printf 'schema_version: %s\n' "$1"
      printf -- '---\n\n# gate fixture\n'; } >"$f/overview.md"
    printf '%s\n' "$f"
}
gwp() {  # $1 feature dir, $2 status, $3 schema_version ('' = no key), rest = frontmatter lines -> prints the WP dir (goal hash recorded)
    local f="$1" st="$2" sv="$3" w l; shift 3; w="$f/wp-01-a"; mkdir -p "$w"
    { printf -- '---\nname: wp-01-a\ntitle: gate fixture\nstatus: %s\nplan: feat\n' "$st"
      [[ -z "$sv" ]] || printf 'schema_version: %s\n' "$sv"
      for l in "$@"; do printf '%s\n' "$l"; done
      printf 'goal:\n  outcome: "gate fixture"\n  verification:\n    strategy: deterministic\n    command: "true"\ngoal_approved_version: null\n---\n'; } >"$w/overview.md"
    bash "$GOAL_HASH" --record "$w" >/dev/null 2>&1
    printf '%s\n' "$w"
}
ledger_n() { if [[ -f "$1/.sdd-transitions.jsonl" ]]; then wc -l <"$1/.sdd-transitions.jsonl"; else echo 0; fi; }
st_of() { grep -m1 '^status:' "$1/overview.md" | sed 's/^status:[[:space:]]*//'; }
go() {  # $1 transition, $2 target dir, $3 to, rest = flags -> sets RC, N0 (ledger rows of $FD before), F0 (findings.md before), $OUT = stderr
    local tr="$1" d="$2" to="$3"; shift 3
    N0="$(ledger_n "$FD")"; F0=0; [[ -e "$d/findings.md" ]] && F0=1
    HOME="$T/home" bash "$tr" "$d" "$to" "$@" >"$T/gate.out" 2>"$OUT"; RC=$?
}
refused() {  # $1 id, $2 target dir, $3 status before, $4 rc, $5 stderr prefix, rest = needles (`!x` = must be absent)
    local id="$1" d="$2" st="$3" want="$4" pre="$5" x r=0; shift 5
    [[ "$RC" -eq "$want" ]] || { why "$id: exit $RC, expected $want: $(head -1 "$OUT")"; return 1; }
    [[ "$(head -1 "$OUT")" == "$pre"* ]] || { why "$id: stderr does not start '$pre': $(head -1 "$OUT")"; r=1; }
    for x in "$@"; do
        if [[ "$x" == '!'* ]]; then
            ! grep -qF -- "${x#!}" "$OUT" || { why "$id: stderr names '${x#!}': $(head -1 "$OUT")"; r=1; }
        else
            grep -qF -- "$x" "$OUT" || { why "$id: stderr does not name '$x': $(head -1 "$OUT")"; r=1; }
        fi
    done
    [[ "$(st_of "$d")" == "$st" ]] || { why "$id: status moved $st -> $(st_of "$d")"; r=1; }
    [[ "$(ledger_n "$FD")" -eq "$N0" ]] || { why "$id: a ledger row was written"; r=1; }
    [[ "$F0" == 1 || ! -e "$d/findings.md" ]] || { why "$id: findings.md was created"; r=1; }
    return "$r"
}
taken() {  # $1 id, $2 target dir, $3 to, [$4 mode $5 override: the ledger row's]
    local id="$1" d="$2" to="$3" row
    [[ "$RC" -eq 0 && "$(st_of "$d")" == "$to" ]] || { why "$id: -> $to refused (exit $RC): $(tail -1 "$OUT")"; return 1; }
    [[ -z "${4:-}" ]] && return 0
    row="$(tail -n1 "$FD/.sdd-transitions.jsonl")"
    [[ "$(jq -r '"\(.to) \(.mode) \(.override)"' <<<"$row")" == "$to $4 $5" ]] \
        || { why "$id: ledger row is not to=$to mode=$4 override=$5: $row"; return 1; }
}
arm() {  # $1 label, $2 mutant SUT, $3 case fn, $4 ids that must go red, $5 ids that must stay green
    local label="$1" sut="$2" fn="$3" id out r=0
    if cmp -s "$TRANSITION_SUT" "$sut"; then bad "arm $label: not a mutant (the edit matched nothing)"; return 0; fi
    out="$("$fn" "$(mirror "$sut")" 2>&1)"
    for id in $4; do grep -qF -- "- $id:" <<<"$out" || { echo "      $id stayed green"; r=1; }; done
    for id in $5; do ! grep -qF -- "- $id:" <<<"$out" || { echo "      $id went red"; r=1; }; done
    if [[ "$r" -eq 0 ]]; then ok "arm $label: red on [$4], green on [$5]"; else bad "arm $label"; fi
}

# b17: at schema 6 a human-gated edge (WP hardened -> ready, feature spec -> ready)
# and WP spec -> ready refuse without --mode human (exit 2, `human gate refused:`);
# --override neither lifts nor blocks it; schema 5 and unversioned are exempt.
hg_target() {  # $1 wp-hardened|wp-spec|feature, $2 schema_version -> sets FD TD ST
    case "$1" in
        feature) FD="$(gfeat "$2" spec)"; TD="$FD"; ST=spec ;;
        *)       ST="${1#wp-}"; FD="$(gfeat '' active)"; TD="$(gwp "$FD" "$ST" "$2" 'severity: HIGH')" ;;
    esac
}
b17_case() {  # $1 transition
    local tr="$1" rc=0 k c sv
    local -A FLAGS=([ii]="" [iii]="--mode auto --override" [iv]="--mode evidence" [v]="--mode auto")
    for k in wp-hardened wp-spec feature; do
        hg_target "$k" 6; go "$tr" "$TD" ready --mode human
        taken "b17(i)@$k" "$TD" ready human false || rc=1
        for c in ii iii iv v; do
            [[ "$c" == v && "$k" != feature ]] && continue
            hg_target "$k" 6; go "$tr" "$TD" ready ${FLAGS[$c]}  # word split on purpose
            refused "b17($c)@$k" "$TD" "$ST" 2 'human gate refused:' '--mode human' || rc=1
        done
        for sv in 5 ''; do
            hg_target "$k" "$sv"; go "$tr" "$TD" ready
            taken "b17(vi)@$k-schema${sv:-none}" "$TD" ready auto false || rc=1
        done
        hg_target "$k" 6; go "$tr" "$TD" ready --mode human --override
        taken "b17(vii)@$k" "$TD" ready human true || rc=1
    done
    # schema_version spellings: a present value is read like the respec gate reads it
    # (integers past 2^63 must not wrap; a quoted `#` is a value, not a comment;
    # only ASCII digits count as an integer)
    for sv in '6 # c' '6.0' 'six' '9223372036854775808' '18446744073709551616' '"#6"' '٦'; do
        hg_target wp-hardened "$sv"; go "$tr" "$TD" ready
        refused "b17(sv=$sv)" "$TD" hardened 2 'human gate refused:' '--mode human' || rc=1
    done
    for sv in '5 # c' '5 # older shape' '05'; do
        hg_target wp-hardened "$sv"; go "$tr" "$TD" ready
        taken "b17(sv=$sv)" "$TD" ready auto false || rc=1
    done
    return "$rc"
}

# b18: WP hardened|spec -> ready --mode auto passes only when the script finds
# the auto-advance predicate true; a refusal names the failing clause.
b18_case() {  # $1 transition
    local tr="$1" rc=0 st c
    for st in hardened spec; do
        for c in a b c d e f g h i j k l m n; do
            FD="$(gfeat '' active)"
            case "$c" in
                a|i) TD="$(gwp "$FD" "$st" 6 'severity: LOW' 'human_required: null' 'task_type: code')" ;;
                b)   TD="$(gwp "$FD" "$st" 6 'severity: MEDIUM')" ;;
                c)   TD="$(gwp "$FD" "$st" 6 'severity: HIGH')" ;;
                d)   TD="$(gwp "$FD" "$st" 6 'severity: CRITICAL')" ;;
                e)   TD="$(gwp "$FD" "$st" 6)" ;;
                f)   TD="$(gwp "$FD" "$st" 6 'severity: low')" ;;
                g)   TD="$(gwp "$FD" "$st" 6 'severity: LOW' 'human_required: "schema change needs a DBA"')" ;;
                h)   TD="$(gwp "$FD" "$st" 6 'severity: LOW' 'task_type: migration')" ;;
                j)   TD="$(gwp "$FD" "$st" 6 'severity: LOW' 'human_required:' '  - schema change needs a DBA')" ;;
                k)   TD="$(gwp "$FD" "$st" 6 'severity: LOW' 'note: not: yaml')" ;;
                l)   TD="$(gwp "$FD" "$st" 6 'severity: LOW' '"task_type": migration')" ;;
                m)   TD="$(gwp "$FD" "$st" 6 'severity: LOW' 'task_type : Migration')" ;;
                n)   TD="$(gwp "$FD" "$st" 6 'severity: LOW' 'task_type: [migration]')" ;;
            esac
            if [[ "$c" == i ]]; then go "$tr" "$TD" ready --mode auto --override; else go "$tr" "$TD" ready --mode auto; fi
            case "$c" in
                a|b)     taken "b18($c)@$st" "$TD" ready auto false ;;
                i)       taken "b18($c)@$st" "$TD" ready auto true ;;
                c|d|e|f) refused "b18($c)@$st" "$TD" "$st" 2 'human gate refused:' severity '!human_required' '!task_type' ;;
                g|j|k)   refused "b18($c)@$st" "$TD" "$st" 2 'human gate refused:' human_required '!severity' '!task_type' ;;
                h|l|m|n) refused "b18($c)@$st" "$TD" "$st" 2 'human gate refused:' task_type '!severity' '!human_required' ;;
            esac || rc=1
        done
    done
    return "$rc"
}

job live "b17 human gate" "b17 human gate: schema-6 WP hardened|spec -> ready and feature spec -> ready need --mode human (exit 2); --override inert; schema 5, unversioned and '5 # c' exempt" b17_case "$(mirror "$TRANSITION_SUT")"
job live "b18 auto-advance predicate" "b18 auto-advance predicate: --mode auto passes only on severity LOW|MEDIUM, human_required unset in every YAML form, task_type not migration, at hardened and spec" b18_case "$(mirror "$TRANSITION_SUT")"
sed 's/PRED_FAIL="$(auto_predicate_failures "$OVERVIEW")"/PRED_FAIL=""/' "$TRANSITION_SUT" >"$T/m-pred-true.sh"
job arm m-predicate-true "$T/m-pred-true.sh" b18_case \
    "b18(c)@hardened b18(d)@hardened b18(e)@hardened b18(f)@hardened b18(g)@hardened b18(h)@hardened b18(c)@spec b18(d)@spec b18(e)@spec b18(f)@spec b18(g)@spec b18(h)@spec" \
    "b18(a)@hardened b18(b)@hardened b18(i)@hardened b18(a)@spec b18(b)@spec b18(i)@spec"
sed 's/\.get("human_required"))$/.get("no_such_field"))/' "$TRANSITION_SUT" >"$T/m-pred-lines.sh"
job arm m-predicate-line-reader-only "$T/m-pred-lines.sh" b18_case \
    "b18(j)@hardened b18(j)@spec" "b18(a)@hardened b18(g)@hardened b18(k)@hardened b18(a)@spec b18(g)@spec b18(k)@spec"

# b25: --mode auto does not move a WP with an open stuck to ready; --mode human does.
# A walk-back to ready from a later status keeps the stuck open, so it is not asked.
b25_row() { printf '{"seq":%d,"ts":"2026-12-17T10:00:00Z","wp":"wp-01-a",%s,"schema_version":2}\n' "$1" "$2" >>"$FD/trace-events.jsonl"; }
B25_STUCK='"type":"come_back.raised","kind":"stuck","summary":"s","report_ref":"feat/wp-01-a/findings.md"'
b25_dec() { printf '"type":"decision.recorded","kind":"%s","what":"w","why":"w","reversible":true,"session":"s"' "$1"; }
b25_case() {  # $1 transition
    local tr="$1" rc=0 st c sv
    for st in hardened spec; do
        for c in open override stop answered corrupt human none; do
            FD="$(gfeat '' active)"; TD="$(gwp "$FD" "$st" 6 'severity: LOW')"
            [[ "$c" == none ]] || b25_row 0 "$B25_STUCK"
            case "$c" in
                stop)     b25_row 1 "$(b25_dec scope)" ;;
                answered) b25_row 1 "$(b25_dec approach-switch)" ;;
                corrupt)  b25_row 1 "$(b25_dec approach-switch)"; sed -i '1s/^/not json\n/' "$FD/trace-events.jsonl" ;;
            esac
            case "$c" in
                override) go "$tr" "$TD" ready --mode auto --override ;;
                human)    go "$tr" "$TD" ready --mode human ;;
                *)        go "$tr" "$TD" ready --mode auto ;;
            esac
            case "$c" in
                open|override|stop) refused "b25($c)@$st" "$TD" "$st" 2 'human gate refused:' 'open stuck: feat/wp-01-a/findings.md' ;;
                corrupt)  refused "b25($c)@$st" "$TD" "$st" 2 'human gate refused:' 'open stuck: cannot tell' ;;
                human)    taken "b25($c)@$st" "$TD" ready human false ;;
                *)        taken "b25($c)@$st" "$TD" ready auto false ;;
            esac || rc=1
        done
    done
    for sv in 5 ''; do
        FD="$(gfeat '' active)"; TD="$(gwp "$FD" hardened "$sv" 'severity: LOW')"; b25_row 0 "$B25_STUCK"
        go "$tr" "$TD" ready; refused "b25(schema${sv:-none})" "$TD" hardened 2 'human gate refused:' 'open stuck:' || rc=1
    done
    FD="$(gfeat '' active)"; TD="$(gwp "$FD" executing 6 'severity: LOW')"; b25_row 0 "$B25_STUCK"
    go "$tr" "$TD" ready --reason "walk back"; taken "b25(walk-back)" "$TD" ready || rc=1
    return "$rc"
}
job live "b25 open stuck" "b25 open stuck: --mode auto refuses hardened|spec -> ready while a stuck is open, answered with stop, or the log is corrupt (exit 2), --override inert; an answer, --mode human and a walk-back pass" b25_case "$(mirror "$TRANSITION_SUT")"
sed 's/OPEN_RC=\$?/OPEN_RC=0/' "$TRANSITION_SUT" >"$T/m-stuck-unasked.sh"
job arm m-stuck-unasked "$T/m-stuck-unasked.sh" b25_case \
    "b25(open)@hardened b25(override)@hardened b25(stop)@hardened b25(corrupt)@hardened b25(open)@spec b25(stop)@spec b25(corrupt)@spec b25(schema5)" \
    "b25(answered)@hardened b25(human)@hardened b25(none)@hardened b25(answered)@spec b25(human)@spec b25(walk-back)"

# ══ Schema-6 ready-row gate (b23) ════════════════════════════════════════════
# A WP moves to executing|implemented|verified only with a -> ready ledger row
# later in the file than its latest move into spec or hardened. Fixtures P1-P8
# are built with real transitions of the SUT (P7's ledger is hand-written).
rr_line() { printf '%s refused: wp-01-a has no -> ready ledger row after its latest move into spec or hardened (harden it, then hardened -> ready --mode human)' "$1"; }
step() {  # $1 transition, $2 to, rest = flags: one fixture-building move of $TD
    local tr="$1" to="$2"; shift 2
    HOME="$T/home" bash "$tr" "$TD" "$to" "$@" >"$T/step.out" 2>&1 \
        || { why "fixture move -> $to failed: $(tail -1 "$T/step.out")"; return 1; }
}
pfx() {  # $1 transition, $2 P1..P8, [$3 schema_version, default 6] -> sets FD TD
    local tr="$1" p="$2" sv="${3-6}" sev='severity: HIGH'
    [[ "$p" == P6 ]] && sev='severity: MEDIUM'
    FD="$(gfeat '' active)"
    if [[ "$p" == P7 ]]; then
        TD="$(gwp "$FD" ready "$sv" "$sev")"
        printf '{"ts": "2026-11-04T10:00:00Z", "wp": "wp-01-a", "from": "spec", "to": "hardened"}\n{"ts": "2026-11-04T10:00:00Z", "wp": "wp-01-a", "from": "hardened", "to": "ready"}\n' >"$FD/.sdd-transitions.jsonl"
        return 0
    fi
    TD="$(gwp "$FD" spec "$sv" "$sev")"
    case "$p" in
        P1) ;;
        P2) step "$tr" hardened ;;
        P3) step "$tr" hardened && step "$tr" ready --mode human ;;
        P4) step "$tr" hardened && step "$tr" ready --mode human && step "$tr" spec --reason "walk back" ;;
        P5|P6) step "$tr" hardened && step "$tr" spec --reason "back to spec" ;;
        P8) step "$tr" hardened || return 1
            mkdir -p "$TD/reharden"
            printf -- '---\nkind: execution-learning\nlocator: respec/x/diff.json\nsummary: respec changed C2\nsince_ready_ts: none\n---\n' >"$TD/reharden/2026-11-04-respec-x.md" ;;
    esac
}
b23_case() {  # $1 transition
    local tr="$1" rc=0 sv
    pfx "$tr" P1 && go "$tr" "$TD" executing && refused "b23(i)" "$TD" spec 2 "$(rr_line executing)" || rc=1
    pfx "$tr" P1 && go "$tr" "$TD" implemented && refused "b23(ii)" "$TD" spec 2 "$(rr_line implemented)" || rc=1
    pfx "$tr" P2 && go "$tr" "$TD" implemented && refused "b23(iii)" "$TD" hardened 2 "$(rr_line implemented)" || rc=1
    pfx "$tr" P2 && go "$tr" "$TD" verified && refused "b23(iv)" "$TD" hardened 2 "$(rr_line verified)" || rc=1
    pfx "$tr" P4 && go "$tr" "$TD" executing && refused "b23(v)" "$TD" spec 2 "$(rr_line executing)" || rc=1
    pfx "$tr" P1 && go "$tr" "$TD" executing --override && refused "b23(vi)" "$TD" spec 2 "$(rr_line executing)" || rc=1
    pfx "$tr" P5 && go "$tr" "$TD" ready --mode auto && refused "b23(vii)" "$TD" spec 2 'human gate refused:' severity \
        && go "$tr" "$TD" executing && refused "b23(vii)" "$TD" spec 2 "$(rr_line executing)" || rc=1
    pfx "$tr" P6 && go "$tr" "$TD" ready --mode auto && taken "b23(viii)" "$TD" ready auto false \
        && go "$tr" "$TD" executing && taken "b23(viii)" "$TD" executing || rc=1
    pfx "$tr" P3 && go "$tr" "$TD" executing && taken "b23(ix)" "$TD" executing || rc=1
    pfx "$tr" P7 && go "$tr" "$TD" executing && taken "b23(x)" "$TD" executing || rc=1
    for sv in 5 ''; do
        pfx "$tr" P1 "$sv" && go "$tr" "$TD" executing && taken "b23(xi)" "$TD" executing || rc=1
    done
    pfx "$tr" P1 six && go "$tr" "$TD" executing && refused "b23(six)" "$TD" spec 2 "$(rr_line executing)" || rc=1
    pfx "$tr" P8 && go "$tr" "$TD" executing \
        && refused "b23(xii)" "$TD" hardened 1 'ERROR: hardened -> executing refused:' \
               'harden re-entry (references/respec.md §Re-entry)' '!its latest move into spec or hardened' || rc=1
    return "$rc"
}
job live "b23 ready-row gate" "b23 ready-row gate: schema-6 -> executing|implemented|verified needs a -> ready row after the latest move into spec or hardened (exit 2); ledger order, not ts; schema 5 and unversioned exempt; respec refusal first" b23_case "$(mirror "$TRANSITION_SUT")"
B23_IDS="b23(i) b23(ii) b23(iii) b23(iv) b23(v) b23(vi) b23(vii) b23(viii) b23(ix) b23(x) b23(xi) b23(six) b23(xii)"
b23_arm() {  # $1 label, $2 mutant SUT, $3 ids that must go red, [$4 ids left unasserted]
    local id green=""
    for id in $B23_IDS; do [[ " $3 ${4:-} " == *" $id "* ]] || green+="$id "; done
    arm "$1" "$2" b23_case "$3" "$green"
}
sed 's/if \[\[ -n "\$NO_READY_ROW" \]\]; then/if false; then/' "$TRANSITION_SUT" >"$T/m-rr-none.sh"
job b23_arm m-ready-row-deleted "$T/m-rr-none.sh" "b23(i) b23(ii) b23(iii) b23(iv) b23(v) b23(vi) b23(vii) b23(six)"
sed 's/r\[0\] > pre\[0\]/r[1] > pre[1]/' "$TRANSITION_SUT" >"$T/m-rr-ts.sh"
# (viii) and (ix) build their ready row and the move before it with real
# transitions, often in the same second, so a ts compare may refuse them too.
job b23_arm m-ready-row-ts-compare "$T/m-rr-ts.sh" "b23(x)" "b23(viii) b23(ix)"
sed 's/"\$KIND" == "wp" \&\& "\$RESPEC_STRICT" == 1 \&\& "\$TO" =~/"$KIND" == "wp" \&\& "$TO" =~/' "$TRANSITION_SUT" >"$T/m-rr-noschema.sh"
job b23_arm m-ready-row-no-schema-guard "$T/m-rr-noschema.sh" "b23(xi)"
sed 's/PRED_FAIL="$(auto_predicate_failures "$OVERVIEW")"/PRED_FAIL="severity"/' "$TRANSITION_SUT" >"$T/m-pred-false.sh"
job b23_arm m-predicate-false "$T/m-pred-false.sh" "b23(viii)"
python3 - "$TRANSITION_SUT" "$T/m-rr-first.sh" <<'PY'
# move the ready-row block (its marker comment up to the TS= line) above the respec gate
import sys
lines = open(sys.argv[1], encoding="utf-8").read().split("\n")
try:
    a = next(i for i, l in enumerate(lines) if l.startswith("    # ── ready-row gate"))
    b = next(i for i in range(a, len(lines)) if lines[i].startswith('    TS="$(date -u'))
    r = next(i for i, l in enumerate(lines) if l.startswith("    # ── respec reharden gate"))
    block = lines[a:b]
    rest = lines[:a] + lines[b:]
    lines = rest[:r] + block + rest[r:]
except StopIteration:
    pass
open(sys.argv[2], "w", encoding="utf-8").write("\n".join(lines))
PY
job b23_arm m-ready-row-before-respec "$T/m-rr-first.sh" "b23(xii)"

# ══ b24: a feature made from the shipped template gets the human gate ═══════
TEMPLATE="$PKG/references/templates/feature-overview.md"
b24_case() {  # $1 transition
    local tr="$1" rc=0 root
    grep -q '^schema_version: 6' "$TEMPLATE" || { why "b24(template): feature-overview.md does not carry schema_version: 6"; rc=1; }
    root="$(mktemp -d "$T/plans.XXXXXX")"; FD="$root/tfeat"; mkdir -p "$FD"
    sed -e 's/<feature>/tfeat/g' -e 's/YYYY-MM-DD/2026-11-12/' "$TEMPLATE" >"$FD/overview.md"
    bash "$PKG/scripts/goalforge-validate.sh" --strict --quiet "$root" >"$T/b24.val" 2>&1 \
        || { why "b24(validate): validator --strict exit non-zero at draft: $(tail -1 "$T/b24.val")"; rc=1; }
    go "$tr" "$FD" spec && taken "b24(draft->spec)" "$FD" spec || rc=1
    go "$tr" "$FD" ready && refused "b24(a)" "$FD" spec 2 'human gate refused:' '--mode human' || rc=1
    go "$tr" "$FD" ready --mode human && taken "b24(b)" "$FD" ready human false || rc=1
    return "$rc"
}
job live "b24 template feature" "b24 template feature: schema_version 6, validates --strict at draft, spec -> ready refused without --mode human, taken with it" b24_case "$(mirror "$TRANSITION_SUT")"

# ══ b13: verified precondition (references/state-machine.md §Policy) ════════
# At schema_version >= 6, -> verified needs a wp.status_changed -> implemented
# trace row and, after the newest one by seq, the newest gate.result row of
# each of A, B and C with result pass for this WP, and status implemented on
# disk; --override needs --mode human; an unreadable trace or a non-integer seq
# names the offending line and its repair. Every fixture holds a hardened then a ready ledger
# row, so the ready-row gate passes and only the verified gate decides. Trace
# rows go through goalforge-trace-emit; `tok@ts` pins a row's ts.
EMIT="$PKG/scripts/goalforge-trace-emit"
TS0="2026-11-17T10:00:00Z"
TS1="2099-01-01T00:00:00Z"
vg_line() { printf 'verified refused: gate %s has no pass row since implemented (run gate %s or --override)' "$1" "$1"; }
vn_line() { printf 'verified refused: gate %s newest result since implemented is %s, not pass (run gate %s or --override)' "$1" "$2" "$1"; }
VN_LINE='verified refused: wp-01-a has no implemented transition'
REPAIR='repair: correct or delete the row named above in'
trace_n() { wc -l <"$FD/trace-events.jsonl"; }
corrupt() {  # $1 id, $2 0-based line index of the bad row, rest = needles -> asserts the C6 refusal (exit 1, offending line, repair, log path)
    local id="$1" i="$2" line; shift 2
    line="$(sed -n "$((i + 1))p" "$FD/trace-events.jsonl")"
    refused "$id" "$TD" implemented 1 'ERROR: verified check failed' "$@" \
        "offending line $i: $line" "$REPAIR" "$FD/trace-events.jsonl" 'then re-run this transition'
}
vtok() {  # $1 token[@ts] -> prints one trace event JSON
    local t="${1%@*}" ts="" j
    [[ "$1" == *@* ]] && ts="${1#*@}"
    case "$t" in
        I)     j='{"type":"wp.status_changed","wp":"wp-01-a","from":"executing","to":"implemented"' ;;
        X)     j='{"type":"wp.status_changed","wp":"wp-01-a","from":"implemented","to":"executing"' ;;
        V)     j='{"type":"wp.status_changed","wp":"wp-01-a","from":"implemented","to":"verified"' ;;
        H)     j='{"type":"wp.status_changed","wp":"wp-01-a","from":"verified","to":"hardened"' ;;
        R)     j='{"type":"wp.status_changed","wp":"wp-01-a","from":"hardened","to":"ready"' ;;
        Bfail) j='{"type":"gate.result","wp":"wp-01-a","gate":"B","result":"fail"' ;;
        disB)  j='{"type":"gate.disabled","gate":"B","reason":"2 fail results, no commit","session":"s1"' ;;
        sib*)  j="{\"type\":\"gate.result\",\"wp\":\"wp-02-b\",\"gate\":\"${t#sib}\",\"result\":\"pass\"" ;;
        *)     j="{\"type\":\"gate.result\",\"wp\":\"wp-01-a\",\"gate\":\"$t\",\"result\":\"pass\"" ;;
    esac
    [[ -z "$ts" ]] || j+=",\"ts\":\"$ts\""
    printf '%s}' "$j"
}
vfx() {  # $1 schema_version ('' = no key), $2 status, rest = trace tokens -> sets FD TD
    local sv="$1" st="$2" t; shift 2
    FD="$(gfeat '' active)"; TD="$(gwp "$FD" "$st" "$sv" 'severity: HIGH')"
    printf '{"ts": "2026-11-04T10:00:00Z", "wp": "wp-01-a", "from": "spec", "to": "hardened"}\n{"ts": "2026-11-04T10:00:01Z", "wp": "wp-01-a", "from": "hardened", "to": "ready"}\n' >"$FD/.sdd-transitions.jsonl"
    for t in "$@"; do
        python3 "$EMIT" --feature-dir "$FD" --event "$(vtok "$t")" >/dev/null 2>&1 \
            || { why "fixture emit $t failed"; return 1; }
    done
}
b13_case() {  # $1 transition
    local tr="$1" rc=0 sv st n m
    vfx 6 implemented I && go "$tr" "$TD" verified && refused "b13(i)" "$TD" implemented 2 "$(vg_line A)" || rc=1
    vfx 6 implemented I A C && go "$tr" "$TD" verified && refused "b13(ii)" "$TD" implemented 2 "$(vg_line B)" || rc=1
    vfx 6 implemented B I A C && go "$tr" "$TD" verified && refused "b13(iii)" "$TD" implemented 2 "$(vg_line B)" || rc=1
    vfx 6 implemented I A C disB && go "$tr" "$TD" verified && refused "b13(iv)" "$TD" implemented 2 "$(vg_line B)" || rc=1
    vfx 6 implemented I gate-a gate-b gate-c && go "$tr" "$TD" verified && refused "b13(v)" "$TD" implemented 2 "$(vg_line A)" || rc=1
    for st in executing ready; do
        vfx 6 "$st" A B C && go "$tr" "$TD" verified && refused "b13(vi)@$st" "$TD" "$st" 2 "$VN_LINE" || rc=1
    done
    vfx 6 implemented I A B C && go "$tr" "$TD" verified && taken "b13(vii)" "$TD" verified auto false || rc=1
    vfx 6 implemented I A C && go "$tr" "$TD" verified --override --mode human && taken "b13(viii)" "$TD" verified human true || rc=1
    vfx 6 implemented I A C X B I && go "$tr" "$TD" verified && refused "b13(ix)" "$TD" implemented 2 "$(vg_line A)" || rc=1
    vfx 6 implemented I sibA sibB sibC && go "$tr" "$TD" verified && refused "b13(x)" "$TD" implemented 2 "$(vg_line A)" || rc=1
    vfx 6 implemented I A C Bfail && go "$tr" "$TD" verified && refused "b13(xi)" "$TD" implemented 2 "$(vg_line B)" || rc=1
    vfx 6 implemented "A@$TS0" "B@$TS0" "C@$TS0" "I@$TS0" && go "$tr" "$TD" verified \
        && refused "b13(xii)gates-first" "$TD" implemented 2 "$(vg_line A)" || rc=1
    vfx 6 implemented "I@$TS0" "A@$TS0" "B@$TS0" "C@$TS0" && go "$tr" "$TD" verified \
        && taken "b13(xii)mirror" "$TD" verified || rc=1
    for sv in 5 ''; do
        vfx "$sv" implemented I && go "$tr" "$TD" verified && taken "b13(xiii)@schema${sv:-none}" "$TD" verified || rc=1
    done
    vfx 6 implemented && go "$tr" "$TD" verified && refused "b13(xiv)" "$TD" implemented 2 "$VN_LINE" || rc=1
    vfx 6 implemented I A B C && sed -i '2i {"seq": torn' "$FD/trace-events.jsonl" && go "$tr" "$TD" verified \
        && corrupt "b13(xv)" 1 'interior unparseable line 1' || rc=1
    sed -i '2d' "$FD/trace-events.jsonl" && go "$tr" "$TD" verified && taken "b13(xv)allow" "$TD" verified || rc=1
    vfx 6 implemented I A C && sed -i '2i {"seq": torn' "$FD/trace-events.jsonl" \
        && go "$tr" "$TD" verified --override --mode human && taken "b13(xv)allow" "$TD" verified human true || rc=1
    # Stale lap: the newest status change for the WP is not -> implemented.
    vfx 6 implemented I A B C "X@$TS1" && go "$tr" "$TD" verified && refused "b13(xvi)" "$TD" implemented 2 "$VN_LINE" || rc=1
    vfx 6 ready I A B C "V@$TS1" "H@$TS1" "R@$TS1" && go "$tr" "$TD" verified && refused "b13(xvii)" "$TD" ready 2 "$VN_LINE" || rc=1
    # C2: an own row whose seq is a string; the reader accepts it, the gate does not.
    vfx 6 implemented I A B C Bfail && n="$(trace_n)" \
        && printf '%s\n' '{"seq": "9", "ts": "2026-11-17T10:00:09Z", "type": "gate.result", "schema_version": 1, "wp": "wp-01-a", "gate": "B", "result": "pass"}' >>"$FD/trace-events.jsonl" \
        && go "$tr" "$TD" verified && corrupt "b13(xviii)" "$n" 'trace row has a non-integer seq' || rc=1
    # C1: the newest result per gate decides; a later fail beats an older pass.
    vfx 6 implemented I A B C Bfail && go "$tr" "$TD" verified && refused "b13(xix)" "$TD" implemented 2 "$(vn_line B fail)" || rc=1
    vfx 6 implemented I A Bfail B C && go "$tr" "$TD" verified && taken "b13(xx)" "$TD" verified auto false || rc=1
    # C4: a lost -> executing emit leaves the trace at implemented.
    vfx 6 executing I A B C && go "$tr" "$TD" verified \
        && refused "b13(xxi)" "$TD" executing 2 'verified refused: wp-01-a is at status executing but its newest trace row goes -> implemented' || rc=1
    # C5: --override on the edge to verified needs --mode human at schema 6.
    vfx 6 implemented I A C && n="$(trace_n)" || rc=1
    for m in "" auto evidence; do
        go "$tr" "$TD" verified --override ${m:+--mode "$m"} \
            && refused "b13(xxii)" "$TD" implemented 2 'human gate refused:' '--override is a human decision' '--mode human' \
            && { [[ "$(trace_n)" -eq "$n" ]] || { why "b13(xxii): a trace row was written (--mode ${m:-none})"; false; }; } || rc=1
    done
    vfx 5 implemented I A C && go "$tr" "$TD" verified --override && taken "b13(xxiii)" "$TD" verified auto true || rc=1
    vfx 6 implemented I A C && go "$tr" "$TD" verified --mode human && refused "b13(xxiv)" "$TD" implemented 2 "$(vg_line B)" || rc=1
    # C6: an interior complete row of a sibling WP with an unknown schema_version.
    vfx 6 implemented I A B C && sed -i '3i {"seq": 99, "ts": "2026-11-17T10:00:09Z", "type": "gate.result", "schema_version": 99, "wp": "wp-02-b", "gate": "A", "result": "pass"}' "$FD/trace-events.jsonl" \
        && go "$tr" "$TD" verified && corrupt "b13(xxv)block" 2 'unknown schema_version 99' || rc=1
    sed -i '3d' "$FD/trace-events.jsonl" && go "$tr" "$TD" verified && taken "b13(xxv)allow" "$TD" verified || rc=1
    return "$rc"
}
job live "b13 verified precondition" "b13 verified precondition: schema-6 -> verified needs the newest gate.result of A, B and C after the newest implemented row by seq to be pass and status implemented (exit 2, full refusal text); --override needs --mode human and is recorded; schema 5 and unversioned exempt; corrupt trace or non-integer seq exit 1 naming the line and its repair" b13_case "$(mirror "$TRANSITION_SUT")"
B13_IDS="b13(i) b13(ii) b13(iii) b13(iv) b13(v) b13(vi)@executing b13(vi)@ready b13(vii) b13(viii) b13(ix) b13(x) b13(xi) b13(xii)gates-first b13(xii)mirror b13(xiii)@schema5 b13(xiii)@schemanone b13(xiv) b13(xv) b13(xv)allow b13(xvi) b13(xvii) b13(xviii) b13(xix) b13(xx) b13(xxi) b13(xxii) b13(xxiii) b13(xxiv) b13(xxv)block b13(xxv)allow"
b13_arm() {  # $1 label, $2 mutant SUT, $3 ids that must go red, [$4 ids left unasserted]
    local id green=""
    for id in $B13_IDS; do [[ " $3 ${4:-} " == *" $id "* ]] || green+="$id "; done
    arm "$1" "$2" b13_case "$3" "$green"
}
sed 's/rows = \[r for r in rows if r.get("wp") == wp\]/rows = rows/' "$TRANSITION_SUT" >"$T/m-vg-nowp.sh"
job b13_arm m-verified-no-wp-filter "$T/m-vg-nowp.sh" "b13(x)"
sed 's/ and r.get("result") == "pass"//' "$TRANSITION_SUT" >"$T/m-vg-noresult.sh"
job b13_arm m-verified-result-ignored "$T/m-vg-noresult.sh" "b13(xi)"
sed 's/anchor = max(impl, key=/anchor = min(impl, key=/' "$TRANSITION_SUT" >"$T/m-vg-first.sh"
job b13_arm m-verified-first-anchor "$T/m-vg-first.sh" "b13(ix)"
sed '/# ── verified gate/,/^    TS="\$(date -u/s/\["seq"\]/["ts"]/g' "$TRANSITION_SUT" >"$T/m-vg-ts.sh"
# Fixture rows emitted in one second share a ts, so a ts compare may also
# refuse, or name another letter in, the cases built without a pinned ts.
job b13_arm m-verified-ts-compare "$T/m-vg-ts.sh" "b13(xii)mirror" \
    "b13(ii) b13(iii) b13(iv) b13(vii) b13(ix) b13(xi) b13(xv)allow b13(xix) b13(xx) b13(xxiv) b13(xxv)allow"
sed 's/"\$KIND" == "wp" \&\& "\$RESPEC_STRICT" == 1 \&\& "\$TO" == "verified"/"$KIND" == "wp" \&\& "$TO" == "verified"/' "$TRANSITION_SUT" >"$T/m-vg-noschema.sh"
job b13_arm m-verified-no-schema-guard "$T/m-vg-noschema.sh" "b13(xiii)@schema5 b13(xiii)@schemanone"
sed 's/^if not impl or max(moves, key=lambda r: r\["seq"\]).get("to") != "implemented":$/if not impl:/' "$TRANSITION_SUT" >"$T/m-vg-implonly.sh"
job b13_arm m-verified-anchor-impl-only "$T/m-vg-implonly.sh" "b13(xvi) b13(xvii)"
sed 's/^    if newest\[g\] != "pass":$/    if False:/' "$TRANSITION_SUT" >"$T/m-vg-anypass.sh"
job b13_arm m-verified-any-pass "$T/m-vg-anypass.sh" "b13(xix)"
sed 's/^bad = \[r for r in rows if type(r.get("seq")) is not int\]$/bad = []/' "$TRANSITION_SUT" >"$T/m-vg-noint.sh"
job b13_arm m-verified-no-int-check "$T/m-vg-noint.sh" "b13(xviii)"
sed 's/^if frm != "implemented":$/if False:/' "$TRANSITION_SUT" >"$T/m-vg-nostatus.sh"
job b13_arm m-verified-no-status-check "$T/m-vg-nostatus.sh" "b13(xxi)"
sed 's/^    if \[\[ "\$KIND" == "wp" \&\& "\$TO" == "verified" \&\& "\$OVERRIDE" == "true" .*; then$/    if false; then/' "$TRANSITION_SUT" >"$T/m-vg-overridenohuman.sh"
job b13_arm m-verified-override-no-human "$T/m-vg-overridenohuman.sh" "b13(xxii)"
sed '/^ *msg += "; repair: correct or delete/d' "$TRANSITION_SUT" >"$T/m-vg-norepair.sh"
job b13_arm m-verified-no-repair-text "$T/m-vg-norepair.sh" "b13(xv) b13(xviii) b13(xxv)block"
sed 's/^    for i, ln in enumerate(lines):$/    for i, ln in []:/' "$TRANSITION_SUT" >"$T/m-vg-noscan.sh"
job b13_arm m-verified-no-line-scan "$T/m-vg-noscan.sh" "b13(xv) b13(xviii) b13(xxv)block"

JOBS="${GOALFORGE_CASE_JOBS:-$(pool_jobs 8)}"
if ! [[ "$JOBS" =~ ^[1-9][0-9]*$ ]] || ! pool_init "$JOBS" "$T/pool"; then
    echo "GOALFORGE_CASE_JOBS must be a whole number above 0 (got: $JOBS) and $T must be writable" >&2; exit 2
fi
STARTED=0; SEEN=0
start() { STARTED=$((STARTED+1)); pool_run "$STARTED" "$1 $2" own_t "$@"; }
for c in "${CALLS[@]}"; do eval "start $c"; done
pool_wait
show() { SEEN=$((SEEN+1)); pool_print_checks "$@"; }
pool_each show
if [[ "$POOL_LOST" -eq 0 && "$SEEN" -eq "$STARTED" ]]; then ok "every started case gave a result"
else bad "every started case gave a result ($STARTED started, $SEEN reported, $POOL_LOST lost)"; fi
PASS=$((PASS+POOL_PASS)); FAIL=$((FAIL+POOL_FAIL))

echo
echo "goalforge-transition.test.sh: $PASS passed, $FAIL failed"
[[ "$FAIL" -eq 0 ]]
