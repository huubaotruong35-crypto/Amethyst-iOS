#!/usr/bin/env python3
"""Regression contracts for resolving loader profiles to their base Minecraft version."""
from pathlib import Path

root = Path("Natives")
header = (root / "ZLauncherGameDataUtils.h").read_text(encoding="utf-8")
game_data = (root / "ZLauncherGameDataUtils.m").read_text(encoding="utf-8")
launcher = (root / "JavaLauncher.m").read_text(encoding="utf-8")
renderer_settings = (root / "LauncherRendererSettingsViewController.m").read_text(encoding="utf-8")
workflow = Path(".github/workflows/development.yml").read_text(encoding="utf-8")

assert "baseGameVersionIdentifierForVersion:(NSString *)versionIdentifier" in header
assert "installationDirectory:(NSString *)installationDirectory" in header

resolver_start = game_data.index("+ (NSString *)baseGameVersionIdentifierForVersion:")
resolver_end = game_data.index("+ (NSString *)mobileGluesConfigurationDirectoryForProfile:", resolver_start)
resolver = game_data[resolver_start:resolver_end]
for token in (
    'stringByAppendingPathComponent:@"versions"',
    'json[@"inheritsFrom"]',
    "NSMutableSet<NSString *> *visited",
    "depth < 8",
    "lstat(",
    "S_ISLNK(",
    "S_ISREG(",
    "2 * 1024 * 1024",
    "NSCharacterSet.controlCharacterSet",
):
    assert token in resolver, f"base-version resolver must enforce {token}"

backend_start = launcher.index("static NSDictionary *ZLResolveWindowBackend")
backend_end = launcher.index("static NSString *ZLValidateBundledLWJGLRuntime", backend_start)
backend = launcher[backend_start:backend_end]
assert "baseGameVersionIdentifierForVersion:versionID installationDirectory:gameDirectory" in backend
assert "ZLParseMinecraftVersion(baseGameVersionID" in backend

renderer_start = launcher.index("static NSString *ZLResolveRenderer")
renderer_end = launcher.index("static void *ZLMoltenVKHandle", renderer_start)
renderer = launcher[renderer_start:renderer_end]
assert "NSString *installationDirectory" in renderer
assert "baseGameVersionIdentifierForVersion:minecraftVersion installationDirectory:installationDirectory" in renderer
assert "ZLParseMinecraftVersion(baseGameVersionID" in renderer
assert "ZLDetectRendererMod(gameDirectory)" in renderer

assert "ZLResolveRenderer(requestedRenderer, versionIdentifier, versionGameDirectory, gameDir, &rendererReason)" in launcher
assert "[ZLauncherGameDataUtils baseGameVersionIdentifierForVersion:versionID" in renderer_settings
assert "test_zlauncher_renderer_version_resolution.py" in workflow

print("All loader-to-base-Minecraft renderer resolution contracts passed.")
