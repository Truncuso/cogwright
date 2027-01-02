#!/usr/bin/env bash
# evals/run.sh -- goalforge-plan-index checks
#   STATIC-CONTRACT: SKILL.md declares the contract
#   BEHAVIORAL:      the generator's exit-code + render contract on fixtures
set -euo pipefail

SKILL_DIR="$(cd "$(dirname "$0")/.." && pwd)"
SKILL_MD="$SKILL_DIR/SKILL.md"
GEN="$SKILL_DIR/../scripts/goalforge-plan-index.py"
PASS=0; FAIL=0

check() {  # type desc pattern [file]
  local file="${4:-$SKILL_MD}"
  if grep -qF "$3" "$file"; then echo "  PASS [$1]: $2"; PASS=$((PASS+1))
  else echo "  FAIL [$1]: $2"; echo "        expected: $3"; FAIL=$((FAIL+1)); fi
}
# strict <type> <desc> <literal> <sed edit> [lines]: the check on whitespace-joined text, so the
# rule may wrap. The edit breaks the rule and leaves its loose words; the same
# check must then fail. [lines] is a sed address, for example the frontmatter.
STRICT="$(mktemp -d)"
trap 'rm -rf "$STRICT"' EXIT
strict() {
  sed -n "${5:-1,$}p" "$SKILL_MD" | tr -s '[:space:]' ' ' > "$STRICT/good.md"
  sed "$4" "$SKILL_MD" | sed -n "${5:-1,$}p" | tr -s '[:space:]' ' ' > "$STRICT/bad.md"
  SKILL_MD="$STRICT/good.md" check "$1" "$2" "$3"
  case "$(SKILL_MD="$STRICT/bad.md" check "$1" "$2" "$3")" in
    *"  FAIL "*) echo "  PASS [$1]: known-bad: $2"; PASS=$((PASS+1)) ;;
    *) echo "  FAIL [$1]: known-bad: $2 (the check stayed green)"; FAIL=$((FAIL+1)) ;;
  esac
}

ok() { if [ "$1" = "$2" ]; then echo "  PASS [BEHAVIORAL]: $3"; PASS=$((PASS+1));
       else echo "  FAIL [BEHAVIORAL]: $3 (got '$1' want '$2')"; FAIL=$((FAIL+1)); fi; }

echo "=== goalforge-plan-index: contract + behavioral checks ==="
check STATIC-CONTRACT "skill name declared" "name: plan-index"
strict STATIC-CONTRACT "version metadata present" " version: 1.0.0 " \
  '/^  version: 1\.0\.0$/d; $a It was version: 1.0.0 before.' '2,/^---$/'
check STATIC-CONTRACT "derives a DAG / build order" "build-order"
check STATIC-CONTRACT "frontmatter is source of truth" "single source of truth"
strict STATIC-CONTRACT "enables normalized to forward edge" "\`A enables B\` => \`A -> B\`" \
  's/`A enables B` => `A -> B`/`A enables B` => `B -> A`/'
strict STATIC-CONTRACT "exit 4 on cycle" "\`4\` cycle detected" \
  's/`4` cycle detected/`0` cycle detected, for example in 4 tiers/'
check STATIC-CONTRACT "trigger: rebuild plans/INDEX.md" "rebuild plans/INDEX.md"

if [ -f "$GEN" ]; then
  # clean DAG: a -> b (b depends_on a) -> exit 0, b after a
  T="$(mktemp -d)"; mkdir -p "$T/plans/a" "$T/plans/b"
  printf -- '---\nfeature: a\nstatus: draft\n---\n' > "$T/plans/a/overview.md"
  printf -- '---\nfeature: b\nstatus: draft\nrelationships:\n  - kind: depends_on\n    feature: a\n---\n' > "$T/plans/b/overview.md"
  rc=0; python3 "$GEN" --plans-root "$T/plans" -o "$T/plans/INDEX.md" >/dev/null 2>&1 || rc=$?
  ok "$rc" 0 "clean DAG exits 0"
  if [ -f "$T/plans/INDEX.md" ]; then
    echo "  PASS [BEHAVIORAL]: INDEX.md written"; PASS=$((PASS+1))
    # b must appear in a later tier than a
    if grep -q 'Tier 0:.*a' "$T/plans/INDEX.md" && grep -q 'Tier 1:.*b' "$T/plans/INDEX.md"; then
      echo "  PASS [BEHAVIORAL]: topological tiers (a before b)"; PASS=$((PASS+1))
    else echo "  FAIL [BEHAVIORAL]: tiers wrong"; FAIL=$((FAIL+1)); fi
  else echo "  FAIL [BEHAVIORAL]: INDEX.md not written"; FAIL=$((FAIL+1)); fi
  rm -rf "$T"

  # cycle: a<->b -> exit 4 + WARNING
  C="$(mktemp -d)"; mkdir -p "$C/plans/a" "$C/plans/b"
  printf -- '---\nfeature: a\nstatus: draft\nrelationships:\n  - kind: depends_on\n    feature: b\n---\n' > "$C/plans/a/overview.md"
  printf -- '---\nfeature: b\nstatus: draft\nrelationships:\n  - kind: depends_on\n    feature: a\n---\n' > "$C/plans/b/overview.md"
  rc=0; out="$(python3 "$GEN" --plans-root "$C/plans" -o - 2>/dev/null)" || rc=$?
  ok "$rc" 4 "cycle exits 4"
  if grep -q 'dependency cycle' <<<"$out"; then echo "  PASS [BEHAVIORAL]: cycle WARNING rendered"; PASS=$((PASS+1))
  else echo "  FAIL [BEHAVIORAL]: no cycle warning"; FAIL=$((FAIL+1)); fi
  rm -rf "$C"

  # empty root -> exit 3
  E="$(mktemp -d)"; mkdir -p "$E/plans"
  rc=0; python3 "$GEN" --plans-root "$E/plans" -o - >/dev/null 2>&1 || rc=$?
  ok "$rc" 3 "no features exits 3"
  rm -rf "$E"

  # archived dep resolves WITHOUT --include-archived, and an archived dir with no
  # overview.md still resolves (directory existence is the predicate)
  A="$(mktemp -d)"; mkdir -p "$A/plans/b" "$A/plans/_archived/a"
  printf -- '---\nfeature: b\nstatus: draft\nrelationships:\n  - kind: depends_on\n    feature: a\n---\n' > "$A/plans/b/overview.md"
  out="$(python3 "$GEN" --plans-root "$A/plans" -o - 2>/dev/null)"
  if grep -q 'a (archived)' <<<"$out"; then
    echo "  PASS [BEHAVIORAL]: archived dep resolves without --include-archived"; PASS=$((PASS+1))
  else echo "  FAIL [BEHAVIORAL]: archived dep not resolved"; FAIL=$((FAIL+1)); fi
  if grep -q 'Dangling edges' <<<"$out"; then
    echo "  FAIL [BEHAVIORAL]: archived dep reported as dangling"; FAIL=$((FAIL+1))
  else echo "  PASS [BEHAVIORAL]: archived dep is not dangling"; PASS=$((PASS+1)); fi
  if grep -q 'Orphans' <<<"$out"; then
    echo "  FAIL [BEHAVIORAL]: archived-dep feature reported as orphan"; FAIL=$((FAIL+1))
  else echo "  PASS [BEHAVIORAL]: archived-dep feature is not an orphan"; PASS=$((PASS+1)); fi
  # archived node is render-gated: no row without the flag, a row with it
  if grep -q '^| a |' <<<"$out"; then
    echo "  FAIL [BEHAVIORAL]: archived feature rendered without the flag"; FAIL=$((FAIL+1))
  else echo "  PASS [BEHAVIORAL]: --include-archived is render-only"; PASS=$((PASS+1)); fi
  out="$(python3 "$GEN" --plans-root "$A/plans" --include-archived -o - 2>/dev/null)"
  if grep -q '^| a | archived |' <<<"$out"; then
    echo "  PASS [BEHAVIORAL]: --include-archived renders the archived row"; PASS=$((PASS+1))
  else echo "  FAIL [BEHAVIORAL]: archived row missing under the flag"; FAIL=$((FAIL+1)); fi
  rm -rf "$A"

  # canonical single-key relationships form resolves to a real edge — the only
  # fixture that discriminates the edge-vocab fix (a revert reads 0 edges again)
  V="$(mktemp -d)"; mkdir -p "$V/plans/a" "$V/plans/b"
  printf -- '---\nfeature: a\nstatus: draft\n---\n' > "$V/plans/a/overview.md"
  printf -- '---\nfeature: b\nstatus: draft\nrelationships:\n  - depends_on: [[a]]\n---\n' > "$V/plans/b/overview.md"
  vlog="$(python3 "$GEN" --plans-root "$V/plans" -o /dev/null 2>&1)"
  if grep -q '1 edges' <<<"$vlog"; then
    echo "  PASS [BEHAVIORAL]: single-key depends_on wikilink yields an edge"; PASS=$((PASS+1))
  else echo "  FAIL [BEHAVIORAL]: single-key depends_on produced no edge ($vlog)"; FAIL=$((FAIL+1)); fi
  if grep -q 'dangling' <<<"$vlog"; then
    echo "  FAIL [BEHAVIORAL]: canonical edge reported dangling"; FAIL=$((FAIL+1))
  else echo "  PASS [BEHAVIORAL]: canonical edge resolves (not dangling)"; PASS=$((PASS+1)); fi
  rm -rf "$V"

  # unresolvable target -> explicit dangling diagnostic, not a silent drop
  D="$(mktemp -d)"; mkdir -p "$D/plans/b"
  printf -- '---\nfeature: b\nstatus: draft\nrelationships:\n  - kind: depends_on\n    feature: ghost\n---\n' > "$D/plans/b/overview.md"
  rc=0; out="$(python3 "$GEN" --plans-root "$D/plans" -o - 2>/dev/null)" || rc=$?
  ok "$rc" 0 "dangling edge still exits 0"
  if grep -q 'missing: ghost' <<<"$out"; then
    echo "  PASS [BEHAVIORAL]: unresolved edge reported as dangling"; PASS=$((PASS+1))
  else echo "  FAIL [BEHAVIORAL]: unresolved edge dropped silently"; FAIL=$((FAIL+1)); fi
  rm -rf "$D"
fi

echo ""
echo "Results: $PASS passed, $FAIL failed"
[ "$FAIL" -gt 0 ] && exit 1 || exit 0
