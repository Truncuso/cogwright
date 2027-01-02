#!/usr/bin/env bash
set -uo pipefail
x="a word"
echo "$x" | LC_ALL=C grep -q word
