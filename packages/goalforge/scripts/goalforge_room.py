"""Room predicate for goalforge-transition.sh --mode room (goalforge-working-agreement
spec C3; references/state-machine.md §Policy).

A WP passes hardened -> ready under room only when the feature's alignment.md is
approved (newest alignment.approved sha256 equals the file's), its room.covers
holds hardened->ready, and the WP is outside the exclusions: on register
production (absent or any value other than spike reads as production) a
severity other than LOW or MEDIUM; task_type migration; a human_required that
names a come-back id (or any human_required when the come-back ids cannot be
read: fail closed). A human_required that names no come-back is ignored here.

room_refusal() is pure: it returns the refusal text, prefixed 'room refused: ',
or None. The CLI prints room_ref (alignment.md@<sha12>) on a pass (exit 0) and
the refusal on stderr otherwise (exit 2); any unreadable input refuses.

Usage: goalforge_room.py <wp-overview.md> <feature-dir>
"""
from __future__ import annotations

import hashlib
import sys
from pathlib import Path

import yaml

sys.path.insert(0, str(Path(__file__).resolve().parent))
import goalforge_validate_alignment as gva  # noqa: E402

PREFIX = 'room refused: '
EDGE = 'hardened->ready'


def _frontmatter(path: Path) -> dict:
    lines = path.read_text(encoding='utf-8').split('\n')
    if not lines or lines[0].strip() != '---':
        raise ValueError(f'no frontmatter in {path}')
    end = next(i for i in range(1, len(lines)) if lines[i].strip() == '---')
    fm = yaml.safe_load('\n'.join(lines[1:end])) or {}
    if not isinstance(fm, dict):
        raise ValueError(f'frontmatter of {path} is not a mapping')
    return fm


def _unset(value) -> bool:
    return value is None or value == '' or value is False or value == 'null'


def room_refusal(wp_fm: dict, align_bytes: bytes | None, align_fm: dict | None,
                 approved_sha: str | None, come_back: set[str]) -> str | None:
    if align_bytes is None or approved_sha is None:
        return PREFIX + 'no approved alignment'
    if hashlib.sha256(align_bytes).hexdigest() != approved_sha:
        return PREFIX + 'alignment.md changed since approval'
    room = (align_fm or {}).get('room')
    covers = room.get('covers') if isinstance(room, dict) else None
    if not isinstance(covers, list) or EDGE not in covers:
        return PREFIX + f'room: room.covers does not hold {EDGE}'
    register = wp_fm.get('register')
    severity = wp_fm.get('severity')
    if register != 'spike' and severity not in ('LOW', 'MEDIUM'):
        return PREFIX + (f'severity: {severity!r} on register {register or "production (absent)"}'
                         ' needs LOW or MEDIUM')
    if str(wp_fm.get('task_type', '')).strip().lower() == 'migration':
        return PREFIX + 'task_type: migration is never moved by room'
    hr = wp_fm.get('human_required')
    if not _unset(hr):
        if not come_back:
            return PREFIX + 'human_required: come-back ids unreadable (references/trace-events.md); fail closed'
        values = hr if isinstance(hr, list) else [hr]
        held = [v for v in values if isinstance(v, str) and v.strip() in come_back]
        if held:
            return PREFIX + f'human_required: {held[0].strip()} is a come-back and holds under room'
    return None


def main(argv: list[str]) -> int:
    if len(argv) != 3:
        print(PREFIX + 'usage: goalforge_room.py <wp-overview.md> <feature-dir>', file=sys.stderr)
        return 2
    wp, feature_dir = Path(argv[1]), Path(argv[2])
    try:
        wp_fm = _frontmatter(wp)
        align = feature_dir / 'alignment.md'
        align_bytes = align.read_bytes() if align.is_file() else None
        align_fm = _frontmatter(align) if align_bytes is not None else None
        approved = gva.newest_approved_sha(feature_dir)
        verdict = room_refusal(wp_fm, align_bytes, align_fm, approved, gva.come_back_ids())
    except (OSError, ValueError, StopIteration, yaml.YAMLError) as exc:
        print(PREFIX + f'unreadable input: {exc}', file=sys.stderr)
        return 2
    if verdict:
        print(verdict, file=sys.stderr)
        return 2
    print(f'alignment.md@{approved[:12]}')
    return 0


if __name__ == '__main__':
    sys.exit(main(sys.argv))
