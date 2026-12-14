#!/usr/bin/env python3
"""Rebuild the bundled reference from a pinned local Snap.Metadata checkout (no downloads)."""
import argparse
import hashlib
import json
import subprocess
from pathlib import Path

COMMIT = 'fb3e2692579495c6b181403da01fde1e5b8f9193'
ROOT = Path(__file__).resolve().parents[1]


def verify_source(source, avatars):
    # Read immutable blobs, even if a maintainer is working on a different game release.
    git = ['git', '-C', str(source)]
    paths = subprocess.check_output(git + ['ls-tree', '-r', '--name-only', COMMIT, '--', 'Genshin/CHS/Avatar/'],
                                    text=True).splitlines()
    expected_paths = [f"Genshin/CHS/Avatar/{row['id']}.json" for row in avatars]
    if sorted(path for path in paths if path.endswith('.json')) != sorted(expected_paths):
        raise SystemExit('The pinned source and skill reference contain different avatars')
    for expected in avatars:
        relative = f"Genshin/CHS/Avatar/{expected['id']}.json"
        raw = subprocess.check_output(git + ['show', f'{COMMIT}:{relative}'])
        blob = hashlib.sha1(b'blob ' + str(len(raw)).encode() + b'\0' + raw).hexdigest()
        avatar = json.loads(raw)
        depot = avatar['SkillDepot']
        combat = [skill for skill in depot['Skills'] if len(skill['Proud']['Parameters']) > 1]
        combat.append(depot['EnergySkill'])
        if len(combat) != 3:
            raise SystemExit(f"Unsupported skill shape: {relative}")
        projected = {
            'id': avatar['Id'], 'sha': blob, 'name': avatar['Name'], 'skillDepotId': depot.get('Id', 0),
            'skills': [{'id': skill['Id'], 'group': skill['GroupId'], 'kind': kind,
                        'name': skill['Name'], 'icon': skill['Icon']}
                       for skill, kind in zip(combat, ('A', 'E', 'Q'))],
            'bonus': int(any(skill['GroupId'] == 3323 for skill in depot['Inherents'])),
            'talents': [{'id': talent['Id'], 'index': talent.get('ExtraLevel', {}).get('Index', 0),
                         'level': talent.get('ExtraLevel', {}).get('Level', 0)} for talent in depot['Talents']],
        }
        if projected != expected:
            raise SystemExit(f'Pinned reference differs: {relative}')

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('source', nargs='?', type=Path, help='Local Snap.Metadata repository root')
    parser.add_argument('--check', action='store_true', help='Verify pinned projection and ArkTS without writing')
    parser.add_argument('--check-generated', action='store_true', help='Only compare ArkTS with the committed fixture')
    args = parser.parse_args()
    fixture_path = ROOT / 'tests/fixtures/character-skill-reference.json'
    fixture = json.loads(fixture_path.read_text(encoding='utf-8'))
    if fixture['commit'] != COMMIT:
        raise SystemExit('Unexpected fixture revision')
    if not args.check_generated:
        if args.source is None:
            parser.error('source is required to verify the metadata blobs')
        verify_source(args.source, fixture['avatars'])
    target = ROOT / 'entry/src/main/ets/model/AvatarSkillReference.ets'
    existing = target.read_text(encoding='utf-8')
    if COMMIT not in existing.split('export class', 1)[0]:
        raise SystemExit('ArkTS skill reference is pinned to a different source')
    prefix = existing[:existing.index('  static readonly profiles:')]
    lines = []
    quote = lambda value: json.dumps(value, ensure_ascii=False)
    for avatar in fixture['avatars']:
        skills = ', '.join(f"new AvatarSkillReference({s['id']}, {s['group']}, '{s['kind']}', {quote(s['name'])}, '{s['icon']}')"
                           for s in avatar['skills'])
        kinds = {1: 'A', 2: 'E', 9: 'Q'}
        talents = ', '.join(f"new AvatarConstellationReference({t['id']}, '{kinds.get(t['index'], '')}', {t['level']})"
                            for t in avatar['talents'])
        lines.append(f"    new AvatarSkillProfile({avatar['id']}, {quote(avatar['name'])}, [{skills}], [{talents}], {avatar['bonus']}),")
    result = prefix + '  static readonly profiles: AvatarSkillProfile[] = [\n' + '\n'.join(lines) + '\n  ];\n}\n'
    if args.check or args.check_generated:
        if existing != result:
            raise SystemExit('Generated ArkTS differs from the pinned fixture')
    else:
        target.write_text(result, encoding='utf-8')
    source_check = 'fixture' if args.check_generated else 'pinned Git blobs'
    print(f"PASS: {len(fixture['avatars'])} avatars in {source_check} and generated identity reference")


if __name__ == '__main__':
    main()
