#!/usr/bin/env bash
# goalforge-alignment.sh — approve a feature's alignment record (goalforge-working-agreement
# spec C1, C2). The only producer of alignment.approved trace rows.
#
# Usage:
#   goalforge-alignment.sh approve <feature-dir> --reply "<the human's verbatim reply>"
#
# Appends exactly one alignment.approved row {feature, sha256, alignment_version,
# covers[], reply, session} to <feature-dir>/trace-events.jsonl through
# goalforge-trace-emit. A later row supersedes an earlier one (re-alignment). The
# script never writes .sdd-transitions.jsonl (that ledger keeps its single writer)
# and alignment.md carries no approval fields.
#
# Refusals (exit 2, no row written):
#   * SDD_AUTONOMY=unattended: only an attended human approves.
#   * widening: room.covers holds a value the newest previous alignment.approved
#     row did not cover, and the reply does not quote that value verbatim. With no
#     previous row nothing counts as a widening.
#   * an alignment.md the validator rejects (goalforge_validate_alignment.check_alignment,
#     the same C1 checks goalforge-validate.sh runs): an invalid file is never approved.
#   * missing/unparseable alignment.md, empty reply, unreadable trace log, a widening
#     that cannot be computed, or the emitter rejecting the row.
# Trust model (spec Design §Room rule): nothing here proves a human typed the reply.
#
# session comes from goalforge-attribution.sh --json (.session), "unknown" on degrade.
#
# Exit 0: row appended. Exit 2: refusal or usage error.
set -uo pipefail

SD="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
EMIT="${GOALFORGE_TRACE_EMIT:-$SD/goalforge-trace-emit}"
ATTR="$SD/goalforge-attribution.sh"
READ="$SD/goalforge-trace-read"

usage() {
    echo 'usage: goalforge-alignment.sh approve <feature-dir> --reply "<verbatim reply>"' >&2
    exit 2
}
refuse() { echo "goalforge-alignment: $*" >&2; exit 2; }

[[ "${1:-}" == "approve" ]] || usage
shift
[[ $# -ge 1 && "$1" != --* ]] || usage
FEATURE_DIR="$1"; shift
REPLY=""
while [[ $# -gt 0 ]]; do
    case "$1" in
        --reply) [[ $# -ge 2 ]] || usage; REPLY="$2"; shift 2 ;;
        *)       usage ;;
    esac
done

[[ "${SDD_AUTONOMY:-}" != "unattended" ]] \
    || refuse "refused: SDD_AUTONOMY=unattended (only an attended human approves an alignment)"
[[ -n "${REPLY//[[:space:]]/}" ]] || refuse "--reply must carry the human's verbatim reply"
[[ -d "$FEATURE_DIR" ]] || refuse "not a directory: $FEATURE_DIR"
ALIGN="$FEATURE_DIR/alignment.md"
[[ -f "$ALIGN" ]] || refuse "no alignment.md in $FEATURE_DIR"

# alignment.md frontmatter -> C1 checks -> {feature, alignment_version, covers}
META="$(python3 - "$ALIGN" "$SD" <<'PY'
import json, sys
import yaml

sys.dont_write_bytecode = True
sys.path.insert(0, sys.argv[2])
from goalforge_validate_alignment import check_alignment

lines = open(sys.argv[1], encoding="utf-8").read().split("\n")
if not lines or lines[0].strip() != "---":
    sys.exit("alignment.md has no frontmatter")
end = next((i for i in range(1, len(lines)) if lines[i].strip() == "---"), None)
if end is None:
    sys.exit("alignment.md frontmatter is not closed")
try:
    fm = yaml.safe_load("\n".join(lines[1:end])) or {}
except yaml.YAMLError as exc:
    sys.exit(f"alignment.md frontmatter is not valid YAML: {exc}")
if not isinstance(fm, dict):
    sys.exit("alignment.md frontmatter is not a mapping")
findings = check_alignment(fm)
for msg, _ in findings:
    print(f"alignment.md: {msg}", file=sys.stderr)
if findings:
    sys.exit(1)
print(json.dumps({"feature": fm["feature"], "alignment_version": fm["alignment_version"],
                  "covers": fm["room"]["covers"]}))
PY
)" || refuse "alignment.md is not approvable (see the lines above)"

COVERS="$(jq -c '.covers' <<<"$META")"

LOG="$FEATURE_DIR/trace-events.jsonl"
# rows <jq-filter> -> JSON array of the log's rows matching the filter ([] without a log)
rows() {
    [[ -f "$LOG" ]] || { echo '[]'; return 0; }
    "$READ" "$LOG" 2>/dev/null | jq -sc "map(select($1))"
}
APPROVED='.type == "alignment.approved"'
PREV_ROWS="$(rows "$APPROVED")" || refuse "cannot read $LOG"
[[ -n "$PREV_ROWS" ]] || refuse "cannot read $LOG"
BEFORE="$(jq 'length' <<<"$PREV_ROWS")"

# widening = room.covers values the newest previous approval did not cover;
# a previous row without covers counts every value as a widening (fail closed)
ADDED="$(jq -r --argjson now "$COVERS" \
    'if length == 0 then empty else ($now - (last.covers // []))[] end' <<<"$PREV_ROWS")" \
    || refuse "cannot compute the widening against the previous approval"
while IFS= read -r value; do
    [[ -n "$value" ]] || continue
    [[ "$REPLY" == *"$value"* ]] || refuse "widening not quoted: room.covers gains '$value' but the reply does not quote it"
done <<<"$ADDED"

SHA="$(sha256sum "$ALIGN" | cut -d' ' -f1)"
SESSION="$(bash "$ATTR" --json 2>/dev/null | jq -r '.session // empty' 2>/dev/null)"
[[ -n "$SESSION" ]] || SESSION="unknown"

EVENT="$(jq -cn --argjson meta "$META" --arg sha "$SHA" --arg reply "$REPLY" --arg session "$SESSION" \
    '{type: "alignment.approved", feature: $meta.feature, sha256: $sha,
      alignment_version: $meta.alignment_version, covers: $meta.covers,
      reply: $reply, session: $session}')" \
    || refuse "could not build event JSON"

"$EMIT" --feature-dir "$FEATURE_DIR" --event "$EVENT" || exit 2

# The emitter degrades to exit 0 on I/O failure; an approval must not pass silently.
AFTER="$(rows "$APPROVED" | jq 'length')"
[[ "$AFTER" == "$((BEFORE + 1))" ]] || refuse "no alignment.approved row was written to $LOG"

echo "alignment approved: $(jq -r '.feature' <<<"$META") sha256=${SHA:0:12} covers=$COVERS"
exit 0
