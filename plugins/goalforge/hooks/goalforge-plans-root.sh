#!/usr/bin/env bash
# goalforge-plans-root.sh — the ONE PLANS_ROOT rule, as a sourced library plus
# a --print CLI form (spec Interface Contract 9; references/schema.md, section
# "PLANS_ROOT resolution", is the written rule).
#
# Two entry points share this file:
#   goalforge_resolve_plans_root [<anchor>]   FAIL-CLOSED resolver for scripts
#       (goalforge-validate.sh, -status.sh, -archive.sh, -archive-batch.sh,
#       -doctor.sh source this file; the two Python sites run the CLI form).
#       Prints the root and returns 0, or writes ONE stderr line naming
#       SDD_PLANS_DIR and returns 2. Order:
#         1. $SDD_PLANS_DIR          (explicit override, first priority)
#         inside a git repository (git root of <anchor>, default $PWD) ONLY:
#         2. <git-root>/plans        when it holds a feature directory
#         2b. <git-root>             when the git root IS itself named `plans`
#                                    (a plans tree kept as its own git repo) and
#                                    holds a feature directory
#         else refuse: an absent or empty plans/, or one with no feature
#         directory (ideas-only, archive-only), is an error, never a fallback.
#         outside git ONLY:
#         3. <anchor>/plans          when it is a directory
#         4. $HOME/.claude/plans     (the global plans root)
#       A feature directory is an immediate subdirectory holding a regular
#       overview.md whose name is not dot-prefixed and not _archived/_archive.
#   bash goalforge-plans-root.sh --print [--from <dir>]   the CLI form, active
#       only when this file is executed, never when sourced: prints the root and
#       exits 0, or exits 2 with one stderr line naming SDD_PLANS_DIR; no
#       argument prints usage and exits 2; -h/--help prints usage and exits 0.
#
# The HOOK path keeps the candidate list below: goalforge_plans_roots,
# goalforge_under_plans_root, goalforge_feature_dir_for and goalforge_wp_for.
# No hook may re-implement it; source this file and call
# `goalforge_under_plans_root`.
#
# Layout-independent by construction: this file is sourced from the hook's OWN
# directory after `readlink -f` on ${BASH_SOURCE[0]}, so the package, plugin and
# dotfiles-symlink install routes all find it beside the hook that needs it.
#
# ZERO-BREAKAGE (hook path): no hook-path function exits, blocks, or writes
# outside stdout; `goalforge_under_plans_root` returns 1 (not under a plans
# root) on any doubt — a hook's fast path must fall silent, never block, when
# resolution fails. Only goalforge_resolve_plans_root writes stderr (its one
# refusal line), and no hook-path function calls it.

# Normalise an ABSOLUTE path: drop `.` and empty segments, resolve `..`
# lexically. Pure bash — no python3/realpath dependency on the fast path, which
# runs on every Edit/Write in the session. A relative path is returned verbatim
# (callers reject those before comparing).
goalforge_normpath() {
    local p="${1:-}" out="" seg noglob=0
    case "$p" in /*) ;; *) printf '%s' "$p"; return 0 ;; esac
    # A path segment must never glob-expand below — but this helper is SOURCED
    # into the caller's shell, so it restores the caller's `set -f` state rather
    # than blindly clearing it (a caller that runs noglob stays noglob).
    case "$-" in *f*) noglob=1 ;; esac
    set -f
    local IFS=/
    for seg in $p; do
        case "$seg" in
            ''|.) continue ;;
            ..)   out="${out%/*}" ;;
            *)    out="$out/$seg" ;;
        esac
    done
    [ "$noglob" -eq 1 ] || set +f
    printf '%s' "${out:-/}"
}

# HOOK path: print the candidate plans roots, in spec order, one per line.
# $1 (optional): the file being judged — its directory anchors the git-root leg.
goalforge_plans_roots() {
    local file="${1:-}" gitroot
    [ -n "${SDD_PLANS_DIR:-}" ] && printf '%s\n' "$SDD_PLANS_DIR"
    if [ -n "$file" ]; then
        gitroot="$(git -C "$(dirname -- "$file")" rev-parse --show-toplevel 2>/dev/null)" || gitroot=""
        if [ -n "$gitroot" ]; then
            printf '%s\n' "$gitroot/plans"
            # Leg 2b — the plans tree is its own git repo, so the git root IS
            # the plans root and leg 2 above would look for `plans/plans`.
            case "${gitroot##*/}" in plans) printf '%s\n' "$gitroot" ;; esac
        fi
    fi
    [ -n "${HOME:-}" ] && printf '%s\n' "$HOME/.claude/plans"
    return 0
}

# True (0) iff $1 is, or lives under, one of the resolved plans roots.
# `~/`-prefixed and absolute paths are accepted; anything else is not a path
# this hook can judge, so it is treated as out of scope.
goalforge_under_plans_root() {
    local file="${1:-}" root
    [ -n "$file" ] || return 1
    case "$file" in
        /*) ;;
        "~/"*) file="${HOME:-}/${file#\~/}" ;;
        *) return 1 ;;
    esac
    file="$(goalforge_normpath "$file")"
    # The roots are read to EOF via command substitution BEFORE the loop, never
    # streamed through `< <(...)`: the loop returns on the first match, and an
    # early return closes a process-substitution pipe while the producer still
    # has roots to print. With SIGPIPE inherited as ignored (as the GitHub
    # Actions job shell sees it) that producer's printf fails with EPIPE instead
    # of dying silently, and bash reports "printf: write error: Broken pipe" on
    # the hook's stderr.
    while IFS= read -r root; do
        [ -n "$root" ] || continue
        root="$(goalforge_normpath "$root")"
        case "$file" in "$root"|"$root"/*) return 0 ;; esac
    done <<< "$(goalforge_plans_roots "$file")"
    return 1
}

# Prints <root>/<feature-slug> for $1 (a path under a resolved plans root), or
# nothing if $1 does not resolve under any root. Used only to locate the
# feature dir's trace-events.jsonl for gate.result emission — never for
# scoping decisions (goalforge_under_plans_root owns that).
goalforge_feature_dir_for() {
    local file="${1:-}" root norm rest slug
    [ -n "$file" ] || return 1
    case "$file" in
        /*) ;;
        "~/"*) file="${HOME:-}/${file#\~/}" ;;
        *) return 1 ;;
    esac
    norm="$(goalforge_normpath "$file")"
    # Read to EOF first — early return below; see goalforge_under_plans_root.
    while IFS= read -r root; do
        [ -n "$root" ] || continue
        root="$(goalforge_normpath "$root")"
        case "$norm" in
            "$root"/*)
                rest="${norm#"$root"/}"
                slug="${rest%%/*}"
                [ -n "$slug" ] && printf '%s/%s\n' "$root" "$slug" && return 0
                ;;
        esac
    done <<< "$(goalforge_plans_roots "$norm")"
    return 1
}

# Prints the `wp` field value (trace-events.md schema) for $1, a file already
# known to resolve under a plans root via goalforge_feature_dir_for. `wp` names
# whichever directory OWNS the file: the first path segment under the feature
# dir (a WP dir basename, e.g. `wp-01`) when the file lives inside one, else
# the feature slug itself (basename of the feature dir) for a feature-level
# file (the feature's own overview.md/spec.md) — mirroring how
# goalforge-transition.sh derives `wp` (WP_DIR basename, or FEATURE_DIR
# basename for a feature-kind transition). Prints nothing on any doubt; the
# caller treats an empty wp as "cannot attribute" and skips emission.
goalforge_wp_for() {
    local file="${1:-}" feat_dir norm rest first
    [ -n "$file" ] || return 1
    feat_dir="$(goalforge_feature_dir_for "$file" 2>/dev/null)" || return 1
    [ -n "$feat_dir" ] || return 1
    norm="$(goalforge_normpath "$file")"
    feat_dir="$(goalforge_normpath "$feat_dir")"
    case "$norm" in
        "$feat_dir"/*) rest="${norm#"$feat_dir"/}" ;;
        *) return 1 ;;
    esac
    first="${rest%%/*}"
    if [ "$first" = "$rest" ]; then
        # File sits directly in the feature dir (e.g. overview.md, spec.md) ->
        # no owning WP subdirectory -> attribute to the feature itself.
        printf '%s' "$(basename -- "$feat_dir")"
    else
        printf '%s' "$first"
    fi
}

# Best-effort gate.result emission — NEVER affects the caller's exit code.
# $1 gate name, $2 result (pass|fail|warn — trace-events.md enum), $3 reason,
# $4 the file the hook judged. `wp` is derived here (never passed in) via
# goalforge_wp_for, per trace-events.md's `gate.result` contract (wp/gate/
# result/reason all required). Degrades silently: an unresolved feature dir,
# an undeterminable wp, a missing goalforge-trace-emit, or a rejected event
# (e.g. an event type this trace-events.md revision does not yet declare) is
# swallowed — this is a side-effect log call, not the hook's own guard
# decision.
goalforge_emit_gate_result() {
    local gate="$1" result="$2" reason="$3" file="${4:-}" feat_dir wp emit
    feat_dir="$(goalforge_feature_dir_for "$file" 2>/dev/null)" || return 0
    [ -n "$feat_dir" ] || return 0
    wp="$(goalforge_wp_for "$file" 2>/dev/null)" || return 0
    [ -n "$wp" ] || return 0
    emit="$HOOK_DIR/../scripts/goalforge-trace-emit"
    [ -x "$emit" ] || return 0
    command -v python3 >/dev/null 2>&1 || return 0
    GF_WP="$wp" GF_GATE="$gate" GF_RESULT="$result" GF_REASON="$reason" python3 -c '
import json, os, sys
sys.stdout.write(json.dumps({
    "type": "gate.result",
    "wp": os.environ["GF_WP"],
    "gate": os.environ["GF_GATE"],
    "result": os.environ["GF_RESULT"],
    "reason": os.environ["GF_REASON"],
}))
' 2>/dev/null | "$emit" --feature-dir "$feat_dir" >/dev/null 2>&1 || true
    return 0
}

# True (0) iff $1 holds a feature directory: an immediate subdirectory with a
# regular overview.md, not dot-prefixed, not _archived/_archive. Frontmatter is
# not parsed and _archived/ is not descended into. Restores the caller's
# noglob/nullglob/dotglob state (this file is sourced into the caller's shell).
goalforge_has_feature_dir() {
    local root="${1:-}" ov name found=1 noglob=0 restore
    [ -n "$root" ] && [ -d "$root" ] || return 1
    case "$-" in *f*) noglob=1 ;; esac
    restore="$(shopt -p nullglob dotglob)"
    set +f; shopt -u nullglob dotglob
    for ov in "$root"/*/overview.md; do
        [ -f "$ov" ] || continue
        name="${ov%/overview.md}"; name="${name##*/}"
        case "$name" in .*|_archived|_archive) continue ;; esac
        found=0; break
    done
    eval "$restore"
    [ "$noglob" -eq 0 ] || set -f
    return "$found"
}

# SCRIPT path: the fail-closed resolver (see the header for the order).
# $1 (optional): the anchor directory (or a file in it); default $PWD.
goalforge_resolve_plans_root() {
    local anchor="${1:-$PWD}" gitroot
    if [ -n "${SDD_PLANS_DIR:-}" ]; then
        printf '%s\n' "$SDD_PLANS_DIR"
        return 0
    fi
    [ -d "$anchor" ] || anchor="$(dirname -- "$anchor")"
    gitroot="$(git -C "$anchor" rev-parse --show-toplevel 2>/dev/null)" || gitroot=""
    if [ -n "$gitroot" ]; then
        if goalforge_has_feature_dir "$gitroot/plans"; then
            printf '%s\n' "$gitroot/plans"
            return 0
        fi
        case "${gitroot##*/}" in
            plans)
                if goalforge_has_feature_dir "$gitroot"; then
                    printf '%s\n' "$gitroot"
                    return 0
                fi ;;
        esac
        printf 'goalforge: no plans root in git repository %s (plans/ absent, empty or without a feature directory); set SDD_PLANS_DIR to the plans root\n' "$gitroot" >&2
        return 2
    fi
    if [ -d "$anchor/plans" ]; then
        printf '%s\n' "$anchor/plans"
        return 0
    fi
    if [ -n "${HOME:-}" ]; then
        printf '%s\n' "$HOME/.claude/plans"
        return 0
    fi
    printf 'goalforge: no plans root outside git (no plans/ in %s, HOME unset); set SDD_PLANS_DIR to the plans root\n' "$anchor" >&2
    return 2
}

goalforge__plans_root_usage() {
    printf '%s\n' \
        'usage: bash goalforge-plans-root.sh --print [--from <dir>]' \
        '  --print        print the resolved plans root (exit 0) or refuse with one' \
        '                 stderr line naming SDD_PLANS_DIR (exit 2)' \
        '  --from <dir>   anchor directory for the git-root legs (default: $PWD)' \
        '  -h, --help     this text'
}

# CLI form — runs only when this file is executed, never when it is sourced.
if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
    case "${1:-}" in
        -h|--help) goalforge__plans_root_usage; exit 0 ;;
        --print)
            shift
            _gf_from=""
            if [ "${1:-}" = "--from" ]; then
                [ -n "${2:-}" ] || { goalforge__plans_root_usage >&2; exit 2; }
                _gf_from="$2"; shift 2
            fi
            [ "$#" -eq 0 ] || { goalforge__plans_root_usage >&2; exit 2; }
            goalforge_resolve_plans_root "$_gf_from" || exit 2
            exit 0 ;;
        *) goalforge__plans_root_usage >&2; exit 2 ;;
    esac
fi
