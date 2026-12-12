"""Verify Xcode registered every bundled alternate icon in the built app."""

import plistlib
import re
import sys
from pathlib import Path


def main() -> None:
    plist_path = Path(sys.argv[1])
    mapping = Path("lib/core/theme/ios_icon_variants.dart").read_text()
    names = re.findall(r"'(Icon[A-Za-z]+)'", mapping)
    expected = set(names)
    if not names or len(names) != len(expected):
        raise SystemExit("Alternate icon names must be present and unique")

    project = Path("ios/Runner.xcodeproj/project.pbxproj").read_text()
    settings = re.findall(r'ASSETCATALOG_COMPILER_ALTERNATE_APPICON_NAMES = "([^"]+)";', project)
    if len(settings) != 3 or any(row.split() != names for row in settings):
        raise SystemExit("Runner alternate icon build settings differ from the Dart mapping")
    swift = Path("ios/Runner/AppDelegate.swift").read_text(encoding="utf-8")
    whitelist = re.search(r'let names: Set<String> = \[(.*?)\]', swift, re.S)
    if not whitelist or re.findall(r'"(Icon[A-Za-z]+)"', whitelist.group(1)) != names:
        raise SystemExit("Runner alternate icon whitelist differs from the Dart mapping")
    if sys.argv[1] == "--source":
        with Path("ios/Runner/Info.plist").open("rb") as source:
            info = plistlib.load(source)
        if any(key.startswith("CFBundleIcons") for key in info):
            raise SystemExit("Runner source plist unexpectedly declares generated icon keys")
        print(f"Verified {len(expected)} source alternate icon registrations.")
        return

    with plist_path.open("rb") as source:
        info = plistlib.load(source)
    icons = info.get("CFBundleIcons", {})
    alternate = icons.get("CFBundleAlternateIcons", {})
    if set(alternate) != expected:
        raise SystemExit(
            f"Compiled alternate icons differ. Missing: {sorted(expected - set(alternate))}; "
            f"unexpected: {sorted(set(alternate) - expected)}"
        )
    print(f"Verified {len(expected)} compiled alternate icon registrations.")


if __name__ == "__main__":
    main()
