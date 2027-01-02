#!/usr/bin/env python3
"""Regression contracts for the Z Launcher usability and UI upgrade batch."""
from pathlib import Path
import sys

ROOT = Path(__file__).resolve().parents[1]
profiles = (ROOT / "LauncherProfilesViewController.m").read_text(encoding="utf-8")
home = (ROOT / "LauncherNewsViewController.m").read_text(encoding="utf-8")
theme = (ROOT / "ZLauncherTheme.m").read_text(encoding="utf-8")
runtime = (ROOT / "LauncherPrefManageJREViewController.m").read_text(encoding="utf-8")
preferences = (ROOT / "LauncherPreferencesViewController.m").read_text(encoding="utf-8")

checks = {
    "profiles expose a native scoped search controller": all(token in profiles for token in (
        "UISearchController", "UISearchResultsUpdating",
        'searchBar.scopeButtonTitles = @[@"All", @"Active", @"Isolated", @"Shared"]',
        "updateSearchResultsForSearchController:",
    )),
    "profile search covers version, Java and renderer metadata": all(token in profiles for token in (
        "lastVersionId", "javaVersion", "renderer",
        "[searchableText rangeOfString:query options:NSCaseInsensitiveSearch]",
    )),
    "profile table rows use one filtered identity model": (
        "self.displayedProfileNames[row]" in profiles
        and profiles.count("self.displayedProfileNames[indexPath.row]") >= 3
        and "case 1: return self.displayedProfileNames.count;" in profiles
    ),
    "profile search has an actionable no-results state": (
        "No installations match this search and filter." in profiles
        and "No installations yet. Tap + to create one." in profiles
    ),
    "home supports pull-to-refresh": all(token in home for token in (
        "dashboardScrollView.refreshControl", "refreshDashboardFromPull:",
        "[sender endRefreshing]",
    )),
    "home includes a diagnostics shortcut": all(token in home for token in (
        'buttonWithTitle:@"Diagnostics"', "openDiagnostics:",
        "LauncherDiagnosticsViewController",
    )),
    "home shows live device RAM and free storage": all(token in home for token in (
        "deviceReadinessLabel", "physicalMemory", "NSFileSystemFreeSize",
        "NSByteCountFormatter",
    )),
    "home shares the exact Java runtime validator used by Play": all(token in home for token in (
        "- (BOOL)isUsableJavaRuntimeName:(NSString *)runtimeName major:(NSInteger)major",
        "ZLJavaRuntimeIsUsableForMajor(runtimeName, major)",
        "[self isUsableJavaRuntimeName:runtimeName major:major]",
    )) and "isUsableJavaRuntimeAtPath" not in home,
    "home distinguishes incomplete Java runtimes and offers repair guidance": all(token in home for token in (
        "incompleteJavaMajors",
        '"Needs repair: %@. Open Runtime Manager to replace them."',
        "UIColor.systemOrangeColor",
    )),
    "theme pass styles native controls recursively": all(token in theme for token in (
        "ZLApplyThemeToSubviews", "UISearchBar.class", "UISegmentedControl.class",
        "UISwitch.class", "UISlider.class", "UIProgressView.class",
        "UIActivityIndicatorView.class", "UIRefreshControl.class",
    )),
    "invalid Java runtimes explain the fault and offer recovery": all(token in runtime for token in (
        "Java runtime is incomplete or incompatible", "Import replacement",
        "Review removal", "commitEditingStyle:UITableViewCellEditingStyleDelete",
    )),
    "manual render scale explains its FPS and GPU-quality tradeoff": all(token in preferences for token in (
        '@"title": @"Render scale (manual)"',
        "Used only when Automatic render scale is off.",
        "Lower values reduce the pixels rendered each frame and may improve FPS",
        "higher values produce a sharper image at greater GPU cost",
    )),
}
failed = [name for name, passed in checks.items() if not passed]
for name, passed in checks.items():
    print(("PASS" if passed else "FAIL") + ": " + name)
if failed:
    sys.exit(1)
print(f"All {len(checks)} Z Launcher usability-upgrade contracts passed.")
