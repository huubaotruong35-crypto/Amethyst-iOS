#!/usr/bin/env python3
"""Regression contracts for the Z Launcher Material-inspired iOS visual system."""
from pathlib import Path
import json

root = Path("Natives")
theme_h = root / "ZLauncherTheme.h"
theme_m = root / "ZLauncherTheme.m"
menu = (root / "LauncherMenuViewController.m").read_text(encoding="utf-8")
split = (root / "LauncherSplitViewController.m").read_text(encoding="utf-8")
home = (root / "LauncherNewsViewController.m").read_text(encoding="utf-8")
prefs = (root / "LauncherPreferencesViewController.m").read_text(encoding="utf-8")
defaults = (root / "PLPreferences.m").read_text(encoding="utf-8")
cmake = (root / "CMakeLists.txt").read_text(encoding="utf-8")

# The launcher must own a reusable theme layer, not scatter one-off system colors.
assert theme_h.is_file()
assert theme_m.is_file()
theme_header = theme_h.read_text(encoding="utf-8")
theme_source = theme_m.read_text(encoding="utf-8")
for symbol in (
    "ZLThemePrimaryColor",
    "ZLThemeBackgroundColor",
    "ZLThemeSurfaceColor",
    "ZLThemeSecondaryTextColor",
    "ZLApplyThemeToViewController",
    "ZLApplyThemeToWindow",
    "ZLauncherThemeDidChangeNotification",
):
    assert symbol in theme_header or symbol in theme_source
assert "ZLauncherTheme.m" in cmake

# Main navigation is icon-led, rounded, and uses the app's own brand asset.
assert 'imageNamed:@"AppLogo"' in menu
assert "ZLauncherMenuCell" in menu
assert "ZLThemePrimaryColor" in menu
assert "ZLThemePrimaryContainerColor" in menu
assert "rowHeight = 56.0" in menu or "rowHeight = 56" in menu

# Landscape remains the intended layout, with a useful fixed sidebar.
assert "UIInterfaceOrientationMaskLandscape" in split
assert "maximumPrimaryColumnWidth = 264" in split or "maximumPrimaryColumnWidth = 260" in split
assert "minimumPrimaryColumnWidth = 208" in split or "minimumPrimaryColumnWidth = 210" in split

# The dashboard uses the Z palette, not the previous hard-coded violet.
assert "ZLThemePrimaryColor()" in home
assert "ZLThemeSurfaceColor()" in home
assert "Minecraft mods and modpacks on CurseForge" in home
assert "colorWithRed:0.38 green:0.28 blue:0.84" not in home

# CAGradientLayer.colors is an Objective-C object array. Resolve dynamic
# UIColors against the current traits and bridge every CGColor explicitly.
assert "- (NSArray *)heroGradientColors" in home
assert "resolvedColorWithTraitCollection:self.traitCollection" in home
assert "(__bridge id)" in home
assert home.count("self.heroGradientLayer.colors = [self heroGradientColors];") == 2
assert "ZLThemePrimaryColor().CGColor" not in home

# Theme, appearance and language are user-facing persistent settings.
for key in ('@"theme"', '@"appearance"', '@"language"'):
    assert key in prefs
assert '@"theme": @"embermire"' in defaults
assert '@"appearance": @"system"' in defaults
assert '@"language": @"system"' in defaults

# The header logo and primary app icon must resolve to actual Z-branded assets.
logo_contents = json.loads((root / "Assets.xcassets/AppLogo.imageset/Contents.json").read_text())
assert any(image.get("filename") == "z-launcher-logo.svg" for image in logo_contents["images"])
icon_contents = json.loads((root / "Assets.xcassets/AppIcon-Light.appiconset/Contents.json").read_text())
assert any(image.get("filename") == "ZLauncher-1024.png" for image in icon_contents["images"])
assert (root / "Assets.xcassets/AppLogo.imageset/z-launcher-logo.svg").is_file()
icon_generator = root / "scripts/generate_zlauncher_icon.swift"
assert icon_generator.is_file()
icon_source = icon_generator.read_text(encoding="utf-8")
assert "let size = 1024" in icon_source
assert "pixelsWide: size" in icon_source
assert "pixelsHigh: size" in icon_source
assert "representation(using: .png" in icon_source

profiles = (root / "LauncherProfilesViewController.m").read_text(encoding="utf-8")
renderer = (root / "LauncherRendererSettingsViewController.m").read_text(encoding="utf-8")
content_library = (root / "LauncherContentLibraryViewController.m").read_text(encoding="utf-8")
project_detail = (root / "LauncherModrinthProjectViewController.m").read_text(encoding="utf-8")
accounts = (root / "AccountListViewController.m").read_text(encoding="utf-8")

# The settings, renderer and library screens must share the same Z palette.
for source in (profiles, renderer, content_library, project_detail, accounts):
    assert '#import "ZLauncherTheme.h"' in source
    assert "ZLApplyThemeToViewController(self)" in source
assert "ZLThemePrimaryColor()" in renderer
assert "ZLThemeSurfaceColor()" in content_library
assert "ZLThemePrimaryColor()" in project_detail

# The repository landing page must identify Z Launcher while preserving legal attribution.
readme = (root.parent / "README.md").read_text(encoding="utf-8")
assert readme.startswith("# Z Launcher\n\n**Minecraft: Java Edition, reimagined for iPhone and iPad.**")
assert "Angel Aura Amethyst (iOS)" not in readme
assert "upstream" in readme.lower()
assert "GPL-3.0" in readme

print("Z Launcher visual identity, theme, README and landscape contracts passed")
