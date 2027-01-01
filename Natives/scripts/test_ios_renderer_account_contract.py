#!/usr/bin/env python3
"""Regression contracts for iOS renderer linking and local-account management."""
from pathlib import Path

build = Path("Natives/scripts/build_gl4es_ios.sh").read_text(encoding="utf-8")
account = Path("Natives/AccountListViewController.m").read_text(encoding="utf-8")
auth = Path("Natives/authenticator/BaseAuthenticator.m").read_text(encoding="utf-8")
local_auth = Path("Natives/authenticator/LocalAuthenticator.m").read_text(encoding="utf-8")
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
assert "LocalAuthenticator isValidOfflineUsername:" in account
assert 'setPrefObject(@"internal.selected_account", newUsername)' in account
assert "tableView:commitEditingStyle:" in account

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
assert 'initWithRootDirectory:gameDirectory currentDirectory:gameDirectory' in navigation
assert 'title:@"Files"' in menu
assert 'selector:@selector(enterFileManager)' in menu
assert 'UIDocumentPickerViewController' in file_manager
assert 'initForOpeningContentTypes:@[UTTypeItem] asCopy:YES' in file_manager
assert 'initForExportingURLs:' in file_manager

print("Renderer-linking and account-management contract checks passed")
