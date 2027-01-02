#!/usr/bin/env python3
"""Regression contracts for per-Minecraft-version data isolation."""
from pathlib import Path
root = Path("Natives")
game_data_h = (root / "ZLauncherGameDataUtils.h").read_text(encoding="utf-8")
game_data = (root / "ZLauncherGameDataUtils.m").read_text(encoding="utf-8")
launcher = (root / "JavaLauncher.m").read_text(encoding="utf-8")
profile_ui = (root / "LauncherProfileEditorViewController.m").read_text(encoding="utf-8")
profiles = (root / "PLProfiles.m").read_text(encoding="utf-8")
content = (root / "LauncherContentLibraryViewController.m").read_text(encoding="utf-8")
worlds = (root / "LauncherWorldManagerViewController.m").read_text(encoding="utf-8")
renderer = (root / "LauncherRendererSettingsViewController.m").read_text(encoding="utf-8")
tools = (Path("JavaApp") / "src/launcher/net/kdt/pojavlaunch/Tools.java").read_text(encoding="utf-8")
assert "versionIdentifier:(NSString *)versionIdentifier" in game_data_h
assert "versionIsolation" in game_data and "versionIsolationSourceVersion" in game_data
assert "ZLValidateVersionDataTreeAtPath" in game_data and "S_ISLNK" in game_data
assert '"saves", @"mods", @"config", @"resourcepacks", @"shaderpacks"' in game_data
assert '@"version-data"' in game_data and ".zlauncher-version-data-v1.json" in game_data
assert "The shared source folder remains intact" in game_data
assert "Separate saves, mods and settings for each Minecraft version" in profile_ui
assert '"versionIsolation": @YES' in profiles
assert 'setenv("GAME_DIR", gameDir.UTF8String, 1)' in launcher
assert "versionGameDirectory = [ZLauncherGameDataUtils gameDataDirectoryForProfile:selectedProfile" in launcher
assert "ZLResolveWindowBackend(versionIdentifier, gameDir)" in launcher
assert "ZLResolveRenderer(requestedRenderer, versionIdentifier, versionGameDirectory" in launcher
assert "setupOptionsAtGameDir:optionsGameDirectory" in launcher
assert 'stringWithFormat:@"-Duser.dir=%@", effectiveGameDirectory' in launcher
assert 'DIR_GAME_PROFILE = System.getProperty("user.dir")' in tools
assert 'varArgMap.put("game_directory", gameDir.getAbsolutePath())' in tools
assert "versionIdentifier:versionID" in content and "versionIdentifier:versionID" in worlds
assert "versionIdentifier:self.activeVersionID" in renderer
assert "ZLResolvedVersionIdentifier(NSString *raw, NSString *base)" in game_data
assert 'versions/%@/%@.json' in game_data
assert 'stringByAppendingPathComponent:@".zlauncher/renderer/mobileglues"' in game_data
assert "versionIdentifier:versionIdentifier" in game_data
mobile_glues_method = game_data[game_data.index("+ (NSString *)mobileGluesConfigurationDirectoryForProfile:(NSDictionary *)profile\n                                        versionIdentifier:"):game_data.index("\n@end")]
assert "rawIdentifier" not in mobile_glues_method
assert "safeIdentifier" not in mobile_glues_method
assert "containsString:@\"-forge-\"" in game_data
assert "containsString:@\"-neoforge-\"" in game_data
assert '([0-9]+\\\\.[0-9]+(?:\\\\.[0-9]+)?)
assert "ZLParseRendererVersionID" in renderer
assert 'hasPrefix:@"fabric-loader-"] || [versionID hasPrefix:@"quilt-loader-"]' in renderer
assert '[versionID hasPrefix:@"neoforge-"]' in renderer
assert 'pattern = @"^([0-9]+)\\\\.([0-9]+)(?:\\\\.([0-9]+))?"' in renderer
library_method = content[content.index("- (NSString *)gameDirectoryForSelectedProfile"):content.index("- (NSString *)targetFolderName")]
assert "self.gameVersionFilter" not in library_method
assert '"version-data", @".zlauncher"' in (root / "LauncherProfilesViewController.m").read_text(encoding="utf-8")
print("All per-version game-data isolation contracts passed.")
 in game_data
assert "ZLParseRendererVersionID" in renderer
assert 'hasPrefix:@"fabric-loader-"] || [versionID hasPrefix:@"quilt-loader-"]' in renderer
assert '[versionID hasPrefix:@"neoforge-"]' in renderer
assert 'pattern = @"^([0-9]+)\\\\.([0-9]+)(?:\\\\.([0-9]+))?"' in renderer
library_method = content[content.index("- (NSString *)gameDirectoryForSelectedProfile"):content.index("- (NSString *)targetFolderName")]
assert "self.gameVersionFilter" not in library_method
assert '"version-data", @".zlauncher"' in (root / "LauncherProfilesViewController.m").read_text(encoding="utf-8")
print("All per-version game-data isolation contracts passed.")
