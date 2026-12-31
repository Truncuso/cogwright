#!/usr/bin/env bash
set -uo pipefail
x="a word"
has_word() { grep -q word 2>/dev/null; }
echo "$x" | has_word
