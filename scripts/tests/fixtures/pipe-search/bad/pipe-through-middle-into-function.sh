#!/usr/bin/env bash
set -uo pipefail
x="a word"
has_word() { grep -q word; }
echo "$x" | tr 'A-Z' 'a-z' | has_word
