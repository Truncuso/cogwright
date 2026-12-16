#!/usr/bin/env bash
# token-meter.sh — read-only token accounting for a goalforge run.
#
# Sums message.usage across every assistant turn in a session transcript,
# INCLUDING subagent turns: Claude Code writes those to a separate file per
# subagent, <transcript-dir>/<sid>/subagents/agent-*.jsonl, which are added to
# the main <sid>.jsonl (each file read once). An unattended goalforge-run
# (SDD_AUTONOMY=unattended, references/autonomy-policy.md) reads it for the
# run report written at a park.
#
# Usage:
#   token-meter.sh [<session_id>] [--field <name>] [--transcript <path>]
#   token-meter.sh --self-test
#
#   <session_id>   Defaults to $CLAUDE_CODE_SESSION_ID. The transcript is found
#                  by name under ${CLAUDE_CONFIG_DIR:-$HOME/.claude}/projects/*/.
#   --field NAME   Print just that numeric field (spend|output|total_gross|...).
#   --transcript P Use an explicit transcript file (tests / fixtures).
#
# Output (default, JSON):
#   {input, output, cache_creation, cache_read, spend, total_gross,
#    web_search_count, web_fetch_count, web_egress_count, by_model}
#
#   spend       = input + output + cache_creation — the charged tokens; excludes
#                 cache_read, the cached context re-served every turn.
#   total_gross = spend + cache_read — gross throughput.
#
# Degrade-not-block, never fail open: any failure (no session id, missing
# transcript, parse error) exits 0, writes the reason to stderr, and prints `NA`
# with --field (a bare 0 would read as "nothing spent") or a zeroed object with a
# "note" field without it. Treat a non-numeric --field result as "meter
# unavailable".
set -uo pipefail

SELF="${BASH_SOURCE[0]}"
SESSION_ID="${CLAUDE_CODE_SESSION_ID:-}"
FIELD=""
TRANSCRIPT=""
SELFTEST=0

while [[ $# -gt 0 ]]; do
  case "$1" in
    --field|--transcript)
      if [[ $# -lt 2 ]]; then
        echo "token-meter: $1 needs a value" >&2
        echo "usage: token-meter.sh [<session_id>] [--field <name>] [--transcript <path>] | --self-test" >&2
        exit 2
      fi
      if [[ "$1" == --field ]]; then FIELD="$2"; else TRANSCRIPT="$2"; fi
      shift 2 ;;
    --self-test)  SELFTEST=1; shift ;;
    -h|--help)    grep '^#' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    -*) echo "token-meter: unknown flag: $1 (usage: token-meter.sh [--field <name>] [--transcript <path>] [session-id])" >&2; exit 2 ;;
    *)  SESSION_ID="$1"; shift ;;
  esac
done

self_test() {
  local d p=0 f=0 out
  ok() { echo "  PASS: $1"; p=$((p+1)); }
  no() { echo "  FAIL: $1"; f=$((f+1)); }
  d="$(mktemp -d)"
  trap 'rm -rf "$d"' RETURN
  mkdir -p "$d/s1/subagents"
  printf '%s\n' \
    '{"type":"assistant","message":{"model":"m1","usage":{"input_tokens":10,"output_tokens":5,"cache_creation_input_tokens":2,"cache_read_input_tokens":100}}}' \
    '{"type":"user","message":{"content":"x"}}' > "$d/s1.jsonl"
  printf '%s\n' \
    '{"type":"assistant","message":{"model":"m2","usage":{"input_tokens":1,"output_tokens":1,"cache_creation_input_tokens":0,"cache_read_input_tokens":0,"server_tool_use":{"web_fetch_requests":1}}}}' \
    > "$d/s1/subagents/agent-a.jsonl"
  out="$(bash "$SELF" --transcript "$d/s1.jsonl" --field spend 2>/dev/null)"
  [[ "$out" == 19 ]] && ok "spend sums main + subagent turns (19)" || no "spend want 19, got '$out'"
  out="$(bash "$SELF" --transcript "$d/s1.jsonl" --field total_gross 2>/dev/null)"
  [[ "$out" == 119 ]] && ok "total_gross adds cache_read (119)" || no "total_gross want 119, got '$out'"
  out="$(bash "$SELF" --transcript "$d/s1.jsonl" --field web_fetch_count 2>/dev/null)"
  [[ "$out" == 1 ]] && ok "web_fetch_count from a subagent turn (1)" || no "web_fetch_count want 1, got '$out'"
  out="$(bash "$SELF" --transcript "$d/missing.jsonl" --field spend 2>/dev/null)"; local rc=$?
  [[ "$rc" -eq 0 && "$out" == NA ]] && ok "missing transcript -> exit 0, NA (never a bare 0)" || no "missing transcript -> rc=$rc out='$out'"
  echo ""
  echo "Results: $p passed, $f failed"
  [[ "$f" -eq 0 ]]
}

if [[ "$SELFTEST" -eq 1 ]]; then
  command -v jq >/dev/null 2>&1 || { echo "token-meter: --self-test needs jq" >&2; exit 1; }
  self_test; exit $?
fi

_zero() {
  local note="$1"
  echo "token-meter: $note" >&2
  if [[ -n "$FIELD" ]]; then echo NA; return 0; fi
  jq -n --arg note "$note" '{
    input:0, output:0, cache_creation:0, cache_read:0, spend:0, total_gross:0,
    web_search_count:0, web_fetch_count:0, web_egress_count:0, by_model:{}, note:$note
  }'
}

command -v jq >/dev/null 2>&1 || { _zero "jq not available"; exit 0; }

if [[ -z "$TRANSCRIPT" ]]; then
  [[ -n "$SESSION_ID" ]] || { _zero "no session id (set CLAUDE_CODE_SESSION_ID or pass one)"; exit 0; }
  # session ids are UUIDs — a name match under projects/ is unique.
  TRANSCRIPT=$(find "${CLAUDE_CONFIG_DIR:-$HOME/.claude}/projects" -name "${SESSION_ID}.jsonl" -print -quit 2>/dev/null || true)
fi
[[ -n "$TRANSCRIPT" && -f "$TRANSCRIPT" ]] || { _zero "transcript not found for session ${SESSION_ID:-<none>}"; exit 0; }

FILES=("$TRANSCRIPT")
SUBDIR="${TRANSCRIPT%.jsonl}/subagents"
if [[ -d "$SUBDIR" ]]; then
  while IFS= read -r f; do FILES+=("$f"); done < <(find "$SUBDIR" -maxdepth 1 -name '*.jsonl' -type f | sort)
fi

RESULT=$(jq -n '
  reduce inputs as $l (
    {input:0, output:0, cache_creation:0, cache_read:0, web_search:0, web_fetch:0, by_model:{}};
    if ($l.type == "assistant") and ($l.message.usage != null) then
      ($l.message.usage)            as $u
    | ($l.message.model // "unknown") as $m
    | .input          += ($u.input_tokens // 0)
    | .output         += ($u.output_tokens // 0)
    | .cache_creation += ($u.cache_creation_input_tokens // 0)
    | .cache_read     += ($u.cache_read_input_tokens // 0)
    | .web_search     += ($u.server_tool_use.web_search_requests // 0)
    | .web_fetch      += ($u.server_tool_use.web_fetch_requests // 0)
    | .by_model[$m]   += (($u.input_tokens // 0) + ($u.cache_creation_input_tokens // 0) + ($u.output_tokens // 0))
    else . end
  )
  | .spend       = (.input + .output + .cache_creation)
  | .total_gross = (.spend + .cache_read)
  | {input, output, cache_creation, cache_read, spend, total_gross,
     web_search_count: .web_search, web_fetch_count: .web_fetch,
     web_egress_count: .web_fetch, by_model}
' "${FILES[@]}" 2>/dev/null) || { _zero "parse error in $TRANSCRIPT"; exit 0; }

[[ -n "$RESULT" ]] || { _zero "empty result"; exit 0; }

if [[ -n "$FIELD" ]]; then
  echo "$RESULT" | jq -r --arg f "$FIELD" 'if has($f) then .[$f] else "NA" end'
else
  echo "$RESULT"
fi
