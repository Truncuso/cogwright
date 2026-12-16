#!/usr/bin/env bash
# goalforge-cuts.test.sh — oracles for the goalforge-residuals cuts WP
# (spec C4, C6-C12): one check function per contract, run on the real tree
# (allow: must pass) and on a mktemp mutant (block: must fail). Each check
# takes its inputs as arguments so the mutant runs through the same code.
# Hermetic: mutants live under mktemp; nothing reads a live plans tree.
set -uo pipefail

SD="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PKG="$(cd "$SD/../.." && pwd)"
# shellcheck disable=SC2034  # REPO is read inside the eval'd pair commands
REPO="$(cd "$PKG/../.." && pwd)"
# shellcheck disable=SC2034  # PLUGIN is read inside the eval'd pair commands
PLUGIN="$REPO/plugins/goalforge"
SELF_NAME="$(basename "${BASH_SOURCE[0]}")"
PASS=0; FAIL=0
ok()  { echo "  PASS: $1"; PASS=$((PASS+1)); }
bad() { echo "  FAIL: $1"; FAIL=$((FAIL+1)); }
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

# pair <label> <allow-cmd> <block-cmd>: allow must exit 0, block must not.
pair() {
    local label="$1" out
    if out="$(eval "$2" 2>&1)"; then ok "$label allow (real tree)"; else bad "$label allow (real tree): $out"; fi
    if eval "$3" >/dev/null 2>&1; then bad "$label block (mutant stays green)"; else ok "$label block (mutant fails)"; fi
}

# ── C4 (b4): no 60k stop/park claim; 2-round cap is the only default hard stop
check_c4() { # <harden SKILL.md> <trace-events.md> <evals.json>
    local f rc=0
    for f in "$@"; do
        if grep -inE '60k[^.]*(stop|park|ceiling)|(stop|park)[^.]*60k' "$f"; then rc=1; fi
    done
    grep -qF 'only default hard stop' "$1" || { echo "SKILL.md lacks 'only default hard stop'"; rc=1; }
    grep -qF 'a configured token ceiling' "$1" || { echo "SKILL.md lacks the configured-ceiling clause"; rc=1; }
    grep -qF 'a WARN, not a budget' "$1" || { echo "SKILL.md lacks 'a WARN, not a budget'"; rc=1; }
    grep -qF 'only default hard stop' "$3" || { echo "evals.json lacks the new phrase"; rc=1; }
    return "$rc"
}
cp "$PKG/harden/SKILL.md" "$WORK/c4-skill.md"
printf '%s\n' 'Bounded by a two-round, 60k-token stop rule that parks rather than looping.' >> "$WORK/c4-skill.md"
pair "C4" \
    'check_c4 "$PKG/harden/SKILL.md" "$PKG/references/trace-events.md" "$PKG/harden/evals/evals.json"' \
    'check_c4 "$WORK/c4-skill.md" "$PKG/references/trace-events.md" "$PKG/harden/evals/evals.json"'

# ── C5 (b6): harden-rules.md carries the I1 rules behind one pointer line ────
check_c5() { # <harden-rules.md> <harden-respondent.md> <harden SKILL.md>
    local rc=0
    [ -f "$1" ] || { echo "harden-rules.md missing"; return 1; }
    grep -qiE 'goal facet' "$1" && grep -qiE 'parks' "$1" || { echo "no facet-park rule"; rc=1; }
    grep -qF 'ready -> hardened' "$1" && grep -qF -- '--mode evidence' "$1" || { echo "no re-open rule"; rc=1; }
    grep -qiF 'quote' "$1" && grep -qF 'goalforge-validate.sh" --strict' "$1" || { echo "no YAML escape rule"; rc=1; }
    grep -qF 'goalforge-route.sh' "$1" || { echo "no route re-run rule"; rc=1; }
    grep -qiE 'goal facet' "$2" && grep -qiE 'park' "$2" || { echo "respondent lacks the facet rule"; rc=1; }
    [ "$(grep -c 'references/harden-rules.md' "$3")" -eq 1 ] || { echo "SKILL.md pointer count != 1"; rc=1; }
    grep -qF 'write both' "$3" && { echo "write-both Gotcha still present"; rc=1; }
    return "$rc"
}
cp "$PKG/harden/SKILL.md" "$WORK/c5-skill.md"
printf '%s\n' '  reviewable only through `harden.parked` + `answered_by: agent` — write both.' >> "$WORK/c5-skill.md"
pair "C5" \
    'check_c5 "$PKG/harden/references/harden-rules.md" "$PKG/references/harden-respondent.md" "$PKG/harden/SKILL.md"' \
    'check_c5 "$PKG/harden/references/harden-rules.md" "$PKG/references/harden-respondent.md" "$WORK/c5-skill.md"'

# ── C6/C7/C8 (b7): deleted hooks and references leave no trace ──────────────
DELETED=(hooks/goalforge-context-fill.sh hooks/tests/goalforge-context-fill.test.sh
         hooks/goalforge-launch-gate.sh hooks/goalforge-quota-read.sh
         hooks/tests/goalforge-launch-gate.test.sh
         references/dispatch-template.md references/discipline-core.md)
check_gone() { # <tree...>
    local t rel hits rc=0
    for t in "$@"; do
        for rel in "${DELETED[@]}"; do
            [ -e "$t/$rel" ] && { echo "still present: $t/$rel"; rc=1; }
        done
        hits="$(grep -rIlE 'context-fill|launch-gate|quota-read|dispatch-template|discipline-core' "$t" 2>/dev/null \
            | grep -v '/CHANGELOG' | grep -v "/$SELF_NAME\$")"
        [ -z "$hits" ] || { echo "named in: $hits"; rc=1; }
    done
    return "$rc"
}
mkdir -p "$WORK/c7-tree/hooks"
printf '%s\n' 'bash "${CLAUDE_PLUGIN_ROOT}/hooks/goalforge-launch-gate.sh"' > "$WORK/c7-tree/hooks/README.md"
pair "C6-C8" 'check_gone "$PKG" "$PLUGIN"' 'check_gone "$WORK/c7-tree"'

# ── C9 (b8): one byte-identical preamble line in the six commands ────────────
CMDS=(spec plan implement verify goalforge-run wayfind)
preamble() { grep -m1 -E '^> .*CLAUDE_PLUGIN_ROOT' "$1"; }
check_c9() { # <commands dir> <package root for the old-sentence grep>
    local c line n rc=0
    : > "$WORK/c9.lines"
    for c in "${CMDS[@]}"; do
        line="$(preamble "$1/$c.md")" || { echo "$c.md: no preamble line"; rc=1; continue; }
        printf '%s\n' "$line" >> "$WORK/c9.lines"
        grep -qF '${CLAUDE_PLUGIN_ROOT}/skills/<child>/SKILL.md' <<<"$line" \
            && grep -qF 'packages/goalforge/<child>/SKILL.md' <<<"$line" \
            || { echo "$c.md: preamble lacks a child path"; rc=1; }
        n="$(grep -o '\.md' <<<"$line" | wc -l)"
        [ "$n" -eq 2 ] || { echo "$c.md: preamble names $n .md paths (want 2)"; rc=1; }
    done
    [ "$(wc -l < "$WORK/c9.lines")" -eq 6 ] || rc=1
    [ "$(sort -u "$WORK/c9.lines" | wc -l)" -eq 1 ] || { echo "preamble lines differ"; rc=1; }
    grep -rlF 'is the installed plugin root (`plugins/goalforge/`)' "$2" | grep -v "/$SELF_NAME\$" | grep -q . \
        && { echo "old multi-line preamble still present"; rc=1; }
    return "$rc"
}
mkdir -p "$WORK/c9-cmds"
for c in "${CMDS[@]}"; do cp "$PKG/commands/$c.md" "$WORK/c9-cmds/$c.md"; done
sed -i '0,/^> .*CLAUDE_PLUGIN_ROOT.*/s//> Child skills live elsewhere (`${CLAUDE_PLUGIN_ROOT}` unset)./' "$WORK/c9-cmds/verify.md"
pair "C9" 'check_c9 "$PKG/commands" "$PKG"' 'check_c9 "$WORK/c9-cmds" "$WORK/c9-cmds"'

# ── C8/C10 (b9): brief.md carries the folded contract, execute points at it ──
check_c10() { # <brief.md> <execute SKILL.md>
    local rc=0
    [ -f "$1" ] || { echo "brief.md missing"; return 1; }
    grep -qF 'goalforge-issue' "$1" || { echo "no goalforge-issue rule"; rc=1; }
    grep -qF 'Return-as-DATA' "$1" || { echo "no return-as-DATA"; rc=1; }
    grep -qF 'EscalationRequired' "$1" && grep -qiF 'escalation return' "$1" || { echo "no escalation return"; rc=1; }
    grep -qiF 'fall-through' "$1" || { echo "no provider fall-through"; rc=1; }
    grep -F 'One brief per dispatch' "$2" | grep -qF 'references/brief.md' || { echo "execute pointer missing"; rc=1; }
    [ "$(wc -l < "$2")" -le 125 ] || { echo "execute SKILL.md over 125 lines"; rc=1; }
    return "$rc"
}
sed 's#Return, escalation, fall-through, `goalforge-issue`: `references/brief.md`.##' "$PKG/execute/SKILL.md" > "$WORK/c10-skill.md"
pair "C10" 'check_c10 "$PKG/execute/references/brief.md" "$PKG/execute/SKILL.md"' \
    'check_c10 "$PKG/execute/references/brief.md" "$WORK/c10-skill.md"'

# ── C11 (b10): autopilot retired on the goalforge side ───────────────────────
check_c11() { # <package root> <INSTALL.md>
    local hits rc=0
    hits="$(grep -rIli 'autopilot' "$1" 2>/dev/null | grep -v '/CHANGELOG' | grep -v '/docs/' | grep -v "/$SELF_NAME\$")"
    [ -z "$hits" ] || { echo "autopilot named in: $hits"; rc=1; }
    grep -qi 'autopilot' "$2" && { echo "INSTALL.md names autopilot"; rc=1; }
    [ -f "$1/references/autonomy-policy.md" ] || { echo "autonomy-policy.md missing"; return 1; }
    grep -qF 'SDD_AUTONOMY=unattended' "$1/references/autonomy-policy.md" \
        && grep -qF 'goalforge-run' "$1/references/autonomy-policy.md" || { echo "policy lacks SDD_AUTONOMY/goalforge-run"; rc=1; }
    grep -nE 'auto-approve-gates|AUTOPILOT_|sprint' "$1/references/autonomy-policy.md" "$1/scripts/token-meter.sh" && rc=1
    bash "$1/scripts/token-meter.sh" --self-test >/dev/null 2>&1 || { echo "token-meter --self-test failed"; rc=1; }
    return "$rc"
}
mkdir -p "$WORK/c11/references" "$WORK/c11/scripts" "$WORK/c11/archive"
cp "$PKG/references/autonomy-policy.md" "$WORK/c11/references/"
cp "$PKG/scripts/token-meter.sh" "$WORK/c11/scripts/"
printf '%s\n' '- **Autopilot (`SDD_AUTONOMY=unattended`): PARK.**' > "$WORK/c11/archive/SKILL.md"
pair "C11" 'check_c11 "$PKG" "$REPO/INSTALL.md"' 'check_c11 "$WORK/c11" "$REPO/INSTALL.md"'

# token-meter: a value flag given last exits 2 with usage (never loops)
for flag in --field --transcript; do
    out="$(timeout 5 bash "$PKG/scripts/token-meter.sh" "$flag" 2>&1)"; rc=$?
    if [ "$rc" -eq 2 ] && printf '%s' "$out" | grep -q 'usage:'; then
        ok "token-meter $flag last -> exit 2 + usage (block)"
    else
        bad "token-meter $flag last -> rc=$rc out=$out"
    fi
done

# ── C12 (b11): goalforge-run never pushes; bounds without an iteration limit ──
check_c12() { # <run SKILL.md>
    local rc=0
    grep -qE 'never `git push`' "$1" || { echo "no never-push"; rc=1; }
    grep -qiE 'never open or close a PR' "$1" || { echo "no never-PR"; rc=1; }
    grep -qF '2-round harden cap' "$1" && grep -qF 'SDD_WP_TOKEN_CEILING' "$1" \
        && grep -qF 'no iteration limit' "$1" || { echo "bounds sentence incomplete"; rc=1; }
    return "$rc"
}
grep -v 'never `git push`' "$PKG/run/SKILL.md" > "$WORK/c12-skill.md"
pair "C12" 'check_c12 "$PKG/run/SKILL.md"' 'check_c12 "$WORK/c12-skill.md"'

echo ""
echo "goalforge-cuts.test.sh: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ] && exit 0 || exit 1
