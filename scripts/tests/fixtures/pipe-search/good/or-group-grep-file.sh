#!/usr/bin/env bash
set -uo pipefail
f="$1"
[ -s "$f" ] || { grep -q word "$f"; }
