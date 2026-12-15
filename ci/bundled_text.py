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


def language_frames(name, source):
    if not name.startswith("metadata/locale_"):
        yield name + ".z", pack(source), source
        return
    index, bodies = split_locale(source)
    yield name + ".z", index, None
    for number, body in enumerate(bodies):
        yield f"{name[:-5]}_{number}.json.z", pack(body), body


def stage_language(root, name, content):
    for path, frame, original in language_frames(name, content):
        if original is not None:
            verify(frame, original)
        with (root / path).open("xb") as file:
            file.write(frame)


def verify_hap(archive):
    counts = Counter(archive.namelist())
    before = after = sections = 0
    expected = set()
    raw = "resources/rawfile/"
    for name in TABLES:
        source = (PROJECT / RAW / name).read_bytes()
        if counts[raw + name]:
            raise ValueError("Unpacked language data present in HAP " + name)
        if name.startswith("metadata/locale_"):
            index, bodies = split_locale(source)
            expected_layers = [(name + ".z", None)]
            expected_layers.extend((f"{name[:-5]}_{i}.json.z", body) for i, body in enumerate(bodies))
            sections += len(bodies)
        else:
            expected_layers = [(name + ".z", source)]
        for filename, original in expected_layers:
            path = raw + filename
            if path in expected or counts[path] != 1:
                raise ValueError("Missing or duplicate packed resource " + filename)
            expected.add(path)
            frame = archive.read(path)
            if original is None:
                if frame != index:
                    raise ValueError("Unexpected language index " + filename)
            else:
                verify(frame, original)
            after += len(frame)
        before += len(source)
    for path in counts:
        if path.startswith(raw + "metadata/locale_") and path.endswith((".json", ".json.z")) and path not in expected:
            raise ValueError("Unexpected language resource " + path)
    if after >= before:
        raise ValueError("Packing did not reduce the resource footprint")
    rank_bytes = verify_ranks(archive, PROJECT / RAW)
    print(f"Verified wish rank index ({rank_bytes} bytes)", file=sys.stderr)
    print(f"Verified {len(TABLES)} text sources including {sections} independently readable tables"
          f" ({before} -> {after} bytes)", file=sys.stderr)
    return {"files": len(TABLES), "sections": sections, "originalBytes": before, "packedBytes": after, "wishRankBytes": rank_bytes}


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
    packed = {RAW / name for name in TABLES}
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
    stage_ranks(output / RAW)
    print(f"Indexed {len(records)} full-size illustrations and icons")
    print(f"Verified {len(TABLES)} lossless text resources in a fresh build directory")


if __name__ == "__main__":
    stage(Path(sys.argv[1]))
