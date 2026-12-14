"""Build a small offline preview set and pin every downloadable original to the verified HAP."""
from hashlib import sha256
from io import BytesIO
import json
import re

INDEX = "managed-assets.json"
CACHE_ID = "bundled-icons.sha256"


def update_cache_hash(digest, name, payload):
    """An install-independent identity for exactly the raw files that can be materialized as previews."""
    digest.update(name.encode("utf-8") + b"\0")
    digest.update(sha256(payload).digest())

# Keep native PNG names for the widget and offline readers. Only the build staging copy changes.
SIZES = {
    "AvatarIcon": 128, "EquipIcon": 88, "ItemIcon": 80, "MonsterIcon": 96, "NameCardIcon": 96,
    "NameCardPic": 640, "RelicIcon": 88, "AchievementIcon": 96, "GachaAvatarIcon": 0,
}


def file_info(path, content):
    if not re.fullmatch(r"icons/[A-Za-z0-9_-]{1,64}/[A-Za-z0-9_-]{1,180}\.png", path):
        raise ValueError("Bad icon path: " + path)
    if not 45 <= len(content) <= 8 * 1024 * 1024 or not content.startswith(b"\x89PNG\r\n\x1a\n"):
        raise ValueError("Invalid image: " + path)
    return {"path": path, "size": len(content), "sha256": sha256(content).hexdigest()}


def make_preview(original, edge):
    from PIL import Image
    with Image.open(BytesIO(original)) as source:
        if source.format != "PNG" or source.width * source.height > 16 * 1024 * 1024:
            raise ValueError("Unexpected preview input")
        picture = source.convert("RGBA")
    if max(picture.size) <= edge:
        return original
    picture.thumbnail((edge, edge), Image.Resampling.LANCZOS)
    if picture.getextrema()[3] == (255, 255):
        picture = picture.convert("RGB").quantize(colors=256, method=Image.Quantize.MEDIANCUT)
    else:
        picture = picture.quantize(colors=256, method=Image.Quantize.FASTOCTREE)
    buf = BytesIO()
    picture.save(buf, "PNG", compress_level=6)
    return buf.getvalue()


def stage_icon(relative, source, target, records):
    if len(relative.parts) != 3 or relative.parts[0] != "icons" or relative.parts[1] not in SIZES:
        return False
    original = source.read_bytes()
    entry = file_info(relative.as_posix(), original)
    edge = SIZES[relative.parts[1]]
    if edge:
        preview = make_preview(original, edge)
        if len(preview) >= len(original):
            target.write_bytes(original)
            return True
        target.write_bytes(preview)
        entry["preview"] = sha256(preview).hexdigest()
    records.append(entry)
    return True


def write_index(folder, records):
    revision = (folder / "build-revision.txt").read_text(encoding="ascii").strip()
    if not re.fullmatch("[0-9a-f]{40}", revision) or not records:
        raise ValueError("Missing release identity")
    index = {"schema": 1, "revision": revision, "images": sorted(records, key=lambda x: x["path"])}
    digest = sha256()
    for path in sorted((folder / "icons").glob("*/*.png")):
        update_cache_hash(digest, path.relative_to(folder).as_posix(), path.read_bytes())
    with (folder / CACHE_ID).open("x", encoding="ascii") as stream:
        stream.write(digest.hexdigest())
    with (folder / INDEX).open("x", encoding="utf-8") as stream:
        json.dump(index, stream, ensure_ascii=True, separators=(",", ":"))


def verify_images(archive, folder, revision):
    from PIL import Image
    prefix = "resources/rawfile/"
    entries = [name for name in archive.namelist() if name.startswith(prefix)]
    if entries.count(prefix + INDEX) != 1 or len(entries) != len(set(entries)):
        raise ValueError("Missing index or duplicate HAP resources")
    raw = archive.read(prefix + INDEX)
    index = json.loads(raw)
    if (len(raw) > 2 * 1024 * 1024 or index["schema"] != 1 or index["revision"] != revision
            or not 0 < len(index["images"]) <= 10000):
        raise ValueError("Resource catalog is too large or mismatched")
    wanted = {row["path"]: row for row in index["images"]}
    if len(wanted) != len(index["images"]):
        raise ValueError("Duplicate original")
    digest = sha256()
    original_size = preview_size = previews = remote_count = 0
    entries = set(entries)
    for source in sorted((folder / "icons").glob("*/*.png")):
        name = source.relative_to(folder).as_posix()
        original = source.read_bytes()
        original_size += len(original)
        row = wanted.pop(name, None)
        if row is None:
            if source.parent.name == "GachaAvatarIcon" or archive.read(prefix + name) != original:
                raise ValueError("Offline image does not match source: " + name)
            update_cache_hash(digest, name, original)
            preview_size += len(original)
            continue
        if source.parent.name not in SIZES or any(row[k] != v for k, v in file_info(name, original).items()):
            raise ValueError("Incorrect downloadable original: " + name)
        edge = SIZES[source.parent.name]
        if not edge:
            if prefix + name in entries or "preview" in row:
                raise ValueError("Full illustration bundled")
            remote_count += 1
            continue
        preview = archive.read(prefix + name)
        if len(preview) >= len(original) or row.get("preview") != sha256(preview).hexdigest():
            raise ValueError("Unverified image preview: " + name)
        with Image.open(BytesIO(preview)) as image:
            if image.format != "PNG" or max(image.size) > edge:
                raise ValueError("Oversized or invalid preview: " + name)
            image.load()
        update_cache_hash(digest, name, preview)
        preview_size += len(preview)
        previews += 1
    if wanted or not remote_count or not previews or preview_size >= original_size // 2:
        raise ValueError("Unexpected preview set or footprint")
    if archive.read(prefix + CACHE_ID) != digest.hexdigest().encode("ascii"):
        raise ValueError("Invalid bundled icon cache identity")
    return {"iconSet": digest.hexdigest(), "downloadOnly": remote_count, "previews": previews, "originalBytes": original_size,
            "offlineBytes": preview_size, "indexBytes": len(raw)}
