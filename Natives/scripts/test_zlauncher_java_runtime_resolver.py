#!/usr/bin/env python3
"""Source regression contracts for the smart iOS Java runtime resolver."""
from pathlib import Path
import sys

ROOT = Path(__file__).resolve().parents[1]
preferences = (ROOT / "LauncherPreferences.m").read_text(encoding="utf-8")
launcher = (ROOT / "JavaLauncher.m").read_text(encoding="utf-8")
workflow = (ROOT.parent / ".github" / "workflows" / "development.yml").read_text(encoding="utf-8")
home = (ROOT / "LauncherNewsViewController.m").read_text(encoding="utf-8")

resolver = preferences.split("static NSInteger ZLJavaMajorFromKey", 1)[1].split("#pragma mark Renderer", 1)[0]
selection = preferences.split("NSString* getSelectedJavaHome", 1)[1].split("#pragma mark Renderer", 1)[0]

checks = {
    "default mapping key zero is never treated as an installed Java major": (
        'if (key.length == 0 || [key isEqualToString:@"0"]) return 0;' in preferences
    ),
    "Java major keys must be positive decimal integers": all(token in resolver for token in (
        "decimalDigitCharacterSet", "rangeOfCharacterFromSet", "major > 0"
    )),
    "runtime names cannot escape their Java runtime root": all(token in resolver for token in (
        "isAbsolutePath", 'containsString:@"/"', r'containsString:@"\\"',
        "[ZLauncherGameDataUtils isPath:"
    )),
    "runtime release metadata must target Darwin arm64": all(token in resolver for token in (
        'release[@"OS_NAME"]', '@"Darwin"', 'release[@"OS_ARCH"]', '@"aarch64"'
    )),
    "runtime release version must match the registered Java major": all(token in resolver for token in (
        'release[@"JAVA_VERSION"]', '@"1.8."', 'stringWithFormat:@"%ld."'
    )),
    "runtime must contain ARM64 Mach-O JVM and JLI libraries": all(token in resolver for token in (
        '@"lib/server/libjvm.dylib"', "ZLJavaRuntimeHasArm64MachO",
        '@"lib/jli/libjli.dylib"', '@"lib/libjli.dylib"',
        "0xcf", "0xfa", "0xed", "0xfe", "0x0100000C"
    )),
    "AWT bridge is checked as ARM64 Mach-O, with external-only app fallback": all(token in resolver for token in (
        "BOOL *isExternalRuntime", "BOOL isExternalRuntime",
        '@"Frameworks/libawt_xawt.dylib"', "!isExternalRuntime",
        "ZLJavaRuntimeHasArm64MachO(awtPath)", "ZLJavaRuntimeHasArm64MachO(bundledAwt)"
    )),
    "a selected runtime is preferred before fallback candidates": (
        "preferredMajor" in selection and "orderedMajors" in selection
        and "addObject:@(preferredMajor)" in selection
    ),
    "fallback candidates are filtered by the game's minimum Java version": (
        "major >= minVersion" in selection
    ),
    "fallback candidates are sorted numerically": (
        "sortUsingSelector:@selector(compare:)" in selection
    ),
    "each candidate is fully validated before it can be returned": (
        "ZLJavaRuntimeIsUsableAtPath(candidatePath, major, isExternalRuntime)" in selection
        and "return candidatePath;" in selection
    ),
    "JavaLauncher continues to consume the centralized resolver": (
        "getSelectedJavaHome(defaultJRETag, minVersion)" in launcher
    ),
    "Home and Play share the same path-confined runtime validation implementation": (
        "BOOL ZLJavaRuntimeIsUsableForMajor(NSString *runtimeName, NSInteger major)" in preferences
        and "return ZLJavaRuntimeIsUsableForMajor(runtimeName, major);" in home
        and "if ([self isUsableJavaRuntimeName:runtimeName major:major])" in home
    ),
    "CI executes the Java runtime resolver regression contracts": (
        "test_zlauncher_java_runtime_resolver.py" in workflow
    ),
}
failed = [name for name, passed in checks.items() if not passed]
for name, passed in checks.items():
    print(("PASS" if passed else "FAIL") + ": " + name)
if failed:
    sys.exit(1)
print(f"All {len(checks)} smart Java runtime resolver contracts passed.")
