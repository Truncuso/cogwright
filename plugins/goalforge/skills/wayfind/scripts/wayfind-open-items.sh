#!/usr/bin/env bash
#
# wayfind-open-items.sh — read-only OPEN-ITEMS view across every wayfind map
# under one or more plans roots. Answers "what is open across my maps, what is
# stuck, what has no ticket yet".
#
# Contract (AUTHORITATIVE): references/open-items.md — the Loose items
#           convention, the --json shape, the exit codes and the thresholds.
#
#   wayfind-open-items.sh [--json] [--claim-days N] [--ticket-days N]
#                         [--loose-days N] [<plans-root>...]
#   wayfind-open-items.sh --self-test
#
# No root argument -> the single root named by SDD_PLANS_DIR. There is no
# git-root or home fallback: a silently wrong root is the defect.
#
# Open/frontier/blocked/claimed/converged are NOT computed here: one call to the
# sibling wayfind-status.sh per root and one to wayfind-frontier.sh per listed
# effort supply them verbatim. This script adds ages and the map's own
# "## Loose items" table, and nothing else.
#
# READ-ONLY: never writes under a plans root. No network. Temp files exist only
# in --self-test, under mktemp.
#
# DEGRADE-NOT-BLOCK: a malformed effort is reported as {root, slug, error} and
# the scan continues; a malformed Loose items row becomes a per-map warning.
#
# Exit codes:
#   0  a view was produced (age findings never change the exit code), or
#      --self-test with every case passing
#   1  --self-test with one or more failing cases
#   2  usage, a missing root, or no root and no SDD_PLANS_DIR
#   3  every given root exists but none holds a <slug>/wayfind/map.md
#
set -euo pipefail

PROG="$(basename "$0")"

die() { printf '%s: %s\n' "$PROG" "$*" >&2; exit 2; }

src="${BASH_SOURCE[0]}"
while [ -h "$src" ]; do
  dir="$(cd -P "$(dirname "$src")" && pwd)"
  src="$(readlink "$src")"; case "$src" in /*) ;; *) src="$dir/$src" ;; esac
done
SCRIPT_DIR="$(cd -P "$(dirname "$src")" && pwd)"
STATUS_SH="$SCRIPT_DIR/wayfind-status.sh"
FRONTIER_SH="$SCRIPT_DIR/wayfind-frontier.sh"

# --- --self-test: tmpdir fixtures + assert every behavior --------------------
if [ "${1:-}" = "--self-test" ]; then
  SELF="$SCRIPT_DIR/$(basename "$src")"
  command -v python3 >/dev/null 2>&1 || die "--self-test needs python3"

  # Pin "now": every age below is relative to this date.
  export WAYFIND_NOW="2026-07-16"

  ST_TMP="$(mktemp -d "${TMPDIR:-/tmp}/wf_open_items_st.XXXXXX")"
  ST_ERRFILE="$ST_TMP/stderr"
  trap 'rm -rf "$ST_TMP"' EXIT

  st_fail=0
  fail() { printf 'FAIL [%s]: %s\n' "$1" "$2" >&2; st_fail=$((st_fail + 1)); }
  pass() { printf 'ok   [%s]\n' "$1"; }
  contains() { case "$1" in *"$2"*) return 0 ;; *) return 1 ;; esac }

  # run_case <args...> -> OUT (stdout), ERR (stderr), RC
  run_case() {
    set +e
    OUT="$(bash "$SELF" "$@" 2>"$ST_ERRFILE")"; RC=$?
    set -e
    ERR="$(cat "$ST_ERRFILE" 2>/dev/null || true)"
  }
  # chk <python-expr over d> -> 0 iff OUT parses as JSON and the expression holds.
  chk() {
    printf '%s' "$OUT" | python3 -c 'import json,os,sys; d=json.load(sys.stdin); sys.exit(0 if eval(sys.argv[1]) else 1)' "$1" 2>/dev/null
  }
  hash_dir() { find "$1" -type f -exec md5sum {} \; | LC_ALL=C sort | md5sum; }


  # fixture builders (same shape as wayfind-status.sh's) ---------------------
  mk_map() { # mk_map <effort-dir> <status> [extra-body]
    mkdir -p "$1/wayfind"
    { printf -- '---\n'
      printf 'type: wayfind-map\n'
      printf 'status: %s\n' "$2"
      printf 'destination: "fixture"\n'
      printf 'created: 2026-07-10\n'
      printf -- '---\n\n## Destination\nfixture\n'
      if [ -n "${3:-}" ]; then printf '\n%s\n' "$3"; fi
    } > "$1/wayfind/map.md"
  }
  mk_ticket() { # mk_ticket <effort-dir> <name> <status> <deps> [claimed_by] [claimed_on] [mtime]
    { printf -- '---\n'
      printf 'type: wayfind-ticket\n'
      printf 'ticket_type: grilling\n'
      printf 'status: %s\n' "$3"
      printf 'depends_on: %s\n' "$4"
      printf 'claimed_by: %s\n' "${5:-null}"
      printf 'claimed_at: %s\n' "${6:-null}"
      printf 'resolution: null\n'
      printf -- '---\n\n## Question\nfixture\n'
    } > "$1/wayfind/$2.md"
    touch -d "${7:-2026-07-15}" "$1/wayfind/$2.md"
  }

  # shared fixture: two maps, one root (b1, b5-env, b7)
  ROOT1="$ST_TMP/r1"
  mk_map "$ROOT1/alpha" working
  mk_ticket "$ROOT1/alpha" ticket-01-first open '[]'
  mk_ticket "$ROOT1/alpha" ticket-02-second open '[ticket-01]'
  mk_map "$ROOT1/beta" charting
  mk_ticket "$ROOT1/beta" ticket-01-seed open '[]'

  # b4 fixture: Loose items + a map without the section
  LOOSE_BODY='## Loose items

| item | since | next |
|---|---|---|
| draft the intake | 2026-06-01 | ask the owner |
| wire the cron | 2026-07-10 | check the unit |
| a \| b | 2026-07-01 | keep \| the pipe |
| orphan thing | | someday |

# Appendix

| stray | 2026-01-01 | after a level-1 heading |

## Notes
after the table'
  ROOT4="$ST_TMP/r4"
  mk_map "$ROOT4/looser" working "$LOOSE_BODY"
  mk_ticket "$ROOT4/looser" ticket-01-only open '[]'
  mk_map "$ROOT4/plain" charting
  mk_ticket "$ROOT4/plain" ticket-01-only open '[]'

  # b1 two-maps: the expected values come from the two siblings, not literals.
  run_case --json "$ROOT1"
  EXP_STATUS="$(bash "$STATUS_SH" "$ROOT1")"
  EXP_FR_alpha="$(bash "$FRONTIER_SH" "$ROOT1/alpha")"
  EXP_FR_beta="$(bash "$FRONTIER_SH" "$ROOT1/beta")"
  export EXP_STATUS EXP_FR_alpha EXP_FR_beta
  name=two-maps
  E_B1="[m['slug'] for m in d['maps']]==['alpha','beta'] \
and json.loads(os.environ['EXP_FR_alpha'])['frontier']==['ticket-01-first'] \
and len(json.loads(os.environ['EXP_FR_alpha'])['blocked'])==1 \
and all(m['open']=={e['slug']:e['open'] for e in json.loads(os.environ['EXP_STATUS'])['efforts']}[m['slug']] \
and all(m[k]==json.loads(os.environ['EXP_FR_'+m['slug']])[k] for k in ('frontier','blocked','claimed','converged')) \
for m in d['maps'])"
  if [ "$RC" -ne 0 ]; then fail "$name" "exit $RC != 0: $ERR"
  elif ! chk "$E_B1"; then fail "$name" "maps differ from the sibling scripts' output: $OUT"
  else
    run_case "$ROOT1"
    if [ "$RC" -ne 0 ]; then fail "$name" "markdown run exit $RC != 0: $ERR"
    elif ! contains "$OUT" alpha || ! contains "$OUT" beta; then fail "$name" "markdown names not both slugs: $OUT"
    else pass "$name"; fi
  fi

  # b2 stale-claim: contrast pair on one fixture; the edge claim is exactly 7 days.
  ROOT2="$ST_TMP/r2"
  mk_map "$ROOT2/held" working
  mk_ticket "$ROOT2/held" ticket-01-held open '[]' s1 2026-07-01
  mk_ticket "$ROOT2/held" ticket-02-fresh open '[]' s2 2026-07-14
  mk_ticket "$ROOT2/held" ticket-03-edge open '[]' s3 2026-07-09
  name=stale-claim
  E_AGES="{c['ticket']:c['age_days'] for c in d['maps'][0]['claimed']}=={'ticket-01-held':15,'ticket-02-fresh':2,'ticket-03-edge':7}"
  run_case --json "$ROOT2"
  r_def="$RC"; chk "$E_AGES and d['maps'][0]['old_claims']==['ticket-01-held']" && ok_def=1 || ok_def=0
  run_case --json --claim-days 20 "$ROOT2"
  r_20="$RC"; chk "$E_AGES and d['maps'][0]['old_claims']==[]" && ok_20=1 || ok_20=0
  run_case --json --claim-days 6 "$ROOT2"
  r_6="$RC"; chk "$E_AGES and sorted(d['maps'][0]['old_claims'])==['ticket-01-held','ticket-03-edge']" && ok_6=1 || ok_6=0
  if [ "$r_def" -ne 0 ] || [ "$r_20" -ne 0 ] || [ "$r_6" -ne 0 ]; then fail "$name" "exit codes $r_def/$r_20/$r_6 != 0"
  elif [ "$ok_def" -ne 1 ]; then fail "$name" "default threshold: expected only the 15-day claim old (a 7-day claim is not > 7)"
  elif [ "$ok_20" -ne 1 ]; then fail "$name" "--claim-days 20 did not empty old_claims"
  elif [ "$ok_6" -ne 1 ]; then fail "$name" "--claim-days 6 did not flag the 7-day claim"
  else pass "$name"; fi

  # b3 old-ticket: mtime fallback (the fixture is not a git work tree); the
  # resolved ticket proves the open set, not every ticket file, is aged.
  ROOT3="$ST_TMP/r3"
  mk_map "$ROOT3/aging" working
  mk_ticket "$ROOT3/aging" ticket-01-old open '[]' null null 2026-05-01
  mk_ticket "$ROOT3/aging" ticket-02-recent open '[]' null null 2026-07-10
  mk_ticket "$ROOT3/aging" ticket-03-doneold resolved '[]' null null 2026-05-01
  name=old-ticket
  run_case --json "$ROOT3"
  r_def="$RC"; chk "d['maps'][0]['old_tickets']==[{'ticket':'ticket-01-old','age_days':76,'source':'mtime'}]" && ok_def=1 || ok_def=0
  run_case --json --ticket-days 90 "$ROOT3"
  r_90="$RC"; chk "d['maps'][0]['old_tickets']==[]" && ok_90=1 || ok_90=0
  if [ "$r_def" -ne 0 ] || [ "$r_90" -ne 0 ]; then fail "$name" "exit codes $r_def/$r_90 != 0"
  elif [ "$ok_def" -ne 1 ]; then fail "$name" "default: expected exactly ticket-01-old at 76 days: $OUT"
  elif [ "$ok_90" -ne 1 ]; then fail "$name" "--ticket-days 90 did not empty old_tickets"
  else
    run_case "$ROOT3"
    if contains "$OUT" "ticket-01-old" && contains "$OUT" "mtime"; then pass "$name"
    else fail "$name" "markdown does not name the idle ticket and its age source (mtime): $OUT"; fi
  fi

  # b3b old-ticket-git: a tracked ticket is aged by its last commit, not its mtime.
  name=old-ticket-git
  if command -v git >/dev/null 2>&1; then
    ROOTG="$ST_TMP/rg"
    mk_map "$ROOTG/tracked" working
    mk_ticket "$ROOTG/tracked" ticket-01-tracked open '[]' null null 2026-07-15
    (
      cd "$ROOTG"
      export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null
      export GIT_AUTHOR_DATE="2026-05-01T12:00:00" GIT_COMMITTER_DATE="2026-05-01T12:00:00"
      git init -q . 2>/dev/null
      git add . 
      git -c user.name=fixture -c user.email=fixture@example.invalid -c commit.gpgsign=false \
        -c core.hooksPath=/dev/null commit -q -m fixture
    ) >/dev/null 2>&1
    run_case --json "$ROOTG"
    if [ "$RC" -ne 0 ]; then fail "$name" "exit $RC != 0: $ERR"
    elif ! chk "d['maps'][0]['old_tickets']==[{'ticket':'ticket-01-tracked','age_days':76,'source':'git'}]"; then
      fail "$name" "expected the commit date (76 days), not the 1-day mtime: $OUT"
    else
      run_case "$ROOTG"
      if contains "$OUT" "git"; then pass "$name"; else fail "$name" "markdown does not label the git age source: $OUT"; fi
    fi
  else printf 'skip [%s]: git unavailable\n' "$name"; fi

  # old-ticket-git-modified: a committed-then-edited ticket is live work: mtime, not the commit date.
  name=old-ticket-git-modified
  if command -v git >/dev/null 2>&1; then
    ROOTM="$ST_TMP/rm"
    mk_map "$ROOTM/edited" working
    mk_ticket "$ROOTM/edited" ticket-01-edited open '[]' null null 2026-07-15
    mk_ticket "$ROOTM/edited" ticket-02-clean open '[]' null null 2026-07-15
    (
      cd "$ROOTM"
      export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null
      export GIT_AUTHOR_DATE="2026-05-01T12:00:00" GIT_COMMITTER_DATE="2026-05-01T12:00:00"
      git init -q . 2>/dev/null
      git add .
      git -c user.name=fixture -c user.email=fixture@example.invalid -c commit.gpgsign=false \
        -c core.hooksPath=/dev/null commit -q -m fixture
    ) >/dev/null 2>&1
    printf 'edited after the commit\n' >> "$ROOTM/edited/wayfind/ticket-01-edited.md"
    touch -d 2026-07-15 "$ROOTM/edited/wayfind/ticket-01-edited.md"
    run_case --json "$ROOTM"
    if [ "$RC" -ne 0 ]; then fail "$name" "exit $RC != 0: $ERR"
    elif ! chk "d['maps'][0]['old_tickets']==[{'ticket':'ticket-02-clean','age_days':76,'source':'git'}]"; then
      fail "$name" "expected only the clean ticket aged by git; the edited one must use its 1-day mtime: $OUT"
    else pass "$name"; fi
  else printf 'skip [%s]: git unavailable\n' "$name"; fi

  # non-UTF-8 byte in a sibling's output must not kill the scan
  name=non-utf8-sibling-output
  ROOTL="$ST_TMP/rl"
  mk_map "$ROOTL/aaa-latin" working
  mk_ticket "$ROOTL/aaa-latin" ticket-01-held open '[]' "$(printf 'caf\351')" 2026-07-14
  mk_map "$ROOTL/zzz-fine" working
  mk_ticket "$ROOTL/zzz-fine" ticket-01-ok open '[]'
  run_case --json "$ROOTL"
  if [ "$RC" -ne 0 ]; then fail "$name" "exit $RC != 0: $ERR"
  elif ! chk "[m['slug'] for m in d['maps']]==['aaa-latin','zzz-fine'] and d['maps'][1]['frontier']==['ticket-01-ok']"; then
    fail "$name" "a non-UTF-8 byte hid or broke a map: $OUT"
  else
    run_case "$ROOTL"
    if [ "$RC" -eq 0 ] && contains "$OUT" zzz-fine; then pass "$name"; else fail "$name" "markdown run failed (rc $RC): $ERR"; fi
  fi

  # b4 loose-items
  name=loose-items
  run_case --json "$ROOT4"
  r_def="$RC"
  chk "d['maps'][0]['slug']=='looser' \
and [(r['item'],r['since'],r['next'],r['age_days'],r['old']) for r in d['maps'][0]['loose']]==[('draft the intake','2026-06-01','ask the owner',45,True),('wire the cron','2026-07-10','check the unit',6,False),('a | b','2026-07-01','keep | the pipe',15,False)] \
and len(d['maps'][0]['warnings'])==1 and 'orphan thing' in d['maps'][0]['warnings'][0] \
and d['maps'][1]['slug']=='plain' and d['maps'][1]['loose']==[] and d['maps'][1]['warnings']==[]" && ok_def=1 || ok_def=0
  run_case --json --loose-days 50 "$ROOT4"
  chk "[r['old'] for r in d['maps'][0]['loose']]==[False,False,False]" && ok_50=1 || ok_50=0
  if [ "$r_def" -ne 0 ]; then fail "$name" "exit $r_def != 0 (a malformed row must not abort)"
  elif [ "$ok_def" -ne 1 ]; then fail "$name" "loose rows / warnings wrong"
  elif [ "$ok_50" -ne 1 ]; then fail "$name" "--loose-days 50 still flags a 45-day row"
  else pass "$name"; fi

  # b5 root rules
  name=empty-root
  mkdir -p "$ST_TMP/empty"
  run_case "$ST_TMP/empty"
  if [ "$RC" -ne 3 ]; then fail "$name" "exit $RC != 3"
  elif ! contains "$ERR" "$ST_TMP/empty"; then fail "$name" "stderr does not name the root: $ERR"
  else pass "$name"; fi

  name=missing-root
  run_case "$ST_TMP/does-not-exist-$$"
  if [ "$RC" -ne 2 ]; then fail "$name" "exit $RC != 2"
  elif ! contains "$ERR" "does-not-exist-$$"; then fail "$name" "stderr does not name the path: $ERR"
  else pass "$name"; fi

  name=no-root-no-env
  set +e; OUT="$(env -u SDD_PLANS_DIR bash "$SELF" 2>"$ST_ERRFILE")"; RC=$?; set -e
  ERR="$(cat "$ST_ERRFILE")"
  if [ "$RC" -ne 2 ]; then fail "$name" "exit $RC != 2"
  elif ! contains "$ERR" SDD_PLANS_DIR; then fail "$name" "stderr does not name SDD_PLANS_DIR: $ERR"
  else pass "$name"; fi

  name=env-root
  set +e; OUT="$(SDD_PLANS_DIR="$ROOT1" bash "$SELF" --json 2>"$ST_ERRFILE")"; RC=$?; set -e
  ERR="$(cat "$ST_ERRFILE")"
  if [ "$RC" -ne 0 ]; then fail "$name" "exit $RC != 0: $ERR"
  elif ! chk "[m['slug'] for m in d['maps']]==['alpha','beta']"; then fail "$name" "SDD_PLANS_DIR root not scanned: $OUT"
  else pass "$name"; fi

  name=bad-threshold
  run_case --claim-days abc "$ROOT1"
  if [ "$RC" -ne 2 ]; then fail "$name" "exit $RC != 2"; else pass "$name"; fi

  # b6 two roots, one malformed map: degrade, never hide
  ROOT6A="$ST_TMP/r6a"; ROOT6B="$ST_TMP/r6b"
  mk_map "$ROOT6A/gamma" working
  mk_ticket "$ROOT6A/gamma" ticket-01-g open '[]'
  mk_map "$ROOT6B/delta" charting
  mk_ticket "$ROOT6B/delta" ticket-01-d open '[]'
  mkdir -p "$ROOT6B/broken/wayfind"; printf 'no frontmatter here\n' > "$ROOT6B/broken/wayfind/map.md"
  name=two-roots-degrade
  run_case --json "$ROOT6A" "$ROOT6B"
  if [ "$RC" -ne 0 ]; then fail "$name" "exit $RC != 0: $ERR"
  elif ! chk "[(m['root'],m['slug']) for m in d['maps']]==[('$ROOT6A','gamma'),('$ROOT6B','broken'),('$ROOT6B','delta')] \
and sorted(d['maps'][1])==['error','root','slug'] and d['maps'][1]['error'] \
and d['maps'][0]['frontier']==['ticket-01-g'] and d['maps'][2]['frontier']==['ticket-01-d']"; then
    fail "$name" "expected 3 entries with the broken one degraded: $OUT"
  else pass "$name"; fi

  # b7 read-only: no root content changes, no file appears (lock/trace included).
  # Fresh roots no earlier case ran on (a file an earlier run left behind would
  # already sit in the "before" hash), plus a git-tracked root whose ticket is
  # stat-dirty but content-clean: a refreshing `git status` rewrites .git/index.
  name=read-only
  ROOT7="$ST_TMP/r7"
  mk_map "$ROOT7/alpha" working "$LOOSE_BODY"
  mk_ticket "$ROOT7/alpha" ticket-01-first open '[]'
  mk_ticket "$ROOT7/alpha" ticket-02-second open '[ticket-01]'
  mk_map "$ROOT7/beta" charting
  mk_ticket "$ROOT7/beta" ticket-01-seed open '[]'
  ROOT7G="$ST_TMP/r7g"; want_maps=2
  if command -v git >/dev/null 2>&1; then
    mk_map "$ROOT7G/tracked" working
    mk_ticket "$ROOT7G/tracked" ticket-01-tracked open '[]'
    (
      cd "$ROOT7G"
      export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null
      git init -q . 2>/dev/null
      git add .
      git -c user.name=fixture -c user.email=fixture@example.invalid -c commit.gpgsign=false \
        -c core.hooksPath=/dev/null commit -q -m fixture
    ) >/dev/null 2>&1
    touch -d 2026-07-14 "$ROOT7G/tracked/wayfind/ticket-01-tracked.md"
    want_maps=3
  else
    mkdir -p "$ROOT7G"; printf 'skip [%s]: git unavailable, no git-tracked root\n' "$name"
  fi
  before="$(hash_dir "$ROOT7")$(hash_dir "$ROOT7G")"
  run_case --json "$ROOT7" "$ROOT7G"; r_json="$RC"; ok_nonempty=0
  chk "len(d['maps'])==$want_maps" && ok_nonempty=1
  run_case "$ROOT7" "$ROOT7G"; r_md="$RC"
  after="$(hash_dir "$ROOT7")$(hash_dir "$ROOT7G")"
  if [ "$r_json" -ne 0 ] || [ "$r_md" -ne 0 ] || [ "$ok_nonempty" -ne 1 ]; then fail "$name" "the runs did not produce a view ($r_json/$r_md/$ok_nonempty)"
  elif [ "$want_maps" -eq 3 ] && [ ! -f "$ROOT7G/.git/index" ]; then fail "$name" "the git-tracked fixture has no .git/index to guard"
  elif [ "$before" != "$after" ]; then fail "$name" "a plans root was mutated (files or .git/index)"
  else pass "$name"; fi

  if [ "$st_fail" -eq 0 ]; then
    printf '\nself-test: ALL PASS (WAYFIND_NOW=%s)\n' "$WAYFIND_NOW"
    exit 0
  fi
  printf '\nself-test: %d case(s) FAILED\n' "$st_fail" >&2
  exit 1
fi

# --- argument handling ------------------------------------------------------
JSON_OUT=0
CLAIM_DAYS=7
TICKET_DAYS=30
LOOSE_DAYS=30
ROOTS=()

need_int() { # need_int <flag> <value>
  case "${2:-}" in ''|*[!0-9]*) die "$1 needs a non-negative integer, got: ${2:-<none>}" ;; esac
}

while [ $# -gt 0 ]; do
  case "$1" in
    --json) JSON_OUT=1 ;;
    --claim-days)  need_int "$1" "${2:-}"; CLAIM_DAYS="$2"; shift ;;
    --ticket-days) need_int "$1" "${2:-}"; TICKET_DAYS="$2"; shift ;;
    --loose-days)  need_int "$1" "${2:-}"; LOOSE_DAYS="$2"; shift ;;
    -h|--help)
      printf 'usage: %s [--json] [--claim-days N] [--ticket-days N] [--loose-days N] [<plans-root>...]\n' "$PROG"
      exit 0 ;;
    -*) die "unknown option: $1 (usage: $PROG [--json] [--claim-days N] [--ticket-days N] [--loose-days N] [<plans-root>...])" ;;
    *) ROOTS+=("$1") ;;
  esac
  shift
done

if [ "${#ROOTS[@]}" -eq 0 ]; then
  [ -n "${SDD_PLANS_DIR:-}" ] || die "no plans root given and SDD_PLANS_DIR is unset"
  ROOTS=("$SDD_PLANS_DIR")
fi

command -v python3 >/dev/null 2>&1 || die "python3 is required"

for r in "${ROOTS[@]}"; do
  [ -d "$r" ] || die "plans root not found: $r"
done

# Exit 3: a mistyped root must not read as "nothing open".
shopt -s nullglob
have_map=0
for r in "${ROOTS[@]}"; do
  maps=("$r"/*/wayfind/map.md)
  if [ "${#maps[@]}" -gt 0 ]; then have_map=1; break; fi
done
shopt -u nullglob
if [ "$have_map" -eq 0 ]; then
  printf '%s: no <slug>/wayfind/map.md under: %s\n' "$PROG" "${ROOTS[*]}" >&2
  exit 3
fi

# --- view: python3 body (siblings, ages, rendering) -------------------------
read -r -d '' PY_BODY <<'PYEOF' || true
import datetime as dt
import json
import os
import re
import subprocess
import sys

SD = os.environ["WF_SCRIPT_DIR"]
CLAIM = int(os.environ["WF_CLAIM_DAYS"])
TICKET = int(os.environ["WF_TICKET_DAYS"])
LOOSE = int(os.environ["WF_LOOSE_DAYS"])
AS_JSON = os.environ["WF_JSON"] == "1"
ROOTS = sys.argv[1:]
DATE_RE = re.compile(r"\d{4}-\d{2}-\d{2}")


def parse_date(s):
    if not DATE_RE.fullmatch(s):
        return None
    try:
        return dt.date.fromisoformat(s)
    except ValueError:
        return None


now_s = os.environ.get("WAYFIND_NOW") or dt.date.today().isoformat()
NOW = parse_date(now_s)
if NOW is None:
    sys.stderr.write("wayfind-open-items.sh: invalid WAYFIND_NOW date: %s (expected YYYY-MM-DD)\n" % now_s)
    sys.exit(2)

# The siblings see the same "now" this script ages against.
SIB_ENV = dict(os.environ, WAYFIND_NOW=NOW.isoformat())
# GIT_OPTIONAL_LOCKS=0: `git status` must not refresh and rewrite .git/index
# (the view writes nothing, and a refresh can collide with a live index.lock).
GIT_ENV = {k: v for k, v in os.environ.items()
           if k not in ("GIT_DIR", "GIT_WORK_TREE", "GIT_INDEX_FILE")}
GIT_ENV["GIT_OPTIONAL_LOCKS"] = "0"


def sibling(script, arg):
    p = subprocess.run(["bash", os.path.join(SD, script), arg],
                       capture_output=True, text=True, errors="replace", env=SIB_ENV)
    return p.returncode, p.stdout, " ".join(p.stderr.split())


def idle_date(path):
    """(date, source): the last commit touching the file when it is tracked and
    unmodified, else mtime (untracked, locally modified, or not in a git tree)."""
    where = ["git", "-C", os.path.dirname(path)]
    name = os.path.basename(path)
    try:
        s = subprocess.run(where + ["status", "--porcelain", "--", name],
                           capture_output=True, text=True, errors="replace",
                           env=GIT_ENV, timeout=30)
        if s.returncode == 0 and not s.stdout.strip():
            p = subprocess.run(where + ["log", "-1", "--format=%cs", "--", name],
                               capture_output=True, text=True, errors="replace",
                               env=GIT_ENV, timeout=30)
            d = parse_date(p.stdout.strip()) if p.returncode == 0 else None
            if d is not None:
                return d, "git"
    except (OSError, subprocess.SubprocessError):
        pass
    return dt.date.fromtimestamp(os.path.getmtime(path)), "mtime"


def parse_loose(map_path):
    """Rows of the map's own '## Loose items' table -> (rows, warnings)."""
    rows, warns = [], []
    try:
        with open(map_path, encoding="utf-8") as fh:
            lines = fh.read().splitlines()
    except (OSError, UnicodeDecodeError) as e:
        return rows, ["map.md unreadable: %s" % e]
    i = 0
    if lines and lines[0].strip() == "---":
        i = 1
        while i < len(lines) and lines[i].strip() != "---":
            i += 1
        i += 1
    in_sec = fence = False
    for n in range(i, len(lines)):
        line = lines[n]
        if line.lstrip().startswith(("```", "~~~")):
            fence = not fence
            continue
        if fence:
            continue
        if re.match(r"#{1,2} ", line):
            in_sec = line.startswith("## ") and line[3:].strip().casefold() == "loose items"
            continue
        if not in_sec or not line.lstrip().startswith("|"):
            continue
        body = line.strip()
        body = body[1:] if body.startswith("|") else body
        body = body[:-1] if body.endswith("|") and not body.endswith("\\|") else body
        cells = [c.replace("\\|", "|").strip() for c in re.split(r"(?<!\\)\|", body)]
        if any(cells) and all(re.fullmatch(r":?-+:?", c) for c in cells if c):
            continue
        if [c.casefold() for c in cells[:3]] == ["item", "since", "next"]:
            continue
        if not any(cells):
            continue
        if len(cells) != 3:
            warns.append("loose row at line %d: expected 3 cells (item | since | next), got %d: %s"
                         % (n + 1, len(cells), line.strip()))
            continue
        item, since, nxt = cells
        d = parse_date(since)
        if d is None:
            warns.append("loose row at line %d has no valid since date (YYYY-MM-DD): %s" % (n + 1, item))
            continue
        age = (NOW - d).days
        rows.append({"item": item, "since": since, "next": nxt,
                     "age_days": age, "old": age > LOOSE})
    return rows, warns


maps = []
for root in ROOTS:
    rc, out, err = sibling("wayfind-status.sh", root)
    try:
        efforts = json.loads(out)["efforts"]
        if rc != 0 or not isinstance(efforts, list):
            raise ValueError("exit %d" % rc)
    except (ValueError, KeyError, TypeError):
        maps.append({"root": root, "slug": "",
                     "error": "wayfind-status.sh failed: %s" % (err or "unparseable output")})
        continue
    for e in efforts:
        slug = e.get("slug", "")
        if "error" in e:
            maps.append({"root": root, "slug": slug, "error": e["error"]})
            continue
        effort_dir = os.path.join(root, slug)
        rc, out, err = sibling("wayfind-frontier.sh", effort_dir)
        try:
            fr = json.loads(out)
            frontier, blocked, claimed, converged = fr["frontier"], fr["blocked"], fr["claimed"], fr["converged"]
            if rc != 0:
                raise ValueError("exit %d" % rc)
        except (ValueError, KeyError, TypeError):
            maps.append({"root": root, "slug": slug,
                         "error": "wayfind-frontier.sh failed: %s" % (err or "unparseable output")})
            continue
        # The open set is the frontier's: frontier + blocked + claimed (the
        # arrays overlap, so dedupe). Ticket frontmatter is never read here.
        open_names = sorted(set(frontier)
                            | {b["ticket"] for b in blocked}
                            | {c["ticket"] for c in claimed})
        warns, old_tickets = [], []
        for name in open_names:
            path = os.path.join(effort_dir, "wayfind", name + ".md")
            try:
                d, src_kind = idle_date(path)
            except OSError as ex:
                warns.append("ticket %s: cannot age (%s)" % (name, ex.strerror or ex))
                continue
            age = (NOW - d).days
            if age > TICKET:
                old_tickets.append({"ticket": name, "age_days": age, "source": src_kind})
        loose, lwarns = parse_loose(os.path.join(effort_dir, "wayfind", "map.md"))
        maps.append({
            "root": root, "slug": slug, "status": e["status"], "open": e["open"],
            "frontier": frontier, "blocked": blocked, "claimed": claimed,
            "converged": converged,
            "old_claims": [c["ticket"] for c in claimed if c["age_days"] > CLAIM],
            "old_tickets": old_tickets, "loose": loose, "warnings": warns + lwarns,
        })

result = {"roots": ROOTS,
          "thresholds": {"claim_days": CLAIM, "ticket_days": TICKET, "loose_days": LOOSE},
          "maps": maps}

sys.stdout.reconfigure(encoding="utf-8")
if AS_JSON:
    print(json.dumps(result, ensure_ascii=False))
    sys.exit(0)


def listing(items):
    return ", ".join(items) if items else "none"


o = ["# Wayfind open items", "",
     "As of %s. Old = claims over %d days, open tickets idle over %d days, loose items over %d days."
     % (NOW, CLAIM, TICKET, LOOSE)]
for m in maps:
    o += ["", "## %s (%s)" % (m["slug"] or "?", m["root"])]
    if "error" in m:
        o.append("- ERROR: %s" % m["error"])
        continue
    o.append("- %s, open %d, converged %s" % (m["status"], m["open"], "yes" if m["converged"] else "no"))
    o.append("- frontier: %s" % listing(m["frontier"]))
    o.append("- blocked: %s" % listing(
        ["%s (waiting on %s)" % (b["ticket"], ", ".join(b.get("waiting_on", []))) for b in m["blocked"]]))
    o.append("- claimed: %s" % listing(
        ["%s by %s, %dd" % (c["ticket"], c["by"], c["age_days"]) for c in m["claimed"]]))
    if m["old_claims"]:
        o.append("- OLD CLAIMS: %s" % ", ".join(m["old_claims"]))
    for t in m["old_tickets"]:
        o.append("- IDLE TICKET: %s, %dd since last change (%s)"
                 % (t["ticket"], t["age_days"], t["source"]))
    for r in m["loose"]:
        o.append("- loose%s: %s since %s, %dd; next: %s"
                 % (" (OLD)" if r["old"] else "", r["item"], r["since"], r["age_days"], r["next"]))
    for w in m["warnings"]:
        o.append("- warning: %s" % w)
print("\n".join(o))
PYEOF

WF_SCRIPT_DIR="$SCRIPT_DIR" WF_CLAIM_DAYS="$CLAIM_DAYS" WF_TICKET_DAYS="$TICKET_DAYS" \
  WF_LOOSE_DAYS="$LOOSE_DAYS" WF_JSON="$JSON_OUT" \
  python3 -c "$PY_BODY" "${ROOTS[@]}"
