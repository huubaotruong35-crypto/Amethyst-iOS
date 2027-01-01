#!/usr/bin/env python3
"""Regression contract for the shipped Z Launcher app bundle identity."""
from pathlib import Path
import plistlib
import sys

ROOT = Path(__file__).resolve().parents[2]
makefile = (ROOT / "Makefile").read_text(encoding="utf-8")
cmake = (ROOT / "Natives" / "CMakeLists.txt").read_text(encoding="utf-8")
workflow = (ROOT / ".github" / "workflows" / "development.yml").read_text(encoding="utf-8")
with (ROOT / "Natives" / "Info.plist").open("rb") as stream:
    info = plistlib.load(stream)

checks = {
    "CMake keeps the native executable stable": "add_executable(AngelAuraAmethyst" in cmake,
    "build staging still uses the CMake-generated bundle": "$(WORKINGDIR)/AngelAuraAmethyst.app" in makefile,
    "IPA staging renames only the outer app bundle": (
        "cp -R $(WORKINGDIR)/AngelAuraAmethyst.app $(OUTPUTDIR)/Payload/ZLauncher.app" in makefile
    ),
    "packaging no longer emits the legacy app bundle path": "Payload/AngelAuraAmethyst.app" not in makefile,
    "all archived app paths use ZLauncher.app": "Payload/ZLauncher.app" in makefile,
    "legacy on-device deploy path remains untouched": "$(PREFIX)Applications/AngelAuraAmethyst.app" in makefile,
    "display name is Z Launcher": info.get("CFBundleDisplayName") == "Z Launcher",
    "native executable name remains compatible": info.get("CFBundleExecutable") == "AngelAuraAmethyst",
    "existing bundle identifier is preserved for upgrades": (
        info.get("CFBundleIdentifier") == "org.angelauramc.amethyst"
    ),
    "existing OAuth URL scheme is preserved": (
        any("amethyst" in item.get("CFBundleURLSchemes", []) for item in info.get("CFBundleURLTypes", []))
    ),
    "CI executes this identity regression contract": (
        "python3 Natives/scripts/test_zlauncher_bundle_identity.py" in workflow
    ),
    "CI verifies the renamed app bundle and native executable": (
        "Payload/ZLauncher.app/AngelAuraAmethyst" in workflow
    ),
    "CI verifies the bundle Info.plist": "Payload/ZLauncher.app/Info.plist" in workflow,
}
failed = [name for name, passed in checks.items() if not passed]
for name, passed in checks.items():
    print(("PASS" if passed else "FAIL") + ": " + name)
if failed:
    print(f"{len(failed)} of {len(checks)} bundle identity contracts failed.")
    sys.exit(1)
print(f"All {len(checks)} Z Launcher bundle identity contracts passed.")
