#!/usr/bin/env python3
"""Source-contract regression tests for Z Launcher features with iOS boundaries.

These tests intentionally inspect the Objective-C integration points that cannot
be exercised by the Linux/macOS-independent C policy test. They are not a
substitute for an Xcode build or on-device testing.
"""
from pathlib import Path
import plistlib
import sys

ROOT = Path(__file__).resolve().parents[2]


def read(relative_path: str) -> str:
    path = ROOT / relative_path
    if not path.is_file():
        raise AssertionError(f"Missing required source file: {relative_path}")
    return path.read_text(encoding="utf-8")


def method_body(source: str, signature: str) -> str:
    start = source.find(signature)
    if start < 0:
        raise AssertionError(f"Missing method: {signature}")
    opening = source.find("{", start)
    if opening < 0:
        raise AssertionError(f"Missing method body: {signature}")
    depth = 0
    for index in range(opening, len(source)):
        if source[index] == "{":
            depth += 1
        elif source[index] == "}":
            depth -= 1
            if depth == 0:
                return source[start:index + 1]
    raise AssertionError(f"Unbalanced Objective-C method body: {signature}")


def check(name: str, assertions) -> None:
    failures = []
    for description, condition in assertions:
        if not condition:
            failures.append(description)
    if failures:
        print(f"FAIL: {name}")
        for failure in failures:
            print(f"  - {failure}")
        raise AssertionError(name)
    print(f"PASS: {name}")


def main() -> int:
    accounts = read("Natives/AccountListViewController.m")
    local_auth = read("Natives/authenticator/LocalAuthenticator.m")
    file_manager = read("Natives/LauncherFileManagerViewController.m")
    renderer = read("Natives/LauncherRendererSettingsViewController.m")
    mobileglues_patch = read("Natives/scripts/patch_mobileglues_ios_config.py")
    app_main = read("Natives/main.m")
    info_plist = plistlib.loads((ROOT / "Natives/Info.plist").read_bytes())

    local_flow = method_body(accounts, "- (void)actionLoginLocal:")
    login_body = method_body(local_auth, "- (void)loginWithCallback:")
    add_menu = method_body(file_manager, "- (void)showAddMenu:")

    check("offline account creation does not require Microsoft sign-in", [
        ("local login must not require a previously authenticated Microsoft account",
         "hasPreviouslyAuthenticatedMicrosoftAccount" not in local_flow),
        ("local login must not show a Microsoft-account-required gate",
         "Microsoft account required" not in local_flow),
        ("local username validation remains enforced",
         "isValidOfflineUsername" in local_flow),
        ("offline status is explained to users",
         "offline" in local_flow.lower()),
    ])

    check("offline accounts can be safely renamed without overwriting accounts", [
        ("LocalAuthenticator exposes a saved-account rename operation",
         "+ (BOOL)renameSavedAccount:" in local_auth),
        ("rename validates the new offline username",
         "isValidOfflineUsername" in local_auth[local_auth.find("+ (BOOL)renameSavedAccount:"):]),
        ("rename refuses to overwrite an existing account file, including a symlink",
         "lstat(newPath.fileSystemRepresentation" in local_auth[local_auth.find("+ (BOOL)renameSavedAccount:"):]),
        ("account list exposes a local-account edit action",
         "accessoryButtonTappedForRowWithIndexPath" in accounts),
        ("renaming keeps the in-memory selected authenticator in sync",
         "BaseAuthenticator.current" in accounts),
    ])

    check("offline account creation refuses duplicate account filenames", [
        ("new local account checks for an existing account file, including a symlink",
         "ZLPathExistsIncludingSymlinks(accountPath)" in login_body),
        ("duplicate accounts return an explicit error",
         "already exists" in login_body.lower()),
    ])

    check("iPhone file manager can create a text file directly", [
        ("Manage files menu exposes New text file",
         "New text file" in add_menu),
        ("New text file has a dedicated creation flow",
         "- (void)promptForNewTextFile" in file_manager),
        ("creation validates the destination inside the installation",
         "isSafeManagedPath" in file_manager[file_manager.find("- (void)promptForNewTextFile"):]),
        ("creation rejects symbolic-link destinations",
         "isSymbolicLinkAtPath:path" in file_manager[file_manager.find("- (void)promptForNewTextFile"):]),
        ("creation opens a usable UTF-8 text editor",
         "openTextEditorAtPath" in file_manager[file_manager.find("- (void)promptForNewTextFile"):]),
    ])

    check("the app's game documents stay visible in iOS Files", [
        ("iOS file sharing remains enabled",
         "<key>UIFileSharingEnabled</key>\\n\\t<true/>" in info_plist),
        ("documents can be opened in place from Files",
         "<key>LSSupportsOpeningDocumentsInPlace</key>\\n\\t<true/>" in info_plist),
        ("the home directory error state is initialized before fallback checks",
         "NSError *homeError = nil;" in app_main),
    ])

    check("existing Files integration stays available and installation-scoped", [
        ("import uses the iOS document picker",
         "UIDocumentPickerViewController" in file_manager),
        ("import copies user-selected files",
         "copyItemAtURL" in file_manager),
        ("export remains available",
         "initForExportingURLs" in file_manager),
        ("rename remains available",
         "- (void)renameEntry:" in file_manager),
        ("delete remains available with confirmation",
         "- (void)confirmDeleteEntry:" in file_manager),
        ("managed paths remain guarded",
         "isSafeManagedPath" in file_manager),
        ("symbolic links remain detected",
         "isSymbolicLinkAtPath" in file_manager),
    ])

    supported_versions = {32, 33, *range(40, 47)}
    # Keep the test explicit: only canonical values 3.2, 3.3, 4.0-4.6.
    renderer_controller = renderer[renderer.find("@implementation LauncherRendererSettingsViewController"):]
    renderer_body = method_body(renderer_controller, "- (void)viewDidLoad")
    values_present = {
        int(value)
        for value in ["32", "33", "40", "41", "42", "43", "44", "45", "46"]
        if f'@"value": @{value}' in renderer_body
    }
    check("OpenGL target selector exposes the complete canonical range honestly", [
        ("OpenGL selector contains 3.2, 3.3 and 4.0 through 4.6",
         values_present == supported_versions),
        ("settings warn that a reported version cannot add GPU features",
         "does not add GPU features" in renderer_body),
        ("driver default is described as MobileGlues' compiled 4.0 default",
         "Driver default (MobileGlues 4.0)" in renderer_body),
        ("iOS MobileGlues bridge accepts only supported canonical values",
         "customGLVersionInt == 0 || customGLVersionInt == 32 || customGLVersionInt == 33" in mobileglues_patch
         and "customGLVersionInt >= 40 && customGLVersionInt <= 46" in mobileglues_patch),
    ])

    check("MobileGlues defaults match Zalith's upstream configuration", [
        ("GLSL cache defaults to 32 MiB",
         '"key": @"maxGlslCacheSize", @"title": @"Shader cache limit", @"type": @"slider",\n                    @"default": @32' in renderer_body),
        ("Direct State Access is disabled by default",
         '"key": @"enableExtDirectStateAccess", @"title": @"Direct State Access extension", @"type": @"switch",\n                    @"default": @NO' in renderer_body),
        ("Timer-query extension is enabled by default",
         '"key": @"enableExtTimerQuery", @"title": @"Timer-query extension", @"type": @"switch",\n                    @"default": @YES' in renderer_body),
        ("native bridge preserves the upstream timer-query default when unset",
         "global_settings.ext_timer_query = timerQuery < 0 ? true : timerQuery > 0;" in mobileglues_patch),
        ("native bridge preserves the upstream disabled DSA default when unset",
         "global_settings.ext_direct_state_access = directStateAccess > 0;" in mobileglues_patch),
        ("native bridge uses the upstream 32 MiB cache default",
         "if (cacheSizeMiB < 0) cacheSizeMiB = 32;" in mobileglues_patch),
    ])

    print("Z Launcher feature contract tests passed.")
    return 0


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except AssertionError as error:
        print(f"Feature contract test failed: {error}", file=sys.stderr)
        raise SystemExit(1)
