#!/usr/bin/env bash
set -uo pipefail
x="a word"
echo "$x" | grep -c word
echo "$x" | grep word >/dev/null
