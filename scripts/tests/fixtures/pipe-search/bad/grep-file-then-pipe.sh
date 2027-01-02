#!/usr/bin/env bash
set -uo pipefail
f="$1"
grep a "$f" | grep -q word
