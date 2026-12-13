"""Project the pinned Snap.Metadata and Remastered text tables into offline backpack resources.

This is a data-only transform. Supply the Genshin directory and the Windows app source
directory containing Model/Intrinsic and Resource/Localization. The inputs are read-only.
"""
import argparse
import json
import re
from pathlib import Path
import xml.etree.ElementTree as ET

ROOT = Path(__file__).resolve().parents[1] / "entry/src/main/resources/rawfile"
LOCALES = {
    "zh-Hans": "CHS", "zh-Hant": "CHT", "en": "EN", "de": "DE", "es": "ES",
    "fr": "FR", "id": "ID", "it": "IT", "ja": "JP", "ko": "KR", "pt": "PT",
    "ru": "RU", "th": "TH", "tr": "TR", "vi": "VI",
}


def read(path):
    return json.loads(path.read_text(encoding="utf-8-sig"))


def indexed(rows, key, value):
    result = {}
    for row in rows:
        identity = str(key(row))
        if identity in result:
            raise ValueError(f"duplicate reference {identity}")
        result[identity] = value(row)
    return result


def names(source, enum):
    text = (source / "Model/Intrinsic" / (enum + ".cs")).read_text(encoding="utf-8-sig")
    pairs = re.findall(r"\[LocalizationKey\(nameof\(SH\.(\w+)\)\)\]\s*\w+\s*=\s*(\d+)", text)
    return {key: label for label, key in pairs}


def project(source, windows):
    chs = source / "CHS"
    main = indexed(read(chs / "ReliquaryMainAffix.json"), lambda row: row["Id"], lambda row: row["Type"])
    levels = indexed(read(chs / "ReliquaryMainAffixLevel.json"),
                     lambda row: f"{row['Rank']}:{row['Level']}",
                     lambda row: indexed(row["Properties"], lambda prop: prop["Type"], lambda prop: prop["Value"]))
    pieces = indexed(read(chs / "ReliquarySet.json"), lambda row: row["SetId"], lambda row: row["NeedNumber"])
    fields = names(windows, "FightProperty")
    slots = names(windows, "EquipType")
    weapons = names(windows, "WeaponType")
    labels = {}
    for locale, folder in LOCALES.items():
        suffix = "" if locale == "zh-Hans" else "." + locale
        resx = windows / "Resource/Localization" / f"SH{suffix}.resx"
        strings = {row.get("name"): row.findtext("value") for row in ET.parse(resx).findall("data")}
        labels[locale] = {
            "properties": {str(key): strings[fields[str(key)]] for key in sorted(set(main.values()))},
            "slots": {key: strings[label] for key, label in slots.items()},
            "weapons": {key: strings[label] for key, label in weapons.items()},
            "effect": strings["ViewPageBackpackSetEffectLabel"].strip().rstrip(":：").rstrip(),
        }
        # Keep long descriptions out of the startup language layer. Data already present there wins.
        layer = read(ROOT / "metadata" / f"locale_{locale}.json")
        known = {row["id"] for row in layer["files"]["material_meta.json"] if row.get("description")}
        materials = read(source / folder / "Material.json")
        rows = indexed(materials, lambda item: item["Id"], lambda item: {
            "type": item.get("TypeDescription", ""),
            "text": "" if item["Id"] in known else item.get("Description", ""),
        })
        yield f"materials/{locale}.json", rows
    yield "attributes.json", {"main": main, "levels": levels, "pieces": pieces, "labels": labels}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("metadata", type=Path)
    parser.add_argument("windows", type=Path)
    parser.add_argument("--check", action="store_true")
    args = parser.parse_args()
    for filename, data in project(args.metadata, args.windows):
        path = ROOT / "backpack" / filename
        content = (json.dumps(data, ensure_ascii=False, separators=(",", ":")) + "\n").encode()
        if args.check:
            if path.read_bytes() != content:
                raise SystemExit(f"stale backpack reference: {filename}")
        else:
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_bytes(content)
        print(f"{filename}: {len(content)} bytes")


if __name__ == "__main__":
    main()
