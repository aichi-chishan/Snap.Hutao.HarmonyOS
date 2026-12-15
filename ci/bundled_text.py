"""Stage a fresh, unsigned CI project. Keep source files intact while packing language data and preview images."""
from pathlib import Path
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


def verify_hap(archive):
    entries = archive.namelist()
    before = after = 0
    for name in TABLES:
        source = (PROJECT / RAW / name).read_bytes()
        path = "resources/rawfile/" + name
        if path in entries or entries.count(path + ".z") != 1:
            raise ValueError("Expected only the packed copy of " + name)
        frame = archive.read(path + ".z")
        verify(frame, source)
        before += len(source)
        after += len(frame)
    if after >= before:
        raise ValueError("Packing did not reduce the resource footprint")
    rank_bytes = verify_ranks(archive, PROJECT / RAW)
    print(f"Verified wish rank index ({rank_bytes} bytes)", file=sys.stderr)
    return {"files": len(TABLES), "originalBytes": before, "packedBytes": after, "wishRankBytes": rank_bytes}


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
            content = source.read_bytes()
            frame = pack(content)
            verify(frame, content)
            target.with_suffix(".json.z").write_bytes(frame)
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
