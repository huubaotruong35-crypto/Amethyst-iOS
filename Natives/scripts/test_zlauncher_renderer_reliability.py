#!/usr/bin/env python3
"""Renderer picker, MobileGlues defaults, and CI download reliability contracts."""
from pathlib import Path
import sys

native = Path(__file__).resolve().parents[1]
root = native.parent
pref_table = (native / "PLPrefTableViewController.m").read_text(encoding="utf-8")
pref_vc = (native / "LauncherPreferencesViewController.m").read_text(encoding="utf-8")
settings = (native / "LauncherRendererSettingsViewController.m").read_text(encoding="utf-8")
makefile = (root / "Makefile").read_text(encoding="utf-8")
workflow = (root / ".github" / "workflows" / "development.yml").read_text(encoding="utf-8")

renderer_row = pref_vc.split('@{@"key": @"renderer"', 1)[-1].split('@{@"key": @"resolution"', 1)[0]
preset = settings.split("- (void)applyIOSCompatibilityPreset", 1)[1].split("- (void)resetRendererSettings", 1)[0]
reset = settings.split("- (void)resetRendererSettings", 1)[1].split("- (NSInteger)numberOfSectionsInTableView", 1)[0]
error_row = settings.split('@\"key\": @\"enableNoError\"', 1)[1].split('],', 1)[0]
migration = settings.split("- (void)loadConfiguration", 1)[1].split("- (NSArray<NSString *> *)defaultOrderForRow", 1)[0]
performance_group = settings.split('@"title": @"Performance"', 1)[1].split('@"title": @"Backend availability"', 1)[0]
jre_macro = makefile.split("METHOD_JAVA_UNPACK =", 1)[1].split("# Function to codesign", 1)[0]

checks = {
    "renderer picker row owns the advanced settings destination":
        '\"settingsClass\": LauncherRendererSettingsViewController.class' in renderer_row,
    "separate renderer configuration row is removed":
        '@\"key\": @\"renderer_configuration\"' not in pref_vc,
    "picker accessory renders an actionable gear control":
        "settingsClass" in pref_table and "gearshape.2" in pref_table and "openAccessoryChildPane:" in pref_table,
    "gear accessory itself supports the preference table enabled-state contract":
        "UIButton *settingsButton" in pref_table and "cell.accessoryView = settingsButton" in pref_table,
    "gear opens the attached settings controller through navigation":
        "pushViewController:child" in pref_table and "ZLRendererSettingsClassAssociationKey" in pref_table,
    "OpenGL error handling has no duplicate normal-check choice":
        '@\"value\": @1' not in error_row and "Automatic / normal checks" in error_row,
    "legacy no-error mode is migrated to the canonical value":
        'integerValue] == 1' in migration and 'self.configuration[@\"enableNoError\"] = @0' in migration
        and '@\"enableNoError\"' in migration.split("integerBooleanKeys", 1)[1].split("];", 1)[0],
    "safe preset explicitly resets timer queries, cache, FSR, DSA, and GL level":
        all(token in preset for token in (
            'configuration[@\"enableExtTimerQuery\"] = @0',
            'configuration[@\"maxGlslCacheSize\"] = @30',
            'configuration[@\"fsr1Setting\"] = @0',
            'configuration[@\"enableExtDirectStateAccess\"] = @0',
            'configuration[@\"customGLVersion\"] = @33'
        )),
    "safe preset removes current and legacy MultiDraw override keys":
        all(token in preset for token in (
            '@\"multidrawModeArrays\"', '@\"multidrawModeElements\"',
            '@\"multidrawModeElementsBaseVertex\"', '@\"multidrawModeArraysIndirect\"',
            '@\"multidrawModeElementsIndirect\"', '@\"multidrawDisableBackends\"'
        )),
    "reset removes current and legacy MultiDraw override keys":
        all(token in reset for token in (
            '@\"multidrawModeArrays\"', '@\"multidrawModeElements\"',
            '@\"multidrawModeElementsBaseVertex\"', '@\"multidrawModeArraysIndirect\"',
            '@\"multidrawModeElementsIndirect\"', '@\"multidrawDisableBackends\"'
        )),
    "JRE downloads retry transient errors and use a version-specific archive":
        all(token in jre_macro for token in (
            "--retry 5", "--retry-all-errors", "--connect-timeout 20",
            '\"jre$(1)-ios-aarch64.zip\"', 'unzip -o \"jre$(1)-ios-aarch64.zip\"'
        )),
    "renderer reliability tests run in CI":
        "python3 Natives/scripts/test_zlauncher_renderer_reliability.py" in workflow,
    "default MultiDraw order prefers supported batched paths before unroll": (
        '@"defaultOrder": @[@"native", @"multiindirect", @"multibasevertex", @"multiarrays", @"indirect", @"basevertex", @"unroll", @"compute"]' in performance_group
        and "batched MultiDraw paths that the driver confirms it supports" in performance_group
        and "checks both the advertised capability and the resolved entry point" in performance_group
    ),
    "OpenGL selector exposes only supported report values":
        all(f'@\"value\": @{value}' in settings.split('@\"key\": @\"customGLVersion\"', 1)[1].split('],', 1)[0]
            for value in (0, 32, 33, 40, 41, 42, 43, 44, 45, 46))
        and all(f'@\"value\": @{value}' not in settings.split('@\"key\": @\"customGLVersion\"', 1)[1].split('],', 1)[0]
                for value in range(34, 40)),
}
failed = [name for name, passed in checks.items() if not passed]
for name, passed in checks.items():
    print(("PASS" if passed else "FAIL") + ": " + name)
if failed:
    sys.exit(1)
print(f"All {len(checks)} renderer reliability contracts passed.")
