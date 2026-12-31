#!/usr/bin/env python3
"""pipe_search_lint.py - find pipes into a grep that stops at the first match.

Logic of the section pipe-search of scripts/ci-lints.sh. "cmd | grep -q P" and
"cmd | grep -m1 P" close the pipe at the first hit. The writer then gets SIGPIPE,
and under pipefail the pipe returns 141 although the text was found. Right forms:
grep -q P <<<"$x" for a text, grep -q P < <(cmd) for the output of a command.

A search over the text, not a shell parser. A hit is
  - a pipe into grep, egrep or fgrep whose options hold -q or -m;
  - a pipe into a function of the same file with such a grep that names neither a
    file nor a redirected input.
Quotes and here-documents count too, because tests run such text with eval or as a
script. A line that has to name the bad form in a string builds it from two parts.

Behind the pipe, an open { or (, a plain assignment, command, timeout N and a path
may stand before the grep.

Not seen: options behind the pattern; a whole command or options out of a variable; an
assignment, a path or a redirect with ${...}, a path in quotes; other commands before the grep (env, nice, xargs, "read x;"
in a group); a function defined in another file; other readers that stop early
(head, sed q, awk exit, grep -l).

Usage: pipe_search_lint.py <file>...
Skips files that are not shell (*.sh, or a first line that names sh or bash).
stdout: number of shell files read. stderr: "  <file>:<line>: <text>" per hit.
Exit: 0 no hit, 1 hits or a file that cannot be read.
"""

from __future__ import annotations

import re
import sys

GAP = r"(?:[ \t]|\\?\n)"  # a pipe can go on in the next line
QUOTED = r"""(?:"(?:[^"\\]|\\.)*"|'[^']*'|[^\s"'|;&<>(){}])+"""
# What may stand before grep: an open group, an assignment, command, timeout, a path.
BEFORE = rf"(?:[({{]{GAP}*)*(?:(?:command|timeout[ \t]+[\d.]+[smhd]?|\w+=(?:{QUOTED})?)[ \t]+)*(?:[\w.~$/-]*/)?"
# grep and its options, up to one that holds -q or -m; -e and the like take a value.
EARLY_GREP = (
    rf"(?P<grep>[ef]?grep)(?:{GAP}+(?:-[efABC][ \t]+{QUOTED}|-(?!-)[^\sqm]*|--(?!quiet|silent|max)\S+))*?"
    rf"{GAP}+(?:-(?!-)[^\s'\"efm]*q[^\s'\"]*|-(?!-)[^\s'\"ef]*m[ \t]*\d+|--(?:quiet|silent|max-count\S*))"
)
PIPE = rf"(?<!\|)\|&?{GAP}*"
PIPED_GREP = re.compile(PIPE + BEFORE + EARLY_GREP)
# The same grep with at most a pattern and output redirects behind its options, then
# the end of the command.
OUTPUT = rf"(?:[ \t]*(?:\d*|&)>>?(?:&\d|[ \t]*{QUOTED})(?![^\s;&|)}}<>]))*"
BARE_GREP = re.compile(rf"{EARLY_GREP}(?:[ \t]+-\S+)*(?:[ \t]+{QUOTED})?{OUTPUT}[ \t]*(?=[;|}})\n]|&(?!>)|$)")
FUNCTION = re.compile(r"^([ \t]*)(?:function[ \t]+)?([\w-]+)[ \t]*\(\)[ \t]*\{(.*\}[ \t]*(?:#.*)?$|(?s:.*?)^\1\})", re.MULTILINE)
COMMENT_LINE = re.compile(r"^[ \t]*#.*$", re.MULTILINE)
SHEBANG = re.compile(r"#!.*\b(?:ba)?sh\b")


def hit_lines(text: str) -> set[int]:
    """Numbers of the lines with a grep, or a call of such a function, behind a pipe."""
    text = COMMENT_LINE.sub("", text)
    places = [match.start("grep") for match in PIPED_GREP.finditer(text)]
    readers = {name for _, name, body in FUNCTION.findall(text) if BARE_GREP.search(body)}
    for name in readers:
        places += [match.start(1) for match in re.finditer(rf"{PIPE}({re.escape(name)})(?![\w-])", text)]
    return {text.count("\n", 0, place) + 1 for place in places}


def main(paths: list[str]) -> int:
    scanned = 0
    failed = False
    for path in paths:
        try:
            with open(path, encoding="utf-8", errors="replace") as handle:
                text = handle.read()
        except OSError as error:
            print(f"  {path}: cannot be read ({error.strerror})", file=sys.stderr)
            failed = True
            continue
        if not (path.endswith(".sh") or SHEBANG.match(text)):
            continue
        scanned += 1
        lines = text.split("\n")
        for number in sorted(hit_lines(text)):
            print(f"  {path}:{number}: {lines[number - 1].strip()}", file=sys.stderr)
            failed = True
    print(scanned)
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
