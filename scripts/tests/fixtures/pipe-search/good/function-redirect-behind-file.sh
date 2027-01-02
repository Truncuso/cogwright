#!/usr/bin/env bash
set -uo pipefail
f="$1"
x="a word"
has_word() { grep -q word "$1" >/dev/null 2>&1; }
echo "$x" | has_word "$f"
