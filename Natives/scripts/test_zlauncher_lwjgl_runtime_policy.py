#!/usr/bin/env python3
"""Regression contracts for exact Java/native LWJGL runtime selection."""
from pathlib import Path

root = Path("Natives")
launcher = (root / "JavaLauncher.m").read_text(encoding="utf-8")
build341 = (root / "scripts/build_lwjgl341_ios.sh").read_text(encoding="utf-8")
build343 = (root / "scripts/build_lwjgl34_ios.sh").read_text(encoding="utf-8")
workflow = Path(".github/workflows/development.yml").read_text(encoding="utf-8")
makefile = Path("Makefile").read_text(encoding="utf-8")

assert "ZLValidateBundledLWJGLRuntime(NSString *runtimeSuffix, BOOL requireSDL3)" in launcher
assert 'ZLValidateBundledLWJGLRuntime(@"341", NO)' in launcher
assert 'ZLValidateBundledLWJGLRuntime(@"343", NO)' in launcher
assert 'ZLValidateBundledLWJGLRuntime(@"343", YES)' in launcher
assert '[required isEqualToString:@"3.4.1"]' in launcher
assert '[required isEqualToString:@"3.4.3"]' in launcher
assert "Frameworks341" in launcher and "libs341" in launcher
assert "Frameworks343" in launcher and "libs343" in launcher
assert "Frameworks343/libSDL3.dylib" in launcher
renderer_settings = (root / "LauncherRendererSettingsViewController.m").read_text(encoding="utf-8")
game_data_header = (root / "ZLauncherGameDataUtils.h").read_text(encoding="utf-8")
game_data_utils = (root / "ZLauncherGameDataUtils.m").read_text(encoding="utf-8")
assert "LWJGL 3.4.1 Java/native pair with the iOS GLFW bridge" in renderer_settings
assert "26.2 GLFW path uses the matched LWJGL 3.4.1 compatibility runtime" in renderer_settings
assert "ZLRendererBaseGameVersionIdentifier" in renderer_settings
assert "[ZLauncherGameDataUtils baseGameVersionIdentifierForVersion:versionID" in renderer_settings
assert "baseGameVersionIdentifierForVersion:(NSString *)versionIdentifier" in game_data_header
base_version_start = game_data_utils.index("+ (NSString *)baseGameVersionIdentifierForVersion:")
base_version_end = game_data_utils.index("+ (NSString *)mobileGluesConfigurationDirectoryForProfile:", base_version_start)
base_version_resolver = game_data_utils[base_version_start:base_version_end]
assert 'json[@"inheritsFrom"]' in base_version_resolver
assert "S_ISREG(jsonInfo.st_mode)" in base_version_resolver
assert "S_ISLNK(jsonInfo.st_mode)" in base_version_resolver
assert "ZLParseRendererVersionID(self.activeVersionID, selectedProfile" in renderer_settings
assert "ZLParseRendererVersionID(self.activeVersionID, profile" in renderer_settings

assert 'LWJGL_VERSION="3.4.1"' in build341
assert 'LIBFFI_VERSION="3.8.3"' in build341
assert "-DLWJGL_arm64" in build341
for method in ("glfwPlatformSupported", "glfwGetMonitorName", "glfwSetPreeditCallback", "glfwGetInputMode"):
    assert method in build341
assert '"lwjglVersion": "$LWJGL_VERSION"' in build341
assert "Frameworks341/liblwjgl.dylib" in build341
assert "libs341/lwjgl.jar" in build341
assert "ffi_get_closure_size" in build341
assert "nm -gU" in build341
assert "SPIRV_CROSS_COMMIT" in build341
assert "CMAKE_OSX_DEPLOYMENT_TARGET=14.0" in build341
assert "libspirv-cross.dylib" in build341
assert "_spvc_context_create" in build341
assert "_spvc_context_destroy" in build341
assert 'lwjgl343/Frameworks343/libspirv-cross.dylib' not in makefile

assert 'LWJGL_VERSION="3.4.3"' in build343
assert "Frameworks343" in build343 and "libs343" in build343
assert '"glfwBridge": "zlauncher-ios"' in build343
assert "sdlVersion" in build343 and "moltenVKVersion" in build343
assert "build_lwjgl341_ios.sh" in makefile and "build_lwjgl34_ios.sh" in makefile
assert "lwjgl341/Frameworks341" in makefile and "lwjgl343/Frameworks343" in makefile
assert 'lwjgl343/Frameworks343/libspirv-cross.dylib' not in makefile
assert 'cp "$SPIRV_CROSS_LIBRARY" "$OUTPUT/Frameworks341/libspirv-cross.dylib"' in build341
assert "CMAKE_OSX_DEPLOYMENT_TARGET=14.0" in build341
assert "bash -n Natives/scripts/build_lwjgl341_ios.sh" in workflow
assert "bash -n Natives/scripts/build_lwjgl34_ios.sh" in workflow
assert "python3 Natives/scripts/test_zlauncher_lwjgl_runtime_policy.py" in workflow
print("Exact LWJGL 3.4.1/3.4.3 runtime contracts passed.")
