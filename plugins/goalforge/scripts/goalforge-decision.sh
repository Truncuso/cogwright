#!/usr/bin/env bash
# goalforge-decision.sh — the single producer of decision.recorded trace rows
# (goalforge-working-agreement spec C6). Skills call this script; no SKILL.md
# writes a decision row by prose.
#
# Usage:
#   goalforge-decision.sh record --feature-dir <dir> [--wp <wp-id>]
#       --kind choice|assumption|approach-switch|scope
#       --what <text> --why <text> --reversible yes|no
#
# An omitted --wp writes wp: null (a feature-level decision). session comes from
# goalforge-attribution.sh --json (.session, "unknown" on degrade), never a flag.
#
# Exit 0: row appended (or goalforge-trace-emit degraded on I/O, warned).
# Exit 2: usage error, unknown --kind / --reversible value, or the emitter
#         rejected the row (no row written).
set -uo pipefail

SD="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
EMIT="$SD/goalforge-trace-emit"
ATTR="$SD/goalforge-attribution.sh"

usage() {
    echo "usage: goalforge-decision.sh record --feature-dir <dir> [--wp <wp-id>] --kind choice|assumption|approach-switch|scope --what <text> --why <text> --reversible yes|no" >&2
    exit 2
}

[[ "${1:-}" == "record" ]] || usage
shift

FEATURE_DIR=""; WP=""; KIND=""; WHAT=""; WHY=""; REV=""
while [[ $# -gt 0 ]]; do
    [[ $# -ge 2 ]] || usage
    case "$1" in
        --feature-dir) FEATURE_DIR="$2" ;;
        --wp)          WP="$2" ;;
        --kind)        KIND="$2" ;;
        --what)        WHAT="$2" ;;
        --why)         WHY="$2" ;;
        --reversible)  REV="$2" ;;
        *)             usage ;;
    esac
    shift 2
done

[[ -n "$FEATURE_DIR" && -n "$KIND" && -n "$WHAT" && -n "$WHY" && -n "$REV" ]] || usage
[[ -d "$FEATURE_DIR" ]] || { echo "goalforge-decision: --feature-dir is not a directory: $FEATURE_DIR" >&2; exit 2; }
case "$KIND" in
    choice|assumption|approach-switch|scope) ;;
    *) echo "goalforge-decision: unknown --kind '$KIND'" >&2; exit 2 ;;
esac
case "$REV" in
    yes) REV_JSON=true ;;
    no)  REV_JSON=false ;;
    *)   echo "goalforge-decision: --reversible must be yes or no" >&2; exit 2 ;;
esac

SESSION="$(bash "$ATTR" --json 2>/dev/null | jq -r '.session // empty' 2>/dev/null)"
[[ -z "$SESSION" ]] && SESSION="unknown"

EVENT="$(jq -cn --arg wp "$WP" --arg kind "$KIND" --arg what "$WHAT" --arg why "$WHY" \
    --argjson rev "$REV_JSON" --arg session "$SESSION" \
    '{type: "decision.recorded", wp: (if $wp == "" then null else $wp end),
      kind: $kind, what: $what, why: $why, reversible: $rev, session: $session}')" \
    || { echo "goalforge-decision: could not build event JSON" >&2; exit 2; }

"$EMIT" --feature-dir "$FEATURE_DIR" --event "$EVENT"
RC=$?
[[ "$RC" -eq 0 ]] || exit 2
exit 0
