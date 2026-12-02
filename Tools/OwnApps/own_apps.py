#!/usr/bin/env python3
"""Names and icons of the family's own apps, the ones built on this Mac and installed from Xcode.

The App Store's lookup doesn't know them, so the build copies them into ScreenThyme (a build phase of its target in
project.yml): for each <root>/*/project.yml (or one folder deeper, like <root>/<repo>/ios/project.yml), its first bundle ID, display name and AppIcon, as OwnApps/own-apps.json
and a small PNG per app in the app's resources (`AppCatalog` reads them). Nothing is committed: a build on a Mac
without the projects (a cloud session, CI) just has none.

    own_apps.py [--root ~/Dev] [--out <dir>] [--skip <bundle ID>]

The defaults come from Xcode's build settings: out is the app's resources, skip is ScreenThyme itself. It never fails
the build.
"""

import argparse
import json
import os
import re
import subprocess
import sys
from pathlib import Path

ICON_PIXELS = 120  # 22 pt at 3x, with room to spare
SKIPPED_DIRS = {"build", ".build", ".claude", ".git", "DerivedData", "node_modules"}


def first(pattern, text):
    match = re.search(pattern, text, re.MULTILINE)
    return match.group(1).strip().strip("\"'") if match else None


def app_icon(project):
    """The largest plain PNG of the app's AppIcon set, preferring one that isn't a watch's or a widget's."""
    sets = []
    for dirpath, dirnames, _ in os.walk(project):
        dirnames[:] = [d for d in dirnames if d not in SKIPPED_DIRS]
        if dirpath.endswith("AppIcon.appiconset"):
            sets.append(Path(dirpath))
    sets.sort(key=lambda p: (bool(re.search("watch|widget", str(p), re.IGNORECASE)), len(p.parts)))
    for icon_set in sets:
        try:
            images = json.loads((icon_set / "Contents.json").read_text())["images"]
        except (OSError, ValueError, KeyError):
            continue
        plain = [i for i in images if i.get("filename", "").endswith(".png") and "appearances" not in i]
        plain.sort(key=lambda i: float(i.get("size", "0x0").split("x")[0]) * float(i.get("scale", "1x").rstrip("x")))
        if plain and (icon_set / plain[-1]["filename"]).exists():
            return icon_set / plain[-1]["filename"]
    return None


def own_apps(root, skip):
    apps = {}
    # A repo's own project.yml comes first; then one a folder deeper (an ios/ beside an android/), for repos without one.
    specs = sorted(root.glob("*/project.yml")) + sorted(root.glob("*/*/project.yml"))
    for spec in specs:
        if SKIPPED_DIRS.intersection(spec.relative_to(root).parts):
            continue
        text = spec.read_text(errors="replace")
        bundle = first(r"^\s*PRODUCT_BUNDLE_IDENTIFIER:\s*(\S+)", text)
        if not bundle or "$(" in bundle or bundle == skip or bundle in apps:
            continue
        name = first(r"^\s*(?:INFOPLIST_KEY_)?CFBundleDisplayName:\s*(.+)$", text) or first(r"^name:\s*(.+)$", text)
        apps[bundle] = {"name": name or bundle.split(".")[-1], "icon": app_icon(spec.parent)}
    return apps


def main():
    env = os.environ
    resources = Path(env.get("TARGET_BUILD_DIR", ".")) / env.get("UNLOCALIZED_RESOURCES_FOLDER_PATH", "")
    parser = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    parser.add_argument("--root", type=Path, default=Path(env.get("OWN_APPS_ROOT", "~/Dev")).expanduser())
    parser.add_argument("--out", type=Path, default=resources / "OwnApps")
    parser.add_argument("--skip", default=env.get("PRODUCT_BUNDLE_IDENTIFIER"))
    args = parser.parse_args()

    apps = own_apps(args.root, args.skip) if args.root.is_dir() else {}
    args.out.mkdir(parents=True, exist_ok=True)
    listed = {}
    for bundle, app in apps.items():
        entry = {"name": app["name"]}
        if app["icon"]:
            icon = args.out / f"{bundle}.png"
            if not icon.exists() or icon.stat().st_mtime < app["icon"].stat().st_mtime:
                result = subprocess.run(["sips", "-s", "format", "png", "-Z", str(ICON_PIXELS), str(app["icon"]),
                                         "--out", str(icon)], capture_output=True)
                if result.returncode != 0:
                    print(f"warning: own apps: no icon for {bundle}: {result.stderr.decode().strip()}")
            if icon.exists():
                entry["icon"] = icon.name
        listed[bundle] = entry
    (args.out / "own-apps.json").write_text(json.dumps(listed, indent=2, sort_keys=True) + "\n")
    print(f"own apps: {len(listed)} from {args.root}, {sum('icon' in a for a in listed.values())} with icons")


if __name__ == "__main__":
    try:
        main()
    except Exception as error:  # a build mustn't fail over icons
        print(f"warning: own apps: {error}", file=sys.stderr)
