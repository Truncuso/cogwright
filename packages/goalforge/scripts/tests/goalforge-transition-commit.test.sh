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

echo "── feature edge executing -> completed writes no commit.linked and an empty commit"
run "$PR" "$FEAT" completed
check "rc 0" '[[ $RC -eq 0 ]]'
check "feature.status_changed commit empty, no commit.linked" '[[ -z "$(jq -r "select(.type==\"feature.status_changed\") | .commit // \"\"" "$FEAT/trace-events.jsonl" | tail -n1)" && "$(jq -c "select(.type==\"commit.linked\")" "$FEAT/trace-events.jsonl" | grep -c .)" == 0 ]]'

echo "── allow: no owned_files, feature directory outside git"
fresh
FEAT="$F/nogit/feat"
run "$F/nogit" "$FEAT/wp-01-none" implemented
check "rc 0" '[[ $RC -eq 0 ]]'
check "empty commit on ledger and wp.status_changed, no commit.linked" '[[ -z "$(ledger_commit wp-01-none)" && -z "$(status_commit wp-01-none)" && "$(linked_count wp-01-none)" == 0 ]]'

echo ""
echo "Results: $PASS passed, $FAIL failed"
[[ "$FAIL" -eq 0 ]]
