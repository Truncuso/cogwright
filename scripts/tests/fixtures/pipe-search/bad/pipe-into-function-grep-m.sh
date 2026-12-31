#!/usr/bin/env bash
set -uo pipefail
x="a word"
first_word() { grep -m1 word; }
echo "$x" | first_word
