#!/usr/bin/env python3
"""Source contracts for the high-confidence Z Launcher upgrade batch."""
from pathlib import Path
import sys

ROOT = Path(__file__).resolve().parents[1]
resource_utils = (ROOT / "MinecraftResourceUtils.m").read_text(encoding="utf-8")
java_launcher = (ROOT / "JavaLauncher.m").read_text(encoding="utf-8")
resource_header = (ROOT / "MinecraftResourceUtils.h").read_text(encoding="utf-8")
download_header = (ROOT / "MinecraftResourceDownloadTask.h").read_text(encoding="utf-8")
download_task = (ROOT / "MinecraftResourceDownloadTask.m").read_text(encoding="utf-8")
profiles = (ROOT / "LauncherProfilesViewController.m").read_text(encoding="utf-8")
modpack_utils = (ROOT / "installer" / "modpack" / "ModpackUtils.m").read_text(encoding="utf-8")
modpack_header = (ROOT / "installer" / "modpack" / "ModpackUtils.h").read_text(encoding="utf-8")
modrinth = (ROOT / "installer" / "modpack" / "ModrinthAPI.m").read_text(encoding="utf-8")
diagnostics = (ROOT / "LauncherDiagnosticsViewController.m").read_text(encoding="utf-8")
home = (ROOT / "LauncherNewsViewController.m").read_text(encoding="utf-8")
curseforge_api = (ROOT / "installer" / "modpack" / "CurseForgeAPI.m").read_text(encoding="utf-8")
option_header = (ROOT / "MinecraftOptionUtils.h").read_text(encoding="utf-8")
option_utils = (ROOT / "MinecraftOptionUtils.m").read_text(encoding="utf-8")
profile_header = (ROOT / "PLProfiles.h").read_text(encoding="utf-8")
surface = (ROOT / "SurfaceViewController.m").read_text(encoding="utf-8")
theme = (ROOT / "ZLauncherTheme.m").read_text(encoding="utf-8")
navigation = (ROOT / "LauncherNavigationController.m").read_text(encoding="utf-8")
controls = (ROOT / "CustomControlsViewController.m").read_text(encoding="utf-8")
clipboard_header = (ROOT / "ios_uikit_bridge.h").read_text(encoding="utf-8")
clipboard_bridge = (ROOT / "ios_uikit_bridge.m").read_text(encoding="utf-8")
clipboard_callback = (ROOT.parent / "JavaApp/src/lwjgl/org/lwjgl/glfw/CallbackBridge.java").read_text(encoding="utf-8")
clipboard_glfw = (ROOT.parent / "JavaApp/src/lwjgl/org/lwjgl/glfw/GLFW.java").read_text(encoding="utf-8")

checks = {
    "download callback overload is declared in the task interface": "createDownloadTask:(NSString *)url size:(NSUInteger)size sha:(NSString *)sha altName:(NSString *)altName toPath:(NSString *)path success:(void (^)(void))success" in download_header,
    "Minecraft download task imports AFNetworking with a complete quoted header": '#import "AFNetworking.h"' in download_task.splitlines(),
    "library and asset paths use symlink-aware canonical containment": "return [ZLauncherGameDataUtils isPath:path insideDirectory:directory];" in download_task,
    "download error handling tolerates an unset completion callback": "if (self.handleError) self.handleError();" in download_task,
    "loader metadata exposes a game-directory-aware transformer": "tweakVersionJson:(NSMutableDictionary *)json gameDirectory:(NSString *)gameDirectory" in resource_header,
    "loader JVM library directory uses the requested installation": 'stringWithFormat:@"%@/libraries", gameDirectory ?: @""' in resource_utils,
    "normal version downloads pass their installation directory to metadata processing": "tweakVersionJson:self.metadata gameDirectory:gameDirectory" in download_task,
    "raw ZIP extractor is exposed as an explicit archive operation": "extractGameContentsToPath" in modpack_header and "extractGameContentsToPath" in modpack_utils,
    "raw ZIP extraction allowlists game content roots": all(token in modpack_utils for token in ('@"mods"', '@"config"', '@"resourcepacks"', '@"shaderpacks"', '@"defaultconfigs"')),
    "raw ZIP extraction blocks links, duplicate paths, and oversized archives": all(token in modpack_utils for token in ("S_IFLNK", "Duplicate ZIP path", "maximumTotalBytes", "maximumFileBytes")),
    "raw ZIP rejects archives with no supported game content": "plan.count == 0" in modpack_utils and "no supported game content" in modpack_utils,
    "raw ZIP import uses the active installation's selected Minecraft version": 'selectedProfile[@"lastVersionId"]' in modrinth and "internal.latest_version.release" in modrinth,
    "raw ZIP import copies the version metadata inheritance chain": "ZLCopyRawPackVersionMetadata" in modrinth and "inheritsFrom" in modrinth,
    "raw ZIP import creates and selects a separate profile": all(token in modrinth for token in ("relativeGameDir", "PLProfiles.current.profiles[profileName]", "selectedProfileName = profileName")),
    "raw ZIP import routes CurseForge exports to the dedicated official manifest parser": all(token in modrinth for token in (
        'entry.filename isEqualToString:@"manifest.json"',
        "CurseForgeAPI *curseForge = [CurseForgeAPI new]",
        '[curseForge downloader:downloader submitDownloadTasksFromPackage:packagePath toPath:destPath]',
    )),
    "raw ZIP import removes the temporary archive after success": "removeItemAtPath:packagePath error:nil" in modrinth,
    "Crash Detective analyzes a bounded tail of the latest log": all(token in diagnostics for token in ("maximumReadBytes", "seekToFileOffset", "analyzeLatestLog")),
    "Crash Detective covers Java, dependency, mod, graphics, and native crash markers": all(token in diagnostics for token in ("unsupportedclassversionerror", "noclassdeffounderror", "mixinapplyerror", "glfwerror", "exc_bad_access")),
    "Crash Detective labels results as possible causes, not certainty": "possible causes inferred from log text" in diagnostics,
    "home screen has a modern gradient Play-first hero": all(token in home for token in ("heroGradientLayer", "Your next world starts here.", "gamecontroller.fill")),
    "home screen groups core gameplay shortcuts into one compact row": all(token in home for token in ("worldTools", 'buttonWithTitle:@"Worlds"', 'buttonWithTitle:@"Files"', 'buttonWithTitle:@"Servers"')),
    "new isolated installation accurately describes per-profile game data": "version metadata, libraries, and assets" in profiles and "Downloads are stored separately for this installation." in profiles,
    "CurseForge search item initializer is not duplicated": curseforge_api.count("NSMutableDictionary *item = [@{") == 1,
    "MinecraftOptionUtils implements its declared path-loading API": (
        "- (void)loadFromPath:(NSString *)optionsPath {" in option_utils
        and "- (void)loadFromPath:(NSString *)optionsPath;" in option_header
    ),
    "Minecraft window dimensions are serialized as strings": (
        '[options setKey:@"overrideWidth" value:[@(windowWidth) stringValue]];' in option_utils
        and '[options setKey:@"overrideHeight" value:[@(windowHeight) stringValue]];' in option_utils
    ),
    "options.txt lines remain mutable and failed saves preserve the edit buffer": (
        "newlineCharacterSet]] mutableCopy];" in option_utils
        and "if (!success) {\n        NSLog(@\"Could not save options.txt: %@\", error);\n        return;\n    }\n\n    self.lineList = nil;" in option_utils
    ),
    "profile document type supports both selected-profile string and profile map": (
        "NSMutableDictionary<NSString *, id> *profileDict;" in profile_header
    ),
    "backup-name formatting passes a real unichar": (
        "unichar safeCharacter =" in surface and 'appendFormat:@"%C", safeCharacter' in surface
    ),
    "toolbar scroll-edge appearance is guarded for iOS 15": (
        "if (@available(iOS 15.0, *))" in theme
        and "toolbar.scrollEdgeAppearance = toolbar;" in theme
    ),
    "progress dismissal uses the current UIKit API": (
        "dismissViewControllerAnimated:NO completion:nil" in navigation
        and "dismissModalViewControllerAnimated" not in navigation
    ),
    "control layout import/export uses Uniform Type Identifiers pickers": (
        "UTTypeJSON" in controls
        and "initForOpeningContentTypes:" in controls
        and "initForExportingURLs:" in controls
        and "initWithDocumentTypes:" not in controls
        and "initWithURL:" not in controls
    ),
    "JNI clipboard declaration matches the Java byte-array API": (
        "jbyteArray copySrc" in clipboard_header
        and "native String nativeClipboard(int action, byte[] copy)" in clipboard_callback
    ),
    "clipboard copy reads exactly the Java byte-array length and validates UTF-8": all(token in clipboard_bridge for token in (
        "GetArrayLength(env, bytes)", "GetByteArrayRegion(env, bytes, 0, length",
        "initWithData:data encoding:NSUTF8StringEncoding",
    )),
    "clipboard paste converts NSString UTF-16 through JNI NewString": all(token in clipboard_bridge for token in (
        "getCharacters:(unichar *)characters.mutableBytes", "NewString(env, source, (jsize)length)",
    )) and "NewStringUTF(env" not in clipboard_bridge,
    "clipboard never treats a Java byte array as a null-terminated C string": (
        "GetByteArrayElements(env, copySrc" not in clipboard_bridge
        and "@(copySrcC)" not in clipboard_bridge
    ),
    "GLFW sends the exact remaining UTF-8 buffer to the native byte-array API": (
        "new byte[string.remaining()]" in clipboard_glfw
        and "nativeClipboard(CallbackBridge.CLIPBOARD_COPY, arr)" in clipboard_glfw
    ),
    "JVM argv reserves space for launcher-owned arguments": all(token in java_launcher for token in (
        "margvCapacity = sizeof(margv) / sizeof(margv[0])",
        "margvTailReserve = 32",
        "margvCustomLimit = margvCapacity - margvTailReserve",
    )),
    "manifest JVM arguments are counted and bounded before writing": all(token in java_launcher for token in (
        "manifestArgCount > margvCustomLimit - currentArgCount",
        "This installation contains too many JVM arguments",
    )),
    "custom JVM flags check capacity before appending": (
        "static BOOL init_loadCustomJvmFlags" in java_launcher
        and "if ((size_t)(*argc + 1) >= argLimit)" in java_launcher
        and java_launcher.index("if ((size_t)(*argc + 1) >= argLimit)")
            < java_launcher.index("argv[++*argc]")
    ),
    "custom JVM UTF-8 pointers remain alive until JLI launch": all(token in java_launcher for token in (
        "NSMutableArray<NSString *> *retainedCustomJvmArguments",
        "retainedArguments.lastObject.UTF8String",
        "if (!init_loadCustomJvmFlags(&margc, margv, margvCustomLimit, retainedCustomJvmArguments))",
    )),
}
failed = [name for name, passed in checks.items() if not passed]
for name, passed in checks.items():
    print(("PASS" if passed else "FAIL") + ": " + name)
if failed:
    sys.exit(1)
print(f"All {len(checks)} Z Launcher feature-integrity contracts passed.")
