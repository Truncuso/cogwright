#!/usr/bin/env bash
set -uo pipefail
x="a word"
echo "$x" | LC_ALL=C grep -c word
echo "$x" | { grep -c word; }
echo "$x" | ( grep -c word )
echo "$x" | timeout 5 grep -c word
echo "$x" | /usr/bin/grep -c word
