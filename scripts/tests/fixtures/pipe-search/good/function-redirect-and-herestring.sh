#!/usr/bin/env bash
set -uo pipefail
x="a word"
has_word() {
  local text
  text="$(cat)"
  grep -q word 2>/dev/null <<<"$text"
}
echo "$x" | has_word
