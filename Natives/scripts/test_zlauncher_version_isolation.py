#!/usr/bin/env python3
"""Regression contracts for per-installed-version game-data isolation."""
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
diagnostics = (root / "LauncherDiagnosticsViewController.m").read_text(encoding="utf-8")
server_manager = (root / "LauncherServerManagerViewController.m").read_text(encoding="utf-8")
surface = (root / "SurfaceViewController.m").read_text(encoding="utf-8")

assert "versionIdentifier:(NSString *)versionIdentifier" in game_data_h
assert "versionIsolation" in game_data and "versionIsolationSourceVersion" in game_data
assert "ZLValidateVersionDataTreeAtPath" in game_data and "S_ISLNK" in game_data
assert '"saves", @"mods", @"config", @"resourcepacks", @"shaderpacks"' in game_data
assert '@"version-data"' in game_data and ".zlauncher-version-data-v1.json" in game_data
assert "The shared source folder remains intact" in game_data
assert "Separate saves, mods and settings for each Minecraft version" in profile_ui
assert '"versionIsolation": @YES' in profiles

resolver = game_data[game_data.index("static NSString *ZLResolvedVersionIdentifier"):game_data.index("static BOOL ZLMigrateSharedVersionDataIfNeeded")]
assert "inheritsFrom" not in resolver
assert "pathSeparators" in resolver and "NSCharacterSet.controlCharacterSet" in resolver
assert "stringByAppendingPathComponent:resolvedVersion" in game_data
assert "NSString *resolvedVersion = ZLResolvedVersionIdentifier(versionIdentifier);" in game_data
assert "ZLResolvedVersionIdentifier(sourceVersion)" in game_data
assert '0123456789._- +()' in profile_ui

assert 'setenv("GAME_DIR", gameDir.UTF8String, 1)' in launcher
assert "versionGameDirectory = [ZLauncherGameDataUtils gameDataDirectoryForProfile:selectedProfile" in launcher
assert "ZLResolveWindowBackend(versionIdentifier, gameDir)" in launcher
assert "ZLResolveRenderer(requestedRenderer, versionIdentifier, versionGameDirectory" in launcher
assert "setupOptionsAtGameDir:optionsGameDirectory" in launcher
assert 'stringWithFormat:@"-Duser.dir=%@", effectiveGameDirectory' in launcher
assert 'DIR_GAME_PROFILE = System.getProperty("user.dir")' in tools
assert 'varArgMap.put("game_directory", gameDir.getAbsolutePath())' in tools

assert "versionIdentifier:versionID" in worlds
assert "versionIdentifier:versionID" in content
assert "versionIdentifier:self.activeVersionID" in renderer
library_method = content[content.index("- (NSString *)gameDirectoryForSelectedProfile"):content.index("- (NSString *)targetFolderName")]
assert "self.gameVersionFilter" not in library_method
assert '"version-data", @".zlauncher"' in (root / "LauncherProfilesViewController.m").read_text(encoding="utf-8")

# Diagnostics, imported servers and server.dat sync must follow the selected
# installed version rather than the old installation-wide data root.
diagnostics_reload = diagnostics[
    diagnostics.index("- (void)reloadDiagnostics {"):
    diagnostics.index("- (NSInteger)numberOfSectionsInTableView:")
]
assert 'NSString *versionID = [profile[@"lastVersionId"] isKindOfClass:NSString.class]' in diagnostics_reload
assert "versionIdentifier:versionID" in diagnostics_reload

server_import = server_manager[
    server_manager.index("- (void)importMinecraftServers {"):
    server_manager.index("- (void)confirmSyncServersToCurrentInstallation {")
]
assert 'NSString *versionID = [profile[@"lastVersionId"] isKindOfClass:NSString.class]' in server_import
assert "versionIdentifier:versionID" in server_import

server_sync = server_manager[
    server_manager.index("- (void)syncSavedServersToCurrentInstallation {"):
    server_manager.index("- (void)exportMinecraftServers {")
]
assert 'NSString *versionID = [profile[@"lastVersionId"] isKindOfClass:NSString.class]' in server_sync
assert "versionIdentifier:versionID" in server_sync

launch_surface = surface[
    surface.index("- (void)launchMinecraft {"):
    surface.index("- (void)loadCustomControls")
]
assert 'NSString *versionIdentifier = [self.metadata[@"id"] isKindOfClass:NSString.class]' in launch_surface
assert "versionIdentifier:versionIdentifier" in launch_surface
assert "ZLCreateWorldBackupAfterGame(gameDirectory" in launch_surface

# Automatic world-snapshot retention must be independent per installed version.
backup_start = surface.index("static void ZLCreateWorldBackupAfterGame")
backup_end = surface.index("static int currentHotbarSlot", backup_start)
backup = surface[backup_start:backup_end]
assert "safeVersionName" in backup
assert "versionBackupRoot" in backup
assert "contentsOfDirectoryAtPath:versionBackupRoot" in backup
assert "NSString *rawVersionName = [versionIdentifier isKindOfClass:NSString.class]" in backup

assert "latestLogPath" in launch_surface

print("All per-installed-version game-data isolation contracts passed.")
