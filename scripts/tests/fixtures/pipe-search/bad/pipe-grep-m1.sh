#!/usr/bin/env bash
set -uo pipefail
x="a word"
first="$(printf '%s\n' "$x" | grep -m1 word)"
echo "$first"
