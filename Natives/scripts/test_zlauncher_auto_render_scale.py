#!/usr/bin/env python3
"""Regression contracts for automatic render-scale selection."""
from pathlib import Path

surface = Path("Natives/SurfaceViewController.m").read_text(encoding="utf-8")
preferences = Path("Natives/PLPreferences.m").read_text(encoding="utf-8")
settings = Path("Natives/LauncherPreferencesViewController.m").read_text(encoding="utf-8")

assert "ZLHardwareMachineIdentifier" in surface
assert "ZLRecommendedRenderScaleForCurrentDevice" in surface
assert 'hasPrefix:@"iPhone11,"' in surface
assert "scale = 0.65" in surface
assert "nativeMegapixels" in surface
assert 'getPrefBool(@"video.auto_resolution")' in surface
assert "does not lower resolution during gameplay" not in surface  # Copy is in UI with different capitalization/language.
assert '"auto_resolution": @YES' in preferences
assert '"key": @"auto_resolution"' in settings
assert 'getPrefBool(@"video.auto_resolution")' in settings
assert "Turn this off to adjust Render scale manually." in settings
assert "return whenNotInGame() && !getPrefBool" in settings
print("Automatic render-scale contracts passed.")
