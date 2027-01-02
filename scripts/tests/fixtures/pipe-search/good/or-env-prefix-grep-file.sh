#!/usr/bin/env bash
set -uo pipefail
f="$1"
[ -s "$f" ] || LC_ALL=C grep -q word "$f"
