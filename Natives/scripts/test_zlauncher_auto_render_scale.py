#!/usr/bin/env python3
"""Regression contracts for automatic render-scale selection."""
from pathlib import Path

surface = Path("Natives/SurfaceViewController.m").read_text(encoding="utf-8")
preferences = Path("Natives/PLPreferences.m").read_text(encoding="utf-8")
settings = Path("Natives/LauncherPreferencesViewController.m").read_text(encoding="utf-8")

assert "ZLHardwareMachineIdentifier" in surface
assert "ZLRecommendedRenderScaleForCurrentDevice" in surface
version_parser = surface[
    surface.index("static NSInteger ZLParseMinecraftVersionForRenderPolicy"):
    surface.index("static CGFloat ZLRecommendedRenderScaleForCurrentDevice")
]
assert 'hasPrefix:@"fabric-loader-"] || [version hasPrefix:@"quilt-loader-"' in version_parser
assert 'hasPrefix:@"neoforge-"' in version_parser
assert "Minecraft version at the end" in version_parser
assert "not the Minecraft version" in version_parser
assert 'hasPrefix:@"iPhone11,"' in surface
assert "scale = 0.65" in surface
assert "nativeMegapixels" in surface
assert 'getPrefBool(@"video.auto_resolution")' in surface
assert '"auto_resolution": @YES' in preferences
assert '"key": @"auto_resolution"' in settings
assert 'getPrefBool(@"video.auto_resolution")' in settings
assert "It does not lower resolution during gameplay." in settings
assert "Turn this off to adjust Render scale manually." in settings
assert "return whenNotInGame() && !getPrefBool" in settings
assert "#include <math.h>" in surface
assert "#include <sys/sysctl.h>" in surface
assert 'sysctlbyname("hw.machine"' in surface
assert "NSProcessInfo.processInfo.physicalMemory" in surface
print("Automatic render-scale contracts passed.")
