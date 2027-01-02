#!/usr/bin/env bash
set -uo pipefail
x="a word"
{ echo first; echo "$x"; } | grep -q word
