#!/usr/bin/env bash
# goalforge-single-writer.sh — PreToolUse hard guard: block direct tool-surface
# mutation of the `status:`/`goal_approved_version:`/`human_required:`
# frontmatter fields (C2) on plan/WP files. Single-writer enforcement for
# those three fields.
#
# DISCRIMINATOR (why this hook only ever sees Edit/Write/MultiEdit): a
# PreToolUse payload carries only the tool call (tool_name + tool_input) — it
# has NO caller attribution, no skill/script name, no call stack. The
# sanctioned writers (goalforge-transition.sh, goalforge-goal-hash.sh) mutate files via
# `Bash` (sed -i / python / direct file write inside a shell command), never
# via the Edit/Write/MultiEdit tool surface — so they never trip this
# matcher's tool_name filter. That is an exemption BY CONSTRUCTION, not a
# name-based allowlist this hook maintains: there is nothing to inspect that
# would tell an Edit-tool call from a "trusted" one, so the only honest gate
# is the tool surface itself. Do not attempt to special-case a "trusted
# caller" here — the payload does not carry that information.
#
# DIVISION OF LABOR: hooks/goalforge-transition-guard.sh is a separate guard
# (wired PreToolUse, matcher Edit only) over edge *legality* (is old-status ->
# new-status a valid SDD transition). THIS hook owns hard field-mutation
# protection across ALL THREE tools — it does not
# care whether the transition is legal, only whether the write is coming
# through a tool surface instead of the sanctioned Bash-path writers.
#
# SCOPE: any resolved PLANS_ROOT — $SDD_PLANS_DIR, else <git-root>/plans/**,
# else ~/.claude/plans/** (resolution owned by the sourced
# goalforge-plans-root.sh; never re-implemented here, and never hardcoded to
# $HOME/.claude/plans alone — that was the precedent bug
# in goalforge-frontmatter-touch.sh), basename overview.md or spec.md
# (wp-01/C1 retired task-*.md and brief-*.md — no basename for either is
# scoped here any more).
#
# SCAFFOLDING EXEMPTION (uniform across Write/Edit/MultiEdit): if the target
# file does NOT exist on disk at check time, ALLOW regardless of tool or
# content. Stamping an initial `status:` into a brand-new plan/WP file
# (template scaffolding) is authoring, not mutation — there is no existing
# field value to protect. The exemption covers ONLY creation: the exists-check
# runs fresh on every call, so a create-then-edit-status sequence is NOT
# exempt — by the time the follow-up Edit/MultiEdit/Write arrives the file
# exists, and a status:/goal_approved_version: value change blocks as usual.
#
# SIMULATE-AND-COMPARE (Edit/MultiEdit): a payload's old_string/new_string are
# SNIPPETS, not field values — diffing them directly both misses real
# mutations (neither snippet mentions "status:" but the substitution still
# lands on a status: line) and false-positives on body prose that merely
# starts with "status:". Instead this hook reads the REAL on-disk file,
# confirms old_string actually occurs in it (if not, the real Edit/MultiEdit
# would fail anyway -> ALLOW), then SIMULATES the substitution against the
# full file content with the same semantics as the real tool: an edit replaces
# all occurrences when its `replace_all` is true, else the first (the real tool
# refuses a text that stands twice); MultiEdit applies each edit in the payload
# cumulatively in order. Both the real and the simulated content are then
# scoped to the FRONTMATTER REGION ONLY (between the leading `---` fence and
# the next `---` fence) before extracting
# status:/goal_approved_version: — this is what makes the check both
# unbypassable (it mirrors what actually lands on disk) and free of the
# body-prose false positive (a body line is never in scope).
#
# Substitution mechanism: quoted-variable bash parameter/pattern
# substitution — `${content/"$old"/"$new"}` (first occurrence) and
# `${content//"$old"/"$new"}` (all occurrences, replace_all:true
# only) — and `[[ "$content" == *"$old"* ]]` for the occurs-in-file check. What
# the real tool does beyond that (line ends, CRLF, curly quotes, an empty new
# text) is in json_text, file_text and simulate_edit.
# Quoting $old/$new inside the pattern forces bash to treat them as LITERAL
# strings (defeats glob metacharacters like `*`/`?`/`[` that could appear in
# arbitrary payload text), and this form is 8-bit/newline-safe for the
# multi-line snippets Edit payloads carry — no snippet text is ever
# interpolated into sed, a regex, or an external interpreter's code (a python
# heredoc reading from environment variables was considered but the pure-bash
# form needs no additional dependency and has no code-interpolation surface
# at all).
#
# CTX_PATCH (lean-ctx MCP write surface): the Edit/Write/MultiEdit matcher is
# not the whole tool surface — `mcp__lean-ctx__ctx_patch` writes files too, and
# `mcp__lean-ctx__ctx_call{name:"ctx_patch"}` proxies it. Both are accepted here
# (bare spellings included) and mapped onto the SAME simulate-and-compare
# machinery, so the single-writer guarantee is tool-agnostic. One level of
# ctx_call unwrap only — ctx_call cannot invoke itself. The payload is
# normalized into a uniform op list (an explicit `ops[]`, else the top-level
# {path, old_text|find, new_text|replace} as a single op), and EVERY op is
# checked against ITS OWN path: the first offending op blocks the whole call
# (the real call is not atomic per-op, so one blocking op is enough).
#
# Per-op classes:
#   reconstructable old/new (old_text|find + new_text|replace) -> the Edit
#     simulation verbatim (replace_all does the all-occurrences form).
#   op=create on a nonexistent path -> the scaffolding exemption above.
#   op=delete, or any op WITHOUT a reconstructable old (set_line,
#     replace_lines, insert_after, replace_symbol, ...) -> UN-SIMULATABLE: the
#     real post-write content cannot be derived from the payload, so the
#     fallback is a CONSERVATIVE scan of the op's new text for a protected
#     `<field>:` key ($FIELDS — the same list, not a new one): a set_line
#     carrying `status: ready` blocks; an op carrying no protected key allows.
#     This is deliberately weaker than simulate-and-compare (it cannot see a
#     bare-value substitution landing on a status: line), because the payload
#     genuinely does not say what lands on disk — allowing is the zero-breakage
#     side of that ambiguity.
#
# ZERO-BREAKAGE: any internal error (malformed JSON, missing jq, unreadable
# file) exits 0 — this hook must never block because it broke internally.
# The ONLY non-zero exit is exit 2 for a confirmed direct mutation of
# status:/goal_approved_version: on an in-scope file.
#
# Usage:
#   <PreToolUse JSON on stdin> | goalforge-single-writer.sh
#   goalforge-single-writer.sh --self-test
set -uo pipefail

# Hook dir via readlink -f so the dotfiles-symlink route (a symlink in
# ~/.claude/hooks/ pointing into the package) still finds the sibling helper.
HOOK_DIR="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}" 2>/dev/null || printf '%s' "${BASH_SOURCE[0]}")")" && pwd)"
SELF="$HOOK_DIR/$(basename "${BASH_SOURCE[0]}")"
# shellcheck source=./goalforge-plans-root.sh
. "$HOOK_DIR/goalforge-plans-root.sh" 2>/dev/null || {
    echo "goalforge-single-writer: goalforge-plans-root.sh not found beside the hook — skipping (zero-breakage)" >&2
    exit 0
}

FIELDS="status goal_approved_version human_required"

# ── path scoping ─────────────────────────────────────────────────────────────

# True (0) iff $1's basename is a protected plan/WP file AND $1 resolves under
# a plans root (goalforge-plans-root.sh owns the resolution order).
is_scoped() {
    local fp="$1" bn
    [ -n "$fp" ] || return 1
    bn="$(basename -- "$fp")"
    case "$bn" in
        overview.md|spec.md) : ;;
        *) return 1 ;;
    esac
    goalforge_under_plans_root "$fp"
}

# ── frontmatter field extraction ────────────────────────────────────────────

# Prints only the frontmatter region of $1 (the text strictly between the
# leading `---` fence and the next `---` fence, exclusive of both fence
# lines), or everything behind the first fence if there is no second one. One
# awk, not a loop that appends: hooks.json gives the hook 5 s, and a hook that
# runs out of time does not block. Scoping
# status:/goal_approved_version: extraction to this region — rather than the
# whole file/snippet — is what keeps a body line like "status: done (see
# checkpoint)" from tripping the guard.
extract_frontmatter() {
    awk '$0 == "---" { if (seen++) exit; next } seen' <<<"$1"
}

# Prints the trimmed, unquoted value of the first `<field>:` line in $1
# (text on stdin-like arg — callers pass frontmatter-scoped text via
# extract_frontmatter so a body line is never in scope), or empty if absent.
extract_value() {
    local text="$1" field="$2" line val TEXT
    line="$(grep -m1 -E "^[[:space:]]*${field}:" <<<"$text" 2>/dev/null)" || return 0
    # simulate_edit made the quotes straight in the new text only.
    if [ "$QUOTES_ALIKE" = 1 ]; then straight_quotes "$line"; line="$TEXT"; fi
    [ -z "$line" ] && return 0
    val="$(printf '%s' "$line" | sed -E "s/^[[:space:]]*${field}:[[:space:]]*//")"
    val="$(printf '%s' "$val" | sed -E 's/^["'"'"']//; s/["'"'"']$//; s/[[:space:]]+$//')"
    printf '%s' "$val"
}

# True (empty string or the literal unquoted "null") iff $1 is human_required's
# unset state.
hr_is_null() {
    local v="$1"
    [ -z "$v" ] || [ "$v" = "null" ]
}

# Exit 0 (true) iff old->new for human_required is the ONE sanctioned
# transition (ticket-72): null -> "<reason>". human_required is monotonic —
# an agent may SET it, never clear or weaken it. Any other change (removal,
# reset to null, editing an already-set reason) is a violation.
human_required_violates_monotonicity() {
    local oldval="$1" newval="$2"
    hr_is_null "$oldval" || return 0     # old was already set -> any change violates
    hr_is_null "$newval" && return 0     # new is still null (or field removed) -> not a SET
    return 1                              # null -> "<reason>" -> allowed
}

# Exit 0 (true) iff $field appears in $old with a value, and its value in
# $new differs (including "absent in new" = differs). human_required gets
# monotonic-set semantics instead of a plain diff (see
# human_required_violates_monotonicity).
field_changed() {
    local old="$1" new="$2" field="$3" oldval newval
    oldval="$(extract_value "$old" "$field")"
    newval="$(extract_value "$new" "$field")"
    if [ "$field" = "human_required" ]; then
        [ "$oldval" = "$newval" ] && return 1
        human_required_violates_monotonicity "$oldval" "$newval"
        return $?
    fi
    [ -z "$oldval" ] && return 1        # field not present in old -> N/A
    [ "$oldval" != "$newval" ]
}

# Prints the first field name (of $FIELDS) that changed between $1(old) and
# $2(new), or empty if none.
changed_field() {
    local old="$1" new="$2" f
    for f in $FIELDS; do
        if field_changed "$old" "$new" "$f"; then
            printf '%s' "$f"
            return 0
        fi
    done
    return 1
}

# The two readers set TEXT. The x keeps the line ends at the end, which $(...)
# would drop; without them the hook can find another hit than the real edit.
# CRLF becomes LF, because the real Edit finds LF text in a CRLF file.
json_text() { # <json> <jq path of a string>
    TEXT="$(printf '%s' "$1" | command jq -j "$2 // empty" 2>/dev/null && printf x)" || return 1
    TEXT="${TEXT%x}"; TEXT="${TEXT//$'\r\n'/$'\n'}"
}
file_text() { # <path>
    TEXT="$(cat -- "$1" 2>/dev/null && printf x)" || return 1
    TEXT="${TEXT%x}"; TEXT="${TEXT//$'\r\n'/$'\n'}"
}

# Sets TEXT to $1 with straight quotes in place of curly ones. QUOTES_ALIKE is 1
# once simulate_edit has done that to a file: then values are compared that way too.
QUOTES_ALIKE=0
straight_quotes() {
    TEXT="${1//“/\"}"; TEXT="${TEXT//”/\"}"; TEXT="${TEXT//‘/\'}"; TEXT="${TEXT//’/\'}"
}

# Sets SIMULATED to $1 with the literal text $2 replaced by $3: every occurrence
# when $4 is "true", else the first.
replace_text() {
    if [ "$4" = "true" ]; then
        SIMULATED="${1//"$2"/"$3"}"
    else
        SIMULATED="${1/"$2"/"$3"}"
    fi
}

# replace_text the way Edit and MultiEdit do it (tried on the real tool): when the
# old text is not in the file, curly and straight quotes match each other; with an
# empty new text the line end behind the old text goes too. Returns 1 when the old
# text is not there: the real edit would fail, so there is nothing to protect.
simulate_edit() {
    local content="$1" old="$2" new="$3"
    if [[ "$content" != *"$old"* ]]; then
        QUOTES_ALIKE=1
        straight_quotes "$content"; content="$TEXT"
        straight_quotes "$old"; old="$TEXT"
        straight_quotes "$new"; new="$TEXT"
        [[ "$content" == *"$old"* ]] || return 1
    fi
    if [ -z "$new" ] && [[ "$old" != *$'\n' && "$content" == *"$old"$'\n'* ]]; then
        old+=$'\n'
    fi
    replace_text "$content" "$old" "$new" "$4"
}

# ── ctx_patch normalization ──────────────────────────────────────────────────

# Shared jq `def`s for the lean-ctx write surface. Kept inline (this package
# ships portable — it never sources a helper from outside its own hooks dir).
#   cp_bare  — strip a leading "mcp__lean-ctx__" from a string, else pass through.
#   cp_str   — coerce a non-string (or absent) value to "".
#   cp_tool  — the EFFECTIVE tool name: for ctx_call, .tool_input.name; else the
#              outer tool_name. Bare-ified either way.
#   cp_input — the EFFECTIVE tool_input: for ctx_call, .tool_input.arguments;
#              else the outer tool_input. Non-objects become {} so a malformed
#              payload yields an empty op list rather than a jq error.
#   cp_ops   — the uniform op list: {path, op, old, new} per op, paths falling
#              back to the top-level .path, old = old_text|find, new =
#              new_text|replace.
CTXP_JQ='
def cp_bare: if type == "string" and startswith("mcp__lean-ctx__") then sub("^mcp__lean-ctx__";"") else . end;
def cp_str: if type == "string" then . else "" end;
def cp_outer: (.tool_name? // "") | cp_bare;
def cp_tool: (cp_outer) as $o | if $o == "ctx_call" then ((.tool_input.name? // "") | cp_bare) else $o end;
def cp_input: (cp_outer) as $o
  | (if $o == "ctx_call" then .tool_input.arguments? else .tool_input? end) as $t
  | if ($t | type) == "object" then $t else {} end;
def cp_ops: cp_input as $i
  | (if (($i.ops?) | type) == "array" then [$i.ops[] | select(type == "object")] else [] end) as $ops
  | (if ($ops | length) > 0 then $ops else [$i] end)
  | map({
      path: ((.path? // $i.path?) | cp_str),
      op:   ((.op?) | cp_str),
      old:  ((.old_text? // .find?) | cp_str),
      new:  ((.new_text? // .replace?) | cp_str)
    });
'

# Prints the first field of $FIELDS whose `<field>:` key opens a line in $1, or
# empty. The conservative fallback for un-simulatable ops (see CTX_PATCH in the
# header) — a key-presence test on the payload's own new text, NOT a value diff
# against disk, because for these ops the on-disk result is unknowable here.
new_text_has_field() {
    local text="$1" f
    [ -n "$text" ] || return 1
    for f in $FIELDS; do
        if grep -qE "^[[:space:]]*${f}:" <<<"$text" 2>/dev/null; then
            printf '%s' "$f"
            return 0
        fi
    done
    return 1
}

# ctx_patch decision. Same stdout contract as decide(): "<field>|<file>" for a
# blocking op, nothing otherwise; never exits non-zero. Ops are checked in
# payload order and the FIRST offending one wins.
decide_ctx_patch() {
    local input="$1" eff ops entry path op old new replace_all existing old_fm new_fm field
    eff="$(printf '%s' "$input" | command jq -r "${CTXP_JQ}"'cp_tool' 2>/dev/null)" || return 0
    [ "$eff" = "ctx_patch" ] || return 0
    ops="$(printf '%s' "$input" | command jq -c "${CTXP_JQ}"'cp_ops | .[]' 2>/dev/null)" || return 0
    [ -z "$ops" ] && return 0

    while IFS= read -r entry; do
        [ -z "$entry" ] && continue
        path="$(printf '%s' "$entry" | command jq -r '.path // empty' 2>/dev/null)" || return 0
        [ -z "$path" ] && continue
        is_scoped "$path" || continue

        # SCAFFOLDING EXEMPTION, uniform with the tool branches: a path that does
        # not exist yet is authoring (this is also where op=create lands).
        [ -f "$path" ] || continue

        op="$(printf '%s' "$entry" | command jq -r '.op // empty' 2>/dev/null)" || return 0
        json_text "$entry" '.old' || return 0; old="$TEXT"
        json_text "$entry" '.new' || return 0; new="$TEXT"

        if [ -n "$old" ]; then
            # Reconstructable: a plain replacement; the extras of Edit are not known here.
            file_text "$path" || return 0; existing="$TEXT"
            case "$existing" in
                *"$old"*) : ;;
                *) continue ;;   # old text absent -> the real op would fail -> nothing to protect
            esac
            [ "$op" = "replace_all" ] && replace_all=true || replace_all=false
            replace_text "$existing" "$old" "$new" "$replace_all"
            old_fm="$(extract_frontmatter "$existing")"
            new_fm="$(extract_frontmatter "$SIMULATED")"
            if field="$(changed_field "$old_fm" "$new_fm")" && [ -n "$field" ]; then
                printf '%s|%s' "$field" "$path"
                return 0
            fi
        else
            # Un-simulatable (op=delete, set_line, replace_lines, insert_after,
            # replace_symbol, ...): conservative protected-key scan of new text.
            if field="$(new_text_has_field "$new")" && [ -n "$field" ]; then
                printf '%s|%s' "$field" "$path"
                return 0
            fi
        fi
    done <<< "$ops"
    return 0
}

# ── main decision ────────────────────────────────────────────────────────────

# Reads PreToolUse JSON on stdin. On stdout: "<field>|<file>" if a blocking
# mutation is detected; nothing otherwise. Never itself exits non-zero.
decide() {
    local input tool_name file
    input="$(cat)" || return 0
    [ -z "$input" ] && return 0

    tool_name="$(printf '%s' "$input" | command jq -r '.tool_name // empty' 2>/dev/null)" || return 0
    case "$tool_name" in
        Edit|Write|MultiEdit) : ;;
        # The lean-ctx write surface — direct, or proxied through ctx_call.
        # decide_ctx_patch re-checks the EFFECTIVE tool name, so a ctx_call
        # naming some other inner tool falls out there.
        mcp__lean-ctx__ctx_patch|ctx_patch|mcp__lean-ctx__ctx_call|ctx_call)
            decide_ctx_patch "$input"
            return 0
            ;;
        *) return 0 ;;
    esac

    file="$(printf '%s' "$input" | command jq -r '.tool_input.file_path // empty' 2>/dev/null)" || return 0
    [ -z "$file" ] && return 0
    is_scoped "$file" || return 0

    # SCAFFOLDING EXEMPTION: target does not exist yet -> initial authoring,
    # nothing to protect. Uniform for Write, Edit, and MultiEdit (see header).
    [ -f "$file" ] || return 0

    case "$tool_name" in
        Edit)
            # (file existence already guaranteed by the uniform exemption above)
            local old new replace_all existing old_fm new_fm field
            json_text "$input" '.tool_input.old_string' || return 0; old="$TEXT"
            json_text "$input" '.tool_input.new_string' || return 0; new="$TEXT"
            replace_all="$(printf '%s' "$input" | command jq -r '.tool_input.replace_all // false' 2>/dev/null)" || return 0
            # A real Edit always carries old_string; a payload without one
            # cannot be simulated and is not a write this guard can judge.
            [ -z "$old" ] && return 0
            file_text "$file" || return 0; existing="$TEXT"
            simulate_edit "$existing" "$old" "$new" "$replace_all" || return 0
            old_fm="$(extract_frontmatter "$existing")"
            new_fm="$(extract_frontmatter "$SIMULATED")"
            field="$(changed_field "$old_fm" "$new_fm")" || return 0
            [ -n "$field" ] && printf '%s|%s' "$field" "$file"
            ;;
        MultiEdit)
            # Cumulative simulation: apply each edit, in payload order, to a
            # running copy of the real file content. If any edit's old_string
            # doesn't match at that point in the chain, the real MultiEdit
            # call would fail atomically (nothing lands on disk) -> ALLOW the
            # whole call rather than judging the remaining edits.
            local edits existing content old new replace_all entry old_fm new_fm field
            file_text "$file" || return 0; existing="$TEXT"
            edits="$(printf '%s' "$input" | command jq -c '.tool_input.edits // [] | .[]' 2>/dev/null)" || return 0
            # No edits array — nothing to simulate; see the Edit branch.
            [ -z "$edits" ] && return 0
            content="$existing"
            while IFS= read -r entry; do
                [ -z "$entry" ] && continue
                json_text "$entry" '.old_string' || return 0; old="$TEXT"
                json_text "$entry" '.new_string' || return 0; new="$TEXT"
                replace_all="$(printf '%s' "$entry" | command jq -r '.replace_all // false' 2>/dev/null)" || return 0
                simulate_edit "$content" "$old" "$new" "$replace_all" || return 0
                content="$SIMULATED"
            done <<< "$edits"
            old_fm="$(extract_frontmatter "$existing")"
            new_fm="$(extract_frontmatter "$content")"
            field="$(changed_field "$old_fm" "$new_fm")" || return 0
            [ -n "$field" ] && printf '%s|%s' "$field" "$file"
            ;;
        Write)
            # (file existence already guaranteed by the uniform exemption above)
            local existing content old_fm new_fm field
            file_text "$file" || return 0; existing="$TEXT"
            json_text "$input" '.tool_input.content' || return 0; content="$TEXT"
            old_fm="$(extract_frontmatter "$existing")"
            new_fm="$(extract_frontmatter "$content")"
            field="$(changed_field "$old_fm" "$new_fm")" || return 0
            [ -n "$field" ] && printf '%s|%s' "$field" "$file"
            ;;
    esac
    return 0
}

# ── self-test ────────────────────────────────────────────────────────────────

self_test() {
    local p=0 f=0
    ok() { echo "  PASS: $1"; p=$((p+1)); }
    no() { echo "  FAIL: $1"; f=$((f+1)); }

    echo "=== goalforge-single-writer.sh --self-test ==="

    local d
    d="$(mktemp -d)"
    trap 'rm -rf "$d"' RETURN

    # Fixtures live in a throwaway git repo under the trap-cleaned tmpdir —
    # its plans/ tree satisfies the git-root branch of is_scoped() without
    # touching any real plan file. Existing file for the block cases (the
    # scaffolding exemption would otherwise short-circuit them); a
    # nonexistent sibling path for the exemption cases.
    git init -q "$d/repo" 2>/dev/null
    mkdir -p "$d/repo/plans/feat/wp-01"
    local plans_file="$d/repo/plans/feat/wp-01/overview.md"
    local new_plans_file="$d/repo/plans/feat/wp-02/overview.md"
    mkdir -p "$d/repo/plans/feat/wp-02"
    printf -- '---\ntitle: Old Title\nstatus: hardened\ngoal_approved_version: 1\n---\nbody\n' > "$plans_file"
    local nonplans_file="$d/overview.md"
    printf -- '---\nstatus: hardened\n---\n' > "$nonplans_file"
    local body_status_file="$d/repo/plans/feat/wp-01/spec.md"
    printf -- '---\ntitle: Body Test\nstatus: hardened\n---\nCheckpoint notes:\nstatus: something\n' > "$body_status_file"

    # 1) Edit mutating existing status: in a plans path -> exit 2
    local payload out rc
    payload="$(command jq -n --arg fp "$plans_file" \
        '{tool_name:"Edit", tool_input:{file_path:$fp, old_string:"status: hardened\n", new_string:"status: ready\n"}}')"
    out="$(printf '%s' "$payload" | decide)"; rc=$?
    [ -n "$out" ] && [[ "$out" == status\|* ]] && ok "Edit status mutation in plans path -> detected" \
        || no "Edit status mutation in plans path -> got '$out' rc=$rc"

    # 2) Edit on non-plans path -> 0 (nothing detected)
    payload="$(command jq -n --arg fp "$nonplans_file" \
        '{tool_name:"Edit", tool_input:{file_path:$fp, old_string:"status: hardened\n", new_string:"status: ready\n"}}')"
    out="$(printf '%s' "$payload" | decide)"
    [ -z "$out" ] && ok "Edit on non-plans path -> not detected" || no "Edit on non-plans path -> got '$out'"

    # 3) Edit changing title: only -> 0
    payload="$(command jq -n --arg fp "$plans_file" \
        '{tool_name:"Edit", tool_input:{file_path:$fp, old_string:"title: Old Title\n", new_string:"title: New Title\n"}}')"
    out="$(printf '%s' "$payload" | decide)"
    [ -z "$out" ] && ok "Edit changing title only -> not detected" || no "Edit changing title only -> got '$out'"

    # 4) non-Edit tool_name (Bash) -> 0
    payload="$(command jq -n --arg fp "$plans_file" \
        '{tool_name:"Bash", tool_input:{command:"echo status: ready"}}')"
    out="$(printf '%s' "$payload" | decide)"
    [ -z "$out" ] && ok "Bash tool_name -> not detected" || no "Bash tool_name -> got '$out'"

    # 5) goal_approved_version: mutation -> 2
    payload="$(command jq -n --arg fp "$plans_file" \
        '{tool_name:"Edit", tool_input:{file_path:$fp, old_string:"goal_approved_version: 1\n", new_string:"goal_approved_version: 2\n"}}')"
    out="$(printf '%s' "$payload" | decide)"
    [ -n "$out" ] && [[ "$out" == goal_approved_version\|* ]] && ok "goal_approved_version mutation -> detected" \
        || no "goal_approved_version mutation -> got '$out'"

    # 6) MultiEdit batch with one offending edit -> 2 (old_strings must be
    #    real substrings of $plans_file's actual content — simulate-and-
    #    compare checks the real file, not the snippets in isolation)
    payload="$(command jq -n --arg fp "$plans_file" \
        '{tool_name:"MultiEdit", tool_input:{file_path:$fp, edits:[
            {old_string:"title: Old Title\n", new_string:"title: New Title\n"},
            {old_string:"status: hardened\n", new_string:"status: ready\n"}
        ]}}')"
    out="$(printf '%s' "$payload" | decide)"
    [ -n "$out" ] && [[ "$out" == status\|* ]] && ok "MultiEdit batch with one offending edit -> detected" \
        || no "MultiEdit batch with one offending edit -> got '$out'"

    # 6b) MultiEdit bypass demonstration: neither snippet contains a
    #     "status:" key by itself, yet the substitution still lands on the
    #     status: line once applied to the real file -> must still detect.
    payload="$(command jq -n --arg fp "$plans_file" \
        '{tool_name:"MultiEdit", tool_input:{file_path:$fp, edits:[
            {old_string:"title: Old Title\n", new_string:"title: New Title\n"},
            {old_string:"hardened", new_string:"ready"}
        ]}}')"
    out="$(printf '%s' "$payload" | decide)"
    [ -n "$out" ] && [[ "$out" == status\|* ]] && ok "MultiEdit second-edit bare-value bypass -> detected" \
        || no "MultiEdit second-edit bare-value bypass -> got '$out'"

    # 6c) Bare-value bypass demonstration (single Edit): neither snippet
    #     contains a "status:" key, only the value tokens — the old
    #     snippet-diffing logic ALLOWed this; simulate-and-compare must BLOCK
    #     because the substitution still lands on the frontmatter status:
    #     line in the real file.
    payload="$(command jq -n --arg fp "$plans_file" \
        '{tool_name:"Edit", tool_input:{file_path:$fp, old_string:"hardened", new_string:"ready"}}')"
    out="$(printf '%s' "$payload" | decide)"
    [ -n "$out" ] && [[ "$out" == status\|* ]] && ok "Edit bare-value bypass (no 'status:' in either snippet) -> detected" \
        || no "Edit bare-value bypass -> got '$out'"

    # 6d) Partial-key bypass demonstration: old/new snippets are missing the
    #     leading "st" of "status:" — must still BLOCK since the real
    #     substitution reconstitutes "status:" on disk.
    payload="$(command jq -n --arg fp "$plans_file" \
        '{tool_name:"Edit", tool_input:{file_path:$fp, old_string:"atus: hardened", new_string:"atus: ready"}}')"
    out="$(printf '%s' "$payload" | decide)"
    [ -n "$out" ] && [[ "$out" == status\|* ]] && ok "Edit partial-key bypass ('atus:' snippet) -> detected" \
        || no "Edit partial-key bypass -> got '$out'"

    # 6e) False-positive guard: a BODY line that happens to start with
    #     "status:" (prose/checkpoint text below the closing frontmatter
    #     fence) must NOT trip the guard — only the frontmatter region is in
    #     scope.
    payload="$(command jq -n --arg fp "$body_status_file" \
        '{tool_name:"Edit", tool_input:{file_path:$fp, old_string:"status: something\n", new_string:"status: else\n"}}')"
    out="$(printf '%s' "$payload" | decide)"
    [ -z "$out" ] && ok "Edit on body 'status:' line (not frontmatter) -> not detected" \
        || no "Edit on body 'status:' line -> got '$out'"

    # 7) Scaffolding: Write to a NONEXISTENT plans path with status: content -> allow
    payload="$(command jq -n --arg fp "$new_plans_file" \
        '{tool_name:"Write", tool_input:{file_path:$fp, content:"---\nstatus: draft\n---\nbody\n"}}')"
    out="$(printf '%s' "$payload" | decide)"
    [ -z "$out" ] && ok "Write to nonexistent plans path (scaffolding) -> allowed" \
        || no "Write to nonexistent plans path -> got '$out'"

    # 7b) Scaffolding exemption is uniform: Edit against a nonexistent file -> allow
    payload="$(command jq -n --arg fp "$new_plans_file" \
        '{tool_name:"Edit", tool_input:{file_path:$fp, old_string:"status: draft\n", new_string:"status: ready\n"}}')"
    out="$(printf '%s' "$payload" | decide)"
    [ -z "$out" ] && ok "Edit on nonexistent plans file -> allowed (uniform exemption)" \
        || no "Edit on nonexistent plans file -> got '$out'"

    # 8) Create-then-edit is NOT exempt: once the file exists, a status:
    #    mutation via Edit blocks (exists-check runs fresh at call time).
    printf -- '---\nstatus: draft\n---\nbody\n' > "$new_plans_file"
    payload="$(command jq -n --arg fp "$new_plans_file" \
        '{tool_name:"Edit", tool_input:{file_path:$fp, old_string:"status: draft\n", new_string:"status: ready\n"}}')"
    out="$(printf '%s' "$payload" | decide)"
    [ -n "$out" ] && [[ "$out" == status\|* ]] && ok "Edit status on just-created file -> detected (no exemption)" \
        || no "Edit status on just-created file -> got '$out'"

    # 10) PLANS_ROOT resolution pair (spec §Interface Contract). A REAL status
    #     mutation (old/new snippets that actually occur in the fixture) under
    #     $SDD_PLANS_DIR blocks with exit 2; the same payload outside every
    #     resolved root takes the silent exit-0 fast path. Driven through a
    #     SUBPROCESS so the assertion covers the real entry point (stdin, helper
    #     sourcing and exit code included), not just decide() — and asserting
    #     exit 2 makes it a check of the SCOPING and the GUARD together, which a
    #     payload the hook merely fails to evaluate could never be.
    mkdir -p "$d/sdd/plans/f" "$d/sdd/elsewhere"
    printf -- '---\nstatus: draft\n---\n' > "$d/sdd/plans/f/overview.md"
    printf -- '---\nstatus: draft\n---\n' > "$d/sdd/elsewhere/overview.md"
    mutation() { # <overview path> — a status: draft -> verified Edit payload
        command jq -n --arg fp "$1" \
            '{tool_name:"Edit", tool_input:{file_path:$fp, old_string:"status: draft", new_string:"status: verified"}}'
    }
    local pos_out neg_out pos_rc neg_rc
    pos_out="$(mutation "$d/sdd/plans/f/overview.md" | SDD_PLANS_DIR="$d/sdd/plans" bash "$SELF" 2>&1)"; pos_rc=$?
    { [ "$pos_rc" = 2 ] && [ -n "$pos_out" ]; } \
        && ok "status mutation under \$SDD_PLANS_DIR -> exit 2 with a reason" \
        || no "under \$SDD_PLANS_DIR should block (rc=$pos_rc, out='$pos_out')"

    neg_out="$(mutation "$d/sdd/elsewhere/overview.md" | SDD_PLANS_DIR="$d/sdd/plans" bash "$SELF" 2>&1)"; neg_rc=$?
    { [ "$neg_rc" = 0 ] && [ -z "$neg_out" ]; } \
        && ok "same mutation outside every plans root -> silent exit-0 fast path" \
        || no "outside every plans root should fast-path silently (rc=$neg_rc, out='$neg_out')"

    # 11) PLANS_ROOT legs 2 and 3 (spec §Interface Contract). SDD_PLANS_DIR is
    #     UNSET for all four and $HOME points at an empty sandbox, so each case
    #     can only pass through the leg it names: deleting the git-root leg or
    #     the ~/.claude/plans leg from goalforge-plans-root.sh turns one of
    #     these red.
    local hs="$d/home" lf
    mkdir -p "$hs/.claude/plans/f" "$hs/.claude/notplans"
    git init -q "$d/leg2repo" 2>/dev/null
    mkdir -p "$d/leg2repo/plans/f" "$d/leg2repo/notplans"
    # Leg 2b shape: plans/ is its OWN git repo nested in the outer one. The git
    # root of a file below it is the plans dir itself, so leg 2 alone resolves
    # to `plans/plans` and the file falls out of scope. This is the real-world
    # layout of a private plans repo gitignored by a public parent.
    git init -q "$d/leg2brepo" 2>/dev/null
    mkdir -p "$d/leg2brepo/plans/f"
    git init -q "$d/leg2brepo/plans" 2>/dev/null
    for lf in "$d/leg2repo/plans/f" "$d/leg2repo/notplans" "$d/leg2brepo/plans/f" "$hs/.claude/plans/f" "$hs/.claude/notplans"; do
        printf -- '---\nstatus: draft\n---\n' > "$lf/overview.md"
    done
    leg() { # <label> <overview path> <block|silent>
        local out rc
        out="$(mutation "$2" | env -u SDD_PLANS_DIR HOME="$hs" bash "$SELF" 2>&1)"; rc=$?
        if [ "$3" = block ]; then
            { [ "$rc" = 2 ] && [ -n "$out" ]; } && ok "$1" || no "$1 (rc=$rc, out='$out')"
        else
            { [ "$rc" = 0 ] && [ -z "$out" ]; } && ok "$1" || no "$1 (rc=$rc, out='$out')"
        fi
    }
    leg "leg 2: <git-root>/plans/** -> exit 2"                     "$d/leg2repo/plans/f/overview.md"   block
    leg "leg 2 negative: same git repo outside plans/ -> silent"   "$d/leg2repo/notplans/overview.md"  silent
    leg "leg 2b: plans/ is its OWN git repo -> exit 2"             "$d/leg2brepo/plans/f/overview.md"  block
    leg "leg 3: \$HOME/.claude/plans/** -> exit 2"                 "$hs/.claude/plans/f/overview.md"   block
    leg "leg 3 negative: \$HOME/.claude outside plans/ -> silent"  "$hs/.claude/notplans/overview.md"  silent

    # 12) human_required (ticket-72 monotonicity): null -> "<reason>" ALLOWED.
    mkdir -p "$d/repo/plans/feat/wp-hr"
    local hr_file="$d/repo/plans/feat/wp-hr/overview.md"
    printf -- '---\ntitle: HR Test\nhuman_required: null\n---\nbody\n' > "$hr_file"
    payload="$(command jq -n --arg fp "$hr_file" \
        '{tool_name:"Edit", tool_input:{file_path:$fp, old_string:"human_required: null\n", new_string:"human_required: \"schema migration\"\n"}}')"
    out="$(printf '%s' "$payload" | decide)"
    [ -z "$out" ] && ok "human_required null -> \"<reason>\" (SET) -> allowed" \
        || no "human_required null -> reason should be allowed, got '$out'"

    # 12b) human_required: an already-set reason -> a DIFFERENT reason -> BLOCKED.
    printf -- '---\ntitle: HR Test 2\nhuman_required: "old reason"\n---\nbody\n' > "$hr_file"
    payload="$(command jq -n --arg fp "$hr_file" \
        '{tool_name:"Edit", tool_input:{file_path:$fp, old_string:"human_required: \"old reason\"\n", new_string:"human_required: \"new reason\"\n"}}')"
    out="$(printf '%s' "$payload" | decide)"
    [ -n "$out" ] && [[ "$out" == human_required\|* ]] && ok "human_required set -> different reason (weaken) -> blocked" \
        || no "human_required set -> different reason should block, got '$out'"

    # 12c) human_required: set -> null (CLEAR) -> BLOCKED.
    printf -- '---\ntitle: HR Test 3\nhuman_required: "some reason"\n---\nbody\n' > "$hr_file"
    payload="$(command jq -n --arg fp "$hr_file" \
        '{tool_name:"Edit", tool_input:{file_path:$fp, old_string:"human_required: \"some reason\"\n", new_string:"human_required: null\n"}}')"
    out="$(printf '%s' "$payload" | decide)"
    [ -n "$out" ] && [[ "$out" == human_required\|* ]] && ok "human_required set -> null (clear) -> blocked" \
        || no "human_required set -> null should block, got '$out'"

    # 12d) human_required: field REMOVED entirely -> BLOCKED.
    printf -- '---\ntitle: HR Test 4\nhuman_required: "some reason"\nother: x\n---\nbody\n' > "$hr_file"
    payload="$(command jq -n --arg fp "$hr_file" \
        '{tool_name:"Edit", tool_input:{file_path:$fp, old_string:"human_required: \"some reason\"\nother: x\n", new_string:"other: x\n"}}')"
    out="$(printf '%s' "$payload" | decide)"
    [ -n "$out" ] && [[ "$out" == human_required\|* ]] && ok "human_required field removed -> blocked" \
        || no "human_required field removal should block, got '$out'"

    # 13) A frontmatter and a patch text of 1 MB, status in the first line: far
    #     more than a pipe holds, so a reader that stops at the first match
    #     leaves its writer with SIGPIPE and the field looks absent. Run as a
    #     process: the claim is the exit code. The texts go through files,
    #     because one argument holds 128 KB at most.
    local big_file="$d/sdd/plans/big/wp-01/overview.md" big_new="$d/big-new.txt"
    local big_payload="$d/big-payload.json" big_fill
    mkdir -p "$d/sdd/plans/big/wp-01"
    big_fill="$(printf '%*s' 262144 '' | tr ' ' x)"
    big_text() { # <status> — few long lines; many short ones are case 14
        printf 'status: %s\n' "$1"
        printf 'note_%s: '"$big_fill"'\n' 1 2 3 4
    }
    { echo '---'; big_text hardened; printf -- '---\nbody\n'; } > "$big_file"
    big_text ready > "$big_new"
    big_case() { # <label> <text the payload must hold> <smallest payload, bytes> <block|silent>
        local out rc
        if [ "$(wc -c < "$big_file")" -lt 1048576 ] || [ "$(wc -c < "$big_payload")" -lt "$3" ] \
            || ! command jq -e --arg held "$2" 'any(.tool_input | .. | strings; startswith($held))' \
                "$big_payload" >/dev/null 2>&1; then
            no "$1 (the case itself is broken: file or payload is not what it should be)"
            return
        fi
        out="$(SDD_PLANS_DIR="$d/sdd/plans" bash "$SELF" < "$big_payload" 2>&1)"; rc=$?
        if [ "$4" = block ]; then
            { [ "$rc" = 2 ] && [[ "$out" == *"'status:'"* ]]; } && ok "$1" || no "$1 (rc=$rc, out='$out')"
        else
            { [ "$rc" = 0 ] && [ -z "$out" ]; } && ok "$1" || no "$1 (rc=$rc, out='$out')"
        fi
    }

    command jq -n --arg fp "$big_file" \
        '{tool_name:"Edit", tool_input:{file_path:$fp, old_string:"status: hardened\n", new_string:"status: ready\n"}}' > "$big_payload"
    big_case "1 MB frontmatter: Edit of the status -> exit 2, names status" $'status: hardened\n' 1 block

    command jq -n --arg fp "$big_file" --rawfile new "$big_new" \
        '{tool_name:"mcp__lean-ctx__ctx_patch", tool_input:{path:$fp, op:"replace_lines", new_text:$new}}' > "$big_payload"
    big_case "1 MB ctx_patch text that sets the status -> exit 2, names status" $'status: ready\n' 1048576 block

    # The status line is in both snippets as context and stays as it is.
    command jq -n --arg fp "$big_file" \
        '{tool_name:"Edit", tool_input:{file_path:$fp, old_string:"status: hardened\nnote_1: x", new_string:"status: hardened\nnote_1: y"}}' > "$big_payload"
    big_case "1 MB frontmatter: Edit of another line -> exit 0" $'status: hardened\n' 1 silent

    # 14) Many short lines: hooks.json gives the hook 5 s, and a hook that runs
    #     out of time does not block. So its time must not grow with the square
    #     of the lines. Run as a process under the same limit.
    local lines_file="$d/sdd/plans/lines/wp-01/overview.md" lines_payload="$d/lines-payload.json"
    local many_lines
    mkdir -p "$d/sdd/plans/lines/wp-01"
    many_lines="$(printf 'note_%s: x\n' {1..9999})"
    lines_case() { # <label> <status line to edit> <its line number> <lines in the file> <numbers of the --- lines> <block|silent>
        local out rc fences
        command jq -n --arg fp "$lines_file" --arg old "$2" \
            '{tool_name:"Edit", tool_input:{file_path:$fp, old_string:($old + "\n"), new_string:"status: ready\n"}}' > "$lines_payload"
        fences="$(grep -nx -- '---' "$lines_file" | cut -d: -f1 | paste -sd, -)"
        if [ "$(wc -l < "$lines_file")" -ne "$4" ] || [ "$(sed -n "$3p" "$lines_file")" != "$2" ] \
            || [ "$(grep -cxF -- "$2" "$lines_file")" -ne 1 ] || [ "$fences" != "$5" ] \
            || ! command jq -e --arg fp "$lines_file" --arg old "$2"$'\n' \
                '.tool_input | .file_path == $fp and .old_string == $old and .new_string != $old' \
                "$lines_payload" >/dev/null 2>&1; then
            no "$1 (the case itself is broken: file or payload is not what it should be)"
            return
        fi
        out="$(SDD_PLANS_DIR="$d/sdd/plans" timeout 5 bash "$SELF" < "$lines_payload" 2>&1)"; rc=$?
        if [ "$rc" = 124 ]; then
            no "$1 (rc=124: no answer within 5 s, the limit in hooks.json; the edit would go through)"
        elif [ "$6" = block ]; then
            { [ "$rc" = 2 ] && [[ "$out" == *"'status:'"* ]]; } && ok "$1" || no "$1 (rc=$rc, out='$out')"
        else
            { [ "$rc" = 0 ] && [ -z "$out" ]; } && ok "$1" || no "$1 (rc=$rc, out='$out')"
        fi
    }

    printf -- '---\nstatus: hardened\n%s\n---\nbody\n' "$many_lines" > "$lines_file"
    lines_case "10000 frontmatter lines, status first: Edit of the status -> exit 2 within 5 s" \
        "status: hardened" 2 10003 1,10002 block

    printf -- '---\n%s\nstatus: hardened\n---\nbody\n' "$many_lines" > "$lines_file"
    lines_case "10000 frontmatter lines, status last: Edit of the status -> exit 2 within 5 s" \
        "status: hardened" 10001 10003 1,10002 block

    # 14b) No second fence: everything behind the first one counts as frontmatter.
    printf -- '---\ntitle: Open\nstatus: hardened\nbody\n' > "$lines_file"
    lines_case "frontmatter without a closing fence: Edit of the status -> exit 2" \
        "status: hardened" 3 4 1 block

    # 14c) A further --- line in the body opens no second frontmatter. The
    #      frontmatter has no status of its own: only the first status line
    #      counts, so one there would hide a body line that is read by mistake.
    printf -- '---\ntitle: Rule\n---\nbody\n---\nstatus: something\n' > "$lines_file"
    lines_case "status line behind a further --- in the body: Edit of it -> exit 0" \
        "status: something" 6 6 1,3,5 silent

    # 15) Which hits an edit replaces. replace_case runs the hook on
    #     $replace_payload under the 5 s of hooks.json; its jq test sees the
    #     payload and, as $text, the file. The locale is set, because bash is
    #     slow on multi-byte text only where it knows the letters.
    local replace_file="$d/sdd/plans/replace/wp-01/overview.md" replace_payload="$d/replace-payload.json"
    mkdir -p "$d/sdd/plans/replace/wp-01"
    replace_case() { # <label> <jq test of file and payload> <block|silent>
        local out rc
        if ! command jq -e --rawfile text "$replace_file" --arg fp "$replace_file" \
            "def hits(\$word): \$text | split(\$word) | length - 1;
             .tool_input | (.file_path // .path) == \$fp and ($2)" "$replace_payload" >/dev/null 2>&1; then
            no "$1 (the case itself is broken: file or payload is not what it should be)"
            return
        fi
        out="$(SDD_PLANS_DIR="$d/sdd/plans" LC_ALL=C.UTF-8 timeout 5 bash "$SELF" < "$replace_payload" 2>&1)"; rc=$?
        if [ "$rc" = 124 ]; then
            no "$1 (rc=124: no answer within 5 s, the limit in hooks.json; the edit would go through)"
        elif [ "$3" = block ]; then
            { [ "$rc" = 2 ] && [[ "$out" == *"'status:'"* ]]; } && ok "$1" || no "$1 (rc=$rc, out='$out')"
        else
            { [ "$rc" = 0 ] && [ -z "$out" ]; } && ok "$1" || no "$1 (rc=$rc, out='$out')"
        fi
    }
    edit_payload() { # <old> <new> <replace_all>
        command jq -n --arg fp "$replace_file" --arg old "$1" --arg new "$2" --argjson all "$3" \
            '{tool_name:"Edit", tool_input:{file_path:$fp, old_string:$old, new_string:$new, replace_all:$all}}' > "$replace_payload"
    }

    printf -- '---\ntitle: hardened plan\nstatus: hardened\n---\nthe plan\n' > "$replace_file"
    edit_payload hardened ready true
    replace_case "Edit with replace_all, first hit in the title, second in the status -> exit 2" \
        '.replace_all == true and .old_string == "hardened" and hits("hardened") == 2 and hits("title: hardened plan\nstatus: hardened\n") == 1' block

    edit_payload hardened ready false
    replace_case "the same Edit without replace_all changes the title only -> exit 0" \
        '.replace_all == false and .old_string == "hardened" and hits("hardened") == 2 and hits("title: hardened plan\nstatus: hardened\n") == 1' silent

    edit_payload plan idea true
    replace_case "Edit with replace_all of a word in title and body -> exit 0" \
        '.replace_all == true and .old_string == "plan" and hits("plan") == 2 and hits("hardened plan\n") == 1 and hits("the plan\n") == 1' silent

    # 15b) 5000 hits in 800 KB of multi-byte text.
    local letters
    letters="$(printf 'äöü%.0s' {1..24})"
    { printf -- '---\ntitle: Letters\nstatus: hardened\n---\n'
      printf "$letters mark hardened %s\n" {10001..15000}; } > "$replace_file"
    command jq -n --arg fp "$replace_file" \
        '{tool_name:"MultiEdit", tool_input:{file_path:$fp, edits:[
            {old_string:"mark", new_string:"ß", replace_all:true},
            {old_string:"status: hardened\n", new_string:"status: ready\n"}
        ]}}' > "$replace_payload"
    replace_case "MultiEdit: 5000 hits in 800 KB of multi-byte text, then the status -> exit 2 within 5 s" \
        '($text | utf8bytelength) >= 800000 and ($text | utf8bytelength - length) >= 300000 and hits("mark") == 5000
         and .edits[0].replace_all == true and hits(.edits[1].old_string) == 1' block

    command jq -n --arg fp "$replace_file" \
        '{tool_name:"mcp__lean-ctx__ctx_patch", tool_input:{path:$fp, op:"replace_all", old_text:"hardened", new_text:"geprüft"}}' > "$replace_payload"
    replace_case "ctx_patch replace_all: 5001 hits in 800 KB of multi-byte text, one in the status -> exit 2 within 5 s" \
        '($text | utf8bytelength) >= 800000 and ($text | utf8bytelength - length) >= 300000 and hits(.old_text) == 5001
         and .op == "replace_all" and hits("status: hardened\n") == 1' block

    # 15c) The old text of the second edit reaches over the empty lines to the
    #      end of the file. An edit that is not found lets the whole call pass,
    #      so the line ends must not get lost between the two edits.
    printf -- '---\ntitle: Ends\nstatus: hardened\n---\ntail\n\n\n\n' > "$replace_file"
    command jq -n --arg fp "$replace_file" \
        '{tool_name:"MultiEdit", tool_input:{file_path:$fp, edits:[
            {old_string:"title: Ends", new_string:"title: Line ends"},
            {old_string:"status: hardened\n---\ntail\n\n\n\n", new_string:"status: ready\n---\ntail\n"}
        ]}}' > "$replace_payload"
    replace_case "MultiEdit: second edit reaches over the empty lines at the end of the file -> exit 2" \
        '.edits[1].old_string as $old | ($text | endswith($old)) and ($old | endswith("tail\n\n\n\n")) and hits(.edits[0].old_string) == 1' block

    # 16) What the real Edit tool does to a file, tried on 2026-12-31: line ends
    #     at the end of old and new text count; LF text matches a CRLF file;
    #     curly and straight quotes match each other; an empty new text also
    #     takes the line end behind the old one.
    hit_case() { # <label> <file text> <edit|multi|patch|write> <old> <new> <replace_all> <literal hits of old> <block|silent>
        printf '%s' "$2" > "$replace_file"
        command jq -n --arg fp "$replace_file" --arg tool "$3" --arg old "$4" --arg new "$5" --argjson all "$6" '
            {old_string:$old, new_string:$new, replace_all:$all} as $edit
            | {edit:  {tool_name:"Edit", tool_input:({file_path:$fp} + $edit)},
               multi: {tool_name:"MultiEdit", tool_input:{file_path:$fp, edits:[$edit]}},
               patch: {tool_name:"mcp__lean-ctx__ctx_patch", tool_input:({path:$fp, old_text:$old, new_text:$new}
                        + if $all then {op:"replace_all"} else {} end)},
               write: {tool_name:"Write", tool_input:{file_path:$fp, content:$new}}}[$tool]' > "$replace_payload"
        replace_case "$3: $1" "if .content then .content != \$text
            else hits(.old_string // .old_text // .edits[0].old_string) == $7 end" "$8"
    }
    local text tool
    text=$'---\ntitle: hardened plan\nstatus: hardened\n---\nbody\n'
    for tool in edit multi patch; do
        hit_case "old text with its line end hits the status, not the title -> exit 2" \
            "$text" "$tool" $'hardened\n' $'ready\n' false 1 block
    done
    for tool in multi patch; do
        hit_case "replace_all, second hit in the status -> exit 2" "$text" "$tool" hardened ready true 2 block
        hit_case "the same without replace_all -> exit 0" "$text" "$tool" hardened ready false 2 silent
    done
    text=$'---\ntitle: x\nstatus: hardened\n---\nbody\n'
    hit_case "new text without the line end pulls the status into a comment -> exit 2" \
        "$text" edit $'title: x\n' 'title: x #' false 1 block
    hit_case "title with its line end -> exit 0" "$text" edit $'title: x\n' $'title: y\n' false 1 silent

    # 16b) The status is the last line of the file: without the last line end
    #      the second edit is not found, and the call would pass.
    printf -- '---\ntitle: hardened plan\nstatus: hardened\n' > "$replace_file"
    command jq -n --arg fp "$replace_file" \
        '{tool_name:"MultiEdit", tool_input:{file_path:$fp, edits:[
            {old_string:"plan", new_string:"idea"},
            {old_string:"hardened\n", new_string:"ready\n"}
        ]}}' > "$replace_payload"
    replace_case "multi: second edit needs the last line end of the file -> exit 2" \
        '.edits[1].old_string as $old | ($text | endswith("status: " + $old)) and hits($old) == 1 and hits(.edits[0].old_string) == 1' block

    # 16c) CRLF line ends in the file.
    text=$'---\r\ntitle: x\r\nstatus: hardened\r\n---\r\nbody\r\n'
    hit_case "CRLF file, LF text over two lines changes the status -> exit 2" \
        "$text" edit $'title: x\nstatus: hardened' $'title: x\nstatus: ready' false 0 block
    hit_case "CRLF file, status changed inside its line -> exit 2" "$text" edit hardened ready false 1 block
    hit_case "CRLF file, LF content with another status -> exit 2" \
        "$text" write "" $'---\ntitle: x\nstatus: ready\n---\nbody\n' false 0 block
    hit_case "CRLF file, CRLF content with another status -> exit 2" \
        "$text" write "" "${text/hardened/ready}" false 0 block
    hit_case "CRLF file, title changed inside its line -> exit 0" "$text" edit 'title: x' 'title: y' false 1 silent
    hit_case "CRLF file, LF text over two lines changes the title only -> exit 0" \
        "$text" edit $'title: x\nstatus: hardened' $'title: y\nstatus: hardened' false 0 silent
    hit_case "CRLF file, CRLF content with another title -> exit 0" \
        "$text" write "" "${text/title: x/title: y}" false 0 silent
    hit_case "CRLF file, the same content with LF -> exit 0" "$text" write "" "${text//$'\r'/}" false 0 silent

    # 16d) Quotes of the other kind. The reason in the last file must not change
    #      because a comparison makes all quotes alike.
    hit_case "straight quotes in the file, curly ones in the old text -> exit 2" \
        $'---\ntitle: x\nstatus: "hardened"\n---\n' edit 'status: “hardened”' 'status: ready' false 0 block
    hit_case "curly quotes in the file, straight ones in the old text -> exit 2" \
        $'---\ntitle: x\nstatus: “hardened”\n---\n' edit 'status: "hardened"' 'status: ready' false 0 block
    hit_case "title changed through other quotes, curly quotes in human_required -> exit 0" \
        $'---\ntitle: “x”\nstatus: hardened\nhuman_required: the “big” migration\n---\n' edit 'title: "x"' 'title: y' false 0 silent

    hit_case "curly quotes put around the status -> exit 2" \
        $'---\ntitle: x\nstatus: hardened\n---\n' edit 'status: hardened' 'status: “hardened”' false 1 block

    # 16e) An empty new text.
    hit_case "empty new text for a part of the status, no line end behind it -> exit 2" \
        $'---\ntitle: x\nstatus: hardened\n---\n' edit hard "" false 1 block
    hit_case "empty new text at the end of a comment above the status -> exit 2" \
        $'---\ntitle: x #abc\nstatus: hardened\n---\n' edit abc "" false 1 block
    hit_case "empty new text takes a whole line above the status -> exit 0" \
        $'---\ntitle: x\nnote\nstatus: hardened\n---\n' edit note "" false 1 silent
    hit_case "replace_all with empty new text, second hit ends a comment above the status -> exit 2" \
        $'---\ntitle: abc x\n# abc\nstatus: hardened\n---\n' edit abc "" true 2 block

    echo ""
    echo "Results: $p passed, $f failed"
    [ "$f" -eq 0 ]
}

# ── entry point ──────────────────────────────────────────────────────────────

if [ "${1:-}" = "--self-test" ]; then
    self_test
    exit $?
fi

main() {
    command -v jq >/dev/null 2>&1 || { cat >/dev/null; exit 0; }

    local result field file tool_name
    # Bytes, not characters: in multi-byte text bash needs many times longer for
    # the same replacement, and a hook that runs out of its 5 s does not block.
    result="$(export LC_ALL=C; decide)" || exit 0
    [ -z "$result" ] && exit 0

    field="${result%%|*}"
    file="${result#*|}"
    if [ "$field" = "human_required" ]; then
        echo "goalforge-single-writer: mutation of 'human_required:' in ${file} is blocked — human_required is monotonic (ticket-72): an agent may SET it once (null -> \"<reason>\") and may never clear or weaken it." >&2
    else
        echo "goalforge-single-writer: direct mutation of '${field}:' in ${file} is blocked — use the sanctioned writers goalforge-transition.sh / goalforge-goal-hash.sh (Bash path)." >&2
    fi
    goalforge_emit_gate_result "single-writer" "fail" "direct mutation of '${field}:'" "$file"
    exit 2
}

main
