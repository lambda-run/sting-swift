#!/usr/bin/env python3
"""Check the local native/reference audit without executing reference code or using the network."""
import collections
import json
import re
from pathlib import Path

root = Path(__file__).resolve().parents[2]
reference_dir = root / "docs/reference/oneshot"
report = json.loads((reference_dir / "oneshot-native-coverage.json").read_text())
cards = report["cards"]
assert len(cards) == report["sourceExamples"]
assert len({card["title"] for card in cards}) == len(cards), "Duplicate reference titles"
assert dict(collections.Counter(card["status"] for card in cards)) == {
    status: count for status, count in report["counts"].items() if count != 0
}
assert set(report["counts"]) == set(report["statusDefinition"])

baseline = {}
legacy = (reference_dir / "2026-11-08-reference-component-inventory.md").read_text()
legacy = legacy.split("## Coverage\n", 1)[1].split("\nInventory totals:", 1)[0]
for line in legacy.splitlines():
    columns = [part.strip() for part in line.split("|")[1:-1]]
    if len(columns) == 4 and columns[2] in report["statusDefinition"]:
        assert columns[1] not in baseline, "Duplicate original-reference row"
        baseline[columns[1]] = columns[2]
originals = {card["title"]: card["status"] for card in cards if card["originalHTML"]}
assert originals == baseline, "Current audit and original inventory disagree"
assert len(originals) == report["originalHTMLExamples"]

gallery = (root / "impl/swift/Examples/OneShotUICatalogSupport/UILibraryGallery.swift").read_text()
registry = gallery.split("private static let catalogSections", 1)[1].split(
    "public static let componentTitles", 1
)[0]
ids = [int(match) for match in re.findall(r'\.init\(\s*(\d+),\s*"', registry)]
count = len(ids)
assert sorted(ids) == list(range(count)), "Gallery card IDs must be unique and consecutive"
assert count == report["nativeGalleryCards"], "Update the audit after changing the gallery"
for card in cards:
    reference = card["reference"]
    assert reference["line"] > 0 and reference["path"].startswith("src/showcase/")
    expected = f"https://github.com/{report['referenceRepository']}/blob/{report['referenceCommit']}/{reference['path']}#L{reference['line']}"
    assert reference["url"] == expected
    assert card["evidence"].strip()
print(f"Native reference audit: {len(cards)} unique source examples, {len(originals)} original HTML examples, {len(cards)-len(originals)} additions, {count} native gallery cards.")
for status, count in report["counts"].items():
    print(f"  {status}: {count}")

current = report["currentSource"]
current_cards = current["cards"]
roadmap = json.loads((reference_dir / "oneshot-native-roadmap.json").read_text())
assert len(current_cards) == current["sourceExamples"] == 174
assert len({card["title"] for card in current_cards}) == len(current_cards)
assert collections.Counter(card["status"] for card in current_cards) == current["counts"]
assert current["nativeGalleryCards"] == report["nativeGalleryCards"]
assert current["referenceCommit"] == roadmap["reference"]["commit"]
assert len(current["sectionFiles"]) == 16
status_names = {"have": "Shared + gallery", "partial": "Partial", "appOnly": "App only", "missing": "Unmapped"}
roadmap_status = {}
for category in roadmap["categories"]:
    for key in category["counts"]:
        assert category["counts"][key] == len(category.get(key, []))
    for key, status in status_names.items():
        for item in category.get(key, []):
            assert item["title"] not in roadmap_status
            roadmap_status[item["title"]] = status
assert {card["title"]: card["status"] for card in current_cards} == roadmap_status
for card in current_cards:
    reference = card["reference"]
    assert reference["line"] > 0
    assert reference["url"] == f"https://github.com/{current['referenceRepository']}/blob/{current['referenceCommit']}/{reference['path']}#L{reference['line']}"
print(f"Current reference {current['referenceVersion']}: {len(current_cards)} source examples, {current['nativeGalleryCards']} native gallery cards.")
print("  " + ", ".join(f"{status}: {count}" for status, count in current["counts"].items()))
