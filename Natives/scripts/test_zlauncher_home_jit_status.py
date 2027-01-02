#!/usr/bin/env python3
"""Regression contracts for the live home-screen iOS JIT hub."""
from pathlib import Path
import sys

ROOT = Path(__file__).resolve().parents[1]
menu = (ROOT / "LauncherMenuViewController.m").read_text(encoding="utf-8")
navigation = (ROOT / "LauncherNavigationController.h").read_text(encoding="utf-8")
workflow = (ROOT.parent / ".github" / "workflows" / "development.yml").read_text(encoding="utf-8")

checks = {
    "renders the live JIT tile in the existing landscape navigation rail":
        "setupJITStatusHeader" in menu and "self.tableView.tableHeaderView = self.jitStatusHeader" in menu,
    "reports the actual process JIT state rather than a saved preference":
        "BOOL ready = isJITEnabled(false)" in menu,
    "shows disabled JIT in red and enabled JIT in green":
        "UIColor.systemRedColor" in menu and "UIColor.systemGreenColor" in menu,
    "opens the existing supported iOS JIT routing flow":
        "[contentNavigationController requestJITFromHome]" in menu and "- (void)requestJITFromHome;" in navigation,
    "refreshes JIT on UIApplicationDidBecomeActive using a notification-compatible selector":
        "UIApplicationDidBecomeActiveNotification" in menu
        and "selector:@selector(applicationDidBecomeActive:)" in menu
        and "- (void)applicationDidBecomeActive:(NSNotification *)notification" in menu
        and "[self refreshJITStatus]" in menu,
    "the JIT button has a working touch target and accessibility label":
        "UIControlEventTouchUpInside" in menu
        and "requestJITFromStatusTile" in menu
        and "jitActionButton.accessibilityLabel" in menu,
    "offers a route from the home crash prompt to Diagnostics":
        "Minecraft vừa thoát bất thường" in menu
        and "Phân tích ngay" in menu
        and "[self selectMenuItemAtIndex:4]" in menu,
    "runs the JIT hub regression contracts in CI":
        "test_zlauncher_home_jit_status.py" in workflow,
}
failed = [name for name, passed in checks.items() if not passed]
for name, passed in checks.items():
    print(("PASS" if passed else "FAIL") + ": " + name)
if failed:
    sys.exit(1)
print(f"All {len(checks)} home JIT hub contracts passed.")
