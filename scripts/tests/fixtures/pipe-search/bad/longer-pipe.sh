#!/usr/bin/env bash
set -uo pipefail
f="$1"
sort "$f" | uniq | grep -q word
