"""Stage a fresh, unsigned CI project. Keep source files intact while packing language data and preview images."""
from collections import Counter
from pathlib import Path
import json
import re
import shutil
import struct
import subprocess
import sys
import zlib

if __package__:
    from .wish_ranks import stage_ranks, verify_ranks
else:
    from wish_ranks import stage_ranks, verify_ranks

PROJECT = Path(__file__).resolve().parents[1]
RAW = Path("entry/src/main/resources/rawfile")
LOCALES = ("zh-Hans", "zh-Hant", "en", "de", "es", "fr", "id", "it", "ja", "ko", "pt", "ru", "th", "tr", "vi")
TABLES = tuple(f"{prefix}{locale}.json" for prefix in ("metadata/locale_", "metadata/avatar_skill_", "backpack/materials/") for locale in LOCALES)
# Small supporting catalogs are read directly by ArkTS. Keep them out of the language packer.
REFERENCE_TABLES = (
    "backpack/attributes.json", "backpack/filters.json", "backpack/reference.json",
    "character/constellations.json", "character/wiki_terms.json",
    "metadata/Achievement.json", "metadata/AchievementGoal.json", "metadata/AvatarCurve.json",
    "metadata/AvatarPromote.json", "metadata/BeyondItem.json", "metadata/Chapter.json",
    "metadata/GachaEvent.json", "metadata/HardChallengeSchedule.json", "metadata/MonsterCurve.json",
    "metadata/NameCard.json", "metadata/ProfilePicture.json", "metadata/RoleCombatSchedule.json",
    "metadata/TowerFloor.json", "metadata/TowerLevel.json", "metadata/TowerSchedule.json",
    "metadata/WeaponCurve.json", "metadata/WeaponPromote.json", "metadata/avatar_associations.json",
    "metadata/material_meta.json", "metadata/monster_drop_meta.json", "metadata/monster_meta.json",
    "metadata/weapon_meta.json",
)
MAX_BYTES = 16 * 1024 * 1024


def pack(content):
    if not 0 < len(content) <= MAX_BYTES:
        raise ValueError("Language data exceeds the runtime limit")
    return struct.pack("<I", len(content)) + zlib.compress(content, 9)


def verify(frame, original):
    if len(frame) <= 4 or len(frame) > MAX_BYTES:
        raise ValueError("Invalid packed resource size")
    length, = struct.unpack_from("<I", frame)
    if length != len(original) or not 0 < length <= MAX_BYTES:
        raise ValueError("Unexpected expanded length")
    decoder = zlib.decompressobj()
    decoded = decoder.decompress(frame[4:], length + 1)
    if not decoder.eof or decoder.unused_data or decoder.unconsumed_tail or decoded != original:
        raise ValueError("Packed text failed round-trip verification")


# Generated locale JSON keeps one row per line. Keep every byte, including
# whitespace and order. The shell contains just the header and trailing braces.
LOCALE_MAGIC = b"HTL1"
TABLE_START = re.compile(rb'^    "([A-Za-z0-9_]+\.json)": \[\n', re.MULTILINE)


def split_locale(content):
    if not 0 < len(content) <= MAX_BYTES:
        raise ValueError("Invalid language size")
    document = json.loads(content)
    matches = list(TABLE_START.finditer(content))
    names = [m[1].decode("ascii") for m in matches]
    if not 0 < len(names) <= 64 or names != list(document["files"]) or document["schema"] != 1:
        raise ValueError("Unexpected locale layout")
    prefix = content[:matches[0].start()]
    tail = b"\n  }\n}\n"
    if not content.endswith(tail) or len(prefix) > 8192 or json.loads(prefix + tail)["files"] != {}:
        raise ValueError("Invalid locale header")
    index = bytearray(LOCALE_MAGIC + struct.pack("<HHH", len(prefix), len(tail), len(names)) + prefix + tail)
    bodies = []
    for i, match in enumerate(matches):
        end = matches[i + 1].start() - 2 if i + 1 < len(matches) else len(content) - len(tail)
        body = content[match.start():end]
        # A section is a standalone member of the files object, including its name.
        if len(match[1]) > 80 or json.loads(b"{" + body + b"}") != {names[i]: document["files"][names[i]]}:
            raise ValueError("Locale section mismatch")
        index.extend(struct.pack("<IB", len(body), len(match[1])))
        index.extend(match[1])
        bodies.append(body)
    if prefix + b",\n".join(bodies) + tail != content:
        raise ValueError("Locale split was not lossless")
    return bytes(index), bodies


AVATAR_FILE = "metadata/avatar_meta.json"
AVATAR_KEY = b'    "avatar_meta.json": '
AVATAR_MAGIC = b"HTA1"


def avatar_parts(content):
    """Remove only the two long text members and index the insertion positions.
    Both forms are ordinary, valid JSON. Concatenation restores the exact source.
    """
    if not 0 < len(content) <= MAX_BYTES:
        raise ValueError("Invalid avatar table size")
    label = AVATAR_KEY if content.startswith(AVATAR_KEY) else b""
    rows = json.loads(content[len(label):])
    if not isinstance(rows, list):
        raise ValueError("Avatar table must be an array")
    offsets = []
    core = bytearray()
    stories = bytearray()
    cursor = 0
    for row in rows:
        if not row.get("fetters") and not row.get("stories"):
            continue
        pair = {key: row.pop(key) for key in ("fetters", "stories")}
        if not all(isinstance(items, list) for items in pair.values()):
            raise ValueError("Invalid voice or story list")
        block = b"," + json.dumps(pair, ensure_ascii=False, separators=(",", ":")).encode("utf-8")[1:-1]
        start = content.find(block, cursor)
        if start <= cursor:
            raise ValueError("Unrecognized avatar text layout")
        core.extend(content[cursor:start])
        offsets.append((len(core), len(block)))
        stories.extend(block)
        cursor = start + len(block)
    core.extend(content[cursor:])
    if not 0 < len(offsets) <= 1024 or json.loads(core[len(label):]) != rows:
        raise ValueError("Compact avatar projection mismatch")
    header = bytearray(struct.pack("<4sII", AVATAR_MAGIC, len(content), len(offsets)))
    restored = bytearray()
    kept = skipped = 0
    for end, size in offsets:
        header.extend(struct.pack("<II", end, size))
        restored.extend(core[kept:end])
        restored.extend(stories[skipped:skipped + size])
        kept, skipped = end, skipped + size
    restored.extend(core[kept:])
    if restored != content:
        raise ValueError("Avatar text was not restored exactly")
    return bytes(header), bytes(core), bytes(stories)


def resource_parts(name, source):
    """Emit each resource path, its uncompressed header and optional zlib input."""
    if name.startswith("metadata/locale_"):
        index, bodies = split_locale(source)
        yield name + ".z", index, None
        tables = [(f"{name[:-5]}_{i}.json", body) for i, body in enumerate(bodies)]
    else:
        tables = [(name, source)]
    for path, content in tables:
        if path == AVATAR_FILE or content.startswith(AVATAR_KEY):
            header, core, stories = avatar_parts(content)
            yield path + ".z", header, core
            yield path + ".stories.z", b"", stories
        else:
            yield path + ".z", b"", content


def language_frames(name, source):
    for path, header, plain in resource_parts(name, source):
        if plain is None:
            yield path, header, None
        else:
            frame = pack(plain)
            verify(frame, plain)
            yield path, header + frame, plain


def stage_language(root, name, content):
    for path, frame, _ in language_frames(name, content):
        with (root / path).open("xb") as file:
            file.write(frame)


def verify_references(archive, counts, source):
    size = 0
    for name in REFERENCE_TABLES:
        path = "resources/rawfile/" + name
        if counts[path] != 1:
            raise ValueError("Missing or duplicate reference table " + name)
        original = (source / name).read_bytes()
        if not original or archive.getinfo(path).file_size != len(original) or archive.read(path) != original:
            raise ValueError("Unexpected reference table content " + name)
        size += len(original)
    return {"files": len(REFERENCE_TABLES), "bytes": size}


def verify_hap(archive):
    counts = Counter(archive.namelist())
    before = after = sections = deferred = 0
    expected = set()
    raw = "resources/rawfile/"
    for name in (*TABLES, AVATAR_FILE):
        source = (PROJECT / RAW / name).read_bytes()
        if counts[raw + name]:
            raise ValueError("Unpacked text present in HAP " + name)
        for filename, header, original in resource_parts(name, source):
            path = raw + filename
            if path in expected or counts[path] != 1:
                raise ValueError("Missing or duplicate packed resource " + filename)
            expected.add(path)
            frame = archive.read(path)
            if not frame.startswith(header):
                raise ValueError("Unexpected text header " + filename)
            if original is None:
                if frame != header:
                    raise ValueError("Unexpected index trailer " + filename)
            else:
                verify(frame[len(header):], original)
                if filename.endswith(".stories.z"):
                    deferred += len(original)
                elif name.startswith("metadata/locale_"):
                    sections += 1
            after += len(frame)
        before += len(source)
    for path in counts:
        if path.startswith((raw + "metadata/locale_", raw + AVATAR_FILE)) and path not in expected:
            raise ValueError("Unexpected text resource " + path)
    if after >= before or not deferred:
        raise ValueError("Packing did not reduce the resource footprint")
    references = verify_references(archive, counts, PROJECT / RAW)
    print(f"Verified {references['files']} offline reference tables ({references['bytes']} bytes)", file=sys.stderr)
    rank_bytes = verify_ranks(archive, PROJECT / RAW)
    print(f"Verified wish rank index ({rank_bytes} bytes)", file=sys.stderr)
    print(f"Verified {len(TABLES) + 1} text sources including {sections} independently readable tables"
          f" ({before} -> {after} bytes, {deferred} uncompressed avatar text bytes deferred)", file=sys.stderr)
    return {"files": len(TABLES) + 1, "sections": sections, "originalBytes": before,
            "packedBytes": after, "deferredBytes": deferred, "wishRankBytes": rank_bytes,
            "references": references}


def stage(output):
    from managed_assets import stage_icon, write_index
    records = []
    output = output.resolve()
    if output == PROJECT or PROJECT in output.parents:
        raise ValueError("Stage outside the source checkout")
    output.mkdir(exist_ok=False)
    tracked = subprocess.check_output([
        "git", "ls-files", "-z", "--", "entry", "AppScope", "hvigor", "hvigorfile.ts",
        "code-linter.json5", "oh-package.json5", "oh-package-lock.json5"
    ], cwd=PROJECT).decode("utf-8").split("\0")
    packed = {RAW / name for name in (*TABLES, AVATAR_FILE)}
    for filename in filter(None, tracked):
        relative = Path(filename)
        source = PROJECT / relative
        if relative.is_absolute() or ".." in relative.parts or source.is_symlink() or not source.is_file():
            raise ValueError("Unexpected project input " + filename)
        target = output / relative
        target.parent.mkdir(parents=True, exist_ok=True)
        if relative.is_relative_to(RAW) and stage_icon(relative.relative_to(RAW), source, target, records):
            continue
        if relative in packed:
            stage_language(output / RAW, relative.relative_to(RAW).as_posix(), source.read_bytes())
            packed.remove(relative)
        else:
            shutil.copyfile(source, target)
    if packed:
        raise ValueError("Missing tracked language resources")
    shutil.copyfile(PROJECT / "ci/build-profile.ci.json5", output / "build-profile.json5")
    shutil.copyfile(PROJECT / RAW / "build-revision.txt", output / RAW / "build-revision.txt")
    write_index(output / RAW, records)
    stage_ranks(output / RAW, PROJECT / RAW)
    print(f"Indexed {len(records)} full-size illustrations and icons")
    print(f"Verified {len(TABLES) + 1} lossless text resources in a fresh build directory")


if __name__ == "__main__":
    stage(Path(sys.argv[1]))
