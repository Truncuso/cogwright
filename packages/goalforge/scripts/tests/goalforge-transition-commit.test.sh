#!/usr/bin/env bash
# goalforge-transition-commit.test.sh — b5: the commit link of
# goalforge-transition.sh (spec Interface Contract 9; rulings R37, R61, R63, R66,
# R68). Every case runs against sibling plans and code git work trees built by
# fixtures/sibling-repo/build.sh under mktemp; one block and one allow case per
# refusal, plus the edges that must write no commit.linked row.
set -uo pipefail

SD="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TRANSITION="${TRANSITION_SUT:-$SD/../goalforge-transition.sh}"
EMIT="$SD/../goalforge-trace-emit"
BUILD="$SD/fixtures/sibling-repo/build.sh"
PASS=0; FAIL=0
ok()  { echo "  PASS: $1"; PASS=$((PASS+1)); }
bad() { echo "  FAIL: $1"; FAIL=$((FAIL+1)); }
check() { if eval "$2"; then ok "$1"; else bad "$1"; echo "        rc=$RC out: $(printf '%s' "$OUT" | head -c 400)"; fi; }

T="$(mktemp -d)"
trap 'rm -rf "$T"' EXIT
export HOME="$T/home"; mkdir -p "$HOME"
unset SDD_PLANS_DIR GOALFORGE_TRACE_EMIT

N=0
fresh() {  # builds a new sibling tree; sets F (root), PR, CR, FEAT
    N=$((N+1)); F="$T/f$N"
    bash "$BUILD" "$F" >/dev/null || { echo "builder failed" >&2; exit 1; }
    PR="$F/plans-repo"; CR="$F/code-repo"; FEAT="$PR/feat"
}
set_status() { sed -i "s/^status: .*/status: $2/" "$1/overview.md"; }
# run <cwd> <target> <to> [args...]: sets RC and OUT (stdout+stderr)
run() { local cwd="$1"; shift; OUT="$(cd "$cwd" && bash "$TRANSITION" "$1" "$2" --reason "b5 case" "${@:3}" 2>&1)"; RC=$?; }
ledger_rows()  { [[ -f "$FEAT/.sdd-transitions.jsonl" ]] && grep -c "\"wp\": \"$1\"" "$FEAT/.sdd-transitions.jsonl" || echo 0; }
linked_rows()  { jq -c "select(.type==\"commit.linked\" and .wp==\"$1\")" "$FEAT/trace-events.jsonl" 2>/dev/null; }
linked_count() { linked_rows "$1" | grep -c . ; }
linked_field() { linked_rows "$1" | tail -n1 | jq -r ".$2 // \"\""; }
ledger_commit() { jq -r "select(.wp==\"$1\") | .commit" "$FEAT/.sdd-transitions.jsonl" | tail -n1; }
status_commit() { jq -r "select(.type==\"wp.status_changed\" and .wp==\"$1\") | .commit // \"\"" "$FEAT/trace-events.jsonl" | tail -n1; }
head_of() { git -C "$1" rev-parse "${2:-HEAD}"; }

echo "── allow: code WP from the code repository links the code HEAD (repo=code-repo)"
fresh
run "$CR" "$FEAT/wp-01-code" implemented
check "rc 0" '[[ $RC -eq 0 ]]'
check "commit.linked carries the code HEAD" '[[ "$(linked_field wp-01-code commit)" == "$(head_of "$CR")" ]]'
check "repo names the code repository" '[[ "$(linked_field wp-01-code repo)" == code-repo ]]'
check "ledger and wp.status_changed carry the same sha" '[[ "$(ledger_commit wp-01-code)" == "$(head_of "$CR")" && "$(status_commit wp-01-code)" == "$(head_of "$CR")" ]]'
check "exactly one commit.linked row" '[[ "$(linked_count wp-01-code)" == 1 ]]'
check "no row carries an absolute or home path or URL" '! grep -qE "\"(/|~|[a-z]+://)|$F" "$FEAT/trace-events.jsonl"'

echo "── block: code WP from the plans repository without --code-root"
fresh
run "$PR" "$FEAT/wp-01-code" implemented
check "rc 2" '[[ $RC -eq 2 ]]'
check "stderr names --code-root" 'grep -q -- "--code-root" <<<"$OUT"'
check "no ledger row, no commit.linked row" '[[ "$(ledger_rows wp-01-code)" == 0 && "$(linked_count wp-01-code)" == 0 ]]'
check "status unchanged" 'grep -q "^status: executing" "$FEAT/wp-01-code/overview.md"'
echo "── allow: plans repository + --code-root links the code repository"
run "$PR" "$FEAT/wp-01-code" implemented --code-root "$CR"
check "rc 0" '[[ $RC -eq 0 ]]'
check "repo=code-repo, commit = code HEAD" '[[ "$(linked_field wp-01-code repo)" == code-repo && "$(linked_field wp-01-code commit)" == "$(head_of "$CR")" ]]'

echo "── allow: docs-only WP links the plans repository"
run "$PR" "$FEAT/wp-02-docs" implemented
check "rc 0" '[[ $RC -eq 0 ]]'
check "commit = plans HEAD, repo=plans-repo" '[[ "$(linked_field wp-02-docs commit)" == "$(head_of "$PR")" && "$(linked_field wp-02-docs repo)" == plans-repo ]]'

echo "── allow: --code-root naming a linked worktree records the main repository name"
fresh
run "$PR" "$FEAT/wp-01-code" implemented --code-root "$F/code-wt"
check "rc 0" '[[ $RC -eq 0 ]]'
check "repo=code-repo (not code-wt)" '[[ "$(linked_field wp-01-code repo)" == code-repo ]]'

echo "── block/allow: --commit must resolve; a 7-char sha is recorded in full"
fresh
run "$CR" "$FEAT/wp-01-code" implemented --commit 0000000deadbeef
check "unresolvable --commit: rc 2" '[[ $RC -eq 2 ]]'
check "stderr names --commit" 'grep -q -- "--commit" <<<"$OUT"'
check "no ledger row, no commit.linked row" '[[ "$(ledger_rows wp-01-code)" == 0 && "$(linked_count wp-01-code)" == 0 ]]'
SHORT="$(git -C "$CR" rev-parse --short=7 HEAD)"
run "$CR" "$FEAT/wp-01-code" implemented --commit "$SHORT"
check "7-char --commit: rc 0" '[[ $RC -eq 0 ]]'
check "full 40-char sha in commit.linked, ledger, wp.status_changed" '[[ "$(linked_field wp-01-code commit)" =~ ^[0-9a-f]{40}$ && "$(linked_field wp-01-code commit)" == "$(head_of "$CR")" && "$(ledger_commit wp-01-code)" == "$(head_of "$CR")" && "$(status_commit wp-01-code)" == "$(head_of "$CR")" ]]'

echo "── block/allow: the commit's first-parent diff must touch owned_files"
fresh
run "$CR" "$FEAT/wp-01-code" implemented --commit merge-miss
check "merge whose first-parent diff misses owned_files: rc 2" '[[ $RC -eq 2 ]]'
check "stderr names owned_files" 'grep -q "owned_files" <<<"$OUT"'
check "no ledger row, no commit.linked row" '[[ "$(ledger_rows wp-01-code)" == 0 && "$(linked_count wp-01-code)" == 0 ]]'
run "$CR" "$FEAT/wp-01-code" implemented --commit merge-hit
check "--no-ff merge whose first-parent diff touches owned_files: rc 0" '[[ $RC -eq 0 && "$(linked_field wp-01-code commit)" == "$(head_of "$CR" merge-hit)" ]]'
fresh
run "$CR" "$FEAT/wp-01-code" implemented --commit root
check "root commit adding owned_files: rc 0" '[[ $RC -eq 0 && "$(linked_field wp-01-code commit)" == "$(head_of "$CR" root)" ]]'

echo "── block: split-owned WP (R63), from each repository and with --code-root"
fresh
for how in code plans coderoot; do
    case "$how" in
        code)     run "$CR" "$FEAT/wp-03-split" implemented ;;
        plans)    run "$PR" "$FEAT/wp-03-split" implemented ;;
        coderoot) run "$PR" "$FEAT/wp-03-split" implemented --code-root "$CR" ;;
    esac
    check "split ($how): rc 2 naming --code-root" '[[ $RC -eq 2 ]] && grep -q -- "--code-root" <<<"$OUT"'
    check "split ($how): no ledger row, no commit.linked row" '[[ "$(ledger_rows wp-03-split)" == 0 && "$(linked_count wp-03-split)" == 0 ]]'
done

echo "── allow: deleted owned file belongs through the parent and the diff"
run "$CR" "$FEAT/wp-04-del" implemented
check "rc 0, repo=code-repo" '[[ $RC -eq 0 && "$(linked_field wp-04-del repo)" == code-repo ]]'

echo "── allow: a plans path behind a git-excluded symlink never links the code repository"
run "$CR" "$FEAT/wp-05-link" implemented
check "rc 0, links the plans repository" '[[ $RC -eq 0 && "$(linked_field wp-05-link repo)" == plans-repo && "$(linked_field wp-05-link commit)" == "$(head_of "$PR")" ]]'

echo "── edges other than into implemented write no commit.linked row and an empty commit"
fresh
WPD="$FEAT/wp-01-code"
sed -i 's/^plan: feat$/plan: feat\nschema_version: 6/' "$WPD/overview.md"
set_status "$WPD" ready
printf '{"ts": "2026-12-07T00:00:00Z", "wp": "wp-01-code", "from": "hardened", "to": "ready", "reason": "seed", "commit": ""}\n' >"$FEAT/.sdd-transitions.jsonl"
run "$CR" "$WPD" executing --commit HEAD
check "ready -> executing with --commit: rc 2" '[[ $RC -eq 2 ]]'
check "stderr names --commit and the edge" 'grep -q -- "--commit" <<<"$OUT" && grep -q "ready -> executing" <<<"$OUT"'
check "no ledger row, no commit.linked row" '[[ "$(ledger_rows wp-01-code)" == 1 && "$(linked_count wp-01-code)" == 0 ]]'
run "$PR" "$WPD" executing
check "ready -> executing from the plans repository: rc 0" '[[ $RC -eq 0 ]]'
check "executing edge: empty commit, no commit.linked" '[[ -z "$(ledger_commit wp-01-code)" && -z "$(status_commit wp-01-code)" && "$(linked_count wp-01-code)" == 0 ]]'
run "$CR" "$WPD" implemented
check "executing -> implemented: rc 0, one commit.linked" '[[ $RC -eq 0 && "$(linked_count wp-01-code)" == 1 ]]'
for g in A B C; do
    python3 "$EMIT" --feature-dir "$FEAT" --event "{\"type\":\"gate.result\",\"wp\":\"wp-01-code\",\"gate\":\"$g\",\"result\":\"pass\"}" >/dev/null 2>&1
done
run "$PR" "$WPD" verified
check "implemented -> verified: rc 0" '[[ $RC -eq 0 ]]'
check "verified edge: empty commit, still one commit.linked" '[[ -z "$(ledger_commit wp-01-code)" && -z "$(status_commit wp-01-code)" && "$(linked_count wp-01-code)" == 1 ]]'

fresh
WPS="$FEAT/wp-01-code"; set_status "$WPS" spec
run "$PR" "$WPS" hardened
check "code WP spec -> hardened from the plans repository without --code-root: rc 0" '[[ $RC -eq 0 ]]'
check "hardened edge: empty commit, no commit.linked" '[[ -z "$(ledger_commit wp-01-code)" && -z "$(status_commit wp-01-code)" && "$(linked_count wp-01-code)" == 0 ]]'
run "$PR" "$WPS" spec
check "reopen hardened -> spec: rc 0, empty commit, no commit.linked" '[[ $RC -eq 0 && -z "$(ledger_commit wp-01-code)" && "$(linked_count wp-01-code)" == 0 ]]'
check "reopen hardened -> spec: wp.status_changed commit empty" '[[ -n "$(jq -c "select(.type==\"wp.status_changed\" and .wp==\"wp-01-code\" and .to==\"spec\")" "$FEAT/trace-events.jsonl")" && -z "$(status_commit wp-01-code)" ]]'

echo "── feature edge executing -> completed writes no commit.linked and an empty commit"
run "$PR" "$FEAT" completed
check "rc 0" '[[ $RC -eq 0 ]]'
check "feature.status_changed commit empty, no commit.linked" '[[ -z "$(jq -r "select(.type==\"feature.status_changed\") | .commit // \"\"" "$FEAT/trace-events.jsonl" | tail -n1)" && "$(jq -c "select(.type==\"commit.linked\")" "$FEAT/trace-events.jsonl" | grep -c .)" == 0 ]]'

echo "── owned_files is read as YAML: zero-indent, flow over lines, quoted ' #'"
# set_owned <wp dir> <yaml>: replaces the owned_files block of the frontmatter
set_owned() {
    python3 - "$1/overview.md" "$2" <<'PY'
import sys
p, block = sys.argv[1], sys.argv[2]
fm, rest = open(p, encoding="utf-8").read()[4:].split("\n---\n", 1)
keep = [ln for ln in fm.split("\n") if not ln.startswith(("owned_files:", "  - "))]
open(p, "w", encoding="utf-8").write("---\n" + "\n".join(keep + [block]) + "\n---\n" + rest)
PY
}
for shape in zero flow; do
    fresh
    case "$shape" in
        zero) set_owned "$FEAT/wp-01-code" $'owned_files:\n- src/a.sh' ;;
        flow) set_owned "$FEAT/wp-01-code" $'owned_files: [src/a.sh,\n  src/del.sh]' ;;
    esac
    run "$PR" "$FEAT/wp-01-code" implemented
    check "$shape: from the plans repository rc 2 naming --code-root" '[[ $RC -eq 2 ]] && grep -q -- "--code-root" <<<"$OUT"'
    check "$shape: no ledger row, no commit.linked row" '[[ "$(ledger_rows wp-01-code)" == 0 && "$(linked_count wp-01-code)" == 0 ]]'
    run "$CR" "$FEAT/wp-01-code" implemented
    check "$shape: from the code repository links the code HEAD" '[[ $RC -eq 0 && "$(linked_field wp-01-code commit)" == "$(head_of "$CR")" ]]'
done
fresh
echo q >"$CR/src/x #1.sh"
git -C "$CR" add -A && git -C "$CR" -c user.name=t -c user.email=t@example.invalid -c commit.gpgsign=false commit -qm "add x #1"
set_owned "$FEAT/wp-01-code" $'owned_files:\n  - "src/x #1.sh"  # comment'
run "$PR" "$FEAT/wp-01-code" implemented
check "quoted ' #': from the plans repository rc 2 naming --code-root" '[[ $RC -eq 2 ]] && grep -q -- "--code-root" <<<"$OUT"'
run "$CR" "$FEAT/wp-01-code" implemented
check "quoted ' #': entry kept whole, links the code HEAD" '[[ $RC -eq 0 && "$(linked_field wp-01-code commit)" == "$(head_of "$CR")" ]]'

echo "── block: malformed owned_files fails closed on the edge into implemented"
for shape in mapping nonstring emptystr scalar broken; do
    fresh
    case "$shape" in
        mapping)   set_owned "$FEAT/wp-01-code" $'owned_files: {src/a.sh: x}' ;;
        nonstring) set_owned "$FEAT/wp-01-code" $'owned_files:\n  - src/a.sh\n  - 7' ;;
        emptystr)  set_owned "$FEAT/wp-01-code" $'owned_files:\n  - ""' ;;
        scalar)    set_owned "$FEAT/wp-01-code" $'owned_files: src/a.sh' ;;
        broken)    set_owned "$FEAT/wp-01-code" $'owned_files: [src/a.sh' ;;
    esac
    run "$CR" "$FEAT/wp-01-code" implemented
    check "$shape: rc 2, one stderr line naming owned_files and the overview" '[[ $RC -eq 2 && "$(grep -c . <<<"$OUT")" == 1 ]] && grep -q "owned_files" <<<"$OUT" && grep -qF "$FEAT/wp-01-code/overview.md" <<<"$OUT"'
    check "$shape: no ledger row, no commit.linked row, status unchanged" '[[ "$(ledger_rows wp-01-code)" == 0 && "$(linked_count wp-01-code)" == 0 ]] && grep -q "^status: executing" "$FEAT/wp-01-code/overview.md"'
done

echo "── order: the respec and ready-row gates refuse before the commit link"
fresh
WPG="$FEAT/wp-01-code"
sed -i 's/^plan: feat$/plan: feat\nschema_version: 6/' "$WPG/overview.md"
mkdir -p "$WPG/reharden"
printf -- '---\nsince_ready_ts: none\n---\n' >"$WPG/reharden/2026-12-07-respec-x.md"
run "$PR" "$WPG" implemented
check "stale respec file: rc 1 with the respec gate's message" '[[ $RC -eq 1 ]] && grep -q "refused: .*respec-x.md has no hardened -> ready ledger row" <<<"$OUT"'
check "stale respec file: no code-root message" '! grep -q -- "--code-root" <<<"$OUT"'
check "stale respec file: no ledger row, no commit.linked row" '[[ "$(ledger_rows wp-01-code)" == 0 && "$(linked_count wp-01-code)" == 0 ]]'
rm -r "$WPG/reharden"
run "$PR" "$WPG" implemented
check "no ready row: rc 2 with the ready-row gate's message" '[[ $RC -eq 2 ]] && grep -q "implemented refused: wp-01-code has no -> ready ledger row" <<<"$OUT"'
check "no ready row: no code-root message" '! grep -q -- "--code-root" <<<"$OUT"'
check "no ready row: no ledger row, no commit.linked row" '[[ "$(ledger_rows wp-01-code)" == 0 && "$(linked_count wp-01-code)" == 0 ]]'

echo "── allow: no owned_files, feature directory outside git"
fresh
FEAT="$F/nogit/feat"
run "$F/nogit" "$FEAT/wp-01-none" implemented
check "rc 0" '[[ $RC -eq 0 ]]'
check "empty commit on ledger and wp.status_changed, no commit.linked" '[[ -z "$(ledger_commit wp-01-none)" && -z "$(status_commit wp-01-none)" && "$(linked_count wp-01-none)" == 0 ]]'

echo "── allow: wp-06-empty (in git, no owned_files) with no flags, from each repository"
for where in code plans; do
    fresh
    case "$where" in code) run "$CR" "$FEAT/wp-06-empty" implemented ;; plans) run "$PR" "$FEAT/wp-06-empty" implemented ;; esac
    check "no owned_files ($where): rc 0" '[[ $RC -eq 0 ]]'
    check "no owned_files ($where): empty commit on ledger and wp.status_changed, no commit.linked" '[[ -z "$(ledger_commit wp-06-empty)" && -z "$(status_commit wp-06-empty)" && "$(linked_count wp-06-empty)" == 0 ]]'
done

echo "── allow: owned_files, feature directory outside git, no flags"
fresh
FEAT="$F/nogit/feat"
run "$F/nogit" "$FEAT/wp-02-owned" implemented
check "rc 0" '[[ $RC -eq 0 ]]'
check "empty commit on ledger and wp.status_changed, no commit.linked" '[[ -z "$(ledger_commit wp-02-owned)" && -z "$(status_commit wp-02-owned)" && "$(linked_count wp-02-owned)" == 0 ]]'

echo "── block/allow: a shallow-clone boundary commit is refused; below the boundary links as in the full clone"
fresh
git clone -q --depth 1 "file://$CR" "$F/shallow1"
git clone -q --depth 2 "file://$CR" "$F/shallow2"
run "$F/shallow1" "$FEAT/wp-01-code" implemented
check "depth 1, HEAD is the boundary: rc 2" '[[ $RC -eq 2 ]]'
check "one stderr line naming the commit, shallow clone and the remedy" '[[ "$(grep -c . <<<"$OUT")" == 1 ]] && grep -qF "$(head_of "$CR")" <<<"$OUT" && grep -q "shallow clone" <<<"$OUT" && grep -q "fetch --deepen" <<<"$OUT"'
check "no ledger row, no commit.linked row, status unchanged" '[[ "$(ledger_rows wp-01-code)" == 0 && "$(linked_count wp-01-code)" == 0 ]] && grep -q "^status: executing" "$FEAT/wp-01-code/overview.md"'
run "$PR" "$FEAT/wp-01-code" implemented --code-root "$F/shallow2"
check "depth 2 via --code-root: rc 0, links the full clone's HEAD" '[[ $RC -eq 0 && "$(linked_field wp-01-code commit)" == "$(head_of "$CR")" ]]'

echo "── block: owned_files written relative to the wrong base names the base directory (R121)"
fresh
set_owned "$FEAT/wp-01-code" $'owned_files:\n  - code-repo/src/a.sh'
run "$PR" "$FEAT/wp-01-code" implemented --code-root "$CR"
check "base-dir-code-root-refusal: rc 2, one stderr line, existing text kept" '[[ $RC -eq 2 && "$(grep -c . <<<"$OUT")" == 1 ]] && grep -qF -- "--code-root $CR does not hold every owned file of wp-01-code" <<<"$OUT"'
check "base-dir-code-root-refusal: names the git toplevel as the base" 'grep -qF "; owned_files are relative to the git toplevel $CR" <<<"$OUT"'
check "base-dir-code-root-refusal: no ledger row, no commit.linked row, status unchanged" '[[ "$(ledger_rows wp-01-code)" == 0 && "$(linked_count wp-01-code)" == 0 ]] && grep -q "^status: executing" "$FEAT/wp-01-code/overview.md"'
run "$CR" "$FEAT/wp-01-code" implemented
check "base-dir-no-flag-refusal: rc 2, one stderr line, existing text kept" '[[ $RC -eq 2 && "$(grep -c . <<<"$OUT")" == 1 ]] && grep -qF "run from the code repository or pass --code-root <dir>" <<<"$OUT"'
check "base-dir-no-flag-refusal: names both toplevels" 'grep -qF "; owned_files are repo-root relative (current directory toplevel: $CR; plans repository toplevel: $PR)" <<<"$OUT"'
check "base-dir-no-flag-refusal: no ledger row, no commit.linked row, status unchanged" '[[ "$(ledger_rows wp-01-code)" == 0 && "$(linked_count wp-01-code)" == 0 ]] && grep -q "^status: executing" "$FEAT/wp-01-code/overview.md"'
run "$F" "$FEAT/wp-01-code" implemented
check "base-dir-no-flag-refusal: a current directory outside git prints none" 'grep -qF "(current directory toplevel: none; plans repository toplevel: $PR)" <<<"$OUT"'
echo "── allow: the correct base (src/a.sh) is taken from either side, unchanged"
fresh
run "$CR" "$FEAT/wp-01-code" implemented
check "base-dir allow, code repository: rc 0, one commit.linked, no base-dir text" '[[ $RC -eq 0 && "$(linked_count wp-01-code)" == 1 ]] && ! grep -q "owned_files are" <<<"$OUT"'
fresh
run "$PR" "$FEAT/wp-01-code" implemented --code-root "$CR"
check "base-dir allow, --code-root: rc 0, one commit.linked, no base-dir text" '[[ $RC -eq 0 && "$(linked_count wp-01-code)" == 1 ]] && ! grep -q "owned_files are" <<<"$OUT"'

echo "── commit range: a later fix commit links when an earlier linked commit deleted owned files"
# range_wp: schema-6 wp-01-code owning src/a.sh and src/del.sh, seeded ready row;
# sets WPR. code_commit <msg>: commits the code repo work tree, prints the sha.
range_wp() {
    WPR="$FEAT/wp-01-code"
    set_owned "$WPR" $'owned_files:\n  - src/a.sh\n  - src/del.sh'
    sed -i 's/^plan: feat$/plan: feat\nschema_version: 6/' "$WPR/overview.md"
    printf '{"ts": "2026-12-07T00:00:00Z", "wp": "wp-01-code", "from": "hardened", "to": "ready", "reason": "seed", "commit": ""}\n' >"$FEAT/.sdd-transitions.jsonl"
}
code_commit() {
    git -C "$CR" add -A && git -C "$CR" -c user.name=t -c user.email=t@example.invalid -c commit.gpgsign=false commit -qm "$1" && head_of "$CR"
}
# Each case builds its own tree, runs against the SUT in $1 and returns 0 when
# its behavior holds; a failing assertion prints one "- <case>:" line.
range_refused() {  # $1 case, $2 linked rows before
    [[ $RC -eq 2 ]] || { echo "      - $1: rc $RC, expected 2: $OUT"; return 1; }
    grep -qF -- "--code-root $CR does not hold every owned file of wp-01-code (owned files split across repositories are refused); pass --code-root naming the one repository that holds them all; owned_files are relative to the git toplevel $CR" <<<"$OUT" || { echo "      - $1: refusal text differs: $OUT"; return 1; }
    [[ "$(grep -c . <<<"$OUT")" == 1 ]] || { echo "      - $1: more than one stderr line: $OUT"; return 1; }
    grep -q "^status: executing" "$WPR/overview.md" || { echo "      - $1: status moved"; return 1; }
    [[ "$(linked_count wp-01-code)" == "$2" ]] || { echo "      - $1: a commit.linked row was written"; return 1; }
}
range_after_delete() {  # b1 (fixture HEAD = C1: edits a.sh, deletes del.sh)
    local TRANSITION="$1" c1 c2
    fresh; range_wp; c1="$(head_of "$CR")"
    run "$PR" "$WPR" implemented --commit "$c1" --code-root "$CR"
    [[ $RC -eq 0 ]] || { echo "      - range-after-delete: C1 link refused: $OUT"; return 1; }
    run "$PR" "$WPR" executing
    [[ $RC -eq 0 ]] || { echo "      - range-after-delete: implemented -> executing refused: $OUT"; return 1; }
    echo a5 >"$CR/src/a.sh"; c2="$(code_commit "fix: a.sh")"
    run "$PR" "$WPR" implemented --commit "$c2" --code-root "$CR"
    [[ $RC -eq 0 ]] || { echo "      - range-after-delete: C2 link refused (rc $RC): $OUT"; return 1; }
    grep -q "^status: implemented" "$WPR/overview.md" || { echo "      - range-after-delete: status not implemented"; return 1; }
    [[ "$(linked_count wp-01-code)" == 2 && "$(linked_field wp-01-code commit)" == "$c2" && "$(ledger_commit wp-01-code)" == "$c2" ]] \
        || { echo "      - range-after-delete: newest commit.linked or ledger commit is not C2"; return 1; }
}
range_no_prior_link() {  # b2(i): C1 never linked
    local TRANSITION="$1" c2
    fresh; range_wp
    echo a5 >"$CR/src/a.sh"; c2="$(code_commit "fix: a.sh")"
    run "$PR" "$WPR" implemented --commit "$c2" --code-root "$CR"
    range_refused range-no-prior-link 0
}
range_non_ancestor() {  # b2(ii): linked side-branch S, unlinked main-line M, C2 on M
    local TRANSITION="$1" s c2
    fresh; range_wp
    grep -q . < <(git -C "$CR" ls-tree -r --name-only merge-miss -- src/del.sh) || { echo "      - range-non-ancestor: fixture broken, merge-miss does not hold del.sh"; return 1; }
    git -C "$CR" checkout -q -b side-del merge-miss
    echo s1 >"$CR/src/a.sh"; rm "$CR/src/del.sh"; s="$(code_commit "side: delete del.sh")"
    git -C "$CR" checkout -q main
    run "$PR" "$WPR" implemented --commit "$s" --code-root "$CR"
    [[ $RC -eq 0 ]] || { echo "      - range-non-ancestor: S link refused: $OUT"; return 1; }
    run "$PR" "$WPR" executing
    [[ $RC -eq 0 ]] || { echo "      - range-non-ancestor: implemented -> executing refused: $OUT"; return 1; }
    echo a5 >"$CR/src/a.sh"; c2="$(code_commit "fix: a.sh")"
    ! git -C "$CR" merge-base --is-ancestor "$s" "$c2" || { echo "      - range-non-ancestor: fixture broken, S is an ancestor of C2"; return 1; }
    grep -q . < <(git -C "$CR" ls-tree -r --name-only "$c2^" -- src/del.sh) && { echo "      - range-non-ancestor: fixture broken, M holds del.sh"; return 1; }
    run "$PR" "$WPR" implemented --commit "$c2" --code-root "$CR"
    range_refused range-non-ancestor 1
}
range_unreadable_trace() {  # b2(iii): b1 history, torn interior trace line before the C2 link
    local TRANSITION="$1" c1 c2
    fresh; range_wp; c1="$(head_of "$CR")"
    run "$PR" "$WPR" implemented --commit "$c1" --code-root "$CR"
    [[ $RC -eq 0 ]] || { echo "      - range-unreadable-trace: C1 link refused: $OUT"; return 1; }
    run "$PR" "$WPR" executing
    [[ $RC -eq 0 ]] || { echo "      - range-unreadable-trace: implemented -> executing refused: $OUT"; return 1; }
    echo a5 >"$CR/src/a.sh"; c2="$(code_commit "fix: a.sh")"
    sed -i '1a {"torn": ' "$FEAT/trace-events.jsonl"
    run "$PR" "$WPR" implemented --commit "$c2" --code-root "$CR"
    sed -i '2{/^{"torn": $/d}' "$FEAT/trace-events.jsonl"
    range_refused range-unreadable-trace 1
}
range_all() {  # $1 SUT: runs every case, prints one "- <case>:" line per red case
    local c
    for c in range_after_delete range_no_prior_link range_non_ancestor range_unreadable_trace; do "$c" "$1"; done
}
RANGE_OUT="$(range_all "$TRANSITION" 2>&1)"
N=$((N+10))  # range_all ran fresh in a subshell: skip its tree numbers
for c in range-after-delete range-no-prior-link range-non-ancestor range-unreadable-trace; do
    if grep -qF -- "- $c:" <<<"$RANGE_OUT"; then bad "$c"; grep -F -- "- $c:" <<<"$RANGE_OUT"; else ok "$c"; fi
done

echo "── mutant arm m-holds-commit-only: the range clause of _holds_all removed"
PKG="$(cd "$SD/../.." && pwd)"
MUT="$T/mut"; mkdir -p "$MUT"
cp -a "$PKG/scripts" "$PKG/references" "$PKG/hooks" "$MUT/"
sed '/ls-tree -r --name-only "\$base"/d' "$TRANSITION" >"$MUT/scripts/goalforge-transition.sh"
if cmp -s "$TRANSITION" "$MUT/scripts/goalforge-transition.sh"; then
    bad "m-holds-commit-only: not a mutant (sed matched nothing)"
else
    MUT_OUT="$(range_all "$MUT/scripts/goalforge-transition.sh" 2>&1)"; N=$((N+10))
    if grep -qF -- "- range-after-delete:" <<<"$MUT_OUT"; then ok "m-holds-commit-only: range-after-delete red"; else bad "m-holds-commit-only: range-after-delete stayed green"; fi
    for c in range-no-prior-link range-non-ancestor range-unreadable-trace; do
        if grep -qF -- "- $c:" <<<"$MUT_OUT"; then bad "m-holds-commit-only: $c went red"; grep -F -- "- $c:" <<<"$MUT_OUT"; else ok "m-holds-commit-only: $c green"; fi
    done
fi

echo "── mutant arm m-range-no-ancestry: the ancestry filter of _range_base removed"
MUT2="$T/mut2"; mkdir -p "$MUT2"
cp -a "$PKG/scripts" "$PKG/references" "$PKG/hooks" "$MUT2/"
sed '/merge-base --is-ancestor "\$c"/d' "$TRANSITION" >"$MUT2/scripts/goalforge-transition.sh"
if cmp -s "$TRANSITION" "$MUT2/scripts/goalforge-transition.sh"; then
    bad "m-range-no-ancestry: not a mutant (sed matched nothing)"
else
    MUT2_OUT="$(range_all "$MUT2/scripts/goalforge-transition.sh" 2>&1)"; N=$((N+10))
    if grep -qF -- "- range-non-ancestor:" <<<"$MUT2_OUT"; then ok "m-range-no-ancestry: range-non-ancestor red"; else bad "m-range-no-ancestry: range-non-ancestor stayed green"; fi
    for c in range-after-delete range-no-prior-link range-unreadable-trace; do
        if grep -qF -- "- $c:" <<<"$MUT2_OUT"; then bad "m-range-no-ancestry: $c went red"; grep -F -- "- $c:" <<<"$MUT2_OUT"; else ok "m-range-no-ancestry: $c green"; fi
    done
fi

echo ""
echo "Results: $PASS passed, $FAIL failed"
[[ "$FAIL" -eq 0 ]]
