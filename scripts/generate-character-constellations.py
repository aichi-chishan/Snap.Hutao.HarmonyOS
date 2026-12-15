#!/usr/bin/env python3
"""Project constellation identity and SpecialDescription from immutable Snap.Metadata blobs.

Run python scripts/generate-character-constellations.py /path/to/Snap.Metadata --check
to verify the bundled data. Omit --check only when intentionally regenerating it.
Snap.Metadata is MIT licensed, Copyright (c) DGP Studio.
"""
import argparse
import io
import json
import subprocess
from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]
TARGET = ROOT / 'entry/src/main/resources/rawfile/character/constellations.json'
COMMIT = 'fb3e2692579495c6b181403da01fde1e5b8f9193'
LOCALES = {
    'zh-Hans': 'CHS', 'zh-Hant': 'CHT', 'de': 'DE', 'en': 'EN', 'es': 'ES',
    'fr': 'FR', 'id': 'ID', 'it': 'IT', 'ja': 'JP', 'ko': 'KR', 'pt': 'PT',
    'ru': 'RU', 'th': 'TH', 'tr': 'TR', 'vi': 'VI',
}


def read_avatars(source, language, references):
    # One read-only Git batch per language, independent of the checkout's current branch.
    requests = ''.join(f"{COMMIT}:Genshin/{language}/Avatar/{row['id']}.json\n" for row in references)
    stream = io.BytesIO(subprocess.check_output(
        ['git', '-C', str(source), 'cat-file', '--batch'], input=requests.encode('ascii')))
    for reference in references:
        header = stream.readline().split()
        if len(header) != 3 or header[1] != b'blob':
            raise ValueError(f"Missing {language} avatar {reference['id']}")
        if language == 'CHS' and header[0].decode('ascii') != reference['sha']:
            raise ValueError(f"Unexpected source blob for {reference['id']}")
        avatar = json.loads(stream.read(int(header[2])))
        if stream.read(1) != b'\n' or avatar['Id'] != reference['id']:
            raise ValueError(f"Incorrect {language} avatar {reference['id']}")
        talents = avatar['SkillDepot']['Talents']
        if [t['Id'] for t in talents] != [t['id'] for t in reference['talents']]:
            raise ValueError(f"Incorrect {language} constellation IDs for {reference['id']}")
        yield str(reference['id']), talents


def generate(source):
    fixture = json.loads((ROOT / 'tests/fixtures/character-skill-reference.json').read_text(encoding='utf-8'))
    if fixture['commit'] != COMMIT:
        raise ValueError('Update the skill reference and constellation revision together')
    avatars = {}
    for locale, language in LOCALES.items():
        for avatar, talents in read_avatars(source, language, fixture['avatars']):
            if locale == 'zh-Hans':
                avatars[avatar] = [
                    {'id': t['Id'], 'name': t['Name'], 'icon': t['Icon']} for t in talents
                ]
            for record, talent in zip(avatars[avatar], talents):
                special = talent.get('SpecialDescription') or ''
                if record['icon'] != talent['Icon'] or (
                        locale != 'zh-Hans' and bool(special) != ('special' in record)):
                    raise ValueError(f"Mismatched {language} constellation {avatar}/{talent['Id']}")
                if special:
                    record.setdefault('special', {})[locale] = special
    rows = [f'"{key}":' + json.dumps(avatars[key], ensure_ascii=False, separators=(',', ':'))
            for key in sorted(avatars)]
    return '{"schema":1,"upstreamRevision":"' + COMMIT + '","avatars":{\n' + ',\n'.join(rows) + '\n}}\n'


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('source', type=Path, help='Local Snap.Metadata repository root')
    parser.add_argument('--check', action='store_true')
    args = parser.parse_args()
    content = generate(args.source)
    if args.check:
        if TARGET.read_text(encoding='utf-8') != content:
            raise SystemExit('Bundled constellation data differs from the pinned source')
    else:
        TARGET.parent.mkdir(parents=True, exist_ok=True)
        TARGET.write_bytes(content.encode('utf-8'))


if __name__ == '__main__':
    main()
