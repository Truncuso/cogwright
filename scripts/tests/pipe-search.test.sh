#!/usr/bin/env bash
# pipe-search.test.sh — tests of the section pipe-search of scripts/ci-lints.sh.
#
# Defect it guards against: a pipe into a grep that stops at the first match
# (-q, -m). The writer gets SIGPIPE, and under pipefail the pipe returns 141
# although the word is there. Right forms: a here-string, or < <(command).
#
# Each file of fixtures/pipe-search/ is read by the REAL section in a throwaway
# tree that holds only ci-lints.sh, its Python file and that one file. A bad
# file must give exit 1 and hits in the expected lines only; a good file exit 0.
# Then a copy of the shipped tree with bad files in chosen places, and the
# shipped tree itself.
#
# Needs bash, git, python3. Hermetic but for the last check, which reads the repo.

set -uo pipefail
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE

SD="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$SD/../.." && pwd)"
FIXTURES="$SD/fixtures/pipe-search"
PASS=0; FAIL=0
ok()  { echo "  PASS: $1"; PASS=$((PASS+1)); }
bad() { echo "  FAIL: $1"; FAIL=$((FAIL+1)); }

TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT
# A temp dir inside some repository must not turn the small trees into a part of it.
export GIT_CEILING_DIRECTORIES="$TMP"

# <bad file without .sh>=<lines a hit may name>. Two lines: the grep in the
# function and the pipe that feeds it; one of them or both may be named.
BAD_LINES=(
  'pipe-grep-q=4'
  'pipe-grep-Eq=4'
  'pipe-grep-m1=4'
  'pipe-grep-m-space-1=4'
  'pipe-grep-qv=4'
  'pipe-grep-qxF-dashes=4'
  'longer-pipe=4'
  'negated-pipe=4'
  'pipe-starts-next-line=5'
  'pipe-ends-line=5'
  'pipe-with-stderr=4'
  'pipe-into-function=4,5'
  'pipe-into-function-over-lines=5,8'
  'pipe-into-function-grep-m=4,5'
  'pipe-through-middle-into-function=4,5'
  'grep-herestring-then-pipe=4'
  'grep-file-then-pipe=4'
  'pipe-in-double-quotes=4'
  'pipe-in-single-quotes=4'
  'group-as-source=4'
  'no-pipefail=3'
  'pipe-into-function-stdout-redirect=4,5'
  'pipe-into-function-stderr-redirect=4,5'
  'pipe-into-function-both-redirects=4,5'
  'pipe-into-function-env-prefix=4,5'
  'pipe-env-prefix-grep=4'
  'pipe-into-group=4'
  'pipe-into-subshell=4'
  'pipe-timeout-grep=4'
  'pipe-grep-with-path=4'
  'pipe-empty-assignment-grep=4'
  'pipe-grep-with-home-path=4'
  'pipe-command-grep=4'
  'pipe-grep-with-variable-path=5'
)

new_tree() { # $1=tree — only the lint itself
  mkdir -p "$1/scripts" "$1/packages/goalforge/scripts"
  cp "$ROOT/scripts/ci-lints.sh" "$1/scripts/"
  # Absent until the section exists; then every check below reports its own FAIL.
  [ ! -f "$ROOT/scripts/pipe_search_lint.py" ] || cp "$ROOT/scripts/pipe_search_lint.py" "$1/scripts/"
}

RC=0; REPORT=""; ERRORS=""; HITS=""
run_section() { # $1=tree [$2=limit in seconds, then rc=124] — sets RC, REPORT (stdout), ERRORS (stderr), HITS (file:line per hit)
  REPORT="$(${2:+timeout "$2"} bash "$1/scripts/ci-lints.sh" --only pipe-search 2>"$TMP/stderr")"; RC=$?
  ERRORS="$(<"$TMP/stderr")"
  HITS="$(sed -nE 's/^  ([^ :][^:]*:[0-9]+): .*/\1/p' "$TMP/stderr")"
}
why() { printf 'rc=%s, stdout=%s, stderr=%s' "$RC" "$REPORT" "$(head -n 3 "$TMP/stderr")"; }

passes() { # the section passed, in the agreed form
  [ "$RC" -eq 0 ] && [ -z "$HITS" ] \
    && [[ "$REPORT" =~ ^section\ pipe-search:\ PASS\ \([1-9][0-9]*\ items\ scanned\)$ ]]
}
fails() { # the section failed, in the agreed form
  [ "$RC" -eq 1 ] && [ -n "$HITS" ] \
    && [[ "$REPORT" =~ ^section\ pipe-search:\ FAIL\ \([1-9][0-9]*\ items\ scanned\)$ ]]
}

hits_only_in() { # $1=tree $2=file $3=lines, comma-separated — place and text of every hit
  local place line text
  while IFS= read -r place; do
    line="${place##*:}"
    [ "${place%:*}" = "$2" ] || return 1
    [[ ",$3," == *",$line,"* ]] || return 1
    text="$(sed -n "$line{s/^[[:space:]]*//;p;}" "$1/$2")"
    [[ "$ERRORS" == *"  $place: "*"$text"* ]] || return 1
  done <<<"$HITS"
}

echo "[ pipe-search: the lint alone ]"
new_tree "$TMP/bare"
run_section "$TMP/bare"
if passes; then ok "a tree with nothing but the lint passes"; else bad "a tree with nothing but the lint passes ($(why))"; fi

echo "[ pipe-search: bad files ]"
for entry in "${BAD_LINES[@]}"; do
  name="${entry%%=*}"; lines="${entry#*=}"
  tree="$TMP/bad-$name"; target="packages/goalforge/scripts/$name.sh"
  new_tree "$tree"
  cp "$FIXTURES/bad/$name.sh" "$tree/$target" || { bad "bad/$name.sh is missing"; continue; }
  run_section "$tree"
  if fails && hits_only_in "$tree" "$target" "$lines"; then
    ok "bad/$name.sh fails, line $lines"
  else
    bad "bad/$name.sh fails, line $lines ($(why))"
  fi
done

echo "[ pipe-search: good files ]"
good_count=0
for file in "$FIXTURES"/good/*.sh; do
  [ -f "$file" ] || continue
  good_count=$((good_count+1))
  name="$(basename "$file")"; tree="$TMP/good-$name"
  new_tree "$tree"
  cp "$file" "$tree/packages/goalforge/scripts/"
  run_section "$tree"
  if passes; then ok "good/$name passes"; else bad "good/$name passes ($(why))"; fi
done

# A fixture that no check reads would prove nothing.
bad_files=("$FIXTURES"/bad/*.sh)
if [ "${#bad_files[@]}" -eq "${#BAD_LINES[@]}" ] && [ "$good_count" -eq 24 ]; then
  ok "every fixture is read"
else
  bad "every fixture is read (bad: ${#bad_files[@]} files, ${#BAD_LINES[@]} expected; good: $good_count files, 24 expected)"
fi

# Lines on which a regular expression can try far too many ways. Made here, because
# nobody can read them in a fixture. A right search needs under a second; the
# limit leaves room for a loaded machine.
echo "[ pipe-search: time ]"
TIME_LIMIT=20
time_case() { # $1=label $2=tree
  run_section "$2" "$TIME_LIMIT"
  if [ "$RC" -eq 124 ]; then
    bad "$1 (rc=124: the section did not end within $TIME_LIMIT s)"
  elif passes; then ok "$1"; else bad "$1 ($(why))"; fi
}
new_tree "$TMP/long-word"; new_tree "$TMP/redirects"
long_word="$(printf '%*s' 200000 '')"; long_word="${long_word// /a}"
printf '#!/usr/bin/env bash\nsay() {\n  echo %s\n}\necho x %s say\n' "$long_word" '|' \
  > "$TMP/long-word/packages/goalforge/scripts/long-word.sh"
# The input file at the end makes the grep a right one, so the search cannot stop early with a hit.
printf '#!/usr/bin/env bash\nhas_w() { grep -q w %s <"$1"; }\necho x %s has_w "$1"\n' \
  "$(printf '>111111%.0s' {1..12})" '|' > "$TMP/redirects/packages/goalforge/scripts/redirects.sh"
time_case "a function with a word of 200000 characters is read within $TIME_LIMIT s" "$TMP/long-word"
time_case "a function with 12 redirects without a blank is read within $TIME_LIMIT s" "$TMP/redirects"

echo "[ pipe-search: places, in a copy of the shipped tree ]"
COPY="$TMP/copy"
SHAPE="$FIXTURES/bad/pipe-grep-q.sh"
mkdir -p "$COPY/packages" "$COPY/plugins"
cp -r "$ROOT/scripts" "$COPY/scripts"
cp -r "$ROOT/packages/goalforge" "$COPY/packages/goalforge"

NAMED=(
  packages/goalforge/scripts/zz-bad.sh
  scripts/zz-bad.sh
  packages/goalforge/scripts/tests/fixtures/zz-bad.sh # only two folders are left out
  packages/goalforge/scripts/zz-bad-no-suffix
)
NOT_NAMED=(
  packages/goalforge/evals/fixtures/zz-bad.sh
  scripts/tests/fixtures/pipe-search/zz-bad.sh
  packages/goalforge/scripts/zz-notes.md
  plugins/zz-bad.sh
)
for place in "${NAMED[@]}" "${NOT_NAMED[@]}"; do
  mkdir -p "$(dirname "$COPY/$place")"
  cp "$SHAPE" "$COPY/$place"
done
sed -i '1s|.*|#!/bin/sh|' "$COPY/packages/goalforge/scripts/zz-bad-no-suffix"
sed -i '1s|.*|Notes|' "$COPY/packages/goalforge/scripts/zz-notes.md"
git init -q "$COPY"
git -C "$COPY" -c core.excludesFile=/dev/null -c core.autocrlf=false add -- packages scripts plugins
cp "$SHAPE" "$COPY/scripts/zz-untracked.sh"
NOT_NAMED+=(scripts/zz-untracked.sh)

run_section "$COPY"
for place in "${NAMED[@]}"; do
  if fails && grep -qxF -- "$place:4" <<<"$HITS"; then ok "named: $place"; else bad "named: $place ($(why))"; fi
done
for place in "${NOT_NAMED[@]}"; do
  # "Not named" counts only in a run that did read the tree.
  if fails && ! grep -qF -- "$place:" <<<"$HITS"; then ok "not named: $place"; else bad "not named: $place ($(why))"; fi
done
others="$(grep -vF -- 'zz-' <<<"$HITS")"
if fails && [ -z "$others" ]; then ok "no other file of the copy is named"; else bad "no other file of the copy is named ($(why))"; fi

echo "[ pipe-search: the shipped tree ]"
run_section "$ROOT"
if passes; then ok "the shipped tree passes"; else bad "the shipped tree passes ($(why))"; fi

echo "pipe-search.test.sh: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ] || exit 1
