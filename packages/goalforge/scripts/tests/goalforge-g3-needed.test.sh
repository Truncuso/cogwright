#!/usr/bin/env bash
# goalforge-g3-needed.test.sh — the G3 rule (goalforge-working-agreement spec C5):
# exit 0 run G3 with one reviewer, 1 skip, 2 unreadable or failed. Fixture WPs
# live in a mktemp dir (never a live plans/ tree).
set -uo pipefail

SD="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
G3="$SD/../goalforge-g3-needed.sh"
PASS=0; FAIL=0

ok()  { echo "  PASS: $1"; PASS=$((PASS+1)); }
bad() { echo "  FAIL: $1"; FAIL=$((FAIL+1)); }

T="$(mktemp -d)"
trap 'rm -rf "$T"' EXIT

# mkwp <name> <frontmatter-line>... -> prints the WP dir
mkwp() {
    local d="$T/$1"; shift
    mkdir -p "$d"
    { echo "---"; echo "name: fixture"; printf '%s\n' "$@"; echo "---"; echo; echo "# fixture"; } > "$d/overview.md"
    echo "$d"
}

tree_sum() { find "$T" -type f ! -name stderr -exec sha256sum {} + | sort; }

# check <label> <want-rc> <wp-dir>; exit 2 also needs a stderr line naming the cause
check() {
    local label="$1" want="$2" rc
    "$G3" "$3" >/dev/null 2>"$T/stderr"; rc=$?
    if [[ "$rc" -ne "$want" ]]; then
        bad "$label: exit $rc, want $want"; sed 's/^/        /' "$T/stderr"
    elif [[ "$want" -eq 2 ]] && ! grep -q 'goalforge-g3-needed: .' "$T/stderr"; then
        bad "$label: exit 2 without a stderr line naming the cause"
    else
        ok "$label -> exit $rc"
    fi
}

# ── b1: the rule table: want | frontmatter lines separated by ';' ───────────
TABLE=(
    "0|register: production;severity: HIGH"
    "0|register: production;severity: CRITICAL"
    "1|register: production;severity: MEDIUM"
    "1|register: production;severity: LOW"
    "1|register: spike;severity: HIGH"
    "0|register: production;severity: MEDIUM;review: requested"
    "0|register: production"
    "0|register: production;severity: URGENT"
    "0|severity: HIGH"
    "0|register: prod;severity: HIGH"
    "0|register: spike;severity: LOW;review: requested"
)
i=0
for row in "${TABLE[@]}"; do
    IFS=';' read -ra lines <<<"${row#*|}"
    WP="$(mkwp "b1-$i" "${lines[@]}")"; i=$((i+1))
    check "b1 ${row#*|}" "${row%%|*}" "$WP"
done

# ── b2: unreadable or failed is 2, never 0 or 1 ─────────────────────────────
mkdir -p "$T/no-overview"
check "b2 no overview.md" 2 "$T/no-overview"
check "b2 frontmatter does not parse" 2 "$(mkwp b2-yaml 'severity: [HIGH')"
mkdir -p "$T/b2-plain"; echo "# no frontmatter" > "$T/b2-plain/overview.md"
check "b2 no frontmatter" 2 "$T/b2-plain"
check "b2 severity not a string" 2 "$(mkwp b2-sev 'register: production' 'severity: [LOW]')"
check "b2 review: Requested" 2 "$(mkwp b2-rev-case 'severity: LOW' 'review: Requested')"
check "b2 review: true" 2 "$(mkwp b2-rev-true 'severity: LOW' 'review: true')"
check "b2 register not a string" 2 "$(mkwp b2-reg 'register: 1' 'severity: HIGH')"

WP="$(mkwp b2-python 'register: production' 'severity: LOW')"
mkdir -p "$T/py-fail" "$T/py-silent"
printf '#!/bin/sh\nexit 1\n' > "$T/py-fail/python3"
printf '#!/bin/sh\nexit 0\n' > "$T/py-silent/python3"
chmod +x "$T/py-fail/python3" "$T/py-silent/python3"
PATH="$T/py-fail:$PATH" check "b2 python3 exits 1" 2 "$WP"
PATH="$T/py-silent:$PATH" check "b2 python3 prints nothing and exits 0" 2 "$WP"

# ── the predicate writes nothing ────────────────────────────────────────────
before="$(tree_sum)"
"$G3" "$WP" >/dev/null 2>&1
if [[ "$before" == "$(tree_sum)" ]]; then ok "writes nothing under the plan tree"; else bad "predicate wrote a file"; fi

echo
echo "goalforge-g3-needed.test.sh: $PASS passed, $FAIL failed"
[[ "$FAIL" -eq 0 ]]
