#!/usr/bin/env python3
"""Regression contracts for matched legacy and modern iOS LWJGL runtimes."""
from pathlib import Path
root = Path("Natives")
launcher = (root / "JavaLauncher.m").read_text(encoding="utf-8")
build = (root / "scripts/build_lwjgl34_ios.sh").read_text(encoding="utf-8")
workflow = Path(".github/workflows/development.yml").read_text(encoding="utf-8")
assert "ZLValidateBundledLWJGL343Runtime(BOOL requireSDL3)" in launcher
assert 'hasPrefix:@"fabric-loader-"] || [version hasPrefix:@"quilt-loader-"]' in launcher
assert 'pattern = @"^([0-9]+)\\\\.([0-9]+)(?:\\\\.([0-9]+))?"' in launcher
assert 'versionJSON[@"inheritsFrom"]' in launcher
assert '[version hasPrefix:@"neoforge-"]' in launcher
assert '[required isEqualToString:@"3.4.1"]' in launcher
assert "ZLValidateBundledLWJGL343Runtime(NO)" in launcher
assert "ZLValidateBundledLWJGL343Runtime(YES)" in launcher
assert "usesVersionedLWJGL" in launcher
assert "versionedFrameworksPath, frameworksPath" in launcher
assert "versionedLibrariesPath, librariesPath" in launcher
assert 'stringWithFormat:@"-Duser.dir=%@", effectiveGameDirectory' in launcher
assert '"glfwBridge": "zlauncher-ios"' in build
assert 'for key in ("lwjglVersion", "glfwBridge", "sdlVersion", "moltenVKVersion"):' in build
assert "org/lwjgl/glfw/GLFW.class" in build
assert "python3 Natives/scripts/test_zlauncher_lwjgl_runtime_policy.py" in workflow
print("All matched LWJGL runtime policy contracts passed.")
