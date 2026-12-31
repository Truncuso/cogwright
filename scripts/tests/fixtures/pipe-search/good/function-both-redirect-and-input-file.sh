#!/usr/bin/env bash
set -uo pipefail
f="$1"
x="a word"
has_word() { grep -q word &>/dev/null <"$1"; }
echo "$x" | has_word "$f"
