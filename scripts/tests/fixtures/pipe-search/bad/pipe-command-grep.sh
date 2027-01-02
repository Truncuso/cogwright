#!/usr/bin/env bash
set -uo pipefail
x="a word"
echo "$x" | command grep -q word
