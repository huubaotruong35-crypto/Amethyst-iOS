#!/usr/bin/env python3
"""Regression contracts for iOS renderer linking and local-account management."""
from pathlib import Path

build = Path("Natives/scripts/build_gl4es_ios.sh").read_text(encoding="utf-8")
account = Path("Natives/AccountListViewController.m").read_text(encoding="utf-8")
auth = Path("Natives/authenticator/BaseAuthenticator.m").read_text(encoding="utf-8")
local_auth = Path("Natives/authenticator/LocalAuthenticator.m").read_text(encoding="utf-8")
renderer_settings = Path("Natives/LauncherRendererSettingsViewController.m").read_text(encoding="utf-8")
mobileglues_patch = Path("Natives/scripts/patch_mobileglues_ios_config.py").read_text(encoding="utf-8")
java_launcher = Path("Natives/JavaLauncher.m").read_text(encoding="utf-8")
makefile = Path("Makefile").read_text(encoding="utf-8")
menu = Path("Natives/LauncherMenuViewController.m").read_text(encoding="utf-8")
navigation = Path("Natives/LauncherNavigationController.m").read_text(encoding="utf-8")
file_manager = Path("Natives/LauncherFileManagerViewController.m").read_text(encoding="utf-8")

# GL4ES directly references GLES entry points on iOS. The dynamic GL4ES
# library must link Apple's OpenGLES framework instead of leaving them unresolved.
assert '"-DCMAKE_SHARED_LINKER_FLAGS=-framework OpenGLES"' in build
assert 'grep -q "OpenGLES.framework/OpenGLES"' in build

# Existing authorized local profiles should be manageable without changing
# their entitlement/authentication semantics.
assert "tableView:(UITableView *)tableView accessoryButtonTappedForRowWithIndexPath:" in account
assert "renameLocalAccountAtIndexPath:" in account
assert "- (BOOL)isEditableLocalAccount:(NSDictionary *)account;" in account
assert "authenticator == nil" in account
assert "LocalAuthenticator isValidOfflineUsername:" in account
assert 'setPrefObject(@"internal.selected_account", newUsername)' in account
assert "commitEditingStyle:(UITableViewCellEditingStyle)editingStyle" in account

# Do not turn local mode into an entitlement/authentication bypass.
assert "hasPreviouslyAuthenticatedMicrosoftAccount" in account
assert "Microsoft account required" in account
assert "profileId" in local_auth

# A failed file move or a conflicting destination must not be silently ignored.
assert "fileExistsAtPath:newPath" in auth
assert "attributesOfItemAtPath:oldPath" in auth
assert "NSFileTypeSymbolicLink" in auth
assert "if (![NSFileManager.defaultManager moveItemAtPath:oldPath toPath:newPath error:&error])" in auth
assert "return NO;" in auth

# The iOS file manager must be reachable from the launcher and rooted in the
# selected profile's game directory, not an inaccessible orphan controller.
assert '#import "LauncherFileManagerViewController.h"' in navigation
assert '- (void)enterFileManager {' in navigation
assert 'selectedProfileGameDirectoryWithError:&error' in navigation
assert "initWithRootDirectory:gameDirectory" in navigation
assert "currentDirectory:gameDirectory" in navigation
assert 'title:localize(@"Files", nil)' in menu
assert "performSelector:@selector(enterFileManager)" in menu
assert 'UIDocumentPickerViewController' in file_manager
assert 'initForOpeningContentTypes:@[UTTypeItem] asCopy:YES' in file_manager
assert 'initForExportingURLs:' in file_manager

# Every MobileGlues desktop OpenGL compatibility level shown in the UI must
# reach the iOS config reader and be loaded from the selected profile at launch.
for version in (32, 33, 40, 41, 42, 43, 44, 45, 46):
    assert f'"value": @{version}' in renderer_settings
assert "customGLVersionInt == 32 || customGLVersionInt == 33" in mobileglues_patch
assert "customGLVersionInt >= 40 && customGLVersionInt <= 46" in mobileglues_patch
assert "Version(customGLVersionInt / 10, customGLVersionInt % 10, 0)" in mobileglues_patch
assert 'setenv("MG_DIR_PATH", mobileGluesDirectory.UTF8String, 1)' in java_launcher
assert "patch_mobileglues_ios_config.py" in makefile
assert "does not add GPU features" in renderer_settings


# Browsing, opening the launcher menu, and changing settings must not require
# JIT. JIT is checked only after the player starts a game.
assert 'getEntitlementValue(@"get-task-allow")' not in menu
assert menu.count("isJITEnabled(false)") == 1
assert 'BOOL ready = isJITEnabled(false);' in menu
assert '- (void)requestJITFromStatusTile {' in menu
assert '[contentNavigationController requestJITFromHome]' in menu
assert 'exit(-1);' not in menu
assert 'if (!isJITEnabled(false)) {' in java_launcher
assert 'localize(@"jit.required.title", nil)' in java_launcher
assert 'localize(@"jit.required.game_launch", nil)' in java_launcher

# Keep the human-facing product identity separate from the legacy app ID,
# while naming downloaded IPA/TIPA files after Z Launcher.
info_plist = Path("Natives/Info.plist").read_text(encoding="utf-8")
workflow = Path(".github/workflows/development.yml").read_text(encoding="utf-8")
assert '<key>CFBundleDisplayName</key>' in info_plist and '<string>Z Launcher</string>' in info_plist
assert '<key>CFBundleName</key>' in info_plist and '<string>ZLauncher</string>' in info_plist
assert '<string>org.angelauramc.amethyst</string>' in info_plist
assert '$(OUTPUTDIR)/ZLauncher-$(VERSION)-$(PLATFORM_NAME)$$IPA_SUFFIX' in makefile
assert 'ZLauncher-slimmed-$(VERSION)-$(PLATFORM_NAME)$$IPA_SUFFIX' in makefile
assert 'ZLauncher-$(VERSION)-$(PLATFORM_NAME)-trollstore.tipa' in makefile
# CI must publish only the runtime-complete Z Launcher package variants.
assert "Verify full runtime-complete build outputs" in workflow
assert "ZLauncher-*-ios.ipa" in workflow
assert "ZLauncher-*-ios-trollstore.tipa" in workflow
assert "SLIMMED=1" not in workflow
assert "export SLIMMED" not in workflow
assert "path: artifacts/ZLauncher-*-ios.ipa" in workflow
assert "path: artifacts/ZLauncher-*-ios-trollstore.tipa" in workflow

print("Renderer, account, JIT and branding contract checks passed")
