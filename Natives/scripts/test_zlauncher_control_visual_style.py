#!/usr/bin/env python3
"""Regression contracts for the Zalith-inspired Z Launcher touch-control treatment."""
from pathlib import Path

root = Path("Natives")
button = (root / "customcontrols/ControlButton.m").read_text(encoding="utf-8")
utils = (root / "customcontrols/CustomControlsUtils.m").read_text(encoding="utf-8")
layout = (root / "customcontrols/ControlLayout.m").read_text(encoding="utf-8")
editor = (root / "CustomControlsViewController.m").read_text(encoding="utf-8")
workflow = Path(".github/workflows/development.yml").read_text(encoding="utf-8")

# Use a custom UIKit button so iOS's legacy system-button treatment does not
# override the launcher-controlled control appearance.
assert "UIButtonTypeCustom" in button
assert "UIButtonTypeSystem" not in button
assert "NSLineBreakByWordWrapping" in button
assert "UIFontWeightSemibold" in button
assert "kCACornerCurveContinuous" in button
assert "- (void)setHighlighted:(BOOL)highlighted" in button
assert "CGAffineTransformMakeScale(scale, scale)" in button
assert "UIViewAnimationOptionAllowUserInteraction" in button

# New default layouts use the soft, translucent rounded-square style.
assert 'dict[@"cornerRadius"] = @(30);' in utils
assert "0x80232F3D" in utils
assert "0x88FFFFFF" in utils
assert "MAX(strokeWidth, 0.85)" in utils
assert 'joystick[@"strokeWidth"] = @(0);' in utils

# Existing stock default layouts get a one-time, non-destructive visual migration.
assert "ZLHasBuiltinControlSignature" in layout
assert "ZLMigrateBuiltinTouchAppearance(layoutDictionary);" in layout
assert "zLauncherTouchStyleVersion" in layout
assert "background != 0x4D000000 || cornerRadius < 95.0 || strokeColor != -1" in layout
assert 'layoutDictionary[@"mControlDataList"]' in layout
assert 'drawer[@"buttonProperties"]' in layout

# The style cabinet must reach nested drawer buttons without changing the joystick.
assert "ZLCollectStyleableControlButtons" in editor
assert "ZLCollectStyleableControlButtons(child, buttons);" in editor
assert "ControlJoystick.class" in editor
assert "ZLCollectStyleableControlButtons(self.ctrlView, styleableButtons);" in editor
assert 'actionWithTitle:@"Modern Glass"' in editor

# The regression test is part of the iOS build gate.
assert "test_zlauncher_control_visual_style.py" in workflow

print("Z Launcher modern touch-control visual contracts passed")
