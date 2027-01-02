#!/usr/bin/env python3
"""Regression contracts for CurseForge catalog, Java runtime selection and Z identity."""
from pathlib import Path

root = Path("Natives")
profile = (root / "LauncherProfileEditorViewController.m").read_text(encoding="utf-8")
runtime = (root / "LauncherPrefManageJREViewController.m").read_text(encoding="utf-8")
curse_api = (root / "installer/modpack/CurseForgeAPI.m").read_text(encoding="utf-8")
curse_header = (root / "installer/modpack/CurseForgeAPI.h").read_text(encoding="utf-8")
library = (root / "LauncherContentLibraryViewController.m").read_text(encoding="utf-8")
modpack_browser = (root / "installer/ModpackInstallViewController.m").read_text(encoding="utf-8")
readme = (root.parent / "README.md").read_text(encoding="utf-8")
modrinth_api = (root / "installer/modpack/ModrinthAPI.m").read_text(encoding="utf-8")
modrinth_header = (root / "installer/modpack/ModrinthAPI.h").read_text(encoding="utf-8")
detail_ui = (root / "LauncherModrinthProjectViewController.m").read_text(encoding="utf-8")
home = (root / "LauncherNewsViewController.m").read_text(encoding="utf-8")
preferences = (root / "LauncherPreferences.m").read_text(encoding="utf-8")
cmake = (root / "CMakeLists.txt").read_text(encoding="utf-8")
download_manager = (root / "ZLauncherBackgroundDownloadManager.m").read_text(encoding="utf-8")
download_manager_header = (root / "ZLauncherBackgroundDownloadManager.h").read_text(encoding="utf-8")
workflow = (root.parent / ".github/workflows/development.yml").read_text(encoding="utf-8")
forge_installer = (root / "installer/ForgeInstallViewController.m").read_text(encoding="utf-8")

# Java picker: stable default entry, numerically sorted installed runtimes,
# and imported runtimes are registered so Java 25 is selectable after install.
assert 'NSMutableArray<NSString *> *javaList = [NSMutableArray arrayWithObject:@"(default)"]' in profile
assert "sortedJavaKeys" in profile
assert 'javaList[0] = @"(default)"' not in profile
assert "self.selectedRuntimes[majorVer.stringValue]" in runtime
assert "return [@(right.integerValue) compare:@(left.integerValue)];" in profile
assert "Java 8, 17, 21 and 25 packages" in runtime

# CurseForge uses the official API and stores the user-supplied key in Keychain,
# never in defaults, source code or logs.
assert "+ (BOOL)saveAPIKey:" in curse_header
assert "SecItemCopyMatching" in curse_api
assert "SecItemUpdate" in curse_api
assert "SecItemAdd" in curse_api
assert "SecItemDelete" in curse_api
assert 'if (apiKey.length == 0)' in curse_api
assert 'setValue:apiKey forHTTPHeaderField:@"x-api-key"' in curse_api
assert 'https://api.curseforge.com/v1' in curse_api
assert 'getEndpoint:@"mods/search"' in curse_api
assert 'sortMode isEqualToString:@"downloads"] ? 6' in curse_api
assert 'sortMode isEqualToString:@"updated"] ? 3' in curse_api
assert 'sortMode isEqualToString:@"newest"] ? 11' in curse_api
assert 'sortMode isEqualToString:@"rating"] ? 12' in curse_api
assert curse_api.count("- (NSMutableArray *)searchModWithFilters:") == 1
assert 'getEndpoint:@"categories"' in curse_api
assert 'params[@"categoryId"] = @(categoryID)' in curse_api
assert 'params[@"modLoaderType"] = loaderType' in curse_api
assert "NSString *minecraftVersion = [safeFilters[@\"mcVersion\"] isKindOfClass:NSString.class]" in curse_api
assert "NSString *loaderName = [safeFilters[@\"loader\"] isKindOfClass:NSString.class]" in curse_api
assert 'loaderType != nil && minecraftVersion.length > 0' in curse_api
assert 'filters[@"mcVersion"].length' not in curse_api
assert 'filters[@"loader"].length' not in curse_api
assert 'searchFilters[@"mcVersion"].length' not in curse_api
assert 'self.lastSearchFilters[@"mcVersion"].length' not in curse_api
assert 'NSDictionary *searchFilters = [item[@"zlauncher.searchFilters"] isKindOfClass:NSDictionary.class]' in curse_api
assert '(self.lastSearchFilters ?: @{})' in curse_api
assert 'mods/%@/files' in curse_api
assert "downloadURLForModID" in curse_api
assert "loadCompatibleFileForModID" in curse_api
assert "preferredFileID:(NSNumber *)preferredFileID" in curse_api
assert "dependencyFileID" in library
assert "preferredFileID:dependencyFileID" in library
assert "normalizedFileFromResponse" in curse_api
assert 'hashes[@"sha1"]' in curse_api
assert "requiredDependencies" in curse_api
assert "dependencyFileID = [dependency[@\"fileId\"] isKindOfClass:NSNumber.class]" in curse_api
assert 'requiredDependency[@"fileId"] = dependencyFileID' in curse_api
assert "relationType" in curse_api
assert "NSUserDefaults" not in curse_api
assert "NSLog" not in curse_api

# Catalog provider selection is real, key setup is explicit, and installs use
# the existing HTTPS/checksum/path-safe download pipeline.
assert '@[@"Modrinth", @"CurseForge"]' in library
assert "changeCatalogProvider:" in library
assert "ZLauncherFavoriteCurseForgeProjects" in library
assert "loadCompatibleFileForModID:modID" in library
assert "confirmInstallCurseForgeFile:file project:curseProject" in library
assert 'BOOL favorited = [self isFavoriteProjectID:item[@"id"]];' in library
assert "categoryFilterButton" in library
assert "openCategoryFilter:" in library
assert "ZLModCategoryPickerViewController" in library
assert "Search categories" in library
assert "categoryCache" in library
assert 'filters[@"category"] = self.categoryFilterValue' in library
assert "ZLModCatalogCell" in library
assert "[self presentProjectDetails:item]" in library
assert "isCurseForge" in detail_ui
assert "openProjectWebsite:" in detail_ui
assert "loadCategoriesForProjectType:" in modrinth_header
assert 'getEndpoint:@"tag/category"' in modrinth_api
assert 'categories:%@' in modrinth_api
assert modrinth_api.count("- (NSMutableArray *)searchModWithFilters:") == 1
assert "promptForCurseForgeAPIKey" in library
assert "apiKeyButtonItem" in library
assert "headers:requestHeaders" in library
assert 'requestHeaders = @{@"x-api-key": apiKey}' in library
assert '@"apiSource": @2' in library
assert "headers:(NSDictionary<NSString *, NSString *> *)headers" in download_manager_header
assert '[request setValue:safeHeaders[name] forHTTPHeaderField:name]' in download_manager
assert 'taskDescription = @{@"identifier":identifier, @"metadata":metadata}' in download_manager
assert "CurseForge requires a Minecraft version together with a loader filter." in library
assert "loadDetailsOfMod:item" in library
assert "CurseForgeAPI *detailAPI = [CurseForgeAPI new]" in library
assert '@"zlauncher.searchFilters"' in library
assert "appendCurseForgeFileToInstallPlan" in library
assert "loadCompatibleFileForModID:dependencyModID" in library
assert "CurseForgeAPI *resolver = [CurseForgeAPI new]" in library
assert "zlauncher.pending-mod-install" in library
assert "zlauncher.pending-modrinth-install" in library
assert "setEnabled:!self.showingCurseForge forSegmentAtIndex:" in library
assert "isResolvingDependencyPlan" in library
assert "!self.isResolvingDependencyPlan && self.activeDownloadTask == nil" in library
assert "confirmInstallCurseForgeFile" in library
assert 'project[@"apiSource"] integerValue] == 2' in library
assert "ZLauncherContentPathContainsSymlink" in library
assert "beginDownloadFile:file toPath:targetPath" in library
assert "CurseForge browsing currently supports Minecraft mods." in library
assert 'Favorite %@ projects' in library and 'self.showingCurseForge ? @"CurseForge" : @"Modrinth"' in library
assert "CurseForge integration is still pending" not in home

# Missing project artwork gets a type-specific fallback; stale reused cell art
# is cleared before any validated HTTPS image URL is loaded.
assert "puzzlepiece.extension.fill" in library
assert "_imageView.image = placeholder" in library
assert library.count("@interface LauncherContentLibraryViewController ()") == 1
assert library.count("- (void)openGameVersionFilter:(id)sender {") == 1
assert "imageURL.scheme.lowercaseString" in library
assert "ZLThemeAccentColor()" in home
assert "javaRuntimeStatusLabel" in home
assert "Installed: %@" in home

# Renderer names remain capability-gated by actual bundled iOS binaries.
assert "ZLRendererIsSelectableOnIOS" in preferences
assert "fileExistsAtPath:libraryPath" in preferences
assert 'if ([rendererKey isEqualToString:@ RENDERER_NAME_VK_ZINK]) return NO;' in preferences
assert '"-framework Security"' in cmake
assert "python3 Natives/scripts/test_zlauncher_catalog_runtime_contract.py" in workflow

assert "cancel-in-progress: false" in workflow

# Catalog provider state is captured on the main thread before worker dispatch.
search_method = library.split("- (void)loadSearchResultsWithPreviousPage:(BOOL)previousPage {", 1)[1].split("\n- (", 1)[0]
assert search_method.count("self.showingCurseForge") == 1
assert "BOOL useCurseForge = self.showingCurseForge;" in search_method
assert "ModpackAPI *activeAPI = useCurseForge ? (ModpackAPI *)self.curseforge : (ModpackAPI *)self.modrinth;" in search_method
assert "activeAPI.reachedLastPage" in search_method
assert "NSMutableArray *loaded = [activeAPI searchModWithFilters:" in search_method

# The dedicated modpack browser owns its provider instance for its search and
# version workflow; test its own entry point rather than confusing it with
# the library's mods catalogue.
modpack_search_method = modpack_browser.split("- (void)loadSearchResultsWithPrevList:(BOOL)previousPage {", 1)[1].split("\n- (", 1)[0]
assert "BOOL useCurseForge = self.showingCurseForge;" in modpack_search_method
assert "ModpackAPI *api = useCurseForge ? (ModpackAPI *)[CurseForgeAPI new] : (ModpackAPI *)[ModrinthAPI new];" in modpack_search_method
assert "NSMutableArray *loaded = [api searchModWithFilters:filterSnapshot previousPageResult:previousResults];" in modpack_search_method
assert "self.activeAPI = api;" in modpack_search_method

# User-facing docs must match the actual iOS capabilities and known limitations.
assert "CurseForge mods/modpacks" in readme and "CurseForge supports Minecraft mods and modpacks" in readme
assert "stored in iOS Keychain" in readme
assert "Fabric/Quilt installer and Forge/NeoForge installer" in readme
assert "renderer-backed FPS number/chart" in readme
assert "SDL3/Vulkan" in readme and "FPS --" in readme
assert "Full Forge and NeoForge installation automation." not in readme
assert "CurseForge API integration." not in readme
assert '@[@"Forge", @"NeoForge"]' in forge_installer
assert "enterModInstallerWithPath:outPath" in forge_installer

print("All Z Launcher catalog, Java runtime and renderer identity contracts passed.")
