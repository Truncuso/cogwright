#!/usr/bin/env bash
# goalforge-respec.test.sh — wp-10 respec edge oracle (behaviors b1-b6) plus a
# known-bad self-check: every case must pass on the shipped files and turn red
# on each one-edit copy under evals/fixtures/respec/known-bad/.
#
#   b1  goalforge-respec-diff.sh buckets over evals/fixtures/respec/pairs/
#   b2  grep -F literal list over the live docs (L1-L4, N1-N3, R1, S1)
#   b3  goalforge-respec-apply.sh WP effects, no status write, idempotent rerun,
#       post-status-flip no-op on the applied state, re-supersede by a second
#       proposal, partial apply resumed (static fixture partial/), block-list
#       contract_slice (static fixture blocklist/)
#   b4  Feature edges table (vestigial all-any route column) + Feature policy
#       prose (F1-F3); goalforge-smoke.sh walk; transition.sh draft -> completed
#       legs (no spec.md + one WP + that WP verified), four-cell Feature
#       row refused, --self-test — every transition.sh run in a package mirror
#   b5  apply refuses each of fifteen broken proposals (ratification, in-flight
#       WP, unparseable slice), tree byte-identical
#   b6  ratified apply: spec.md == proposed-spec.md, one facet=outcome row more
#
#   revisit  the apply report lists command and oracles of each superseded or
#       rehardened WP under checks_to_revisit
#
# Systems under test come from env overrides (default: the shipped path):
#   RESPEC_DIFF RESPEC_APPLY SPEC_SKILL_MD RUN_SKILL_MD README_MD PKG_SKILL_MD
#   COMMANDS_SPEC_MD CHAIN_YAML RESPEC_MD STATE_MACHINE_MD SMOKE
#   RESPEC_TRANSITION_SUT
# Known-bads added for T9-T13 pass red --why <substring>: red only when a
# failing check's message carries it, i.e. red on their own target.
set -uo pipefail

SD="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PKG="$(cd "$SD/../.." && pwd)"
FX="$PKG/evals/fixtures/respec"
KB="$FX/known-bad"
PROP_REL="respec/2026-09-01-tighten-c2"
PROP2_REL="respec/2026-09-05-widen-c2"

RESPEC_DIFF="${RESPEC_DIFF:-$PKG/scripts/goalforge-respec-diff.sh}"
RESPEC_APPLY="${RESPEC_APPLY:-$PKG/scripts/goalforge-respec-apply.sh}"
SPEC_SKILL_MD="${SPEC_SKILL_MD:-$PKG/spec/SKILL.md}"
RUN_SKILL_MD="${RUN_SKILL_MD:-$PKG/run/SKILL.md}"
README_MD="${README_MD:-$PKG/README.md}"
PKG_SKILL_MD="${PKG_SKILL_MD:-$PKG/SKILL.md}"
COMMANDS_SPEC_MD="${COMMANDS_SPEC_MD:-$PKG/commands/spec.md}"
CHAIN_YAML="${CHAIN_YAML:-$PKG/run/chain.yaml}"
RESPEC_MD="${RESPEC_MD:-$PKG/references/respec.md}"
STATE_MACHINE_MD="${STATE_MACHINE_MD:-$PKG/references/state-machine.md}"
SMOKE="${SMOKE:-$PKG/scripts/goalforge-smoke.sh}"
# The transition.sh under test for the b4 route runs; always executed inside a
# throwaway package mirror (transition.sh reads its table via SCRIPT_DIR only).
RESPEC_TRANSITION_SUT="${RESPEC_TRANSITION_SUT:-$PKG/scripts/goalforge-transition.sh}"
# Only the b3 (b) known-bad reads this: the transition it must not call.
export RESPEC_TRANSITION="$PKG/scripts/goalforge-transition.sh"

PASS=0; FAIL=0
ok()  { echo "  PASS: $1"; PASS=$((PASS+1)); }
bad() { echo "  FAIL: $1"; FAIL=$((FAIL+1)); }
why() { echo "      - $1"; }

# shellcheck source=/dev/null
source "$SD/../../evals/lib/pool.sh" || exit 2
T="$(mktemp -d)"
trap 'pool_stop; rm -rf "$T"' EXIT

manifest() { (cd "$1" && find . -type f -print0 | sort -z | xargs -0 sha256sum); }
fresh() {  # $1 = fixture root (tree|partial) -> prints a new temp plans root
  local d; d="$(mktemp -d "$T/root.XXXXXX")"
  cp -a "$FX/$1/." "$d/"
  printf '%s\n' "$d"
}
has() { grep -qF -- "$2" "$1"; }

rat_date() { local l; l="$(<"$1")"; l="${l#* date=}"; printf '%s\n' "${l%% *}"; }
RAT_DATE="$(rat_date "$FX/tree/feat/$PROP_REL/RATIFIED")"
RAT2_DATE="$(rat_date "$FX/tree/feat/$PROP2_REL/RATIFIED")"

# ── b1 ───────────────────────────────────────────────────────────────────────
b1_case() {
  local sut="$1" rc=0 d out before after
  before="$(manifest "$FX/pairs")"
  for d in "$FX"/pairs/*/; do
    out="$(bash "$sut" "$d/approved.md" "$d/proposed.md" 2>/dev/null)" || { why "$(basename "$d"): diff exited non-zero"; rc=1; continue; }
    if [[ "$(jq -S -c . <<<"$out" 2>/dev/null)" != "$(jq -S -c . "$d/expected.json")" ]]; then
      why "$(basename "$d"): got $out"; rc=1
    fi
  done
  after="$(manifest "$FX/pairs")"
  [[ "$before" == "$after" ]] || { why "diff wrote into the fixture tree"; rc=1; }
  return "$rc"
}

# ── b2 ───────────────────────────────────────────────────────────────────────
b2_case() {  # $1 spec $2 run $3 readme $4 pkg-skill $5 commands $6 chain $7 respec
  local spec="$1" run="$2" readme="$3" skill="$4" cmd="$5" chain="$6" respec="$7" rc=0 l f
  for l in 'spec → ready is the single human-gated spec-approval transition' \
           'the stage writes the proposal and parks; it never writes RATIFIED' \
           'an unratified or unreconciled second pass' \
           'spec.md changes only through goalforge-respec-apply.sh'; do
    has "$spec" "$l" || { why "spec/SKILL.md lacks: $l"; rc=1; }
  done
  for l in '(the feature gate) is one of two human-gated transitions' 'are written only after user approval'; do
    has "$spec" "$l" && { why "spec/SKILL.md still carries: $l"; rc=1; }
  done
  for f in "$spec" "$cmd" "$readme" "$skill" "$chain"; do
    for l in 'draft → ready' 'draft -> ready'; do
      has "$f" "$l" && { why "$(basename "$f") still carries: $l"; rc=1; }
    done
  done
  for l in unchanged changed dropped added ambiguous 'ready -> spec' 'active -> spec' \
           'executing -> spec' 'completed -> spec' 'respec/<YYYY-MM-DD>-<slug>/proposed-spec.md' \
           'ratified_by: human date=' 'diff_sha256=' 'base_sha256=' 'goalforge-respec-apply.sh' \
           'superseded_by:' 'goalforge-goal-changelog.sh' 'records, not proves, a human reply'; do
    has "$respec" "$l" || { why "respec.md lacks: $l"; rc=1; }
  done
  has "$run" '| `spec` | feature | spec (ratify) | `goalforge-spec` | human at `spec → ready` |' \
    || { why "run/SKILL.md lacks the S1 feature-spec row"; rc=1; }
  return "$rc"
}
b2_live() { b2_case "$SPEC_SKILL_MD" "$RUN_SKILL_MD" "$README_MD" "$PKG_SKILL_MD" "$COMMANDS_SPEC_MD" "$CHAIN_YAML" "$RESPEC_MD"; }

# ── b3 ───────────────────────────────────────────────────────────────────────
status_lines() { local f; for f in "$1"/feat/overview.md "$1"/feat/wp-*/overview.md; do [[ -f "$f" ]] && grep -m1 '^status:' "$f"; done; }
b3_case() {
  local sut="$1" rc=0 r p bl m0 m1 m2 mf mp out wp1 ev st0 n
  r="$(fresh tree)"; m0="$(manifest "$r")"; st0="$(status_lines "$r")"
  cp "$r/feat/overview.md" "$T/feat-overview.before"; cp "$r/feat/.sdd-transitions.jsonl" "$T/ledger.before"
  cp "$r/feat/wp-03-gamma/overview.md" "$T/gamma.before"; cp "$r/feat/wp-05-epsilon/overview.md" "$T/epsilon.before"
  out="$(bash "$sut" "$r/feat" "$r/feat/$PROP_REL" 2>/dev/null)" || { why "first run exited non-zero"; rc=1; }
  wp1="$r/feat/wp-01-alpha/overview.md"
  if [[ -f "$wp1" ]]; then
    has "$wp1" 'superseded_by:' || { why "C2 verified WP lacks superseded_by:"; rc=1; }
    grep -qx 'status: verified' "$wp1" || { why "C2 verified WP lost status: verified"; rc=1; }
    [[ "$(grep -c '^## Supersession' "$wp1")" -eq 1 ]] || { why "C2 WP does not carry exactly one ## Supersession"; rc=1; }
    grep -q "^- date=$RAT_DATE " "$wp1" || { why "Supersession note date= is not RATIFIED date=$RAT_DATE"; rc=1; }
    [[ -f "$r/feat/wp-01-alpha/evidence.txt" ]] || { why "C2 WP lost a prior file"; rc=1; }
  else
    why "C2 verified WP overview is gone (evidence removed)"; rc=1
  fi
  ev="$r/feat/wp-02-beta/reharden/$RAT_DATE-respec-${PROP_REL#respec/}.md"
  if [[ -f "$ev" ]]; then
    has "$ev" 'kind: execution-learning' || { why "reharden evidence kind is not execution-learning"; rc=1; }
    has "$ev" "locator: $PROP_REL/diff.json" || { why "reharden evidence locator is not the diff.json"; rc=1; }
    grep -qx 'since_ready_ts: none' "$ev" || { why "reharden evidence does not record since_ready_ts: none (no -> ready row)"; rc=1; }
  else
    why "missing reharden/$RAT_DATE-respec-${PROP_REL#respec/}.md"; rc=1
  fi
  cmp -s "$T/gamma.before" "$r/feat/wp-03-gamma/overview.md" || { why "unrelated WP changed"; rc=1; }
  cmp -s "$T/feat-overview.before" "$r/feat/overview.md" || { why "feature overview changed (status write)"; rc=1; }
  cmp -s "$T/ledger.before" "$r/feat/.sdd-transitions.jsonl" || { why ".sdd-transitions.jsonl changed"; rc=1; }
  [[ "$st0" == "$(status_lines "$r")" ]] || { why "a status: field changed"; rc=1; }
  cmp -s "$T/epsilon.before" "$r/feat/wp-05-epsilon/overview.md" || { why "executing wp-05-epsilon (unrelated slice) changed"; rc=1; }
  [[ "$(jq -c '.superseded' <<<"$out" 2>/dev/null)" == '["wp-01-alpha"]' ]] || { why "first run: report .superseded is not [wp-01-alpha]"; rc=1; }
  [[ "$(jq -c '.reharden' <<<"$out" 2>/dev/null)" == '["wp-02-beta"]' ]] || { why "first run: report .reharden is not [wp-02-beta]"; rc=1; }
  [[ "$(jq -r '.other_affected | index("wp-04-delta") != null' <<<"$out" 2>/dev/null)" == true ]] || { why "first run: report .other_affected does not name wp-04-delta"; rc=1; }
  m1="$(manifest "$r")"
  [[ "$m0" != "$m1" ]] || { why "first run wrote nothing"; rc=1; }
  bash "$sut" "$r/feat" "$r/feat/$PROP_REL" >/dev/null 2>&1 || { why "rerun exited non-zero (refused, not a no-op)"; rc=1; }
  m2="$(manifest "$r")"
  [[ "$m1" == "$m2" ]] || { why "rerun changed files (not idempotent)"; rc=1; }

  # Status flip: wp-02-beta verified against the revised spec, wp-04-delta
  # newly ready. A third run on the applied state must touch neither.
  sed -i 's/^status: ready$/status: verified/' "$r/feat/wp-02-beta/overview.md"
  sed -i 's/^status: spec$/status: ready/' "$r/feat/wp-04-delta/overview.md"
  mf="$(manifest "$r")"
  bash "$sut" "$r/feat" "$r/feat/$PROP_REL" >/dev/null 2>&1 || { why "third run on the applied state exited non-zero"; rc=1; }
  [[ "$(manifest "$r")" == "$mf" ]] || { why "third run on the applied state changed files (not a no-op after the status flip)"; rc=1; }

  # Second proposal: re-supersede the C2 verified WP.
  bash "$sut" "$r/feat" "$r/feat/$PROP2_REL" >/dev/null 2>&1 || { why "second-proposal run exited non-zero"; rc=1; }
  grep -qx "superseded_by: \"$PROP2_REL\"" "$wp1" || { why "second-proposal run: superseded_by: is not the second proposal ($(grep '^superseded_by:' "$wp1"))"; rc=1; }
  n="$(grep -c '^## Supersession' "$wp1")"
  [[ "$n" -eq 1 ]] || { why "second-proposal run: ## Supersession headings = $n, expected 1"; rc=1; }
  n="$(grep -c '^- date=' "$wp1")"
  [[ "$n" -eq 2 ]] || { why "second-proposal run: Supersession notes = $n, expected 2"; rc=1; }
  grep -q "^- date=$RAT_DATE respec=$PROP_REL " "$wp1" && grep -q "^- date=$RAT2_DATE respec=$PROP2_REL " "$wp1" \
    || { why "second-proposal run: notes are not one per proposal, each dated with its RATIFIED date="; rc=1; }

  p="$(fresh partial)"
  bash "$sut" "$p/feat" "$p/feat/$PROP_REL" >/dev/null 2>&1 || { why "partial-apply run exited non-zero"; rc=1; }
  mp="$(manifest "$p")"
  [[ "$mp" == "$m1" ]] || { why "partial apply did not converge to the first run's tree"; rc=1; }

  # Block-list contract_slice copy.
  bl="$(fresh blocklist)"
  out="$(bash "$sut" "$bl/feat" "$bl/feat/$PROP_REL" 2>/dev/null)" || { why "block-list run exited non-zero"; rc=1; }
  [[ "$(jq -c '.superseded' <<<"$out" 2>/dev/null)" == '["wp-01-alpha"]' ]] || { why "block-list run: report .superseded is not [wp-01-alpha]"; rc=1; }
  [[ "$(jq -c '.reharden' <<<"$out" 2>/dev/null)" == '["wp-02-beta"]' ]] || { why "block-list run: report .reharden is not [wp-02-beta]"; rc=1; }
  has "$bl/feat/wp-01-alpha/overview.md" 'superseded_by:' || { why "block-list run: wp-01-alpha lacks superseded_by:"; rc=1; }
  [[ "$(grep -c '^## Supersession' "$bl/feat/wp-01-alpha/overview.md")" -eq 1 ]] || { why "block-list run: wp-01-alpha does not carry exactly one ## Supersession"; rc=1; }
  [[ -f "$bl/feat/wp-02-beta/reharden/$RAT_DATE-respec-${PROP_REL#respec/}.md" ]] || { why "block-list run: missing wp-02-beta reharden file"; rc=1; }
  [[ "$(manifest "$bl" | grep -v -e ' ./feat/wp-01-alpha/overview.md$' -e ' ./feat/wp-02-beta/overview.md$')" \
     == "$(grep -v -e ' ./feat/wp-01-alpha/overview.md$' -e ' ./feat/wp-02-beta/overview.md$' <<<"$m1")" ]] \
    || { why "block-list run: tree differs from the first run's result beyond the two block-list overviews"; rc=1; }
  return "$rc"
}

# ── b4 ───────────────────────────────────────────────────────────────────────
feature_rows() {  # prints "from to rr hg route" per Feature edges row (route "-" when the cell is missing)
  awk -F'|' '
    /^## /{ inside = ($0 ~ /^## Feature edges[[:space:]]*$/); next }
    inside && /^\|/ {
      for (i = 2; i <= 6; i++) { gsub(/^[ \t]+|[ \t]+$/, "", $i) }
      if ($2 == "from" || $2 ~ /^-+$/) next
      print $2, $3, $4, $5, (NF >= 7 && $6 != "" ? $6 : "-")
    }' "$1"
}
policy_bullet() {  # $1 file, $2 bullet label -> the Feature policy bullet text
  awk -v lab="$2" '
    /^## /{ inside = ($0 ~ /^## Feature policy/); next }
    inside && /^- \*\*/ { grab = (index($0, "- **" lab "**") == 1) }
    inside && grab { print }' "$1"
}
b4_case() {
  local sm="$1" rc=0 rows out_draft out_spec scoped gated e hum fwd
  rows="$(feature_rows "$sm")"
  out_draft="$(awk '$1=="draft"{print $2}' <<<"$rows" | sort | tr '\n' ' ')"
  out_spec="$(awk '$1=="spec"{print $2}' <<<"$rows" | sort | tr '\n' ' ')"
  [[ "$out_draft" == "completed spec " ]] || { why "draft out-edges are {$out_draft}, expected {completed spec}"; rc=1; }
  [[ "$out_spec" == "draft ready " ]] || { why "spec out-edges are {$out_spec}, expected {draft ready}"; rc=1; }
  scoped="$(awk '$5!="any"{print $1"->"$2":"$5}' <<<"$rows" | sort | tr '\n' ' ')"
  [[ -z "$scoped" ]] || { why "route cells other than any: {$scoped}, expected none (the column is vestigial)"; rc=1; }
  has "$sm" '`draft -> completed` is legal only for a feature with no `spec.md`, exactly one `wp-*/overview.md`, and that sole WP at `status: verified`' \
    || { why "policy prose lacks F1 (the three-condition draft -> completed exit)"; rc=1; }
  has "$sm" 'for a feature outside that three-condition guard, every path from `draft` or `spec` onward passes `spec -> ready`' \
    || { why "policy prose lacks F2 (the qualified path claim)"; rc=1; }
  has "$sm" 'so every path from `draft` or `spec` onward passes' \
    && { why "policy prose still carries F3 (the unqualified path claim)"; rc=1; }
  gated="$(awk '$2=="ready" && $4=="yes"{print $1"->"$2}' <<<"$rows" | tr '\n' ' ')"
  [[ "$gated" == "spec->ready " ]] || { why "human-gated edges into ready: {$gated}, expected {spec->ready}"; rc=1; }
  for e in ready active executing completed; do
    [[ "$(awk -v f="$e" '$1==f && $2=="spec"{print $3}' <<<"$rows")" == "yes" ]] \
      || { why "respec edge $e -> spec missing or not reason_required: yes"; rc=1; }
  done
  hum="$(policy_bullet "$sm" 'Human-gated')"
  grep -qF -- '`spec -> ready` is the single spec-approval gate' <<<"$hum" || { why "policy prose does not name spec -> ready the single gate"; rc=1; }
  grep -qE -- 'draft ?(->|→) ?ready' <<<"$hum" && { why "policy prose still names draft -> ready as human-gated"; rc=1; }
  fwd="$(policy_bullet "$sm" 'Forward')"
  grep -qF -- 'the only forward edge out of `draft` is' <<<"$fwd" || { why "forward rule does not state the draft/spec exceptions"; rc=1; }
  return "$rc"
}
pkg_mirror() {  # $1 script basename, $2 SUT copied over it, [$3 table over references/state-machine.md]
  local c
  c="$(mktemp -d "$T/pkg.XXXXXX")"
  cp -a "$PKG/scripts" "$PKG/references" "$PKG/hooks" "$c/"
  cp "$2" "$c/scripts/$1"
  [[ -z "${3:-}" ]] || cp "$3" "$c/references/state-machine.md"
  printf '%s\n' "$c"
}
smoke_case() {  # run a smoke SUT inside a throwaway copy of the package scripts
  # Bare mode into a temp git root, so the feature ledger can be read back: the
  # fixture (no spec.md, one WP at verified) may legally take draft -> completed
  # since wp-11's OQ8 edge, so only the ledger shows the walk passed spec -> ready.
  local c p e rc=0
  c="$(pkg_mirror goalforge-smoke.sh "$1")"
  p="$(mktemp -d "$T/smoke.XXXXXX")"; git -C "$p" init -q
  SDD_PLANS_DIR="$p" bash "$c/scripts/goalforge-smoke.sh" >"$T/smoke.out" 2>&1 || { why "smoke exited non-zero: $(tail -1 "$T/smoke.out")"; return 1; }
  for e in '"from": "draft", "to": "spec"' '"from": "spec", "to": "ready"' '"from": "ready", "to": "completed"'; do
    grep -qF -- "$e" < <(cat "$p"/*/.sdd-transitions.jsonl 2>/dev/null) || { why "smoke feature ledger lacks $e"; rc=1; }
  done
  return "$rc"
}
route_leg() {  # $1 mirror, $2 leg, $3 spec.md? (0|1), $4 WP statuses ('' = no WP), $5 take|refuse, [$6 stderr substring]
  local f lrc st n=0 s
  f="$(mktemp -d "$T/plans.XXXXXX")/feat-$2"
  mkdir -p "$f"
  printf -- '---\nname: feat-%s\ntitle: draft -> completed leg fixture\nstatus: draft\nfeature: feat-%s\nwork_packages: []\n---\n\n# leg\n' "$2" "$2" >"$f/overview.md"
  [[ "$3" == 0 ]] || printf -- '---\nname: feat-%s-spec\n---\n' "$2" >"$f/spec.md"
  for s in $4; do
    n=$((n + 1)); mkdir -p "$f/wp-0$n-leg"
    printf -- '---\nname: wp-0%s-leg\nstatus: %s\nplan: feat-%s\n---\n' "$n" "$s" "$2" >"$f/wp-0$n-leg/overview.md"
  done
  bash "$1/scripts/goalforge-transition.sh" "$f" completed >"$T/leg.out" 2>&1; lrc=$?
  st="$(grep -m1 '^status:' "$f/overview.md")"
  if [[ "$5" == take ]]; then
    [[ "$lrc" -eq 0 && "$st" == "status: completed" ]] && return 0
    why "leg $2: expected draft -> completed taken, got rc=$lrc $st"; return 1
  fi
  [[ "$lrc" -ne 0 && "$st" == "status: draft" ]] || { why "leg $2: expected refusal with status: draft unchanged, got rc=$lrc $st"; return 1; }
  [[ -z "${6:-}" ]] || grep -qF -- "$6" "$T/leg.out" || { why "leg $2: refusal does not say '$6': $(tail -1 "$T/leg.out")"; return 1; }
  ! grep -qF -- "(route"": fast)" "$T/leg.out" || { why "leg $2: refusal still reads the retired route-fast wording"; return 1; }
}
transition_case() {  # $1 transition SUT: the draft -> completed legs, one per unmet condition, over the live table
  local c rc=0
  c="$(pkg_mirror goalforge-transition.sh "$1")"
  route_leg "$c" spec-present   1 verified          refuse "requires no spec.md" || rc=1
  route_leg "$c" zero-wps       0 ""                refuse "exactly one wp-*/overview.md" || rc=1
  route_leg "$c" two-wps        0 "verified verified" refuse "exactly one wp-*/overview.md" || rc=1
  route_leg "$c" wp-implemented 0 implemented       refuse "status: verified" || rc=1
  route_leg "$c" fast-shape     0 verified          take   || rc=1
  return "$rc"
}
fast_leg_case() {  # $1 transition SUT: the fast-path shape leg alone (no spec.md, one WP at verified)
  route_leg "$(pkg_mirror goalforge-transition.sh "$1")" fast-shape 0 verified take
}
fourcell_case() {  # $1 transition SUT over the mirror table whose draft -> completed row has four cells
  route_leg "$(pkg_mirror goalforge-transition.sh "$1" "$FX/four-cell-state-machine.md")" \
    four-cell 0 verified refuse "edge_lookup error"
}
selftest_case() {  # $1 transition SUT: --self-test rc 0 inside a mirror
  local c
  c="$(pkg_mirror goalforge-transition.sh "$1")"
  bash "$c/scripts/goalforge-transition.sh" --self-test >"$T/selftest.out" 2>&1 || { why "--self-test exited non-zero: $(tail -1 "$T/selftest.out")"; return 1; }
}

# ── b5 ───────────────────────────────────────────────────────────────────────
b5_case() {  # $1 apply SUT, $2 variant name (a variant adding wp-06-zeta must name it on stderr)
  local sut="$1" v="$FX/variants/$2" r m0 m1 rc=0 f
  r="$(fresh tree)"
  [[ -d "$v" ]] || { why "no variant $2"; return 1; }
  (cd "$v" && find . -type f ! -name REMOVE -print0) | while IFS= read -r -d '' f; do mkdir -p "$(dirname "$r/feat/$f")"; cp "$v/$f" "$r/feat/$f"; done
  if [[ -f "$v/REMOVE" ]]; then while IFS= read -r f; do rm -f "$r/feat/$f"; done <"$v/REMOVE"; fi
  m0="$(manifest "$r")"
  if bash "$sut" "$r/feat" "$r/feat/$PROP_REL" >/dev/null 2>"$T/b5.err"; then why "$2: apply exited 0"; rc=1; fi
  m1="$(manifest "$r")"
  [[ "$m0" == "$m1" ]] || { why "$2: tree changed"; rc=1; }
  grep -qF '"to": "ready"' "$r/feat/.sdd-transitions.jsonl" && { why "$2: a to=ready row was written"; rc=1; }
  if [[ -f "$v/wp-06-zeta/overview.md" ]] && ! grep -qF 'wp-06-zeta' "$T/b5.err"; then
    why "$2: the refusal does not name wp-06-zeta on stderr"; rc=1
  fi
  if [[ "$2" == *-hardened ]] && ! grep -qF "goalforge-transition.sh $(cd "$r/feat" && pwd -P)/wp-06-zeta spec " "$T/b5.err"; then
    why "$2: the refusal does not walk the hardened WP back to spec"; rc=1
  fi
  return "$rc"
}
VARIANTS=(01-no-ratified 02-missing-date 03-missing-diff-sha 04-missing-base-sha 05-sha-mismatch 06-no-changelog-row 07-stale-diff 08-base-edited)
INFLIGHT=(09-inflight-hardened 10-inflight-executing 11-inflight-implemented 12-inflight-dropped-key 13-inflight-block-zero-indent 14-inflight-renumber 16-inflight-status-comment)
VARIANTS+=("${INFLIGHT[@]}" 15-unparseable-slice)

# wp-02 L0-1 (b3): the walk-back command names the WP directory the apply
# resolved under the resolved feature dir, and that path exists from the cwd
# the apply ran in (relative arguments, run from the plans root).
walkback_path_case() {  # $1 apply SUT
  local r p
  r="$(fresh tree)"
  cp -a "$FX/variants/09-inflight-hardened/." "$r/feat/"
  (cd "$r" && bash "$1" feat "feat/$PROP_REL") >/dev/null 2>"$T/wb.err" && { why "walk-back: apply exited 0"; return 1; }
  p="$(grep -o 'goalforge-transition.sh [^ ]* spec ' "$T/wb.err" | head -1 | cut -d' ' -f2)"
  [[ -n "$p" && "$p" == */wp-06-zeta && "$p" != wp-06-zeta ]] || { why "walk-back: WP argument '$p' is not the resolved WP directory path"; return 1; }
  (cd "$r" && [[ -d "$p" ]]) || { why "walk-back: WP argument '$p' does not exist from the apply's cwd"; return 1; }
}

# The lock holder is a live process: the kernel lists no waiter in /proc/locks for a lock
# whose process has ended.
hold_lock() {  # $1 lock file
  local line=""
  coproc HOLD { exec flock "$1" bash -c 'echo held; read -r _'; }
  HOLDER=$!; exec {HELD}<&"${HOLD[0]}" {RELEASE}>&"${HOLD[1]}"
  read -r -t 5 line <&"$HELD"
  [[ "$line" == held ]] || { why "holder did not take the lock"; return 1; }
}
release_lock() {
  (echo >&"$RELEASE") 2>/dev/null  # a holder that has ended must not end this shell with SIGPIPE
  exec {HELD}<&- {RELEASE}>&-
  wait "$HOLDER"
}
queued() {  # $1 lock file, $2 number of processes that must wait for it
  local ino seen
  ino="$(stat -c %i "$1")"
  for _ in {1..100}; do
    seen="$(grep -c -- "-> FLOCK .*:$ino " /proc/locks 2>/dev/null)"
    [[ "$seen" -ge "$2" ]] && return 0
    sleep 0.05
  done
  why "queue not seen: ${seen:-0} of $2 waiting after 100 tries"; return 1
}

# M1-r2: two applies of two ratified proposals on one base, released at once
# from a lock the test holds, serialize: exactly one writes, the other refuses
# on the base-state check. Three trials; any lost revision is red.
race_trial() {  # $1 apply SUT
  local sut="$1" r a b ra rb lock seen=1 win lose n
  r="$(fresh tree)"; a="$r/feat/$PROP_REL"; b="$r/feat/respec/2026-09-01-race-b"
  cp -a "$a" "$b"
  printf '\nrace b\n' >>"$b/proposed-spec.md"
  sed -i "s/ sha256=[0-9a-f]* / sha256=$(sha256sum <"$b/proposed-spec.md" | cut -d' ' -f1) /" "$b/RATIFIED"
  lock="$r/feat/.sdd-transitions.lock"
  hold_lock "$lock" || { release_lock; return 1; }
  bash "$sut" "$r/feat" "$a" >/dev/null 2>"$T/race-a.err" & ra=$!
  bash "$sut" "$r/feat" "$b" >/dev/null 2>"$T/race-b.err" & rb=$!
  queued "$lock" 2 || seen=0  # both applies wait for the lock the test holds
  release_lock
  wait "$ra"; ra=$?; wait "$rb"; rb=$?
  [[ "$seen" == 1 ]] || return 1
  if [[ "$ra" -eq 0 && "$rb" -ne 0 ]]; then win="$a"; lose="$T/race-b.err"
  elif [[ "$rb" -eq 0 && "$ra" -ne 0 ]]; then win="$b"; lose="$T/race-a.err"
  else why "race: not exactly one apply exited 0 (a rc=$ra, b rc=$rb): a lost revision"; return 1; fi
  grep -qF 'neither the ratified base' "$lose" || { why "race: the losing apply did not refuse on the base state: $(tail -1 "$lose")"; return 1; }
  cmp -s "$r/feat/spec.md" "$win/proposed-spec.md" || { why "race: spec.md is not the winning proposal"; return 1; }
  n="$(find "$r/feat/wp-02-beta/reharden" -name '*-respec-*' | wc -l)"
  [[ "$n" -eq 1 ]] || { why "race: wp-02-beta carries $n respec reharden files, expected 1 (one applied revision)"; return 1; }
}
race_case() {  # $1 apply SUT
  local i; for i in 1 2 3; do race_trial "$1" || return 1; done
}

# M1-l7: the apply records the WP's last -> ready ledger ts in its reharden file.
reharden_record_case() {  # $1 apply SUT
  local r ev
  r="$(fresh tree)"
  printf '%s\n' '{"ts": "2026-08-01T09:00:00Z", "wp": "wp-02-beta", "from": "hardened", "to": "ready"}' \
    '{"ts": "2026-08-02T09:00:00Z", "wp": "wp-02-beta", "from": "hardened", "to": "ready"}' \
    '{"ts": "2026-08-03T09:00:00Z", "wp": "wp-03-gamma", "from": "hardened", "to": "ready"}' \
    '{"ts": "2026-08-04T09:00:00Z", "wp": "wp-02-beta", "from": "ready", "to": "hardened"}' >>"$r/feat/.sdd-transitions.jsonl"
  bash "$1" "$r/feat" "$r/feat/$PROP_REL" >/dev/null 2>&1 || { why "record: apply exited non-zero"; return 1; }
  ev="$r/feat/wp-02-beta/reharden/$RAT_DATE-respec-${PROP_REL#respec/}.md"
  grep -qx 'since_ready_ts: 2026-08-02T09:00:00Z' "$ev" 2>/dev/null \
    || { why "record: reharden file does not record the last -> ready ts ($(grep '^since_ready_ts' "$ev" 2>/dev/null))"; return 1; }
}

# The apply report names the checks of every WP it supersedes or rehardens.
revisits() {  # $1 label, $2 report, $3 expected checks_to_revisit
  [[ "$(jq -S -c '.checks_to_revisit' <<<"$2" 2>/dev/null)" == "$(jq -S -c . <<<"$3")" ]] \
    || { why "revisit $1: got $(jq -c '.checks_to_revisit' <<<"$2" 2>/dev/null)"; return 1; }
}
revisit_case() {  # $1 apply SUT
  local r out rc=0
  cat >"$T/goal-alpha.yaml" <<'YAML'
goal:
  outcome: "Each event is written."
  verification:
    strategy: deterministic
    command: "bash tests/writer.sh"
    behaviors:
      - id: b1
        oracle: "writer.sh, case order"
      - id: b2
        oracle: >-
          writer.sh,
          case full disk
YAML
  cat >"$T/goal-beta.yaml" <<'YAML'
goal:
  outcome: "Each event is read."
  verification:
    strategy: deterministic
    command: "bash tests/reader.sh"
    behaviors: [{id: b1, oracle: "reader.sh, case empty"}]
YAML
  r="$(fresh tree)"
  sed -i "/^contract_slice:/r $T/goal-alpha.yaml" "$r/feat/wp-01-alpha/overview.md"
  sed -i "/^contract_slice:/r $T/goal-beta.yaml" "$r/feat/wp-02-beta/overview.md"
  out="$(bash "$1" "$r/feat" "$r/feat/$PROP_REL" 2>/dev/null)" || { why "revisit: apply exited non-zero"; rc=1; }
  revisits "verified and ready" "$out" '[
    {"wp": "wp-01-alpha", "command": "bash tests/writer.sh", "oracles": ["writer.sh, case order", "writer.sh, case full disk"]},
    {"wp": "wp-02-beta", "command": "bash tests/reader.sh", "oracles": ["reader.sh, case empty"]}]' || rc=1
  out="$(bash "$1" "$r/feat" "$r/feat/$PROP_REL" 2>/dev/null)" || { why "revisit: rerun exited non-zero"; rc=1; }
  revisits "rerun" "$out" '[]' || rc=1

  r="$(fresh tree)"
  sed -i 's/^contract_slice: .*C2.*/contract_slice: [C1]/' "$r"/feat/wp-*/overview.md
  out="$(bash "$1" "$r/feat" "$r/feat/$PROP_REL" 2>/dev/null)" || { why "revisit: untouched run exited non-zero"; rc=1; }
  revisits "no WP names a changed key" "$out" '[]' || rc=1

  # A WP without a readable goal is listed with empty fields, never left out.
  r="$(fresh tree)"
  sed -i '/^contract_slice:/a goal: [unclosed' "$r/feat/wp-01-alpha/overview.md"
  out="$(bash "$1" "$r/feat" "$r/feat/$PROP_REL" 2>/dev/null)" || { why "revisit: unreadable-goal run exited non-zero"; rc=1; }
  revisits "no readable goal" "$out" '[{"wp": "wp-01-alpha", "command": "", "oracles": []},
    {"wp": "wp-02-beta", "command": "", "oracles": []}]' || rc=1
  return "$rc"
}

# H1-r2 / M1-l7 / H1-l8: a ready WP does not move forward until a -> ready row
# follows the max since_ready_ts: over every reharden/*-respec-* file; neither
# mtime nor name order plays a part; a real re-harden recovers it.
gate_fx() {  # $1 ledger rows (one per line) -> prints a feature dir holding ready wp-01-a
  local f; f="$(mktemp -d "$T/plans.XXXXXX")/feat"
  mkdir -p "$f/wp-01-a/reharden"
  printf -- '---\nname: feat\ntitle: gate fixture\nstatus: active\nfeature: feat\nwork_packages: [wp-01-a]\n---\n' >"$f/overview.md"
  printf -- '---\nname: wp-01-a\ntitle: gate fixture\nstatus: ready\nplan: feat\n---\n' >"$f/wp-01-a/overview.md"
  printf '%s\n' "$1" >"$f/.sdd-transitions.jsonl"
  printf '%s\n' "$f"
}
gate_ev() {  # $1 file, [$2 since_ready_ts value; omitted = no key]
  { printf -- '---\nkind: execution-learning\nlocator: respec/x/diff.json\nsummary: respec changed C2\n'
    [[ $# -lt 2 ]] || printf 'since_ready_ts: %s\n' "$2"
    printf -- '---\n'; } >"$1"
}
gate_row() { printf '{"ts": "%s", "wp": "wp-01-a", "from": "%s", "to": "%s"}\n' "$1" "$2" "$3"; }
gate_refuses() {  # $1 transition, $2 wp dir, $3 to, $4 file the refusal must name, $5 label, [$6 recovery text]
  bash "$1" "$2" "$3" >"$T/gate.out" 2>&1 && { why "gate $5: ready -> $3 not refused (expected a refusal naming $4)"; return 1; }
  grep -qx 'status: ready' "$2/overview.md" || { why "gate $5: status moved off ready"; return 1; }
  grep -qF "$4" "$T/gate.out" && grep -qF "${6:-harden re-entry}" "$T/gate.out" \
    || { why "gate $5: refusal does not name $4 and '${6:-harden re-entry}': $(tail -1 "$T/gate.out")"; return 1; }
}
reharden_gate_case() {  # $1 transition SUT
  local c tr f ev x y rc=0
  c="$(pkg_mirror goalforge-transition.sh "$1")"; tr="$c/scripts/goalforge-transition.sh"
  # recorded ts == last -> ready ts (not strictly greater); an old mtime is irrelevant
  f="$(gate_fx '{"ts": "2026-09-01T10:00:00Z", "wp": "wp-01-a", "from": "hardened", "to": "ready"}')"
  ev="$f/wp-01-a/reharden/2026-09-02-respec-x.md"
  gate_ev "$ev" 2026-09-01T10:00:00Z; touch -d '2026-08-01' "$ev"
  gate_refuses "$tr" "$f/wp-01-a" executing "reharden/2026-09-02-respec-x.md" executing || rc=1
  gate_refuses "$tr" "$f/wp-01-a" implemented "reharden/2026-09-02-respec-x.md" implemented || rc=1
  gate_refuses "$tr" "$f/wp-01-a" verified "reharden/2026-09-02-respec-x.md" verified || rc=1
  # recovery through a real re-harden: ready -> hardened -> ready writes a newer row
  bash "$tr" "$f/wp-01-a" hardened --mode evidence --evidence "$ev" --reason "respec" >"$T/gate.out" 2>&1 \
    && bash "$tr" "$f/wp-01-a" ready >>"$T/gate.out" 2>&1 \
    && bash "$tr" "$f/wp-01-a" executing >>"$T/gate.out" 2>&1 \
    && grep -qx 'status: executing' "$f/wp-01-a/overview.md" \
    || { why "gate recovery: re-harden then ready did not let ready -> executing pass: $(tail -1 "$T/gate.out")"; rc=1; }
  # H1-l8 reproduced: an older answered file must not hide a newer unanswered one
  f="$(gate_fx "$(gate_row 2026-09-01T10:00:00Z hardened ready; gate_row 2026-09-02T11:00:00Z ready hardened
                  gate_row 2026-09-02T12:00:00Z hardened ready)")"
  gate_ev "$f/wp-01-a/reharden/2026-09-02-respec-zeta.md" 2026-09-01T10:00:00Z
  gate_ev "$f/wp-01-a/reharden/2026-09-02-respec-alpha.md" 2026-09-02T12:00:00Z
  gate_refuses "$tr" "$f/wp-01-a" executing "reharden/2026-09-02-respec-alpha.md" "answered zeta hides alpha" || rc=1
  # ... nor a later-applied proposal carrying an earlier RATIFIED date
  f="$(gate_fx "$(gate_row 2026-09-05T10:00:00Z hardened ready; gate_row 2026-09-06T10:00:00Z ready hardened
                  gate_row 2026-09-06T11:00:00Z hardened ready)")"
  gate_ev "$f/wp-01-a/reharden/2026-09-05-respec-a.md" 2026-09-05T10:00:00Z
  gate_ev "$f/wp-01-a/reharden/2026-09-04-respec-b.md" 2026-09-06T11:00:00Z
  gate_refuses "$tr" "$f/wp-01-a" executing "reharden/2026-09-04-respec-b.md" "earlier-dated b applied later" || rc=1
  # control: every file answered -> the transition passes
  printf '%s\n' "$(gate_row 2026-09-07T10:00:00Z hardened ready)" >>"$f/.sdd-transitions.jsonl"
  bash "$tr" "$f/wp-01-a" executing >"$T/gate.out" 2>&1 && grep -qx 'status: executing' "$f/wp-01-a/overview.md" \
    || { why "gate all answered: ready -> executing refused: $(tail -1 "$T/gate.out")"; rc=1; }
  # M1-l9 (b7 i): the answered file sorts FIRST, the unanswered one is newer by
  # recorded ts and sorts LAST — the max over every file, not the first, decides
  f="$(gate_fx "$(gate_row 2026-09-01T10:00:00Z hardened ready; gate_row 2026-09-02T11:00:00Z ready hardened
                  gate_row 2026-09-02T12:00:00Z hardened ready)")"
  gate_ev "$f/wp-01-a/reharden/2026-09-03-respec-answered.md" 2026-09-01T10:00:00Z
  gate_ev "$f/wp-01-a/reharden/2026-09-03-respec-unanswered.md" 2026-09-02T12:00:00Z
  gate_refuses "$tr" "$f/wp-01-a" executing "reharden/2026-09-03-respec-unanswered.md" "answered-first, unanswered newer" || rc=1
  # M1-v8: an explicit since_ready_ts: none file sorting LAST, after an
  # unanswered ts file, must not reset the tracked maximum -- a `none` value
  # ranks below any ts, so the refusal still names the unanswered ts file
  f="$(gate_fx '{"ts": "2026-09-01T09:00:00Z", "wp": "wp-01-a", "from": "hardened", "to": "ready"}')"
  gate_ev "$f/wp-01-a/reharden/2026-09-02-respec-a.md" 2026-09-02T10:00:00Z
  gate_ev "$f/wp-01-a/reharden/2026-09-03-respec-b.md" none
  gate_refuses "$tr" "$f/wp-01-a" executing "reharden/2026-09-02-respec-a.md" "unanswered-ts-then-none" || rc=1
  return "$rc"
}

# L1-l9 (b7 ii, iii): a file with no parseable since_ready_ts: refuses
# (fail-closed) with a value the human can record, branched on the ledger.
reharden_msg_case() {  # $1 transition SUT
  local c tr f rc=0
  c="$(pkg_mirror goalforge-transition.sh "$1")"; tr="$c/scripts/goalforge-transition.sh"
  # (ii) no -> ready row for this WP (another WP's row does not count): record none
  f="$(gate_fx "$(gate_row 2026-09-01T09:00:00Z spec hardened
                  printf '%s\n' '{"ts": "2026-09-01T10:00:00Z", "wp": "wp-02-b", "from": "hardened", "to": "ready"}')")"
  gate_ev "$f/wp-01-a/reharden/2026-09-02-respec-z.md"
  gate_refuses "$tr" "$f/wp-01-a" executing "reharden/2026-09-02-respec-z.md" "no-row" "since_ready_ts: none" \
    || { why "gate no-row: refusal does not tell to record since_ready_ts: none"; rc=1; }
  grep -qF "harden re-entry" "$T/gate.out" && { why "gate no-row: refusal says harden re-entry: $(tail -1 "$T/gate.out")"; rc=1; }
  # (iii) two -> ready rows: name the LATEST row's ts, not the earlier, not none;
  # an earlier parseable file does not mask the valueless one
  f="$(gate_fx "$(gate_row 2026-09-01T10:00:00Z hardened ready; gate_row 2026-09-02T11:00:00Z ready hardened
                  gate_row 2026-09-03T10:00:00Z hardened ready)")"
  gate_ev "$f/wp-01-a/reharden/2026-09-01-respec-y.md" 2026-09-01T10:00:00Z
  gate_ev "$f/wp-01-a/reharden/2026-09-02-respec-z.md"
  gate_refuses "$tr" "$f/wp-01-a" executing "reharden/2026-09-02-respec-z.md" "two-row" "since_ready_ts: 2026-09-03T10:00:00Z" \
    || { why "gate two-row: refusal does not name the latest -> ready ts 2026-09-03T10:00:00Z"; rc=1; }
  grep -qF "2026-09-01T10:00:00Z" "$T/gate.out" && { why "gate two-row: refusal names the earlier -> ready ts: $(tail -1 "$T/gate.out")"; rc=1; }
  grep -qE "harden re-entry|\bnone\b" "$T/gate.out" && { why "gate two-row: refusal says harden re-entry or none: $(tail -1 "$T/gate.out")"; rc=1; }
  return "$rc"
}

# M1-l8: the FROM re-read and the gate run inside flock 9. A transition queued
# on the lock the test holds must see a status flip and a respec file written
# while it waited.
inlock_trial() {  # $1 transition, $2 feature dir, $3 edit made while queued
  local lock="$2/.sdd-transitions.lock" pid prc
  seen=1
  hold_lock "$lock" || { seen=0; release_lock; return 1; }
  bash "$1" "$2/wp-01-a" executing >"$T/inlock.out" 2>&1 & pid=$!
  queued "$lock" 1 || seen=0
  eval "$3"
  release_lock
  wait "$pid"; prc=$?
  [[ "$seen" == 1 ]] || return 1
  [[ "$prc" -eq 0 ]] && { why "in-lock: ready -> executing not refused after: $3"; return 1; }
  return 0
}
inlock_case() {  # $1 transition SUT
  # A trial sets seen=0 when nothing waited for the lock. The status then proves
  # nothing, and an "in-lock" message would count as a hit for a lock mutant.
  local c tr f seen rc=0
  c="$(pkg_mirror goalforge-transition.sh "$1")"; tr="$c/scripts/goalforge-transition.sh"
  f="$(gate_fx "$(gate_row 2026-09-01T10:00:00Z hardened ready)")"
  inlock_trial "$tr" "$f" 'gate_ev "$f/wp-01-a/reharden/2026-09-02-respec-q.md" 2026-09-01T10:00:00Z' || rc=1
  [[ "$seen" == 0 ]] || grep -qx 'status: ready' "$f/wp-01-a/overview.md" || { why "in-lock respec file: status moved off ready"; rc=1; }
  f="$(gate_fx "$(gate_row 2026-09-01T10:00:00Z hardened ready)")"
  inlock_trial "$tr" "$f" 'sed -i "s/^status: ready$/status: hardened/" "$f/wp-01-a/overview.md"' || rc=1
  [[ "$seen" == 0 ]] || grep -qx 'status: hardened' "$f/wp-01-a/overview.md" || { why "in-lock status flip: the write overwrote the flipped status"; rc=1; }
  return "$rc"
}

# wp-02 L0-1 (b1): at schema_version >= 6 the respec gate runs for every FROM
# and only a `from: hardened` -> ready row newer than the max since_ready_ts:
# clears it; schema 5 and unversioned WPs keep the ready-only rule (A2). The
# respec file carries a hand-written past since_ready_ts: equal to the last
# -> ready row, so every row the run writes is later.
S6_EV="reharden/2026-09-02-respec-x.md"
s6_fx() {  # $1 schema_version ('' = no key), $2 status -> prints a feature dir holding wp-01-a (goal stamped)
  local f w; f="$(mktemp -d "$T/plans.XXXXXX")/feat"; w="$f/wp-01-a"
  mkdir -p "$w/reharden" "$T/home"
  printf -- '---\nname: feat\ntitle: respec gate fixture\nstatus: active\nfeature: feat\nwork_packages: [wp-01-a]\n---\n' >"$f/overview.md"
  { printf -- '---\nname: wp-01-a\ntitle: respec gate fixture\nstatus: %s\nplan: feat\n' "$2"
    [[ -z "$1" ]] || printf 'schema_version: %s\n' "$1"
    printf 'goal:\n  outcome: "respec gate fixture"\n  verification:\n    strategy: deterministic\n    command: "true"\ngoal_approved_version: null\n---\n'; } >"$w/overview.md"
  { gate_row 2026-08-31T10:00:00Z spec hardened; gate_row 2026-09-01T10:00:00Z hardened ready; } >"$f/.sdd-transitions.jsonl"
  gate_ev "$w/$S6_EV" 2026-09-01T10:00:00Z
  bash "$PKG/scripts/goalforge-goal-hash.sh" --record "$w" >/dev/null 2>&1
  printf '%s\n' "$f"
}
s6_refuses() {  # $1 transition, $2 wp dir, $3 to, $4 label, [rest = extra args]
  local tr="$1" w="$2" to="$3" label="$4" st rc; shift 4
  st="$(grep -m1 '^status:' "$w/overview.md")"
  HOME="$T/home" bash "$tr" "$w" "$to" "$@" >"$T/s6.out" 2>&1; rc=$?
  [[ "$rc" -eq 1 ]] || { why "s6 $label: exit $rc, expected 1 (not refused)"; return 1; }
  [[ "$(grep -m1 '^status:' "$w/overview.md")" == "$st" ]] || { why "s6 $label: status moved off ${st#status: }"; return 1; }
  grep -qF "$S6_EV" "$T/s6.out" && grep -qF 'harden re-entry (references/respec.md §Re-entry)' "$T/s6.out" \
    || { why "s6 $label: refusal does not name $S6_EV and 'harden re-entry (references/respec.md §Re-entry)': $(tail -1 "$T/s6.out")"; return 1; }
  ! grep -qF 'its latest move into spec or hardened' "$T/s6.out" || { why "s6 $label: the ready-row gate refused, not the respec gate"; return 1; }
}
s6_takes() {  # $1 transition, $2 wp dir, $3 to, $4 label, [rest = extra args]
  local tr="$1" w="$2" to="$3" label="$4"; shift 4
  HOME="$T/home" bash "$tr" "$w" "$to" "$@" >"$T/s6.out" 2>&1 && grep -qx "status: $to" "$w/overview.md" \
    || { why "s6 $label: -> $to refused: $(tail -1 "$T/s6.out")"; return 1; }
}
s6_revert() {  # $1 transition, $2 wp dir, $3 label: the evidence-gated ready -> hardened re-entry revert
  s6_takes "$1" "$2" hardened "$3" --mode evidence --evidence "$2/$S6_EV" --reason "respec re-entry"
}
respec6_case() {  # $1 transition SUT
  local c tr f w sv to rc=0
  c="$(pkg_mirror goalforge-transition.sh "$1")"; tr="$c/scripts/goalforge-transition.sh"
  # from ready; then harden re-entry and a hardened -> ready row (--mode human, D14) recover it
  f="$(s6_fx 6 ready)"; w="$f/wp-01-a"
  for to in executing implemented verified; do s6_refuses "$tr" "$w" "$to" "from-ready -> $to" || rc=1; done
  s6_revert "$tr" "$w" "recovery revert" || rc=1
  s6_takes "$tr" "$w" ready "recovery hardened -> ready" --mode human || rc=1
  s6_takes "$tr" "$w" executing "recovered ready -> executing" || rc=1
  # from hardened (after the evidence revert), from spec (via hardened -> spec),
  # and the spec -> ready shortcut, whose ready row is not `from: hardened`
  f="$(s6_fx 6 ready)"; w="$f/wp-01-a"
  s6_revert "$tr" "$w" "from-hardened revert" || rc=1
  for to in executing implemented verified; do s6_refuses "$tr" "$w" "$to" "from-hardened -> $to" || rc=1; done
  s6_takes "$tr" "$w" spec "hardened -> spec" --reason "respec walk-back" || rc=1
  for to in executing implemented verified; do s6_refuses "$tr" "$w" "$to" "from-spec -> $to" || rc=1; done
  s6_takes "$tr" "$w" ready "shortcut spec -> ready" --mode human || rc=1
  s6_refuses "$tr" "$w" executing "shortcut ready -> executing" || rc=1
  # in flight: executing, implemented, and the verified reverse edges
  f="$(s6_fx 6 executing)"; w="$f/wp-01-a"
  for to in implemented verified; do s6_refuses "$tr" "$w" "$to" "from-executing -> $to" || rc=1; done
  f="$(s6_fx 6 implemented)"; w="$f/wp-01-a"
  s6_refuses "$tr" "$w" verified "from-implemented -> verified" || rc=1
  f="$(s6_fx 6 verified)"; w="$f/wp-01-a"
  for to in executing implemented; do s6_refuses "$tr" "$w" "$to" "from-verified -> $to" --reason "respec walk-back" || rc=1; done
  # schema 5 and unversioned: refused from ready, allowed from hardened (A2)
  for sv in 5 ''; do
    f="$(s6_fx "$sv" ready)"; w="$f/wp-01-a"
    s6_refuses "$tr" "$w" executing "schema ${sv:-unversioned} from-ready -> executing" || rc=1
    s6_revert "$tr" "$w" "schema ${sv:-unversioned} revert" || rc=1
    s6_takes "$tr" "$w" executing "schema ${sv:-unversioned} from-hardened -> executing" || rc=1
  done
  # B-H1: a schema_version value is normalised (inline comment, quotes) and a
  # present value that is not an integer fails closed to the strict rule
  local v
  for v in '6          # C1-C7 slim shape' '6.0' '08' 'six'; do
    f="$(s6_fx "$v" ready)"; w="$f/wp-01-a"
    s6_revert "$tr" "$w" "schema '$v' revert" || rc=1
    s6_refuses "$tr" "$w" executing "schema '$v' from-hardened -> executing" || rc=1
  done
  f="$(s6_fx '5   # older shape' ready)"; w="$f/wp-01-a"
  s6_revert "$tr" "$w" "schema '5 # comment' revert" || rc=1
  s6_takes "$tr" "$w" executing "schema '5 # comment' from-hardened -> executing" || rc=1
  # B-L4: a `since_ready_ts: none` file is refused from hardened until a
  # `from: hardened` ready row exists, then -> executing passes
  f="$(s6_fx 6 ready)"; w="$f/wp-01-a"
  gate_ev "$w/$S6_EV" none
  gate_row 2026-08-31T10:00:00Z spec hardened >"$f/.sdd-transitions.jsonl"  # no -> ready row: `none` is honest
  s6_revert "$tr" "$w" "since-none revert" || rc=1
  s6_refuses "$tr" "$w" executing "since-none from-hardened -> executing" || rc=1
  s6_takes "$tr" "$w" ready "since-none hardened -> ready" --mode human || rc=1
  s6_takes "$tr" "$w" executing "since-none recovered ready -> executing" || rc=1
  return "$rc"
}

# ── b6 ───────────────────────────────────────────────────────────────────────
rows_of() { awk '/^## /{ inside = ($0 ~ /^## Goal Changelog/); next } inside && /^- v[0-9]+ /' "$1"; }
b6_case() {
  local sut="$1" r rc=0 n0 n1 last
  r="$(fresh tree)"
  n0="$(rows_of "$r/feat/spec.md" | wc -l)"
  bash "$sut" "$r/feat" "$r/feat/$PROP_REL" >/dev/null 2>&1 || { why "ratified apply exited non-zero"; rc=1; }
  cmp -s "$r/feat/spec.md" "$r/feat/$PROP_REL/proposed-spec.md" || { why "spec.md is not byte-identical to proposed-spec.md"; rc=1; }
  n1="$(rows_of "$r/feat/spec.md" | wc -l)"
  last="$(rows_of "$r/feat/spec.md" | tail -1)"
  [[ "$n1" -eq $((n0 + 1)) ]] || { why "Goal Changelog rows $n0 -> $n1, expected +1"; rc=1; }
  grep -qF ' facet=outcome ' <<<"$last" || { why "new changelog row is not facet=outcome"; rc=1; }
  local f; for f in proposed-spec.md diff.json RATIFIED; do
    [[ -f "$r/feat/$PROP_REL/$f" ]] || { why "proposal artifact $f not retained"; rc=1; }
  done
  return "$rc"
}

# ── live run ─────────────────────────────────────────────────────────────────
# The cases run side by side. job keeps a call; the calls start at the end of the
# file, when the mutant files are made. Each has its own T, so none share a file.
CALLS=()
job() { CALLS+=("${*@Q}"); }
own_t() { T="$(mktemp -d "$T/job.XXXXXX")" && mkdir "$T/home" || return 1; "$@"; }
live() {  # $1 FAIL text, $2 PASS text, rest = the case command
  local failed="$1" passed="$2"; shift 2
  if "$@"; then ok "$passed"; else bad "$failed"; fi
}
echo "=== goalforge-respec.test.sh ==="
job live "b1 diff buckets" "b1 diff buckets over every pair; fixture tree untouched" b1_case "$RESPEC_DIFF"
job live "b2 documentation literal list" "b2 documentation literal list (L1-L4, N1-N3, R1, S1)" b2_live
job live "b3 apply effects" "b3 apply effects, no status write, rerun + post-flip no-op, re-supersede, partial resumed, block-list slice" b3_case "$RESPEC_APPLY"
job live "b4 feature edge table + policy prose" "b4 feature edge table (vestigial all-any route column) + policy prose (F1-F3)" b4_case "$STATE_MACHINE_MD"
job live "b4 smoke walk" "b4 goalforge-smoke.sh walks draft -> spec -> ready -> completed (feature ledger read back)" smoke_case "$SMOKE"
job live "b4 transition.sh draft -> completed legs" "b4 transition.sh draft -> completed legs: only no spec.md + exactly one WP + that WP verified; each unmet condition named" transition_case "$RESPEC_TRANSITION_SUT"
job live "b4 four-cell Feature row" "b4 transition.sh refuses a four-cell Feature row as an edge_lookup error" fourcell_case "$RESPEC_TRANSITION_SUT"
job live "b4 transition --self-test" "b4 goalforge-transition.sh --self-test rc 0" selftest_case "$RESPEC_TRANSITION_SUT"
for v in "${VARIANTS[@]}"; do
  job live "b5 apply refuses $v" "b5 apply refuses $v, tree byte-identical" b5_case "$RESPEC_APPLY" "$v"
done
job live "M1-r2 apply race" "M1-r2 two applies on one base released together: exactly one writes, the other refuses (3 trials)" race_case "$RESPEC_APPLY"
job live "M1-l7 since_ready_ts record" "M1-l7 apply records the WP's last -> ready ts as since_ready_ts:" reharden_record_case "$RESPEC_APPLY"
job live "revisit: checks_to_revisit" "revisit: the report lists command and oracles of each superseded or rehardened WP; empty when none is touched and on a rerun" revisit_case "$RESPEC_APPLY"
job live "H1-r2 reharden gate" "H1-r2/H1-l8 transition refuses ready -> executing|implemented|verified until a -> ready row follows the max recorded ts over every file; re-harden recovers" reharden_gate_case "$RESPEC_TRANSITION_SUT"
job live "L1-l9 reharden gate message" "L1-l9 a valueless reharden file refuses naming since_ready_ts: none (no -> ready row) or the latest -> ready ts" reharden_msg_case "$RESPEC_TRANSITION_SUT"
job live "M1-l8 in-lock re-read" "M1-l8 a transition queued on the lock sees a respec file and a status flip written while it waited" inlock_case "$RESPEC_TRANSITION_SUT"
job live "L0-1 b1 schema-6 respec gate" "L0-1 b1 schema 6: respec gate refuses executing|implemented|verified from every FROM until a later from: hardened -> ready row; schema 5 and unversioned keep the ready-only rule" respec6_case "$RESPEC_TRANSITION_SUT"
job live "L0-1 b3 walk-back path" "L0-1 b3 apply walk-back command names the resolved WP directory, which exists from the apply's cwd" walkback_path_case "$RESPEC_APPLY"
job live "b6 ratified apply" "b6 ratified apply writes the proposal and one outcome row" b6_case "$RESPEC_APPLY"

# ── known-bad self-check: each copy must turn its case red ───────────────────
red() {  # $1 label, [--why <substring>], rest = the case command; RESPEC_TEST_VERBOSE=1 shows why
  # With --why, the known-bad counts red only when a failing check's message
  # carries the substring, so it is shown red by its own target.
  local label="$1" want="" out; shift
  if [[ "${1:-}" == --why ]]; then want="$2"; shift 2; fi
  if out="$("$@" 2>&1)"; then
    bad "known-bad stays green: $label"
  elif [[ -n "$want" ]] && ! awk -v w="$want" 'index($0, "      - ") == 1 && index($0, w) { f = 1 } END { exit !f }' <<<"$out"; then
    bad "known-bad red, but not on its target '$want': $label"; printf '%s\n' "$out" | sed 's/^/    /'
  else
    ok "known-bad red: $label${want:+ (why: $want)}"
  fi
  [[ -n "${RESPEC_TEST_VERBOSE:-}" ]] && printf '%s\n' "$out"
  return 0
}
KNOWN_BAD=$((${#CALLS[@]}+1))  # the line in front of its result is printed with the results
for k in b1a-diff-raw b1b-diff-ambiguous-resolved b1c-diff-keys-only; do job red "$k" b1_case "$KB/$k.sh"; done
L=("$SPEC_SKILL_MD" "$RUN_SKILL_MD" "$README_MD" "$PKG_SKILL_MD" "$COMMANDS_SPEC_MD" "$CHAIN_YAML" "$RESPEC_MD")
for k in b2a-spec-no-gotcha b2b-spec-two-gates b2c-spec-unattended-ratifies b2d-spec-277; do
  job red "$k" b2_case "$KB/$k.md" "${L[@]:1}"
done
job red b2e-run-no-s1 b2_case "${L[0]}" "$KB/b2e-run-no-s1.md" "${L[@]:2}"
job red b2f-readme-n2 b2_case "${L[0]}" "${L[1]}" "$KB/b2f-readme-n2.md" "${L[@]:3}"
for k in b3a-apply-archive b3b-apply-transition b3c-apply-double-note b3d-apply-rerun-refused \
         b3e-apply-early-exit b3f1-apply-wallclock-reharden b3f2-apply-wallclock-note; do
  job red "$k" b3_case "$KB/$k.sh"
done
job red b3g-apply-no-t9-skip --why "third run on the applied state" b3_case "$KB/b3g-apply-no-t9-skip.sh"
job red b3g2-apply-reharden-in-applied --why "third run on the applied state" b3_case "$KB/b3g2-apply-reharden-in-applied.sh"
job red b3h-apply-no-by-rewrite --why "superseded_by: is not the second proposal" b3_case "$KB/b3h-apply-no-by-rewrite.sh"
job red b3i-apply-second-h2 --why "## Supersession headings" b3_case "$KB/b3i-apply-second-h2.sh"
job red b3j-apply-flow-only --why "block-list run: report .superseded" b3_case "$KB/b3j-apply-flow-only.sh"
for k in "$KB"/b4[a-e]-*.md; do job red "$(basename "$k" .md)" b4_case "$k"; done
job red b4f-smoke-draft-completed smoke_case "$KB/b4f-smoke-draft-completed.sh"
# b4g/b4h are one-edit copies of the live transition.sh: b4g drops the
# exactly-one-WP check, b4h drops the sole-WP-verified check. b4e-sm-row-draft-
# completed drops the verified condition from the F1 prose (two-condition edge).
job red b4g-transition-ignore-route --why "leg two-wps:" transition_case "$KB/b4g-transition-ignore-route.sh"
job red b4h-transition-missing-route-fast --why "leg wp-implemented:" transition_case "$KB/b4h-transition-missing-route-fast.sh"
job red b4i-transition-four-cell-any --why "leg four-cell:" fourcell_case "$KB/b4i-transition-four-cell-any.sh"
# b4j/b4k are frozen pre-wp-11 transition copies whose route-scoped check sits
# inside `ROUTE != any`; over the all-any table they take every draft -> completed.
job red b4j-transition-no-spec-check --why "leg spec-present:" transition_case "$KB/b4j-transition-no-spec-check.sh"
job red b4k-transition-raw-route --why "leg zero-wps:" transition_case "$KB/b4k-transition-raw-route.sh"
for k in b4g-transition-ignore-route b4h-transition-missing-route-fast b4j-transition-no-spec-check b4k-transition-raw-route; do
  job live "known-bad breaks the fast-shape leg: $k" "known-bad keeps the fast-shape leg green: $k" fast_leg_case "$KB/$k.sh"
done
job red b4l-sm-unqualified-path-claim --why "F3" b4_case "$KB/b4l-sm-unqualified-path-claim.md"
KB5=(b5a-apply-absent-pass b5b-apply-default-date b5c-apply-default-diff-sha b5d-apply-default-base-sha
     b5e-apply-no-sha-bind b5f-apply-no-changelog-check b5g-apply-no-diff-bind b5h-apply-any-base)
for i in "${!KB5[@]}"; do job red "${KB5[$i]} on ${VARIANTS[$i]}" b5_case "$KB/${KB5[$i]}.sh" "${VARIANTS[$i]}"; done
for v in "${INFLIGHT[@]}"; do
  job red "b5i-apply-no-inflight on $v" --why "$v: apply exited 0" b5_case "$KB/b5i-apply-no-inflight.sh" "$v"
done
for v in 09-inflight-hardened 10-inflight-executing 11-inflight-implemented; do
  job red "b5i2-apply-inflight-in-loop on $v" --why "$v: tree changed" b5_case "$KB/b5i2-apply-inflight-in-loop.sh" "$v"
done
job red "b5j-apply-slice-skip on 15-unparseable-slice" --why "15-unparseable-slice: apply exited 0" b5_case "$KB/b5j-apply-slice-skip.sh" 15-unparseable-slice
job red "b5k-apply-inflight-any-slice on b3" --why "first run exited non-zero" b3_case "$KB/b5k-apply-inflight-any-slice.sh"
job red "b5k-apply-inflight-any-slice on b6" --why "ratified apply exited non-zero" b6_case "$KB/b5k-apply-inflight-any-slice.sh"
job red "b5l-apply-no-ambiguous-dropped on 14-inflight-renumber" --why "14-inflight-renumber: apply exited 0" b5_case "$KB/b5l-apply-no-ambiguous-dropped.sh" 14-inflight-renumber
# Patch-sized mutants of the live files, made at test time (no frozen copies).
sed '/^current = sha(SPEC)$/d; /^lock_fd = os.open/i current = sha(SPEC)' "$RESPEC_APPLY" >"$T/m-lock-late.sh"
job red m-apply-sha-before-lock --why "race:" race_case "$T/m-lock-late.sh"
sed 's/fcntl\.flock(lock_fd, fcntl\.LOCK_EX)/fcntl.flock(lock_fd, fcntl.LOCK_SH)/' "$RESPEC_APPLY" >"$T/m-lock-sh.sh"
job red m-apply-lock-shared --why "race:" race_case "$T/m-lock-sh.sh"
sed '/^fcntl\.flock(lock_fd, fcntl\.LOCK_EX)$/a fcntl.flock(lock_fd, fcntl.LOCK_UN)' "$RESPEC_APPLY" >"$T/m-lock-early-unlock.sh"
job red m-apply-unlock-after-lock-ex --why "race:" race_case "$T/m-lock-early-unlock.sh"
sed 's/\.split("#", 1)\[0\]//' "$RESPEC_APPLY" >"$T/m-raw-status.sh"
job red m-apply-raw-status --why "16-inflight-status-comment: apply exited 0" b5_case "$T/m-raw-status.sh" 16-inflight-status-comment
sed 's/if status in ("verified", "ready")\]/if status == "verified"]/' "$RESPEC_APPLY" >"$T/m-revisit-verified.sh"
cmp -s "$RESPEC_APPLY" "$T/m-revisit-verified.sh" && bad "not a mutant (sed matched nothing): m-apply-revisit-verified-only"
job red m-apply-revisit-verified-only --why "revisit verified and ready:" revisit_case "$T/m-revisit-verified.sh"
sed 's/back = "spec" if status == "hardened" else "ready"/back = "ready"/' "$RESPEC_APPLY" >"$T/m-hardened-ready.sh"
job red m-apply-hardened-to-ready --why "back to spec" b5_case "$T/m-hardened-ready.sh" 09-inflight-hardened
sed 's/if \[\[ -n "\$STALE_EV" \]\]; then/if false; then/' "$RESPEC_TRANSITION_SUT" >"$T/m-no-gate.sh"
job red m-transition-no-reharden-gate --why "not refused" reharden_gate_case "$T/m-no-gate.sh"
sed 's/if t is not None and (since is None or t > since):/if t is not None:/' "$RESPEC_TRANSITION_SUT" >"$T/m-gate-ignores-recorded.sh"
job red m-transition-gate-ignores-recorded-ts --why "not refused" reharden_gate_case "$T/m-gate-ignores-recorded.sh"
sed 's/for ev in sorted(glob\.glob(os\.path\.join(wp_dir, "reharden", "\*-respec-\*"))):/for ev in sorted(glob.glob(os.path.join(wp_dir, "reharden", "*-respec-*")))[-1:]:/' "$RESPEC_TRANSITION_SUT" >"$T/m-gate-one-file.sh"
job red m-transition-gate-selects-one-file --why "not refused" reharden_gate_case "$T/m-gate-one-file.sh"
# b7: take-first-file comparator, and each no-value message branch forced on
sed 's/if last is None or (t is not None and (since is None or t > since)):/if last is None:/' "$RESPEC_TRANSITION_SUT" >"$T/m-gate-take-first.sh"
job red m-transition-gate-take-first-file --why "2026-09-03-respec-unanswered.md" reharden_gate_case "$T/m-gate-take-first.sh"
# M1-v8: a later-sorted `none` file must not reset the tracked maximum
sed 's/if last is None or (t is not None and (since is None or t > since)):/if last is None or (t is None or since is None or t > since):/' "$RESPEC_TRANSITION_SUT" >"$T/m-gate-none-resets.sh"
job red m-transition-gate-none-resets --why "2026-09-02-respec-a.md" reharden_gate_case "$T/m-gate-none-resets.sh"
sed 's/^        if latest:$/        if True:/' "$RESPEC_TRANSITION_SUT" >"$T/m-msg-always-row.sh"
job red m-transition-msg-always-row-ts --why none reharden_msg_case "$T/m-msg-always-row.sh"
sed 's/^        if latest:$/        if False:/' "$RESPEC_TRANSITION_SUT" >"$T/m-msg-always-none.sh"
job red m-transition-msg-always-none --why "2026-09-03T10:00:00Z" reharden_msg_case "$T/m-msg-always-none.sh"
sed 's/if \[\[ "\$FROM_NOW" != "\$FROM" \]\]; then/if false; then/' "$RESPEC_TRANSITION_SUT" >"$T/m-no-from-reread.sh"
job red m-transition-no-in-lock-from-reread --why "in-lock" inlock_case "$T/m-no-from-reread.sh"
# A process that ends at once and never opens the lock file is never queued. The
# case must say so, in words that the --why of no lock mutant above accepts.
STANDIN="$T/standin.sh"  # in a job T is another folder
echo 'exit 1' >"$STANDIN"
job red standin-inlock --why "queue not seen" inlock_case "$T/standin.sh"
job red standin-race --why "queue not seen" race_case "$T/standin.sh"
off_target() {  # $1 --why text of the lock mutants, $2 case
  local out
  out="$(red probe --why "$1" "$2" "$STANDIN")"
  if grep -qF "FAIL: known-bad red, but not on its target '$1'" <<<"$out"; then ok "a queue that was not seen is no hit for --why '$1' ($2)"
  else bad "a queue that was not seen counts as a hit for --why '$1' ($2): $(head -1 <<<"$out")"; fi
}
job off_target "race:" race_case
job off_target "in-lock" inlock_case
# wp-02 L0-1: the schema-6 gate's three parts, each red on a case whose failure
# text no later gate (wp-03 ready row, wp-04 verified) changes.
s6_mutant() {  # $1 label, $2 sed expression over the live transition, $3 --why target
  sed "$2" "$RESPEC_TRANSITION_SUT" >"$T/$1.sh"
  if cmp -s "$RESPEC_TRANSITION_SUT" "$T/$1.sh"; then bad "not a mutant (sed matched nothing): $1"; return 0; fi
  job red "$1" --why "$3" respec6_case "$T/$1.sh"
}
s6_mutant m-transition-respec-ready-only 's/( "\$RESPEC_STRICT" == 1 || "\$FROM" == "ready" )/"$FROM" == "ready"/' "s6 from-executing -> implemented:"
s6_mutant m-transition-respec-any-ready-row '/if strict and frm != "hardened":/d' "s6 shortcut ready -> executing:"
s6_mutant m-transition-respec-no-schema-guard 's/(( 10#\$RESPEC_SV >= 6 ))/true/' "s6 schema 5 from-hardened -> executing:"
job red b6-apply-noop b6_case "$KB/b6-apply-noop.sh"

JOBS="${GOALFORGE_CASE_JOBS:-$(pool_jobs 8)}"
if ! [[ "$JOBS" =~ ^[1-9][0-9]*$ ]] || ! pool_init "$JOBS" "$T/pool"; then
  echo "GOALFORGE_CASE_JOBS must be a whole number above 0 (got: $JOBS) and $T must be writable" >&2; exit 2
fi
STARTED=0; SEEN=0
start() { STARTED=$((STARTED+1)); pool_run "$STARTED" "$1 $2" own_t "$@"; }
for c in "${CALLS[@]}"; do eval "start $c"; done
pool_wait
show() {
  SEEN=$((SEEN+1))
  [[ "$SEEN" -ne "$KNOWN_BAD" ]] || echo "--- known-bad self-check ---"
  pool_print_checks "$@"
}
pool_each show
if [[ "$POOL_LOST" -eq 0 && "$SEEN" -eq "$STARTED" ]]; then ok "every started case gave a result"
else bad "every started case gave a result ($STARTED started, $SEEN reported, $POOL_LOST lost)"; fi
PASS=$((PASS+POOL_PASS)); FAIL=$((FAIL+POOL_FAIL))

echo ""
echo "Results: $PASS passed, $FAIL failed"
[[ "$FAIL" -eq 0 ]]
