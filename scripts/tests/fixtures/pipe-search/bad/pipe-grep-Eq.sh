#!/usr/bin/env bash
set -uo pipefail
x="a word"
echo "$x" | grep -Eq 'wor(d|k)'
