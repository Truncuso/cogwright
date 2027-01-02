#!/usr/bin/env bash
set -uo pipefail
D=/usr/bin
x="a word"
echo "$x" | $D/grep -q word
