"""Small read-only rank index for wish views, generated from this build's metadata."""
import json
import struct
import sys
from pathlib import Path

INDEX = 'wish-ranks.bin'
TABLES = (
    ('avatar_meta.json', 'id', 'quality', 'standard'),
    ('weapon_meta.json', 'id', 'rankLevel', 'standard'),
    ('BeyondItem.json', 'Id', 'RankLevel', 'beyond'),
)


def encode(raw):
    groups = {'standard': {}, 'beyond': {}}
    for file, id_key, rank_key, name in TABLES:
        rows = json.loads((raw / 'metadata' / file).read_text(encoding='utf-8-sig'))
        group = groups[name]
        count = len(group)
        for row in rows:
            item_id, rank = row[id_key], row[rank_key]
            if type(item_id) is not int or not 0 < item_id <= 99999999 or type(rank) is not int:
                raise ValueError('Unexpected wish identity or rank in ' + file)
            if name == 'standard' and (rank < 3 or rank == 105):
                # Non-wish low-level equipment and the red collaboration character are not standard drops.
                continue
            if not 1 <= rank <= 5 or item_id in group:
                raise ValueError('Ambiguous wish rank in ' + file)
            group[item_id] = rank
        if len(group) == count:
            raise ValueError('Missing wish items in ' + file)
    # Little-endian header followed by ordered (uint32 item ID, uint8 stars) rows in each namespace.
    data = bytearray(struct.pack('<4sII', b'HTR1', len(groups['standard']), len(groups['beyond'])))
    for name in ('standard', 'beyond'):
        for item_id, rank in sorted(groups[name].items()):
            data.extend(struct.pack('<IB', item_id, rank))
    if len(data) > 128 * 1024:
        raise ValueError('Wish rank index exceeds the runtime limit')
    return bytes(data)


def stage_ranks(raw, source=None):
    with (raw / INDEX).open('xb') as stream:
        stream.write(encode(source or raw))


def verify_ranks(archive, raw):
    path = 'resources/rawfile/' + INDEX
    content = encode(raw)
    if archive.namelist().count(path) != 1 or archive.read(path) != content:
        raise ValueError('Missing or inconsistent wish ranks')
    return len(content)


if __name__ == '__main__':
    sys.stdout.buffer.write(encode(Path(__file__).resolve().parents[1] / 'entry/src/main/resources/rawfile'))
