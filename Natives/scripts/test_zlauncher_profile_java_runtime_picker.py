#!/usr/bin/env python3
"""Regression contracts for Java runtime discovery and profile-picker visibility."""
from pathlib import Path
import sys

ROOT = Path(__file__).resolve().parents[1]
REPO = ROOT.parent

header = (ROOT / "LauncherPrefManageJREViewController.h").read_text(encoding="utf-8")
manager = (ROOT / "LauncherPrefManageJREViewController.m").read_text(encoding="utf-8")
profile_editor = (ROOT / "LauncherProfileEditorViewController.m").read_text(encoding="utf-8")
java_launcher = (ROOT / "JavaLauncher.m").read_text(encoding="utf-8")
workflow = (REPO / ".github" / "workflows" / "development.yml").read_text(encoding="utf-8")

profile_view_did_load = profile_editor.split("- (void)viewDidLoad {", 1)[1].split("\n- (void)actionClose", 1)[0]
manager_view_did_load = manager.split("- (void)viewDidLoad\n{", 1)[1].split("\n+ (void)actionCancelImportRuntime", 1)[0]
launcher_runtime_resolution = java_launcher.split("int launchJVM(", 1)[1].split('getSelectedJavaHome(defaultJRETag, minVersion)', 1)[0]

checks = {
    "exports a reusable runtime-catalog registration entry point":
        "registerInstalledRuntimeSelectionsForProfilePicker" in header and
        "+ (void)registerInstalledRuntimeSelectionsForProfilePicker" in manager,
    "discovers bundled and per-user Java runtime directories":
        "NSBundle.mainBundle.bundlePath" in manager and
        'getenv("AME_HOME")' in manager and "java_runtimes" in manager,
    "declares the runtime metadata helpers before they are used":
        "+ (NSDictionary *)parseRuntimeInfo:(NSString *)path;" in manager and
        "+ (NSString *)validateRuntimeInfo:(NSString *)path;" in manager,
    "accepts only validated Darwin ARM64 runtime metadata":
        "validateRuntimeInfo:runtimePath" in manager and
        "OS_NAME" in manager and "OS_ARCH" in manager,
    "handles Java 8's legacy 1.8 release string":
        'hasPrefix:@"1.8.0"' in manager,
    "requires a real libjvm before registering a runtime":
        'lib/server/libjvm.dylib' in manager and "NSFileTypeRegular" in manager,
    "preserves valid user selections and repairs malformed preference values":
        "id existingSelection = selections[majorKey];" in manager and
        "![existingSelection isKindOfClass:NSString.class]" in manager and
        'setPrefObject(@"java.java_homes", selections)' in manager,
    "ignores hidden and in-progress runtime staging directories":
        '[runtimeName hasPrefix:@"."]' in manager and "incoming-" in manager,
    "discovers duplicate majors in a deterministic runtime order":
        "sortedArrayUsingComparator" in manager and "compare:right options:NSNumericSearch" in manager,
    "discovers modern Java majors such as 25 dynamically from release metadata":
        "ZLJavaRuntimeMajorFromRelease(runtimeInfo[@\"JAVA_VERSION\"])" in manager and
        "majorComponent.integerValue" in manager and "majorVersion.stringValue" in manager and
        "return major > 0 ? @(major) : nil;" in manager,
    "profile editor invokes runtime registration before reading its Java choices":
        "[LauncherPrefManageJREViewController registerInstalledRuntimeSelectionsForProfilePicker]" in profile_view_did_load and
        profile_view_did_load.index("registerInstalledRuntimeSelectionsForProfilePicker") <
        profile_view_did_load.index('getPrefObject(@"java.java_homes")'),
    "launcher invokes runtime registration before resolving the selected Java home":
        "[LauncherPrefManageJREViewController registerInstalledRuntimeSelectionsForProfilePicker]" in launcher_runtime_resolution,
    "runtime manager invokes the shared scanner before loading its selection map":
        "[LauncherPrefManageJREViewController registerInstalledRuntimeSelectionsForProfilePicker]" in manager_view_did_load and
        manager_view_did_load.index("registerInstalledRuntimeSelectionsForProfilePicker") <
        manager_view_did_load.index('self.selectedRuntimes = [getPrefObject(@"java.java_homes")'),
    "CI executes the runtime-picker regression contracts":
        "test_zlauncher_profile_java_runtime_picker.py" in workflow,
}

failed = [name for name, passed in checks.items() if not passed]
for name, passed in checks.items():
    print(("PASS" if passed else "FAIL") + ": " + name)
if failed:
    sys.exit(1)
print(f"All {len(checks)} Java runtime-picker contracts passed.")
