#!/usr/bin/env bash
set -uo pipefail
# Not: echo "$x" | grep -q word
x="a word"
if [ -n "$x" ]; then
  # nor: echo "$x" | grep -m1 word
  grep -q word <<<"$x"
fi
