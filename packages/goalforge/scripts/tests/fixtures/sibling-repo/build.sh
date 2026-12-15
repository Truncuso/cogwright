#!/usr/bin/env bash
# fixtures/sibling-repo/build.sh — builds the sibling-repo git work trees used by
# the commit-link (b5) and plans-root (b11, b14, b27) tests. Nested .git dirs
# cannot be committed, so the trees are built on demand, only under a mktemp
# destination (the builder refuses a destination outside $TMPDIR or /tmp).
#
# Usage: build.sh <dest>   (dest must not exist yet or be empty)
#
# Layout written under <dest> (every repo committed with a fixed identity):
#   plans-repo/        workbench layout: feature dirs at the git root, no plans/.
#                      feat/overview.md; WPs wp-01-code (src/a.sh), wp-02-docs
#                      (tools/), wp-03-split (src/a.sh + tools/doc.md), wp-04-del
#                      (src/del.sh), wp-05-link (tools/doc.md), wp-06-empty (no
#                      owned_files); tools/doc.md is touched by HEAD.
#   code-repo/         code repository; empty plans/ dir (untracked); a
#                      git-excluded symlink tools -> ../plans-repo/tools.
#                      tags: root (root commit adding src/a.sh, src/del.sh),
#                      merge-hit (--no-ff merge whose first-parent diff touches
#                      src/a.sh), merge-miss (--no-ff merge whose first-parent
#                      diff misses src/a.sh; it changed only vs the 2nd parent).
#                      HEAD modifies src/a.sh and deletes src/del.sh.
#   code-wt/           a linked worktree of code-repo (detached at HEAD).
#   ideas-only/        git repo, plans/ideas/x.md only.
#   empty-plans/       git repo, plans/ present and empty.
#   feature-plans/     git repo, plans/feat/overview.md.
#   archive-only/      git repo, plans/_archived/feat/overview.md only.
#   underscore-archive/ git repo, plans/_archive/feat/overview.md only.
#   dot-only/          git repo, plans/.hidden/overview.md only.
#   root-named/plans/  git repo whose root is named plans, feat/overview.md.
#   subdir-plans/      git repo, no <root>/plans; sub/plans/feat/overview.md.
#   workbench/         b27: feature dirs at the top level, no plans/.
#   nogit/feat/wp-01-none  a WP with no owned_files outside any git repo.
#   nogit/feat/wp-02-owned a WP with owned_files (src/a.sh) outside any git repo.
set -euo pipefail

DEST="${1:?usage: build.sh <dest>}"
mkdir -p "$DEST"
DEST="$(cd "$DEST" && pwd)"
case "$DEST/" in
    "${TMPDIR:-/tmp}"/*|/tmp/*) ;;
    *) echo "build.sh: refusing destination outside \$TMPDIR or /tmp: $DEST" >&2; exit 2 ;;
esac
[[ -z "$(ls -A "$DEST")" ]] || { echo "build.sh: destination not empty: $DEST" >&2; exit 2; }

export GIT_AUTHOR_NAME=fixture GIT_AUTHOR_EMAIL=fixture@example.invalid
export GIT_COMMITTER_NAME=fixture GIT_COMMITTER_EMAIL=fixture@example.invalid
export GIT_AUTHOR_DATE="2026-12-07T00:00:00Z" GIT_COMMITTER_DATE="2026-12-07T00:00:00Z"
export GIT_CONFIG_NOSYSTEM=1
g() { command git -c init.defaultBranch=main -c commit.gpgsign=false "$@"; }
newrepo() { mkdir -p "$1"; g -C "$1" init -q; }
commit_all() { g -C "$1" add -A; g -C "$1" commit -q --allow-empty -m "$2"; }

feature_ov() {  # $1 dir $2 name
    mkdir -p "$1"
    printf -- '---\nname: %s\ntitle: sibling fixture feature\nstatus: executing\ncreated: 2026-12-07\nfeature: %s\nwork_packages: []\n---\n\n# fixture feature\n' "$2" "$2" >"$1/overview.md"
}
wp_ov() {  # $1 wp dir $2 status $3.. owned_files entries (none = no key)
    local d="$1" st="$2"; shift 2
    mkdir -p "$d"
    {
        printf -- '---\nname: %s\ntitle: sibling fixture WP\nstatus: %s\nstage_updated: 2026-12-07\nseverity: LOW\nparallel: false\ndepends_on: []\nplan: feat\n' "$(basename "$d")" "$st"
        if [[ $# -gt 0 ]]; then
            printf 'owned_files:\n'
            local f; for f in "$@"; do printf '  - %s  # fixture comment\n' "$f"; done
        fi
        printf -- '---\n\n# fixture wp\n'
    } >"$d/overview.md"
}

# ── plans repository (workbench layout) ─────────────────────────────────────
PR="$DEST/plans-repo"
newrepo "$PR"
feature_ov "$PR/feat" feat
wp_ov "$PR/feat/wp-01-code"  executing src/a.sh
wp_ov "$PR/feat/wp-02-docs"  executing tools/
wp_ov "$PR/feat/wp-03-split" executing src/a.sh tools/doc.md
wp_ov "$PR/feat/wp-04-del"   executing src/del.sh
wp_ov "$PR/feat/wp-05-link"  executing tools/doc.md
wp_ov "$PR/feat/wp-06-empty" executing
mkdir -p "$PR/tools"; echo v1 >"$PR/tools/doc.md"
commit_all "$PR" "plans: initial"
echo v2 >"$PR/tools/doc.md"
commit_all "$PR" "plans: touch tools/doc.md"

# ── code repository ─────────────────────────────────────────────────────────
CR="$DEST/code-repo"
newrepo "$CR"
mkdir -p "$CR/src"; echo a1 >"$CR/src/a.sh"; echo d1 >"$CR/src/del.sh"
commit_all "$CR" "code: root"; g -C "$CR" tag root
g -C "$CR" checkout -q -b side-hit
echo a2 >"$CR/src/a.sh"; commit_all "$CR" "side: a.sh"
g -C "$CR" checkout -q main
g -C "$CR" merge -q --no-ff -m "merge side-hit" side-hit; g -C "$CR" tag merge-hit
g -C "$CR" checkout -q -b side-miss
echo o1 >"$CR/other.txt"; commit_all "$CR" "side: other"
g -C "$CR" checkout -q main
echo a3 >"$CR/src/a.sh"; commit_all "$CR" "main: a.sh"
g -C "$CR" merge -q --no-ff -m "merge side-miss" side-miss; g -C "$CR" tag merge-miss
echo a4 >"$CR/src/a.sh"; rm "$CR/src/del.sh"
commit_all "$CR" "code: a.sh, delete del.sh"
mkdir -p "$CR/plans"                                  # empty, untracked
ln -s ../plans-repo/tools "$CR/tools"                 # git-excluded symlink
printf 'tools\n' >>"$CR/.git/info/exclude"
g -C "$CR" worktree add -q --detach "$DEST/code-wt" HEAD

# ── plans-root layouts (b11, b14, b27) ──────────────────────────────────────
layout() {  # $1 repo dir; $2 dir (relative) to hold an overview.md ('' = none)
    newrepo "$1"
    [[ -z "$2" ]] || feature_ov "$1/$2" "$(basename "$2")"
    commit_all "$1" "layout"
}
layout "$DEST/ideas-only" ""
mkdir -p "$DEST/ideas-only/plans/ideas"; echo idea >"$DEST/ideas-only/plans/ideas/x.md"
commit_all "$DEST/ideas-only" ideas
layout "$DEST/empty-plans" ""; mkdir -p "$DEST/empty-plans/plans"
layout "$DEST/feature-plans" plans/feat
layout "$DEST/archive-only" plans/_archived/feat
layout "$DEST/underscore-archive" plans/_archive/feat
layout "$DEST/dot-only" plans/.hidden
layout "$DEST/root-named/plans" feat
layout "$DEST/subdir-plans" sub/plans/feat
layout "$DEST/workbench" feat-a
feature_ov "$DEST/workbench/feat-b" feat-b; commit_all "$DEST/workbench" more

# ── a WP with no owned_files outside any git repository ─────────────────────
feature_ov "$DEST/nogit/feat" feat
wp_ov "$DEST/nogit/feat/wp-01-none" executing
wp_ov "$DEST/nogit/feat/wp-02-owned" executing src/a.sh
