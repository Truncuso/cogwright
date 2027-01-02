#!/usr/bin/env bash
set -uo pipefail
x="a word"
echo "$x" | timeout 5 grep -q word
