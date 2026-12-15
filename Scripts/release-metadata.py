#!/usr/bin/env python3
"""Validate the app's release identity and extract its changelog entry."""
import argparse
import plistlib
import re
from pathlib import Path

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("--tag", help="Require a vMAJOR.MINOR.PATCH tag matching Info.plist")
parser.add_argument("--notes", type=Path, help="Write the current version's changelog entry")
args = parser.parse_args()
root = Path(__file__).resolve().parent.parent
with (root / "Resources/Info.plist").open("rb") as source:
    info = plistlib.load(source)
version = info["CFBundleShortVersionString"]
if not re.fullmatch(r"(?:0|[1-9]\d*)\.(?:0|[1-9]\d*)\.(?:0|[1-9]\d*)", version):
    parser.error("CFBundleShortVersionString must be MAJOR.MINOR.PATCH")
if not re.fullmatch(r"[1-9]\d*", info["CFBundleVersion"]):
    parser.error("CFBundleVersion must be a positive build number")
if info["CFBundleIdentifier"] != "org.skyfloe.desktop" or info["CFBundleExecutable"] != "SkyFloe":
    parser.error("App bundle identity must match SkyFloe")
if args.tag is not None and args.tag != "v" + version:
    parser.error(f"Tag {args.tag!r} must match app version v{version}")
changelog = (root / "CHANGELOG.md").read_text()
entry = re.search(r"^## \[" + re.escape(version) + r"\][^\n]*\n(.*?)(?=^## |\Z)", changelog, re.M | re.S)
if entry is None or not entry[1].strip():
    parser.error(f"CHANGELOG.md must contain a nonempty entry for {version}")
if args.notes:
    args.notes.write_text(entry[1].strip() + "\n")
print(f"SkyFloe {version} (build {info['CFBundleVersion']})")
