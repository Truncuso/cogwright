#!/usr/bin/env bash
set -uo pipefail
x="a word"
has_word() { LC_ALL=C grep -q word; }
echo "$x" | has_word
