#!/usr/bin/env python3
"""Validate a skill directory's SKILL.md frontmatter and naming conventions.

Local replacement for the third-party `skills-ref validate <dir>`. Required are a
`name` that equals the directory name, a `description` and a quoted semver string in
`metadata.version`.

Usage: validate-skill.py <skill-dir>
Exit 0 = valid; 1 = invalid (reasons on stderr); 2 = usage/IO error.
"""

from __future__ import annotations

import re
import sys
from pathlib import Path

import yaml

NAME_RE = re.compile(r"^[a-z0-9]+(-[a-z0-9]+)*$")

# Canonical semver: no leading zeros in the numeric core, non-empty dot-separated
# identifiers in pre-release and build metadata.
_NUM = r"(?:0|[1-9]\d*)"
_PRE_ID = r"(?:0|[1-9]\d*|\d*[A-Za-z-][0-9A-Za-z-]*)"
_BUILD_ID = r"[0-9A-Za-z-]+"
SEMVER_RE = re.compile(
    rf"^{_NUM}\.{_NUM}\.{_NUM}"
    rf"(?:-{_PRE_ID}(?:\.{_PRE_ID})*)?"
    rf"(?:\+{_BUILD_ID}(?:\.{_BUILD_ID})*)?$"
)
FENCE_RE = re.compile(r"\A---\n(.*?)\n---\n", re.DOTALL)

NAME_MAX = 64
DESCRIPTION_MAX = 1024
COMPATIBILITY_MAX = 500


def parse_frontmatter(text: str) -> dict:
    match = FENCE_RE.match(text)
    if not match:
        raise ValueError("SKILL.md does not start with a `---` YAML frontmatter fence")
    loaded = yaml.safe_load(match.group(1))
    if not isinstance(loaded, dict):
        raise ValueError("frontmatter is not a YAML mapping")
    return loaded


def check(front: dict, skill_dir: Path) -> list[str]:
    errors: list[str] = []

    name = front.get("name")
    if not name:
        errors.append("`name` is required")
    elif not isinstance(name, str):
        errors.append("`name` must be a string")
    else:
        if len(name) > NAME_MAX:
            errors.append(f"`name` exceeds {NAME_MAX} chars ({len(name)})")
        if not NAME_RE.match(name):
            errors.append(
                f"`name` must match [a-z0-9-] with no leading/trailing/consecutive hyphens: {name!r}"
            )
        if name != skill_dir.name:
            errors.append(f"`name` ({name!r}) must match directory name ({skill_dir.name!r})")

    description = front.get("description")
    if not description:
        errors.append("`description` is required")
    elif not isinstance(description, str):
        errors.append("`description` must be a string")
    elif len(description) > DESCRIPTION_MAX:
        errors.append(f"`description` exceeds {DESCRIPTION_MAX} chars ({len(description)})")

    compatibility = front.get("compatibility")
    if isinstance(compatibility, str) and len(compatibility) > COMPATIBILITY_MAX:
        errors.append(f"`compatibility` exceeds {COMPATIBILITY_MAX} chars ({len(compatibility)})")

    metadata = front.get("metadata")
    if not isinstance(metadata, dict):
        errors.append("`metadata` mapping is required (this library requires metadata.version)")
    else:
        version = metadata.get("version")
        if version is None:
            errors.append("`metadata.version` is required")
        elif not isinstance(version, str):
            # YAML coerces an unquoted `1.10` to the float 1.1 — reporting the
            # coerced value would name a digit the author never wrote.
            errors.append(
                f"`metadata.version` must be a quoted semver string; "
                f"got {type(version).__name__} (quote it as \"x.y.z\")"
            )
        elif not SEMVER_RE.match(version):
            errors.append(f"`metadata.version` must be semver: {version!r}")

    return errors


def main(argv: list[str]) -> int:
    if len(argv) != 2:
        print(f"usage: {Path(argv[0]).name} <skill-dir>", file=sys.stderr)
        return 2

    skill_dir = Path(argv[1]).expanduser().resolve()
    if not skill_dir.is_dir():
        print(f"ERROR: not a directory: {skill_dir}", file=sys.stderr)
        return 2

    skill_md = skill_dir / "SKILL.md"
    if not skill_md.is_file():
        print(f"ERROR: missing {skill_md}", file=sys.stderr)
        return 1

    try:
        front = parse_frontmatter(skill_md.read_text(encoding="utf-8"))
    except (ValueError, yaml.YAMLError) as exc:
        print(f"ERROR: {skill_md}: {exc}", file=sys.stderr)
        return 1

    errors = check(front, skill_dir)
    if errors:
        for err in errors:
            print(f"ERROR: {skill_dir.name}: {err}", file=sys.stderr)
        return 1

    print(f"ok: {skill_dir.name}")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
