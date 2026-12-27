#!/usr/bin/env bash
# goalforge-transition.sh — the single WP- and FEATURE-status write mechanism.
#
# Usage:
#   goalforge-transition.sh <path> <to> --reason "<text>" \
#       [--from <s>] [--actor <id>] [--override] \
#       [--mode human|auto|evidence|room] [--evidence <path>] \
#       [--agent <id>] [--decision-ref <ref>] [--commit <sha>] [--code-root <dir>]
#   goalforge-transition.sh --self-test
#
# <path> is either a WP dir/overview.md (frontmatter has a `plan:` key) or a
# FEATURE dir/overview.md (frontmatter has `work_packages:`/`feature:` and NO
# `plan:` key). The `plan:` key is the discriminator. WP targets validate against
# the `## Edges` table; FEATURE targets against `## Feature edges` — both in
#   references/state-machine.md.
# Feature-level `→ready` skips the WP-only goal-hash gate; `archived` is not a
# feature edge target (that terminal move lives in goalforge-archive.sh only).
# The feature `draft -> completed` edge is taken only when <feature>/spec.md is
# absent, exactly one wp-*/overview.md exists, and that sole WP is at
# `status: verified` (OQ8); the refusal names the unmet condition. The
# `## Feature edges` route column is vestigial (all `any`); a non-`any` cell is
# refused. The table path is fixed to SCRIPT_DIR/../references (no env override).
#
# Reads the overview.md current `status:` as the authoritative `from`,
# validates the `from→to` edge against the selected table
# (illegal → exit 1; a reverse edge requires `--reason`), then under a POSIX
# `flock` on `<feature-dir>/.sdd-transitions.lock`:
#   1. writes `status:` + `stage_updated:` into overview.md (atomic mktemp→mv),
#   2. appends a JSON row to `plans/<feature>/.sdd-transitions.jsonl`
#      (git-tracked, append-only) — each row carries an auto-filled attribution
#      stamp {mode,actor,session,model,provider,agent,decision_ref} sourced from
#      goalforge-attribution.sh (degrade-not-block: any failure → "unknown").
#
# `--from` is an optimistic-lock assertion: when given it must equal the on-disk
# status, else the transition is rejected (non-zero). The `.sdd-transitions.lock`
# file is gitignored, never committed.
#
# Exit: 0 transition written (or --help); 2 gate refusal — human gate,
# ready-row gate, verified gate (references/state-machine.md §Policy), --commit
# on any edge other than into implemented, and the code-root/commit-link
# refusals on the WP edge into implemented (malformed owned_files, --code-root
# not a git work tree or not holding every owned file, code WP run from the
# plans repository without --code-root, owned files split across repositories,
# unresolvable --commit, no first-parent diff inside owned_files, commit is a
# shallow-clone boundary); 1 every
# other refusal or error (illegal edge, --from mismatch, respec gate, the
# ->ready goal-hash gate, evidence gate, reader crash, usage). Callers branch on 2.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SELF="$SCRIPT_DIR/$(basename "${BASH_SOURCE[0]}")"
STATE_MACHINE="$SCRIPT_DIR/../references/state-machine.md"
VALIDATE="$SCRIPT_DIR/goalforge-validate.sh"
ATTRIB="$SCRIPT_DIR/goalforge-attribution.sh"
# The validating trace emitter (wp-14). Overridable so the zero-breakage eval
# can point at an absent path and prove an emit failure never blocks a transition.
EMIT="${GOALFORGE_TRACE_EMIT:-$SCRIPT_DIR/goalforge-trace-emit}"

usage() {
    sed -n '2,20p' "$SELF" | sed 's/^# \{0,1\}//'
}

# ── Trace-event emission (wp-14) ────────────────────────────────────
# Build one event's JSON from `key=value` pairs (empty-valued keys dropped;
# `override` coerced to a boolean) and append it through the validating emitter.
# Called ONLY after goalforge-transition.sh's flock-9 critical section releases —
# the emitter takes its OWN flock on trace-events.lock, so the two locks never
# nest (per the hardened concurrency contract). Zero-breakage: an emitter failure
# warns to stderr and never changes the transition's exit code.
_trace_event_json() {
    python3 - "$@" <<'PY'
import sys, json
argv = sys.argv[1:]
obj = {"type": argv[0]}
for kv in argv[1:]:
    k, _, v = kv.partition("=")
    if v == "":
        continue
    obj[k] = (v == "true") if k == "override" else v
print(json.dumps(obj))
PY
}

emit_trace() {
    # $1=feature_dir  $2=event_json
    printf '%s' "$2" | python3 "$EMIT" --feature-dir "$1" 2>/dev/null \
        || echo "WARN: trace emission failed" >&2
}

# ── Read the on-disk `status:` from a WP overview.md frontmatter ─────────────
read_status() {
    python3 - "$1" <<'PY'
import sys, re
path = sys.argv[1]
val = ""
started = infm = False
try:
    text = open(path, encoding="utf-8").read()
except OSError:
    print(""); sys.exit(0)
for ln in text.splitlines():
    if ln.strip() == "---":
        if not started:
            started = infm = True
            continue
        break
    if infm:
        m = re.match(r"^status:\s*(.*)$", ln)
        if m:
            val = m.group(1).strip().strip("'\"")
            break
print(val)
PY
}

# ── Read goal_approved_version from a WP overview.md frontmatter ──────────────
read_goal_approved() {
    python3 - "$1" <<'PY'
import sys, re
val = ""
started = infm = False
try:
    text = open(sys.argv[1], encoding="utf-8").read()
except OSError:
    print(""); sys.exit(0)
for ln in text.splitlines():
    if ln.strip() == "---":
        if not started:
            started = infm = True
            continue
        break
    if infm:
        m = re.match(r"^goal_approved_version:\s*(.*)$", ln)
        if m:
            val = m.group(1).strip().strip("'\"")
            break
print(val)
PY
}

# ── Read schema_version from a WP overview.md frontmatter ───────────────────
# $2 = raw keeps the value's quotes (schema_strict6 tells a quoted `#` from a
# comment by them); by default one layer of quotes is stripped.
read_schema_version() {
    python3 - "$1" "${2:-}" <<'PY'
import sys, re
val = ""
started = infm = False
try:
    text = open(sys.argv[1], encoding="utf-8").read()
except OSError:
    print(""); sys.exit(0)
for ln in text.splitlines():
    if ln.strip() == "---":
        if not started:
            started = infm = True
            continue
        break
    if infm:
        m = re.match(r"^schema_version:\s*(.*)$", ln)
        if m:
            val = m.group(1).strip()
            if sys.argv[2] != "raw":
                val = val.strip("'\"")
            break
print(val)
PY
}

# ── Is the target under the schema-6 gates? (respec, human, ready-row) ───────
# Prints 1 (strict) or 0 (exempt). The one normalisation the three gates share
# (the goal-mandatory gate reads its own value): a quoted value runs to its
# closing quote, so a `#` inside it is data; an unquoted value drops an inline
# `# comment`; then whitespace and quotes go. Only ASCII digits make an
# integer. Leading zeros are dropped; two or more significant digits are
# strict before any arithmetic, so a value past 2^63 cannot wrap; one digit
# compares in base 10 and is strict at >= 6. A present value that is not an
# integer is strict (fail closed); absent (unversioned) is exempt. RESPEC_SV
# keeps its historical name: goalforge-respec.test.sh mutates the comparison
# line below by its text.
schema_strict6() {
    local RESPEC_SV q
    RESPEC_SV="$(read_schema_version "$1" raw)"
    case "$RESPEC_SV" in
        \"*|\'*) q="${RESPEC_SV:0:1}"; RESPEC_SV="${RESPEC_SV:1}"; RESPEC_SV="${RESPEC_SV%%"$q"*}" ;;
        *)       RESPEC_SV="${RESPEC_SV%%#*}" ;;
    esac
    RESPEC_SV="$(printf '%s' "$RESPEC_SV" | tr -d " \t\"'")"
    if [[ -n "$RESPEC_SV" && "$RESPEC_SV" != *[!0123456789]* ]]; then
        RESPEC_SV="${RESPEC_SV#"${RESPEC_SV%%[!0]*}"}"
        RESPEC_SV="${RESPEC_SV:-0}"
        if (( ${#RESPEC_SV} > 1 )); then echo 1
        elif (( 10#$RESPEC_SV >= 6 )); then echo 1; else echo 0; fi
    elif [[ -n "$RESPEC_SV" ]]; then
        echo 1
    else
        echo 0
    fi
}

# ── The auto-advance predicate (references/state-machine.md §Policy) ─────────
# Prints the failing clauses of a WP's frontmatter, space-separated; empty means
# the predicate holds. Clauses: `severity` unless LOW or MEDIUM (absent or any
# other value fails closed); `human_required` unless unset (absent, empty or
# null) for both readers: the line, as goalforge-pre-commit.sh _gf_hr_is_null
# reads it, and the YAML value, as goalforge_room.py reads it (a block list is
# set, though its line is empty). Frontmatter that is no YAML, or has a top-level
# key twice, fails the clause as `human_required:unreadable-frontmatter`.
# `task_type` when either reader finds migration, or the YAML value is no text.
# Exits 0 with its verdict; a crash exits non-zero.
auto_predicate_failures() {
    python3 - "$1" "$SCRIPT_DIR" <<'PY'
import sys, re
sys.dont_write_bytecode = True
sys.path[0] = sys.argv[2]  # replaces the cwd entry
from pathlib import Path
try:
    from goalforge_room import _frontmatter
    from goalforge_validate_alignment import human_required_set
    parsed = _frontmatter(Path(sys.argv[1]))
    held = human_required_set(parsed.get("human_required"))
    unreadable = False
except Exception:
    parsed, held, unreadable = {}, False, True
task_type = parsed.get("task_type")
migration = task_type is not None and (
    not isinstance(task_type, str) or task_type.strip().lower() == "migration")
fm, started = {}, False
for ln in open(sys.argv[1], encoding="utf-8").read().splitlines():
    if ln.strip() == "---":
        if started:
            break
        started = True
        continue
    if started:
        m = re.match(r"^(severity|task_type):\s*(.*)$", ln)
        if m and m.group(1) not in fm:
            fm[m.group(1)] = re.sub(r"\s+#.*$", "", m.group(2)).strip().strip("'\"")
        m = re.match(r"^\s*human_required:\s*(.*)$", ln)
        if m and "human_required" not in fm:
            v = m.group(1).strip()
            v = re.sub(r"^['\"]", "", v)
            fm["human_required"] = re.sub(r"['\"]$", "", v).rstrip()
fail = []
if fm.get("severity") not in ("LOW", "MEDIUM"):
    fail.append("severity")
if held or fm.get("human_required", "") not in ("", "null"):
    fail.append("human_required")
elif unreadable:
    fail.append("human_required:unreadable-frontmatter")
if migration or fm.get("task_type", "").lower() == "migration":
    fail.append("task_type")
print(" ".join(fail))
PY
}

# ── Read + validate a re-harden evidence file's frontmatter (wp-02) ──────────
# The evidence-gated `ready→hardened` revert exception (state-machine.md §Policy)
# requires a typed evidence file whose frontmatter carries a non-empty `kind`
# (one of prototype-findings|execution-learning|issue), `locator`, and `summary`
# (references/templates/reharden-evidence.md). Prints {"kind","locator","summary"}
# as JSON on success; exits 1 (no output) when the file is missing/unparseable or
# any required field is absent/empty or `kind` is off-enum. A YAML inline comment
# (whitespace-then-`#`, as the template ships on the `kind` line) is stripped;
# a bare `#` with no leading space is preserved so a locator URL fragment survives
# — a deliberate departure from read_status (whose fields are machine-written,
# never commented). Validated BEFORE the flock critical section so a bad file
# leaves `status:` untouched.
read_evidence() {
    python3 - "$1" <<'PY'
import sys, re, json
try:
    text = open(sys.argv[1], encoding="utf-8").read()
except OSError:
    sys.exit(1)
lines = text.split("\n")
if not lines or lines[0].strip() != "---":
    sys.exit(1)
fm = {}
closed = False
for ln in lines[1:]:
    if ln.strip() == "---":
        closed = True
        break
    if not ln or ln[0] in " \t#":
        continue
    m = re.match(r"^([A-Za-z0-9_-]+):\s*(.*)$", ln)
    if m:
        v = re.sub(r"\s+#.*$", "", m.group(2))          # strip YAML inline comment
        fm[m.group(1)] = v.strip().strip("'\"")
if not closed:
    sys.exit(1)          # unterminated frontmatter — body key:value can never satisfy the gate
kind = fm.get("kind", "")
locator = fm.get("locator", "")
summary = fm.get("summary", "")
ENUM = {"prototype-findings", "execution-learning", "issue"}
if kind not in ENUM or not locator or not summary:
    sys.exit(1)
print(json.dumps({"kind": kind, "locator": locator, "summary": summary}))
PY
}

# ── Classify an overview.md as a WP or a FEATURE by frontmatter ──────────────
# Discriminator: a top-level `plan:` key => "wp" (points at its parent feature);
# else `work_packages:`/`feature:` => "feature"; else "error". Only top-level
# scalar keys are scanned (indented lines under `goal:` etc. are skipped), so a
# WP's `goal:` block never confuses the check.
classify_target() {
    python3 - "$1" <<'PY'
import sys, re
try:
    text = open(sys.argv[1], encoding="utf-8").read()
except OSError:
    print("error"); sys.exit(0)
lines = text.split("\n")
if not lines or lines[0].strip() != "---":
    print("error"); sys.exit(0)
keys = set()
for ln in lines[1:]:
    if ln.strip() == "---":
        break
    if not ln or ln[0] in " \t#":
        continue
    m = re.match(r"^([A-Za-z0-9_-]+):", ln)
    if m:
        keys.add(m.group(1))
if "plan" in keys:
    print("wp")
elif "work_packages" in keys or "feature" in keys:
    print("feature")
else:
    print("error")
PY
}

# ── Look up a from→to edge in state-machine.md ──────────────────────────────
# Prints "legal <reason_required> <human_gated> <route>" or "illegal" (or
# "error"). $3 selects the table section header ("Edges" for WPs, "Feature
# edges" for features) — matched exactly so the two tables never collide.
# route: the fifth cell. A four-cell `## Edges` row reads `any`; a matched
# `## Feature edges` row with fewer than five cells is an "error" (refused), so
# a malformed row never widens a route-scoped exit to every feature.
edge_lookup() {
    python3 - "$STATE_MACHINE" "$1" "$2" "$3" <<'PY'
import sys
sm, frm, to, header = sys.argv[1], sys.argv[2], sys.argv[3], sys.argv[4]
want = ("## " + header).lower()
feature_table = header.lower() == "feature edges"
try:
    text = open(sm, encoding="utf-8").read()
except OSError:
    print("error"); sys.exit(0)
in_edges = False
for ln in text.splitlines():
    s = ln.strip()
    if s.startswith("## "):
        in_edges = s.lower() == want
        continue
    if not in_edges or not s.startswith("|"):
        continue
    cells = [c.strip() for c in s.strip("|").split("|")]
    if len(cells) < 4:
        continue
    if cells[0].lower() == "from" or set("".join(cells)) <= set("-: "):
        continue
    if cells[0] == frm and cells[1] == to:
        if len(cells) >= 5 and cells[4]:
            route = cells[4]
        elif feature_table:
            print("error"); sys.exit(0)
        else:
            route = "any"
        print(f"legal {cells[2]} {cells[3]} {route}")
        sys.exit(0)
print("illegal")
PY
}

# ── The write: atomic status/stage_updated rewrite + ledger append ───────────
do_write() {
    # args: overview to today ledger wp from reason actor override commit ts
    #       session model provider agent mode decision_ref [room_ref ready_commit]
    python3 - "$@" <<'PY'
import sys, json, os, re, tempfile
(overview, to, today, ledger, wp, frm, reason,
 actor, override, commit, ts,
 session, model, provider, agent, mode, decision_ref) = sys.argv[1:18]
text = open(overview, encoding="utf-8").read()
lines = text.split("\n")
if not lines or lines[0].strip() != "---":
    sys.stderr.write("no frontmatter in %s\n" % overview); sys.exit(1)
end = None
for i in range(1, len(lines)):
    if lines[i].strip() == "---":
        end = i; break
if end is None:
    sys.stderr.write("unterminated frontmatter in %s\n" % overview); sys.exit(1)
have_status = have_stage = False
for i in range(1, end):
    if re.match(r"^status:\s*", lines[i]):
        lines[i] = "status: %s" % to; have_status = True
    elif re.match(r"^stage_updated:\s*", lines[i]):
        lines[i] = "stage_updated: %s" % today; have_stage = True
if not have_status:
    lines.insert(1, "status: %s" % to); end += 1
if not have_stage:
    lines.insert(end, "stage_updated: %s" % today)
new = "\n".join(lines)
d = os.path.dirname(os.path.abspath(overview))
fd, tmp = tempfile.mkstemp(dir=d, suffix=".tmp")
try:
    with os.fdopen(fd, "w", encoding="utf-8") as f:
        f.write(new)
    os.replace(tmp, overview)
except Exception:
    try: os.unlink(tmp)
    except OSError: pass
    raise
row = {"ts": ts, "wp": wp, "from": frm, "to": to, "reason": reason,
       "actor": actor, "override": override == "true", "commit": commit,
       "mode": mode, "session": session, "model": model,
       "provider": provider, "agent": agent, "decision_ref": decision_ref}
for key, val in zip(("room_ref", "ready_commit"), sys.argv[18:20]):
    if val:
        row[key] = val
with open(ledger, "a", encoding="utf-8") as f:
    f.write(json.dumps(row, sort_keys=False) + "\n")
PY
}

# ── A single transition (validated write under the per-feature lock) ─────────
# ── Commit link (spec Interface Contract 9; rulings R37, R61, R63, R66, R68) ─
# Runs only on the WP edge into implemented, after the respec, ready-row, human
# and verified gates. The code root is --code-root, else the git work tree of
# the current directory when EVERY owned file belongs to it, else the plans
# repository when every owned file belongs to it. Membership is decided by git,
# never by filesystem existence: a path belongs when git tracks it at the linked
# commit or its first parent, or the commit's first-parent diff touches it, or
# git tracks it at the range base (_range_base) (entries ending in / match by
# prefix). Needs git >= 2.31.
read_owned_files() {  # $1 overview.md -> one owned_files entry per line; exit 3 when malformed
    # PyYAML, split as goalforge-validate.sh splits frontmatter. Absent, null or
    # [] prints nothing; anything but a list of non-empty one-line strings (or
    # frontmatter that does not parse, or no PyYAML) exits 3: fail closed.
    python3 - "$1" 2>/dev/null <<'PY'
import sys
try:
    import yaml
    lines = open(sys.argv[1], encoding="utf-8").read().split("\n")
    if not lines or lines[0].strip() != "---":
        sys.exit(0)
    end = next((i for i in range(1, len(lines)) if lines[i].strip() == "---"), None)
    if end is None:
        sys.exit(0)
    fm = yaml.safe_load("\n".join(lines[1:end])) or {}
except SystemExit:
    raise
except Exception:
    sys.exit(3)
owned = fm.get("owned_files") if isinstance(fm, dict) else 0
if owned is None:
    sys.exit(0)
if not isinstance(owned, list) or not all(isinstance(x, str) and x.strip() and "\n" not in x for x in owned):
    sys.exit(3)
if owned:
    print("\n".join(owned))
PY
}

_fp_diff() {  # $1 root $2 sha $3.. paths -> first-parent diff names inside the paths
    local root="$1" sha="$2"; shift 2
    git -C "$root" --literal-pathspecs diff-tree --root --diff-merges=first-parent \
        --no-commit-id --name-only -r "$sha" -- "$@" 2>/dev/null
}

# Range base (wp-03 of goalforge-verified-gate-followups): the first parent of
# the oldest commit.linked commit of WP_NAME in FEATURE_DIR's trace whose repo is
# the repository of $1 and which is an ancestor of $2, so a fix commit links after
# an earlier linked commit of the same WP deleted owned files. The trace is read
# strict through goalforge-trace-read; a missing or unreadable trace, no such
# row, or a root commit prints nothing (the commit-or-parent rule alone).
_range_base() {  # $1 root $2 sha -> prints the base sha, or nothing
    local root="$1" sha="$2" repo c
    [[ -f "$FEATURE_DIR/trace-events.jsonl" ]] || return 0
    repo="$(_repo_name "$root" 2>/dev/null)" || return 0
    while IFS= read -r c; do
        [[ -n "$c" ]] || continue
        git -C "$root" merge-base --is-ancestor "$c" "$sha" >/dev/null 2>&1 || continue
        git -C "$root" rev-parse -q --verify "$c^1" 2>/dev/null || true
        return 0
    done < <(python3 - "$SCRIPT_DIR/goalforge-trace-read" "$FEATURE_DIR/trace-events.jsonl" "$WP_NAME" "$repo" 2>/dev/null <<'PY'
import sys, json, subprocess
reader, log, wp, repo = sys.argv[1:5]
p = subprocess.run([sys.executable, reader, log], capture_output=True, text=True)
if p.returncode != 0:
    sys.exit(0)
rows = [json.loads(ln) for ln in p.stdout.splitlines() if ln.strip()]
rows = [r for r in rows if r.get("type") == "commit.linked" and r.get("wp") == wp
        and r.get("repo") == repo and type(r.get("seq")) is int and isinstance(r.get("commit"), str)]
for r in sorted(rows, key=lambda r: r["seq"]):
    print(r["commit"])
PY
)
}

_holds_all() {  # $1 root $2 sha; OWNED in scope -> 0 when every owned path belongs
    local root="$1" sha="$2" p parent="" base="" based=0
    git -C "$root" rev-parse -q --verify "$sha^{commit}" >/dev/null 2>&1 || return 1
    parent="$(git -C "$root" rev-parse -q --verify "$sha^1" 2>/dev/null || true)"
    for p in "${OWNED[@]}"; do
        [[ -n "$(git -C "$root" ls-tree -r --name-only "$sha" -- "$p" 2>/dev/null)" ]] && continue
        [[ -n "$parent" && -n "$(git -C "$root" ls-tree -r --name-only "$parent" -- "$p" 2>/dev/null)" ]] && continue
        [[ -n "$(_fp_diff "$root" "$sha" "$p")" ]] && continue
        [[ "$based" == 1 ]] || { base="$(_range_base "$root" "$sha")"; based=1; }
        [[ -n "$base" && -n "$(git -C "$root" ls-tree -r --name-only "$base" -- "$p" 2>/dev/null)" ]] && continue
        return 1
    done
}

_repo_name() {  # $1 root -> basename of the main work tree (R61, R66)
    local common
    common="$(git -C "$1" rev-parse --path-format=absolute --git-common-dir)" || return 1
    if [[ "$common" == */.git ]]; then basename "$(dirname "$common")"
    else common="$(basename "$common")"; printf '%s\n' "${common%.git}"; fi
}

# Sets LINK_COMMIT (full sha, or empty) and LINK_REPO; on a refusal prints one
# stderr line naming the missing input and returns 2. Reads OVERVIEW,
# FEATURE_DIR, WP_NAME, COMMIT_ARG, CODE_ROOT_ARG.
resolve_commit_link() {
    LINK_COMMIT=""; LINK_REPO=""
    local -a OWNED=()
    local owned_out
    if ! owned_out="$(read_owned_files "$OVERVIEW")"; then
        echo "ERROR: implemented refused: owned_files in $OVERVIEW is not a list of non-empty path strings (or its frontmatter does not parse as YAML); fix owned_files" >&2; return 2
    fi
    [[ -z "$owned_out" ]] || mapfile -t OWNED <<<"$owned_out"
    local plans_root cwd_root root="" c probe sha
    plans_root="$(git -C "$FEATURE_DIR" rev-parse --show-toplevel 2>/dev/null || true)"
    if [[ -z "$COMMIT_ARG" && -z "$CODE_ROOT_ARG" ]] && [[ "${#OWNED[@]}" -eq 0 || -z "$plans_root" ]]; then
        return 0
    fi
    if [[ -n "$CODE_ROOT_ARG" ]]; then
        root="$(git -C "$CODE_ROOT_ARG" rev-parse --show-toplevel 2>/dev/null || true)"
        if [[ -z "$root" ]]; then
            echo "ERROR: implemented refused: --code-root $CODE_ROOT_ARG is not inside a git work tree" >&2; return 2
        fi
        probe="$(git -C "$root" rev-parse -q --verify "${COMMIT_ARG:-HEAD}^{commit}" 2>/dev/null || echo HEAD)"
        if ! _holds_all "$root" "$probe"; then
            echo "ERROR: implemented refused: --code-root $root does not hold every owned file of $WP_NAME (owned files split across repositories are refused); pass --code-root naming the one repository that holds them all; owned_files are relative to the git toplevel $root" >&2; return 2
        fi
    else
        cwd_root="$(git rev-parse --show-toplevel 2>/dev/null || true)"
        for c in "$cwd_root" "$plans_root"; do
            [[ -n "$c" ]] || continue
            probe="$(git -C "$c" rev-parse -q --verify "${COMMIT_ARG:-HEAD}^{commit}" 2>/dev/null || echo HEAD)"
            if _holds_all "$c" "$probe"; then root="$c"; break; fi
        done
        if [[ -z "$root" ]]; then
            echo "ERROR: implemented refused: the owned_files of $WP_NAME do not all belong to the repository of the current directory nor to the plans repository (code WP run from the plans repository, or owned files split across repositories); run from the code repository or pass --code-root <dir>; owned_files are repo-root relative (current directory toplevel: ${cwd_root:-none}; plans repository toplevel: ${plans_root:-none})" >&2; return 2
        fi
    fi
    if [[ -n "$COMMIT_ARG" ]]; then
        sha="$(git -C "$root" rev-parse -q --verify "$COMMIT_ARG^{commit}" 2>/dev/null || true)"
        if [[ -z "$sha" ]]; then
            echo "ERROR: implemented refused: --commit $COMMIT_ARG does not resolve to a commit in $(_repo_name "$root" || echo "$root")" >&2; return 2
        fi
    else
        sha="$(git -C "$root" rev-parse -q --verify 'HEAD^{commit}' 2>/dev/null || true)"
        if [[ -z "$sha" ]]; then
            echo "ERROR: implemented refused: $(_repo_name "$root" || echo "$root") has no HEAD commit; pass --commit <sha>" >&2; return 2
        fi
    fi
    local shallow
    shallow="$(git -C "$root" rev-parse --path-format=absolute --git-path shallow 2>/dev/null || true)"
    if [[ -n "$shallow" && -f "$shallow" ]] && grep -qxF "$sha" "$shallow"; then
        echo "ERROR: implemented refused: commit $sha is a shallow-clone boundary in $(_repo_name "$root" || echo "$root"): its parent is missing (shallow clone), so its first-parent diff cannot be read; run git fetch --deepen=1 (or --unshallow) and retry" >&2; return 2
    fi
    if [[ "${#OWNED[@]}" -gt 0 && -z "$(_fp_diff "$root" "$sha" "${OWNED[@]}")" ]]; then
        echo "ERROR: implemented refused: commit $sha has no first-parent diff inside the owned_files of $WP_NAME; pass --commit naming the commit that changed them" >&2; return 2
    fi
    LINK_REPO="$(_repo_name "$root")" || { echo "ERROR: implemented refused: cannot read the git common dir of $root" >&2; return 2; }
    LINK_COMMIT="$sha"
}

transition() {
    local WP_PATH="$1" TO="$2"
    local WP_DIR OVERVIEW FEATURE_DIR FROM KIND SECTION

    if [[ -d "$WP_PATH" ]]; then
        WP_DIR="$(cd "$WP_PATH" && pwd)"; OVERVIEW="$WP_DIR/overview.md"
    elif [[ -f "$WP_PATH" ]]; then
        OVERVIEW="$(cd "$(dirname "$WP_PATH")" && pwd)/$(basename "$WP_PATH")"
        WP_DIR="$(dirname "$OVERVIEW")"
    else
        echo "ERROR: path not found: $WP_PATH" >&2; return 1
    fi
    [[ -f "$OVERVIEW" ]] || { echo "ERROR: overview.md not found: $OVERVIEW" >&2; return 1; }

    # A WP's ledger/lock/stamp/rollup all live at its parent feature dir; a
    # FEATURE is its own feature dir (the target itself). Route by frontmatter.
    KIND="$(classify_target "$OVERVIEW")"
    case "$KIND" in
        wp)      FEATURE_DIR="$(dirname "$WP_DIR")"; SECTION="Edges" ;;
        feature) FEATURE_DIR="$WP_DIR";              SECTION="Feature edges" ;;
        *)       echo "ERROR: cannot classify $OVERVIEW as a WP or feature (no plan:/work_packages:/feature: key)" >&2; return 1 ;;
    esac

    FROM="$(read_status "$OVERVIEW")"
    if [[ -z "$FROM" ]]; then
        echo "ERROR: could not read current status: from $OVERVIEW" >&2; return 1
    fi
    if [[ -n "$FROM_ASSERT" && "$FROM_ASSERT" != "$FROM" ]]; then
        echo "ERROR: --from $FROM_ASSERT does not match on-disk status $FROM (optimistic-lock reject)" >&2
        return 1
    fi

    local RES VERDICT RR HG ROUTE
    RES="$(edge_lookup "$FROM" "$TO" "$SECTION")"
    read -r VERDICT RR HG ROUTE <<<"$RES"
    if [[ "$VERDICT" == "error" ]]; then
        echo "ERROR: edge_lookup error for $FROM -> $TO (state-machine.md $SECTION unreadable, or the row has fewer than five cells); refused" >&2; return 1
    fi
    if [[ "$VERDICT" != "legal" ]]; then
        echo "ERROR: illegal transition $FROM -> $TO (not in state-machine.md $SECTION)" >&2; return 1
    fi
    # The route column is vestigial (every Feature edges row reads `any`,
    # `route:` is retired); a scoped cell is a stale table, refused fail-closed.
    if [[ "$ROUTE" != "any" ]]; then
        echo "ERROR: $FROM -> $TO row carries route '$ROUTE'; route-scoped Feature edges rows are retired (refused, status unchanged)" >&2; return 1
    fi
    # ── feature draft -> completed: three-condition guard (H3, OQ8) ──────────
    # Legal only with no spec.md, exactly one wp-*/overview.md, and that sole WP
    # at `status: verified` — the fast path's shape, which cannot get there
    # without clearing harden and verify, so no spec-approval gate is skipped.
    if [[ "$KIND" == "feature" && "$FROM" == "draft" && "$TO" == "completed" ]]; then
        if [[ -e "$FEATURE_DIR/spec.md" ]]; then
            echo "ERROR: draft -> completed requires no spec.md, but $FEATURE_DIR/spec.md exists; a specced feature passes spec -> ready (refused, status unchanged)" >&2; return 1
        fi
        local -a SOLE_WPS=()
        local wpov
        for wpov in "$FEATURE_DIR"/wp-*/overview.md; do
            [[ -f "$wpov" ]] && SOLE_WPS+=("$wpov")
        done
        if [[ "${#SOLE_WPS[@]}" -ne 1 ]]; then
            echo "ERROR: draft -> completed requires exactly one wp-*/overview.md, but $FEATURE_DIR has ${#SOLE_WPS[@]} (refused, status unchanged)" >&2; return 1
        fi
        local SOLE_ST
        SOLE_ST="$(read_status "${SOLE_WPS[0]}")"
        if [[ "$SOLE_ST" != "verified" ]]; then
            echo "ERROR: draft -> completed requires its sole WP at status: verified, but ${SOLE_WPS[0]} is at status: '${SOLE_ST:-<none>}' (refused, status unchanged)" >&2; return 1
        fi
    fi
    if [[ "$RR" == "yes" && -z "$REASON" ]]; then
        echo "ERROR: reverse transition $FROM -> $TO requires --reason" >&2; return 1
    fi

    # ── Room gate (references/state-machine.md §Policy; spec C3) ─────────────
    # --mode room is legal only on WP hardened -> ready at schema_version >= 6;
    # goalforge_room.py decides the rest (approved alignment, room.covers, the
    # exclusions) and prints room_ref on a pass. --override never lifts it.
    # Outside the human-gate branch below, before any write. Refusal: exit 2.
    local ROOM_REF=""
    if [[ "$MODE" == "room" ]]; then
        if [[ "$KIND" != "wp" || "$FROM" != "hardened" || "$TO" != "ready" ]]; then
            echo "room refused: edge: $KIND $FROM -> $TO; --mode room moves only WP hardened -> ready" >&2; return 2
        fi
        if [[ "$(schema_strict6 "$OVERVIEW")" != 1 ]]; then
            echo "room refused: schema: $(basename "$WP_DIR") is below schema_version 6" >&2; return 2
        fi
        ROOM_REF="$(python3 "$SCRIPT_DIR/goalforge_room.py" "$OVERVIEW" "$FEATURE_DIR")" || return 2
        [[ "$ROOM_REF" == alignment.md@* ]] || { echo "room refused: room predicate gave no room_ref" >&2; return 2; }
    fi

    # ── Human gate (references/state-machine.md §Policy) ─────────────────────
    # At schema_version >= 6 an edge whose row carries `human_gated: yes` (WP
    # hardened -> ready, feature spec -> ready), and WP spec -> ready, which the
    # table leaves ungated, pass only with --mode human. On the two WP edges
    # --mode auto also passes when this script finds the auto-advance predicate
    # true. --override changes nothing here. Runs before the evidence, hash and
    # findings.md steps, so a refusal leaves no trace. Refusal: exit 2.
    local HG_GATED=0 HG_AUTO=0 PRED_FAIL
    [[ "$HG" == "yes" ]] && HG_GATED=1
    if [[ "$KIND" == "wp" && "$TO" == "ready" && ( "$FROM" == "hardened" || "$FROM" == "spec" ) ]]; then
        HG_GATED=1; HG_AUTO=1
    fi
    if [[ "$HG_GATED" == 1 && "$MODE" != "human" && "$MODE" != "room" && "$(schema_strict6 "$OVERVIEW")" == 1 ]]; then
        if [[ "$HG_AUTO" == 1 && "$MODE" == "auto" ]]; then
            PRED_FAIL="$(auto_predicate_failures "$OVERVIEW")" \
                || { echo "ERROR: auto-advance predicate reader failed on $OVERVIEW; refused" >&2; return 1; }
            if [[ -n "$PRED_FAIL" ]]; then
                echo "human gate refused: $(basename "$WP_DIR") $FROM -> $TO --mode auto: the auto-advance predicate fails on ${PRED_FAIL// /, }; pass --mode human (references/state-machine.md §Policy)" >&2
                return 2
            fi
        else
            echo "human gate refused: $(basename "$WP_DIR") $FROM -> $TO is human-gated at schema_version >= 6 and --mode $MODE does not pass it; pass --mode human (references/state-machine.md §Policy)" >&2
            return 2
        fi
    fi
    # ── Open stuck (references/state-machine.md §Policy) ─────────────────────
    # The -> ready row of these two edges closes a stuck come-back, so a WP with
    # an open one takes them only by --mode human, which is the human's answer.
    # At every schema_version; --override changes nothing here. Any exit of
    # goalforge-stuck.sh --open but 0 refuses, before any write. Refusal: exit 2.
    if [[ "$HG_AUTO" == 1 && ( "$MODE" == "room" || "$MODE" == "auto" ) ]]; then
        local OPEN_RC=0 OPEN_REF OPEN_PRE="room refused:"
        [[ "$MODE" == "room" ]] || OPEN_PRE="human gate refused: $(basename "$WP_DIR") $FROM -> $TO --mode auto:"
        OPEN_REF="$(bash "$SCRIPT_DIR/goalforge-stuck.sh" --open "$WP_DIR" 2>&1)" || OPEN_RC=$?
        if [[ "$OPEN_RC" == 3 ]]; then
            echo "$OPEN_PRE open stuck: $OPEN_REF; record the human's answer first (references/come-backs.md, How to come back)" >&2; return 2
        elif [[ "$OPEN_RC" != 0 ]]; then
            echo "$OPEN_PRE open stuck: cannot tell (goalforge-stuck.sh --open exit $OPEN_RC): ${OPEN_REF//$'\n'/; }" >&2; return 2
        fi
    fi
    # --override on the edge to verified skips the verified gate's trace read,
    # so at schema_version >= 6 it is a human decision too (R40): any --mode
    # but human is refused, here, before any write. Exit 2.
    if [[ "$KIND" == "wp" && "$TO" == "verified" && "$OVERRIDE" == "true" && "$MODE" != "human" && "$(schema_strict6 "$OVERVIEW")" == 1 ]]; then
        echo "human gate refused: $(basename "$WP_DIR") $FROM -> verified --override is a human decision at schema_version >= 6; pass --mode human (references/state-machine.md §Policy)" >&2
        return 2
    fi

    # ── ready→hardened evidence-gated revert exception (wp-02) ────────────────
    # This one reverse edge — re-opening a `ready` WP to `hardened` to re-develop
    # its goals — is NOT a bare FREE-REVERSE: `--reason` alone (which satisfies
    # reason_required:yes for every other reverse edge) is REFUSED here. Legality
    # additionally requires `--mode evidence` plus a validated `--evidence <file>`
    # whose frontmatter carries non-empty kind/locator/summary (state-machine.md
    # §Policy — Evidence-gated revert exception; references/templates/reharden-
    # evidence.md). Validated BEFORE the flock critical section: on any failure
    # exit non-zero with a clear message and leave `status:` untouched. The
    # extracted kind/locator/summary mirror into the reharden.proposed/accepted
    # trace payloads emitted after the lock releases. `hardened→ready` re-promotion
    # keeps its human gate — this adds NO new autonomous edge.
    local EV_KIND="" EV_LOCATOR="" EV_SUMMARY=""
    if [[ "$FROM" == "ready" && "$TO" == "hardened" ]]; then
        if [[ "$MODE" != "evidence" ]]; then
            echo "ERROR: $FROM -> $TO revert requires --mode evidence plus --evidence <file> — a bare --reason is refused on this edge (evidence-gated revert exception; see state-machine.md §Policy)" >&2
            return 1
        fi
        if [[ -z "$EVIDENCE" ]]; then
            echo "ERROR: --mode evidence requires --evidence <path> to a re-harden evidence file (see references/templates/reharden-evidence.md)" >&2
            return 1
        fi
        if [[ ! -f "$EVIDENCE" ]]; then
            echo "ERROR: re-harden evidence file not found: $EVIDENCE" >&2
            return 1
        fi
        local EV_JSON
        EV_JSON="$(read_evidence "$EVIDENCE")" || {
            echo "ERROR: re-harden evidence frontmatter must carry non-empty kind (prototype-findings|execution-learning|issue), locator, and summary: $EVIDENCE" >&2
            return 1
        }
        EV_KIND="$(   printf '%s' "$EV_JSON" | jq -r '.kind    // ""' 2>/dev/null || true)"
        EV_LOCATOR="$(printf '%s' "$EV_JSON" | jq -r '.locator // ""' 2>/dev/null || true)"
        EV_SUMMARY="$(printf '%s' "$EV_JSON" | jq -r '.summary // ""' 2>/dev/null || true)"
    fi

    # ── →ready hash gate (Gap 1) — WP-only (feature has no goal: block) ──────
    # A WP WITH a goal: block may reach `ready` only when goal_approved_version is
    # present AND equal to the recomputed goal-block hash. Covers BOTH ready doors
    # (human approval + signal-scoped --mode auto) since both go through here.
    # Fail-CLOSED: goalforge-goal-hash exit 3 = no goal block ⇒ nothing to hash, a
    # stamp-less WP is outside Gap 1's scope (bounded exemption; skip). Any OTHER
    # non-zero (IO/usage error on a WP that HAS a block) REFUSES — never a silent
    # skip, which would let an unapproved WP reach ready.
    if [[ "$KIND" == "wp" && "$TO" == "ready" ]]; then
        local GOAL_HASH_SH="$SCRIPT_DIR/goalforge-goal-hash.sh"
        local RECOMPUTED GH_RC APPROVED
        set +e; RECOMPUTED="$(bash "$GOAL_HASH_SH" "$OVERVIEW" 2>/dev/null)"; GH_RC=$?; set -e
        if [[ "$GH_RC" -eq 3 ]]; then
            # no goal: block — bounded exemption, but ONLY when there is also no
            # stamp: a goal-less WP carrying a stray stamp can't be validated against
            # any hash, so refuse it rather than let it pass unchecked.
            #
            # schema_version>=5 goal-mandatory rule (mirrors goalforge-validate.sh's
            # check_goal_mandatory): under that marker a goal-less WP is not
            # exempt — goalforge-validate would fatally reject it at ready/executing/
            # verified anyway, so refuse the transition here instead of letting
            # it land and immediately fail validation. Absent marker (schema_version
            # <5 or no marker) leaves the bounded exemption byte-identical.
            # Pure-bash validation (no python3 interpolation of a
            # frontmatter-derived value into a python literal — that was an
            # injection/breakage risk on a crafted schema_version). A
            # non-numeric value fails the regex and is treated as the legacy
            # exemption path, mirroring goalforge-validate.sh's check_goal_mandatory:
            # it warns and skips the check on ValueError (not this check's
            # concern) rather than fatally rejecting — same effective outcome
            # (no goal required) as sv_num < 5.
            local SCHEMA_VER
            SCHEMA_VER="$(read_schema_version "$OVERVIEW")"
            if [[ -n "$SCHEMA_VER" ]] && [[ "$SCHEMA_VER" =~ ^[0-9]+$ ]] && (( SCHEMA_VER >= 5 )); then
                echo "ready refused: schema_version >= 5 requires a goal: block (goal-mandatory rule; see goalforge-validate.sh check_goal_mandatory) — none present on $(basename "$WP_DIR")" >&2
                return 1
            fi
            APPROVED="$(read_goal_approved "$OVERVIEW")"
            if [[ -n "$APPROVED" && "$APPROVED" != "null" ]]; then
                echo "ready refused: goal_approved_version missing or != recomputed hash (run goalforge-goal-hash.sh --record $WP_DIR)" >&2
                return 1
            fi
        elif [[ "$GH_RC" -ne 0 ]]; then
            echo "ready refused: goal_approved_version missing or != recomputed hash (run goalforge-goal-hash.sh --record $WP_DIR)" >&2
            return 1
        else
            APPROVED="$(read_goal_approved "$OVERVIEW")"
            if [[ -z "$APPROVED" || "$APPROVED" == "null" || "$APPROVED" != "$RECOMPUTED" ]]; then
                # L0-6: an untouched pre-2026-09-09 whole-block stamp gets the
                # proof-gated restamp, never a fresh --record over it.
                if [[ -n "$APPROVED" && "$APPROVED" != "null" ]] \
                        && [[ "$(bash "$GOAL_HASH_SH" --matches "$OVERVIEW" "$APPROVED" 2>/dev/null)" == "legacy" ]]; then
                    echo "ready refused: goal_approved_version is a legacy (pre-2026-09-09) whole-block stamp (run goalforge-goal-hash.sh --restamp-legacy $WP_DIR)" >&2
                    return 1
                fi
                echo "ready refused: goal_approved_version missing or != recomputed hash (run goalforge-goal-hash.sh --record $WP_DIR)" >&2
                return 1
            fi
        fi
    fi

    # ── ready_commit (spec C2): every -> ready row records the code root's HEAD
    # when --code-root names a git work tree; anything else refuses here.
    local READY_COMMIT=""
    if [[ "$TO" == "ready" && -n "$CODE_ROOT_ARG" ]]; then
        [[ "$(git -C "$CODE_ROOT_ARG" rev-parse --is-inside-work-tree 2>/dev/null)" == true ]] \
            && READY_COMMIT="$(git -C "$CODE_ROOT_ARG" rev-parse HEAD 2>/dev/null)" || READY_COMMIT=""
        if [[ ! "$READY_COMMIT" =~ ^[0-9a-f]{40,64}$ ]]; then
            echo "ERROR: ready refused: --code-root $CODE_ROOT_ARG is not a git work tree with a HEAD commit" >&2; return 2
        fi
    fi

    # ── →ready findings.md backstop — WP-only ────────────────────────────────
    # goalforge-harden creates findings.md only on the interview-resolution path;
    # a clean WP with ZERO open questions skipped it entirely, and goalforge-verify
    # then REFUSED on the missing file (wayfind 2026-07-16: 3/3 WPs). The transition
    # is the one choke point both ready doors (human + signal-scoped auto) pass
    # through, so ensure the file deterministically here. CREATE (idempotent,
    # never overwrite), don't refuse — absence is mechanically fixable and a
    # refusal would stall unattended chains on a formality.
    if [[ "$KIND" == "wp" && "$TO" == "ready" && ! -f "$WP_DIR/findings.md" ]]; then
        local FTPL="$SCRIPT_DIR/../references/templates/findings.md"
        local WPID FEAT_NAME
        WPID="$(basename "$WP_DIR")"
        FEAT_NAME="$(basename "$FEATURE_DIR")"
        if [[ -f "$FTPL" ]]; then
            sed -e "s|<wp-id>|$WPID|g" -e "s|<feature>|$FEAT_NAME|g" \
                -e "s|<human title> — findings|$WPID — findings|" \
                -e "s|YYYY-MM-DD|$(date +%F)|g" "$FTPL" > "$WP_DIR/findings.md"
        else
            printf -- '---\nname: %s-findings\nplan: %s\nwp: %s\ncreated: %s\n---\n\n## Decisions\n\n## Discoveries\n\n## Regressions\n' \
                "$WPID" "$FEAT_NAME" "$WPID" "$(date +%F)" > "$WP_DIR/findings.md"
        fi
        printf '\n<!-- auto-created by goalforge-transition.sh at %s->ready: WP hardened with zero recorded resolutions -->\n' "$FROM" >> "$WP_DIR/findings.md"
        echo "note: findings.md was missing — created from template (harden recorded no resolutions)" >&2
    fi

    local LOCKFILE="$FEATURE_DIR/.sdd-transitions.lock"
    local LEDGER="$FEATURE_DIR/.sdd-transitions.jsonl"
    local TODAY TS COMMIT WP_NAME
    TODAY="$(date +%F)"
    COMMIT=""  # set only on the WP edge into implemented (resolve_commit_link)
    WP_NAME="$(basename "$WP_DIR")"

    # ── Attribution stamp (auto-filled; degrade-not-block) ───────────────────
    # Reuse goalforge-attribution.sh (→ handoff-env.sh) for session/model/provider and
    # the mode-normalized actor. Any failure resolves to "unknown"; never blocks.
    local SESSION="unknown" MODEL="unknown" PROVIDER="unknown" ATTR_JSON
    ATTR_JSON="$(bash "$ATTRIB" --json --mode "$MODE" --actor "$ACTOR" --agent "$AGENT" 2>/dev/null || true)"
    if [[ -n "$ATTR_JSON" ]]; then
        SESSION="$( printf '%s' "$ATTR_JSON" | jq -r '.session  // "unknown"' 2>/dev/null || echo unknown)"
        MODEL="$(   printf '%s' "$ATTR_JSON" | jq -r '.model    // "unknown"' 2>/dev/null || echo unknown)"
        PROVIDER="$(printf '%s' "$ATTR_JSON" | jq -r '.provider // "unknown"' 2>/dev/null || echo unknown)"
        ACTOR="$(   printf '%s' "$ATTR_JSON" | jq -r '.actor    // empty'     2>/dev/null || true)"
    fi
    [[ -z "$ACTOR" ]] && ACTOR="auto"

    # Critical section: write → ledger, serialized per feature. (T6/C6: the
    # rollup call this section used to make here is retired — goalforge-rollup.sh
    # writes nothing, so calling it here discarded its only output. wp-01 round
    # 2, gate B new finding.)
    exec 9>"$LOCKFILE"
    flock 9
    # Re-read FROM and evaluate the respec reharden gate inside the lock: the
    # apply writes its reharden file under this same lock, so neither decision
    # can go stale before the write (wp-10 L1-l7).
    local FROM_NOW STALE_EV
    FROM_NOW="$(read_status "$OVERVIEW")"
    if [[ "$FROM_NOW" != "$FROM" ]]; then
        flock -u 9; exec 9>&-
        echo "ERROR: status of $OVERVIEW changed from $FROM to ${FROM_NOW:-<none>} before the write; refused" >&2; return 1
    fi
    # The respec and ready-row gates read the target's schema once, under the
    # lock, through schema_strict6. Unversioned and schema < 6 are exempt from
    # the ready-row gate and keep the respec gate's weak rule.
    local RESPEC_STRICT
    RESPEC_STRICT="$(schema_strict6 "$OVERVIEW")"
    # ── respec reharden gate (wp-10 H1-r2, M1-l7, H1-l8; L0-1) ───────────────
    # A WP moves to executing|implemented|verified only when a `-> ready` ledger
    # row has ts strictly greater than the MAXIMUM since_ready_ts: (the last
    # `-> ready` ts the apply read under this lock; `none` = no row then) over
    # EVERY reharden/*-respec-* file. Recorded values only, never mtime or name
    # order. Any file without a parseable since_ready_ts: refuses (fail-closed).
    # At schema_version >= 6 the gate runs for every FROM and only a
    # `from: hardened` row counts, so the spec -> ready and hardened -> spec
    # shortcuts do not clear it; below 6 it stays FROM = ready, any row (A2).
    if [[ "$KIND" == "wp" && ( "$RESPEC_STRICT" == 1 || "$FROM" == "ready" ) && "$TO" =~ ^(executing|implemented|verified)$ ]]; then
        STALE_EV="$(python3 - "$WP_DIR" "$LEDGER" "$RESPEC_STRICT" <<'PY'
import sys, json, os, glob, re
from datetime import datetime
wp_dir, ledger, strict = sys.argv[1], sys.argv[2], sys.argv[3] == "1"
def ts(v):
    try:
        return datetime.strptime(v, "%Y-%m-%dT%H:%M:%SZ")
    except (TypeError, ValueError):
        return None
def ready_rows():  # [(parsed ts, raw ts, from)] of this WP's `-> ready` ledger rows
    rows = []
    if os.path.isfile(ledger):
        for ln in open(ledger, encoding="utf-8"):
            try:
                row = json.loads(ln)
            except ValueError:
                continue
            if not isinstance(row, dict) or row.get("wp") != os.path.basename(wp_dir) or row.get("to") != "ready":
                continue
            t = ts(row.get("ts"))
            if t is not None:
                rows.append((t, row["ts"], row.get("from")))
    return rows
since, last = None, None
for ev in sorted(glob.glob(os.path.join(wp_dir, "reharden", "*-respec-*"))):
    fm = open(ev, encoding="utf-8").read().split("\n---", 1)[0]
    m = re.search(r"^since_ready_ts:\s*['\"]?([^'\"\s]+)", fm, re.M) if fm.startswith("---") else None
    t = ts(m.group(1)) if m else None
    if t is None and not (m and m.group(1) == "none"):
        # L1-l9: name a value the human can record — the latest -> ready ts, or none
        latest = max(ready_rows(), default=(None, ""))[1]
        if latest:
            sys.exit(print("%s carries no parseable since_ready_ts: (fail-closed); record in it since_ready_ts: %s, the ts of the WP's latest -> ready ledger row" % (ev, latest)))
        sys.exit(print("%s carries no parseable since_ready_ts: (fail-closed); the WP's ledger holds no -> ready row, so record in it since_ready_ts: none" % ev))
    if last is None or (t is not None and (since is None or t > since)):
        since, last = t, ev
if last is None:
    sys.exit(0)
for t, _, frm in ready_rows():
    if strict and frm != "hardened": continue
    if t is not None and (since is None or t > since):
        sys.exit(0)
print("%s has no %s-> ready ledger row after the max since_ready_ts: %s; next step for %s: harden re-entry (references/respec.md §Re-entry), then hardened -> ready"
      % (last, "hardened " if strict else "", since.strftime("%Y-%m-%dT%H:%M:%SZ") if since else "none", wp_dir))
PY
)" || { flock -u 9; exec 9>&-; echo "ERROR: respec reharden check failed for $WP_DIR; refused" >&2; return 1; }
        if [[ -n "$STALE_EV" ]]; then
            flock -u 9; exec 9>&-
            echo "ERROR: $FROM -> $TO refused: $STALE_EV" >&2; return 1
        fi
    fi
    # ── ready-row gate (references/state-machine.md §Policy) ─────────────────
    # At schema_version >= 6 a WP moves to executing|implemented|verified, from
    # any FROM, only when its ledger holds a `-> ready` row later in the file
    # than its latest move into spec or hardened; with no such move, any ready
    # row will do. Ledger order, not ts: ts has one-second resolution, so two
    # rows can share it. A missing ledger or no ready row refuses (fail closed);
    # an unparseable line is skipped. --override does not lift it. Refusal:
    # exit 2; a reader crash: exit 1. After the respec gate, whose refusal names
    # harden re-entry, which also clears this gate.
    local NO_READY_ROW
    if [[ "$KIND" == "wp" && "$RESPEC_STRICT" == 1 && "$TO" =~ ^(executing|implemented|verified)$ ]]; then
        NO_READY_ROW="$(python3 - "$LEDGER" "$WP_NAME" <<'PY'
import sys, json, os
ledger, wp = sys.argv[1], sys.argv[2]
pre, ready = None, []  # (ledger line index, ts) of this WP's rows
if os.path.isfile(ledger):
    for i, ln in enumerate(open(ledger, encoding="utf-8")):
        try:
            row = json.loads(ln)
        except ValueError:
            continue
        if not isinstance(row, dict) or row.get("wp") != wp:
            continue
        if row.get("to") in ("spec", "hardened"):
            pre = (i, str(row.get("ts", "")))
        elif row.get("to") == "ready":
            ready.append((i, str(row.get("ts", ""))))
print("" if any(pre is None or r[0] > pre[0] for r in ready) else "refuse")
PY
)" || { flock -u 9; exec 9>&-; echo "ERROR: ready-row check failed for $WP_DIR; refused" >&2; return 1; }
        if [[ -n "$NO_READY_ROW" ]]; then
            flock -u 9; exec 9>&-
            echo "$TO refused: $WP_NAME has no -> ready ledger row after its latest move into spec or hardened (harden it, then hardened -> ready --mode human)" >&2
            return 2
        fi
    fi
    # ── verified gate (references/state-machine.md §Policy; rows per
    # references/trace-events.md) ─────────────────────────────────────────────
    # At schema_version >= 6 a WP moves to verified only when its newest
    # wp.status_changed row by seq goes -> implemented, its on-disk status is
    # implemented (a lost emit otherwise fails open), and, after that row, the
    # newest gate.result row of each of gate A, B and C for this WP has result
    # pass. gate.disabled rows and gate-a/b/c spellings do not count. A missing
    # or empty trace has no implemented row. The trace is read strict through
    # goalforge-trace-read (no lock of its own, so no nesting with flock 9).
    # --override (--mode human only, see the human gate) skips the read; the
    # ledger row records override: true. Refusal: exit 2. A refused read or a
    # non-integer seq: exit 1, naming the offending line and its repair.
    local NO_GATE_ROW
    if [[ "$KIND" == "wp" && "$RESPEC_STRICT" == 1 && "$TO" == "verified" && "$OVERRIDE" != "true" ]]; then
        NO_GATE_ROW="$(python3 - "$SCRIPT_DIR/goalforge-trace-read" "$FEATURE_DIR/trace-events.jsonl" "$WP_NAME" "$FROM" <<'PY'
import sys, json, os, runpy, subprocess
reader, log, wp, frm = sys.argv[1], sys.argv[2], sys.argv[3], sys.argv[4]

def corrupt(msg, bad):
    """Exit 1 with msg, the first line for which bad(line, is_last) holds, and its repair (C6)."""
    path = os.path.abspath(log)
    lines = open(log, encoding="utf-8", errors="replace").read().split("\n")
    if lines and lines[-1] == "":
        lines.pop()
    for i, ln in enumerate(lines):
        if ln.strip() and bad(ln, i == len(lines) - 1):
            msg += "; offending line %d: %s" % (i, ln)
            msg += "; repair: correct or delete the row named above in %s (line index counts from 0), then re-run this transition" % path
            break
    else:
        msg += "; offending line: not located; repair: inspect %s" % path
    print(msg)
    sys.exit(1)

def parsed(ln):
    try:
        return True, json.loads(ln)
    except ValueError:
        return False, None

def unreadable(ln, last):
    # The reader's strict checks in its order: interior JSON parse, a JSON
    # object, a known schema_version, the v1 envelope fields.
    ok, o = parsed(ln)
    if not ok:
        return not last
    return (not isinstance(o, dict) or o.get("schema_version") not in known
            or any(k not in o for k in ("seq", "type", "schema_version")))

def own_bad_seq(ln, last):
    ok, o = parsed(ln)
    return ok and isinstance(o, dict) and o.get("wp") == wp and type(o.get("seq")) is not int

rows = []
if os.path.isfile(log):
    p = subprocess.run([sys.executable, reader, log], capture_output=True, text=True)
    if p.returncode != 0:
        known = runpy.run_path(reader)["KNOWN_SCHEMA_VERSIONS"]
        corrupt(p.stderr.strip() or "goalforge-trace-read exit %d" % p.returncode, unreadable)
    rows = [json.loads(ln) for ln in p.stdout.splitlines() if ln.strip()]
rows = [r for r in rows if r.get("wp") == wp]
bad = [r for r in rows if type(r.get("seq")) is not int]
if bad:
    corrupt("trace row has a non-integer seq: %s" % json.dumps(bad[0]), own_bad_seq)
moves = [r for r in rows if r.get("type") == "wp.status_changed"]
impl = [r for r in moves if r.get("to") == "implemented"]
if not impl or max(moves, key=lambda r: r["seq"]).get("to") != "implemented":
    sys.exit(print("%s has no implemented transition" % wp))
if frm != "implemented":
    sys.exit(print("%s is at status %s but its newest trace row goes -> implemented"
                   " (a transition emit was lost; run the missing transition or --override)" % (wp, frm)))
anchor = max(impl, key=lambda r: r["seq"])
passed = {r.get("gate") for r in rows
          if r.get("type") == "gate.result" and r.get("result") == "pass" and r["seq"] > anchor["seq"]}
newest = {}
for r in sorted(rows, key=lambda r: r["seq"]):
    if r.get("type") == "gate.result" and r["seq"] > anchor["seq"]:
        newest[r.get("gate")] = r.get("result")
for g in ("A", "B", "C"):
    if g not in passed:
        sys.exit(print("gate %s has no pass row since implemented (run gate %s or --override)" % (g, g)))
    if newest[g] != "pass":
        sys.exit(print("gate %s newest result since implemented is %s, not pass (run gate %s or --override)"
                       % (g, newest[g], g)))
PY
)" || { flock -u 9; exec 9>&-; echo "ERROR: verified check failed for $WP_DIR: $NO_GATE_ROW; refused" >&2; return 1; }
        if [[ -n "$NO_GATE_ROW" ]]; then
            flock -u 9; exec 9>&-
            echo "verified refused: $NO_GATE_ROW" >&2
            return 2
        fi
    fi
    # ── commit link: only on the WP edge into implemented, after every gate ──
    local LINK_COMMIT="" LINK_REPO="" LINK_RC=0
    if [[ "$KIND" == "wp" && "$TO" == "implemented" ]]; then
        resolve_commit_link || LINK_RC=$?
        if [[ "$LINK_RC" -ne 0 ]]; then flock -u 9; exec 9>&-; return "$LINK_RC"; fi
        COMMIT="$LINK_COMMIT"
    elif [[ -n "$COMMIT_ARG" ]]; then
        flock -u 9; exec 9>&-
        echo "ERROR: --commit is accepted only on the edge into implemented; refused on $FROM -> $TO" >&2
        return 2
    fi
    TS="$(date -u +%Y-%m-%dT%H:%M:%SZ)"  # inside the lock: ts order == ledger order (L1-l8)
    do_write "$OVERVIEW" "$TO" "$TODAY" "$LEDGER" "$WP_NAME" "$FROM" \
             "$REASON" "$ACTOR" "$OVERRIDE" "$COMMIT" "$TS" \
             "$SESSION" "$MODEL" "$PROVIDER" "$AGENT" "$MODE" "$DECISION_REF" \
             "$ROOM_REF" "$READY_COMMIT"
    flock -u 9
    exec 9>&-

    # ── Trace-event emission — OUTSIDE the flock-9 critical section (wp-14). The
    #    emitter takes its OWN lock on trace-events.lock; the two locks never nest.
    #    Reuses the attribution vars computed above; every emit passes the resolved
    #    $FEATURE_DIR (never a PLANS_ROOT guess). task.status_changed is NOT emitted
    #    here (schema-only this lap, D-OQ1). Guarded: emission never blocks. ──
    local ETYPE="wp.status_changed"
    [[ "$KIND" == "feature" ]] && ETYPE="feature.status_changed"
    emit_trace "$FEATURE_DIR" "$(_trace_event_json "$ETYPE" \
        "wp=$WP_NAME" "from=$FROM" "to=$TO" "reason=$REASON" "commit=$COMMIT" \
        "actor=$ACTOR" "mode=$MODE" "override=$OVERRIDE" "session=$SESSION" \
        "model=$MODEL" "provider=$PROVIDER" "agent=$AGENT" "decision_ref=$DECISION_REF")"
    if [[ -n "$COMMIT" ]]; then
        emit_trace "$FEATURE_DIR" "$(_trace_event_json commit.linked \
            "wp=$WP_NAME" "commit=$COMMIT" "repo=$LINK_REPO" \
            "actor=$ACTOR" "mode=$MODE" "override=$OVERRIDE" "session=$SESSION" \
            "model=$MODEL" "provider=$PROVIDER" "agent=$AGENT" "decision_ref=$DECISION_REF")"
    fi
    if [[ "$TO" == "ready" || "$TO" == "verified" ]]; then
        emit_trace "$FEATURE_DIR" "$(_trace_event_json gate.result \
            "wp=$WP_NAME" "gate=$TO" "result=pass" "reason=$REASON" \
            "actor=$ACTOR" "mode=$MODE" "override=$OVERRIDE" "session=$SESSION" \
            "model=$MODEL" "provider=$PROVIDER" "agent=$AGENT" "decision_ref=$DECISION_REF")"
    fi

    # ── Re-harden trace events — the evidence-gated ready→hardened revert (wp-02).
    #    Also OUTSIDE the flock-9 critical section (same concurrency contract as
    #    above): reharden.proposed then reharden.accepted, both pointing at the
    #    same evidence file and mirroring its kind/locator/summary. Guarded by the
    #    exact edge (FROM==ready && TO==hardened ⇒ already --mode evidence with a
    #    validated file). Zero-breakage: emit failure warns, never changes the
    #    transition exit code. ──
    if [[ "$FROM" == "ready" && "$TO" == "hardened" ]]; then
        local -a RH_FIELDS=(
            "wp=$WP_NAME" "evidence=$EVIDENCE"
            "kind=$EV_KIND" "locator=$EV_LOCATOR" "summary=$EV_SUMMARY"
            "actor=$ACTOR" "mode=$MODE" "override=$OVERRIDE" "session=$SESSION"
            "model=$MODEL" "provider=$PROVIDER" "agent=$AGENT" "decision_ref=$DECISION_REF")
        emit_trace "$FEATURE_DIR" "$(_trace_event_json reharden.proposed "${RH_FIELDS[@]}")"
        emit_trace "$FEATURE_DIR" "$(_trace_event_json reharden.accepted "${RH_FIELDS[@]}")"
    fi

    echo "transition: $WP_NAME $FROM -> $TO${HG:+ (human_gated=$HG)}"
}

# ── Self-test ───────────────────────────────────────────────────────────────
_ST_TMP=""
self_test() {
    local pr feat wp t_pass=0 t_fail=0
    _ST_TMP="$(mktemp -d)"
    trap '[[ -n "${_ST_TMP:-}" ]] && rm -rf "$_ST_TMP"' EXIT
    pr="$_ST_TMP/plans"; feat="$pr/tmpfeat"; wp="$feat/wp-01-x"
    mkdir -p "$wp"

    cat > "$feat/overview.md" <<'EOF'
---
name: tmpfeat
title: Transition self-test fixture
status: ready
created: 2026-06-23
feature: tmpfeat
work_packages: [wp-01-x]
---

# self-test fixture feature
EOF
    cat > "$wp/overview.md" <<'EOF'
---
name: wp-01-x
title: Self-test WP
status: spec
stage_updated: 2026-06-23
severity: LOW
parallel: false
depends_on: []
plan: tmpfeat
---

# self-test wp
EOF
    cat > "$wp/task-01-x.md" <<'EOF'
---
name: task-01-x
title: noop task
status: pending
verify: "true"
---

# noop
EOF
    # Re-harden evidence for the evidence-gated ready→hardened revert legs below.
    mkdir -p "$wp/reharden"
    cat > "$wp/reharden/2026-06-23-st.md" <<'EOF'
---
name: 2026-06-23-st
title: "self-test re-harden trigger"
kind: execution-learning
locator: plans/tmpfeat/wp-01-x/findings.md
summary: self-test evidence gating the ready->hardened revert legs
plan: tmpfeat
wp: wp-01-x
created: 2026-06-23
---

## Evidence
self-test
EOF

    local ok
    ok() { echo "  PASS: $1"; t_pass=$((t_pass+1)); }
    no() { echo "  FAIL: $1"; t_fail=$((t_fail+1)); }

    echo "=== goalforge-transition.sh --self-test ==="

    # (l) legacy WP status `draft`: only `draft -> spec` is legal (human ruling 2026-09-27)
    local lg="$feat/wp-09-legacy"
    mkdir -p "$lg"
    sed -e 's/^status: .*/status: draft/' -e 's/^name: .*/name: wp-09-legacy/' "$wp/overview.md" > "$lg/overview.md"
    if bash "$SELF" "$lg" ready >/dev/null 2>&1; then
        no "(l1) legacy draft WP must not take draft -> ready"
    elif [[ "$(read_status "$lg/overview.md")" == "draft" ]]; then
        ok "(l1) legacy draft WP refused draft -> ready (status unchanged)"
    else
        no "(l1) draft -> ready refused but status mutated"
    fi
    if bash "$SELF" "$lg" spec >/dev/null 2>&1 \
       && [[ "$(read_status "$lg/overview.md")" == "spec" ]]; then
        ok "(l2) legacy draft WP takes draft -> spec"
    else
        no "(l2) legacy draft WP should take draft -> spec"
    fi
    rm -rf "$lg"

    # (a) forward edge succeeds + writes a ledger row
    if bash "$SELF" "$wp" hardened --reason "fwd" >/dev/null 2>&1 \
       && [[ "$(read_status "$wp/overview.md")" == "hardened" ]] \
       && [[ -f "$feat/.sdd-transitions.jsonl" ]] \
       && grep -q '"to": "hardened"' "$feat/.sdd-transitions.jsonl" \
       && grep -q '"session":' "$feat/.sdd-transitions.jsonl" \
       && grep -q '"mode":' "$feat/.sdd-transitions.jsonl"; then
        ok "(a) forward edge succeeds + ledger row written (with attribution stamp)"
    else
        no "(a) forward edge should succeed and write a stamped ledger row"
    fi

    # (a2) wp hardened -> ready auto-creates a missing findings.md (backstop)
    rm -f "$wp/findings.md"
    if bash "$SELF" "$wp" ready >/dev/null 2>&1 \
       && [[ -f "$wp/findings.md" ]] \
       && grep -q 'auto-created by goalforge-transition.sh' "$wp/findings.md"; then
        ok "(a2) wp->ready backstop creates missing findings.md"
    else
        no "(a2) wp->ready should auto-create findings.md when missing"
    fi
    # (a2b) idempotent: existing findings.md is never overwritten on a re-entry
    printf 'SENTINEL-KEEP\n' >> "$wp/findings.md"
    bash "$SELF" "$wp" hardened --mode evidence --evidence "$wp/reharden/2026-06-23-st.md" --reason "st-back" >/dev/null 2>&1 || true
    bash "$SELF" "$wp" ready >/dev/null 2>&1 || true
    if grep -q 'SENTINEL-KEEP' "$wp/findings.md" && [[ "$(read_status "$wp/overview.md")" == "ready" ]]; then
        ok "(a2b) existing findings.md preserved across hardened->ready re-entry"
    else
        no "(a2b) backstop must never overwrite an existing findings.md"
    fi
    bash "$SELF" "$wp" hardened --mode evidence --evidence "$wp/reharden/2026-06-23-st.md" --reason "st-restore" >/dev/null 2>&1 || true

    # (b) reverse edge WITHOUT --reason is rejected (status unchanged)
    if bash "$SELF" "$wp" spec >/dev/null 2>&1; then
        no "(b) reverse without --reason should be rejected"
    elif [[ "$(read_status "$wp/overview.md")" == "hardened" ]]; then
        ok "(b) reverse without --reason rejected (status unchanged)"
    else
        no "(b) reverse without --reason rejected but status mutated"
    fi

    # (c) reverse edge WITH --reason succeeds (free-reverse)
    if bash "$SELF" "$wp" spec --reason "reopen" >/dev/null 2>&1 \
       && [[ "$(read_status "$wp/overview.md")" == "spec" ]]; then
        ok "(c) reverse with --reason succeeds (free-reverse)"
    else
        no "(c) reverse with --reason should succeed"
    fi

    # (d) illegal/garbage `to` is rejected
    if bash "$SELF" "$wp" bogus --reason "x" >/dev/null 2>&1; then
        no "(d) garbage 'to' should be rejected"
    else
        ok "(d) illegal/garbage 'to' rejected"
    fi

    # (e) --from mismatch is rejected (current is spec; assert ready)
    if bash "$SELF" "$wp" hardened --from ready --reason "x" >/dev/null 2>&1; then
        no "(e) --from mismatch should be rejected"
    else
        ok "(e) --from optimistic-lock mismatch rejected"
    fi

    # (f) goalforge-validate --strict green after forward→reverse→forward round-trip
    bash "$SELF" "$wp" hardened --reason "rt-fwd1" >/dev/null 2>&1 || true
    bash "$SELF" "$wp" spec --reason "rt-rev" >/dev/null 2>&1 || true
    bash "$SELF" "$wp" hardened --reason "rt-fwd2" >/dev/null 2>&1 || true
    if bash "$VALIDATE" --strict "$pr" >/dev/null 2>&1; then
        ok "(f) goalforge-validate --strict green after round-trip"
    else
        echo "    --- validate --show ---" >&2
        bash "$VALIDATE" --strict --show "$pr" >&2 || true
        no "(f) goalforge-validate --strict should be green after round-trip"
    fi

    # ── (g)(h)(i) →ready hash gate — fixtures carry a POPULATED goal: block
    #    (the fixture above has none). Isolated plans root; hardened→ready edge. ──
    local gpr gfeat
    gpr="$_ST_TMP/goalplans"; gfeat="$gpr/gfeat"
    mkdir -p "$gfeat/wp-g-ok" "$gfeat/wp-g-missing" "$gfeat/wp-g-freeform"
    cat > "$gfeat/overview.md" <<'EOF'
---
name: gfeat
title: ready-gate self-test
status: ready
created: 2026-06-23
feature: gfeat
work_packages: [wp-g-ok, wp-g-missing, wp-g-freeform]
---

# ready-gate fixture feature
EOF
    _mk_goal_wp() {  # $1=dir $2=name $3=stamp value (raw: null or "approved-v1")
        cat > "$1/overview.md" <<EOF
---
name: $2
title: ready-gate WP
status: hardened
stage_updated: 2026-06-23
severity: LOW
parallel: false
depends_on: []
plan: gfeat
task_type: code
goal:
  outcome: "the thing is done"
  verification:
    strategy: deterministic
    check: "true"
  constraints: []
  boundaries: []
  iteration_policy: "retry until green"
  blocked_stop: "halt after 3 tries"
inherits_from: null
goal_approved_version: $3
---

# ready-gate wp
EOF
    }
    _mk_goal_wp "$gfeat/wp-g-ok"       wp-g-ok       null
    _mk_goal_wp "$gfeat/wp-g-missing"  wp-g-missing  null
    _mk_goal_wp "$gfeat/wp-g-freeform" wp-g-freeform '"approved-v1"'
    # stamp ONLY wp-g-ok with its correct recomputed hash
    bash "$SCRIPT_DIR/goalforge-goal-hash.sh" --record "$gfeat/wp-g-ok" >/dev/null

    # (g) stamped-and-matching hardened→ready SUCCEEDS
    if bash "$SELF" "$gfeat/wp-g-ok" ready --reason "approved" >/dev/null 2>&1 \
       && [[ "$(read_status "$gfeat/wp-g-ok/overview.md")" == "ready" ]]; then
        ok "(g) →ready with matching goal_approved_version succeeds"
    else
        no "(g) →ready with matching stamp should succeed"
    fi

    # (h) missing stamp (null) hardened→ready REFUSED with the `ready refused:`
    #     message on stderr (asserted, and surfaced into stdout for the grep-guards)
    local h_out h_rc
    set +e; h_out="$(bash "$SELF" "$gfeat/wp-g-missing" ready --reason "x" 2>&1)"; h_rc=$?; set -e
    if [[ "$h_rc" -ne 0 ]] && echo "$h_out" | grep -qi 'ready refused' \
       && [[ "$(read_status "$gfeat/wp-g-missing/overview.md")" == "hardened" ]]; then
        ok "(h) missing stamp refused — $(echo "$h_out" | grep -i 'ready refused' | head -1)"
    else
        no "(h) →ready with missing stamp should be refused with 'ready refused' (rc=$h_rc)"
    fi

    # (i) free-form (non-hash) stamp hardened→ready REFUSED
    local i_out i_rc
    set +e; i_out="$(bash "$SELF" "$gfeat/wp-g-freeform" ready --reason "x" 2>&1)"; i_rc=$?; set -e
    if [[ "$i_rc" -ne 0 ]] && echo "$i_out" | grep -qi 'ready refused' \
       && [[ "$(read_status "$gfeat/wp-g-freeform/overview.md")" == "hardened" ]]; then
        ok "(i) free-form stamp refused"
    else
        no "(i) →ready with free-form stamp should be refused (rc=$i_rc)"
    fi

    # ── (j)(k) the GH_RC==3 exemption branch: a WP with NO goal: block ──────────
    mkdir -p "$gfeat/wp-g-nogoal" "$gfeat/wp-g-straystamp"
    _mk_nogoal_wp() {  # $1=dir $2=name $3=stamp (raw: null or "abc123def456")
        cat > "$1/overview.md" <<EOF
---
name: $2
title: goal-less WP
status: hardened
stage_updated: 2026-06-23
severity: LOW
parallel: false
depends_on: []
plan: gfeat
goal_approved_version: $3
---

# goal-less wp
EOF
    }
    # (j) no goal: block + no stamp → exemption fires, hardened→ready SUCCEEDS
    _mk_nogoal_wp "$gfeat/wp-g-nogoal" wp-g-nogoal null
    if bash "$SELF" "$gfeat/wp-g-nogoal" ready --reason "legacy" >/dev/null 2>&1 \
       && [[ "$(read_status "$gfeat/wp-g-nogoal/overview.md")" == "ready" ]]; then
        ok "(j) goal-less WP with no stamp reaches ready (bounded exemption)"
    else
        no "(j) goal-less stamp-less WP should reach ready (exemption)"
    fi
    # (k) no goal: block + a stray hash-shaped stamp → REFUSED (can't validate it)
    _mk_nogoal_wp "$gfeat/wp-g-straystamp" wp-g-straystamp '"abc123def456"'
    local k_out k_rc
    set +e; k_out="$(bash "$SELF" "$gfeat/wp-g-straystamp" ready --reason "x" 2>&1)"; k_rc=$?; set -e
    if [[ "$k_rc" -ne 0 ]] && echo "$k_out" | grep -qi 'ready refused' \
       && [[ "$(read_status "$gfeat/wp-g-straystamp/overview.md")" == "hardened" ]]; then
        ok "(k) goal-less WP with a stray stamp refused"
    else
        no "(k) goal-less WP with a stray stamp should be refused (rc=$k_rc)"
    fi

    # ── (n)(o)(p) schema_version>=5 goal-mandatory rule — the wp-08 gap-close ───
    #   goalforge-validate.sh's check_goal_mandatory fatally rejects a schema_version>=5
    #   WP with no goal: block once it reaches ready/executing/verified. Before this
    #   fix the (j)-style bounded exemption was schema_version-blind, so such a WP
    #   could transition to `ready` here and be immediately rejected by validate —
    #   the two gates disagreed. (n) proves the new refusal; (o) proves the legacy
    #   (no-marker) exemption is untouched; (p) proves a v5 WP WITH a goal: block
    #   is unaffected by this rule (goes through the normal hash-gate path).
    mkdir -p "$gfeat/wp-g-v5-nogoal" "$gfeat/wp-g-v5-goal"
    cat > "$gfeat/wp-g-v5-nogoal/overview.md" <<EOF
---
name: wp-g-v5-nogoal
title: schema v5 goal-less WP
status: hardened
stage_updated: 2026-06-23
severity: LOW
parallel: false
depends_on: []
plan: gfeat
schema_version: 5
goal_approved_version: null
---

# schema v5 goal-less wp
EOF
    # (n) schema_version:5 + no goal: block → REFUSED (the gap this task closes)
    local n_out n_rc
    set +e; n_out="$(bash "$SELF" "$gfeat/wp-g-v5-nogoal" ready --reason "x" 2>&1)"; n_rc=$?; set -e
    if [[ "$n_rc" -ne 0 ]] && echo "$n_out" | grep -qi 'ready refused' \
       && [[ "$(read_status "$gfeat/wp-g-v5-nogoal/overview.md")" == "hardened" ]]; then
        ok "(n) schema_version:5 goal-less WP refused at →ready"
    else
        no "(n) schema_version:5 goal-less WP should be refused at →ready (rc=$n_rc)"
    fi

    # (o) legacy (no schema_version marker) goal-less WP → exemption UNCHANGED.
    #     Fresh fixture (distinct from (j)'s wp-g-nogoal) driven through the same
    #     hardened→ready edge, to pin the byte-identical no-marker behavior
    #     alongside the new (n) case rather than just re-checking (j)'s leftover state.
    mkdir -p "$gfeat/wp-g-legacy-nogoal"
    _mk_nogoal_wp "$gfeat/wp-g-legacy-nogoal" wp-g-legacy-nogoal null
    if bash "$SELF" "$gfeat/wp-g-legacy-nogoal" ready --reason "legacy" >/dev/null 2>&1 \
       && [[ "$(read_status "$gfeat/wp-g-legacy-nogoal/overview.md")" == "ready" ]]; then
        ok "(o) legacy no-marker goal-less WP exemption unchanged"
    else
        no "(o) legacy no-marker goal-less WP should still reach ready (exemption unchanged)"
    fi

    # (p) schema_version:5 WITH a goal: block → unaffected by this rule; falls
    #     through to the normal hash-gate path (refused there instead, for a
    #     different reason — missing/mismatched goal_approved_version — proving
    #     the new schema_version check does not fire when a goal: block exists)
    _mk_goal_wp "$gfeat/wp-g-v5-goal" wp-g-v5-goal null
    python3 - "$gfeat/wp-g-v5-goal/overview.md" <<'PY'
import sys
path = sys.argv[1]
text = open(path, encoding="utf-8").read()
lines = text.split("\n")
lines.insert(1, "schema_version: 5")
open(path, "w", encoding="utf-8").write("\n".join(lines))
PY
    local p_out p_rc
    set +e; p_out="$(bash "$SELF" "$gfeat/wp-g-v5-goal" ready --reason "x" 2>&1)"; p_rc=$?; set -e
    if [[ "$p_rc" -ne 0 ]] && echo "$p_out" | grep -qi 'ready refused' \
       && ! echo "$p_out" | grep -qi 'schema_version >= 5 requires a goal' \
       && [[ "$(read_status "$gfeat/wp-g-v5-goal/overview.md")" == "hardened" ]]; then
        ok "(p) schema_version:5 WITH goal: block unaffected by new rule (hash-gate refusal instead)"
    else
        no "(p) schema_version:5 WITH goal: block should hit the normal hash-gate path, not the new rule (rc=$p_rc)"
    fi

    # ── (l)(m) LIVE fast-route spec→ready --mode auto — the wp-07 regression ────
    #   Reproduces the defect wp-01's hash gate introduced: a fast-path WP is
    #   born goal_approved_version: null and takes spec→ready --mode auto with NO
    #   harden (the sole hash writer), so the null stamp made the fast route
    #   non-runnable end-to-end. (l) the bug: null stamp → REFUSED. (m) the fix:
    #   goalforge-goal-hash.sh --record, then the SAME edge SUCCEEDS → ready. Drives the
    #   real spec→ready edge through this script — the coverage gap that let it ship.
    mkdir -p "$gfeat/wp-g-fast"
    cat > "$gfeat/wp-g-fast/overview.md" <<EOF
---
name: wp-g-fast
title: fast-route WP
status: spec
stage_updated: 2026-06-23
severity: LOW
parallel: false
depends_on: []
plan: gfeat
task_type: code
goal:
  outcome: "the fast thing is done"
  verification:
    strategy: deterministic
    check: "true"
  constraints: []
  boundaries: []
  iteration_policy: "retry until green"
  blocked_stop: "halt after 3 tries"
inherits_from: null
goal_approved_version: null
---

# fast-route wp
EOF
    # (l) NEGATIVE — born null-stamped, spec→ready --mode auto REFUSED (the bug)
    local l_out l_rc
    set +e; l_out="$(bash "$SELF" "$gfeat/wp-g-fast" ready --mode auto --reason "fast-path: route=fast" 2>&1)"; l_rc=$?; set -e
    if [[ "$l_rc" -ne 0 ]] && echo "$l_out" | grep -qi 'ready refused' \
       && [[ "$(read_status "$gfeat/wp-g-fast/overview.md")" == "spec" ]]; then
        ok "(l) fast-route spec→ready --mode auto refused while goal hash unrecorded"
    else
        no "(l) fast-route spec→ready --mode auto should be refused with 'ready refused' (rc=$l_rc)"
    fi
    # (m) POSITIVE — record the hash, then the SAME edge SUCCEEDS → ready (the fix)
    bash "$SCRIPT_DIR/goalforge-goal-hash.sh" --record "$gfeat/wp-g-fast" >/dev/null
    if bash "$SELF" "$gfeat/wp-g-fast" ready --mode auto --reason "fast-path: route=fast" >/dev/null 2>&1 \
       && [[ "$(read_status "$gfeat/wp-g-fast/overview.md")" == "ready" ]]; then
        ok "(m) fast-route spec→ready --mode auto succeeds after --record → ready"
    else
        no "(m) fast-route spec→ready --mode auto should succeed after --record"
    fi

    # ── (q)(r)(s) FEATURE-level edges — the new feature-status write path ────────
    #   A feature overview (work_packages:/feature:, NO plan:) is its own feature
    #   dir: ledger/stamp/rollup land there. Validated against `## Feature edges`.
    #   (q) legal forward edge (no --reason) + feature-dir ledger row;
    #   (r) illegal feature edge (archived is goalforge-archive-only, not an edge target);
    #   (s) reverse feature edge requires --reason.
    local featfx="$_ST_TMP/plans/featfx"
    mkdir -p "$featfx"
    cat > "$featfx/overview.md" <<'EOF'
---
name: featfx
title: feature-edge self-test fixture
status: executing
created: 2026-06-23
feature: featfx
work_packages: []
---

# feature-edge fixture
EOF

    # (q) legal forward feature edge executing→completed (no --reason needed)
    if bash "$SELF" "$featfx" completed >/dev/null 2>&1 \
       && [[ "$(read_status "$featfx/overview.md")" == "completed" ]] \
       && [[ -f "$featfx/.sdd-transitions.jsonl" ]] \
       && grep -q '"to": "completed"' "$featfx/.sdd-transitions.jsonl"; then
        ok "(q) feature forward edge executing→completed succeeds + feature-dir ledger row"
    else
        no "(q) feature forward edge executing→completed should succeed and write a ledger row"
    fi

    # (r) illegal feature edge: completed→archived rejected (archived not a target)
    if bash "$SELF" "$featfx" archived --reason "x" >/dev/null 2>&1; then
        no "(r) feature edge →archived should be rejected (goalforge-archive-only)"
    elif [[ "$(read_status "$featfx/overview.md")" == "completed" ]]; then
        ok "(r) illegal feature edge →archived rejected (status unchanged)"
    else
        no "(r) feature edge →archived rejected but status mutated"
    fi

    # (s) reverse feature edge completed→executing WITHOUT --reason rejected;
    #     WITH --reason succeeds (FREE-REVERSE mirror)
    if bash "$SELF" "$featfx" executing >/dev/null 2>&1; then
        no "(s) reverse feature edge without --reason should be rejected"
    elif [[ "$(read_status "$featfx/overview.md")" != "completed" ]]; then
        no "(s) reverse feature edge without --reason rejected but status mutated"
    elif bash "$SELF" "$featfx" executing --reason "reopen for follow-up WP" >/dev/null 2>&1 \
       && [[ "$(read_status "$featfx/overview.md")" == "executing" ]]; then
        ok "(s) reverse feature edge requires --reason (rejected without, succeeds with)"
    else
        no "(s) reverse feature edge with --reason should succeed"
    fi

    # ── (s2)(s3)(s4)(s4b) draft -> completed three-condition guard (H3, OQ8) ──
    #   (s2) no spec.md + exactly one WP at verified → completes; (s3) zero WPs
    #   and two WPs → refused; (s4) spec.md present → refused (a specced feature
    #   passes spec -> ready); (s4b) the sole WP at implemented, not verified →
    #   refused. Each refusal names its unmet condition and leaves status: draft.
    _mk_dc_feat() {  # $1=dir $2=spec.md? (0|1) $3=WP statuses ('' = no WP)
        local n=0 s
        mkdir -p "$1"
        printf -- '---\nname: %s\ntitle: draft-completed self-test fixture\nstatus: draft\nfeature: %s\nwork_packages: []\n---\n\n# fixture\n' \
            "$(basename "$1")" "$(basename "$1")" > "$1/overview.md"
        [[ "$2" == 0 ]] || printf -- '---\nname: %s-spec\n---\n' "$(basename "$1")" > "$1/spec.md"
        for s in $3; do
            n=$((n + 1)); mkdir -p "$1/wp-0$n-x"
            printf -- '---\nname: wp-0%s-x\nstatus: %s\nplan: %s\n---\n' "$n" "$s" "$(basename "$1")" > "$1/wp-0$n-x/overview.md"
        done
    }
    _dc_refused() {  # $1=label $2=feature dir $3=refusal substring
        local out
        if out="$(bash "$SELF" "$2" completed 2>&1)"; then
            no "$1 must not take draft -> completed"
        elif [[ "$(read_status "$2/overview.md")" != "draft" ]]; then
            no "$1 draft -> completed refused but status mutated"
        elif ! grep -qF -- "$3" <<<"$out"; then
            no "$1 refusal does not name '$3': $out"
        else
            ok "$1 refused draft -> completed naming '$3' (status unchanged)"
        fi
    }
    local dcok="$_ST_TMP/plans/dcok" dc0="$_ST_TMP/plans/dc0" dc2="$_ST_TMP/plans/dc2" \
          dcspec="$_ST_TMP/plans/dcspec" dcimpl="$_ST_TMP/plans/dcimpl"
    _mk_dc_feat "$dcok" 0 verified
    _mk_dc_feat "$dc0" 0 ""
    _mk_dc_feat "$dc2" 0 "verified verified"
    _mk_dc_feat "$dcspec" 1 verified
    _mk_dc_feat "$dcimpl" 0 implemented
    if bash "$SELF" "$dcok" completed >/dev/null 2>&1 \
       && [[ "$(read_status "$dcok/overview.md")" == "completed" ]]; then
        ok "(s2) no spec.md + one WP at verified takes draft -> completed"
    else
        no "(s2) no spec.md + one WP at verified should take draft -> completed"
    fi
    _dc_refused "(s3) zero WPs" "$dc0" "exactly one wp-*/overview.md"
    _dc_refused "(s3) two WPs" "$dc2" "exactly one wp-*/overview.md"
    _dc_refused "(s4) spec.md present" "$dcspec" "requires no spec.md"
    _dc_refused "(s4b) sole WP at implemented" "$dcimpl" "status: verified"

    # ── (t)(u)(v) evidence-gated ready→hardened revert — the re-harden edge (wp-02)
    #   The `ready→hardened` revert is NOT a bare FREE-REVERSE: it additionally
    #   requires --mode evidence plus a validated evidence file (kind/locator/
    #   summary — state-machine.md §Policy). (t) valid evidence + --mode evidence
    #   SUCCEEDS → hardened (ledger mode=evidence), and the (t) fixture's evidence
    #   file RETAINS the template's trailing YAML inline comment on kind/locator to
    #   exercise the comment-strip path; (u) a bare --reason revert on THIS edge is
    #   REFUSED (status unchanged); (v) --mode evidence with a malformed evidence
    #   file (missing summary) is REFUSED. Fresh fixtures per case (no order coupling).
    _mk_reharden_wp() {  # $1=dir $2=name — a goal-less WP sitting at ready
        mkdir -p "$1/reharden"
        cat > "$1/overview.md" <<EOF
---
name: $2
title: re-harden edge WP
status: ready
stage_updated: 2026-06-23
severity: LOW
parallel: false
depends_on: []
plan: gfeat
---

# re-harden wp
EOF
    }

    # (t) valid evidence (with inline comments retained) → ready→hardened SUCCEEDS
    _mk_reharden_wp "$gfeat/wp-g-reharden-ok" wp-g-reharden-ok
    cat > "$gfeat/wp-g-reharden-ok/reharden/2026-06-23-proto.md" <<'EOF'
---
name: 2026-06-23-proto
title: "prototype surfaced a broken goal"
kind: prototype-findings          # prototype-findings | execution-learning | issue
locator: plans/gfeat/wp-g-reharden-ok/findings.md   # where the evidence lives
summary: the ready goal no longer holds under the prototype
plan: gfeat
wp: wp-g-reharden-ok
created: 2026-06-23
---

## Evidence
proto surfaced a broken goal
EOF
    if bash "$SELF" "$gfeat/wp-g-reharden-ok" hardened --mode evidence \
            --evidence "$gfeat/wp-g-reharden-ok/reharden/2026-06-23-proto.md" \
            --reason "re-harden: prototype invalidated the ready goal" >/dev/null 2>&1 \
       && [[ "$(read_status "$gfeat/wp-g-reharden-ok/overview.md")" == "hardened" ]] \
       && grep -q '"mode": "evidence"' "$gfeat/.sdd-transitions.jsonl"; then
        ok "(t) evidence-gated ready→hardened revert succeeds (--mode evidence, comment-stripped kind/locator, mode=evidence ledger row)"
    else
        no "(t) evidence-gated ready→hardened revert should succeed with --mode evidence + a valid evidence file"
    fi

    # (u) bare --reason on THIS edge (no --mode evidence) → REFUSED, status unchanged
    _mk_reharden_wp "$gfeat/wp-g-reharden-bare" wp-g-reharden-bare
    local u_out u_rc
    set +e; u_out="$(bash "$SELF" "$gfeat/wp-g-reharden-bare" hardened --reason "just reopen" 2>&1)"; u_rc=$?; set -e
    if [[ "$u_rc" -ne 0 ]] && echo "$u_out" | grep -qi 'requires --mode evidence' \
       && [[ "$(read_status "$gfeat/wp-g-reharden-bare/overview.md")" == "ready" ]]; then
        ok "(u) bare --reason ready→hardened revert refused (evidence gate; status unchanged)"
    else
        no "(u) bare --reason ready→hardened revert should be refused (rc=$u_rc)"
    fi

    # (v) --mode evidence but a MALFORMED evidence file (no summary) → REFUSED
    _mk_reharden_wp "$gfeat/wp-g-reharden-bad" wp-g-reharden-bad
    cat > "$gfeat/wp-g-reharden-bad/reharden/bad.md" <<'EOF'
---
name: bad
kind: prototype-findings
locator: plans/gfeat/wp-g-reharden-bad/findings.md
plan: gfeat
wp: wp-g-reharden-bad
created: 2026-06-23
---

## Evidence
missing summary
EOF
    local v_out v_rc
    set +e; v_out="$(bash "$SELF" "$gfeat/wp-g-reharden-bad" hardened --mode evidence \
                     --evidence "$gfeat/wp-g-reharden-bad/reharden/bad.md" \
                     --reason "re-harden" 2>&1)"; v_rc=$?; set -e
    if [[ "$v_rc" -ne 0 ]] && echo "$v_out" | grep -qi 'evidence frontmatter must carry' \
       && [[ "$(read_status "$gfeat/wp-g-reharden-bad/overview.md")" == "ready" ]]; then
        ok "(v) malformed evidence file (missing summary) refused (status unchanged)"
    else
        no "(v) malformed evidence file should be refused with the frontmatter message (rc=$v_rc)"
    fi

    echo ""
    echo "Results: $t_pass passed, $t_fail failed"
    [[ "$t_fail" -eq 0 ]]
}

# ── Argument parsing ────────────────────────────────────────────────────────
REASON=""
FROM_ASSERT=""
ACTOR=""
OVERRIDE="false"
MODE="auto"
EVIDENCE=""
AGENT=""
DECISION_REF=""
COMMIT_ARG=""
CODE_ROOT_ARG=""
SELFTEST=0
POS=()

while [[ $# -gt 0 ]]; do
    case "$1" in
        --self-test)    SELFTEST=1; shift ;;
        --reason)       REASON="${2:-}"; shift 2 ;;
        --from)         FROM_ASSERT="${2:-}"; shift 2 ;;
        --actor)        ACTOR="${2:-}"; shift 2 ;;
        --override)     OVERRIDE="true"; shift ;;
        --mode)         MODE="${2:-auto}"; shift 2 ;;
        --evidence)     EVIDENCE="${2:-}"; shift 2 ;;
        --agent)        AGENT="${2:-}"; shift 2 ;;
        --decision-ref) DECISION_REF="${2:-}"; shift 2 ;;
        --commit)       COMMIT_ARG="${2:-}"; shift 2 ;;
        --code-root)    CODE_ROOT_ARG="${2:-}"; shift 2 ;;
        -h|--help)      usage; exit 0 ;;
        --*)            echo "ERROR: unknown flag: $1" >&2; exit 1 ;;
        *)              POS+=("$1"); shift ;;
    esac
done

if [[ "$SELFTEST" -eq 1 ]]; then
    self_test
    exit $?
fi

case "$MODE" in
    human|auto|evidence|room) ;;
    *) echo "ERROR: unknown --mode $MODE (allowed: human, auto, evidence, room)" >&2; exit 2 ;;
esac

if [[ "${#POS[@]}" -lt 2 ]]; then
    echo "ERROR: usage: goalforge-transition.sh <wp-path> <to> --reason \"<text>\" [--from <s>] [--actor <id>] [--override] [--mode human|auto|evidence|room] [--evidence <path>] [--agent <id>] [--decision-ref <ref>] [--commit <sha>] [--code-root <dir>]" >&2
    exit 1
fi

transition "${POS[0]}" "${POS[1]}"
