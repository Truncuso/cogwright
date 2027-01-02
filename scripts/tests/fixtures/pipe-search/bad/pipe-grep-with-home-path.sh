#!/usr/bin/env bash
set -uo pipefail
x="a word"
echo "$x" | ~/bin/grep -q word
