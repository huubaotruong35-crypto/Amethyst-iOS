#!/usr/bin/env python3
"""Source contracts for safe local ZIP modpack import and per-instance isolation."""
from pathlib import Path
import sys

ROOT = Path(__file__).resolve().parents[1]
ui = (ROOT / "installer" / "ModpackInstallViewController.m").read_text(encoding="utf-8")
nav = (ROOT / "LauncherNavigationController.m").read_text(encoding="utf-8")
task = (ROOT / "MinecraftResourceDownloadTask.m").read_text(encoding="utf-8")
task_header = (ROOT / "MinecraftResourceDownloadTask.h").read_text(encoding="utf-8")
modrinth = (ROOT / "installer" / "modpack" / "ModrinthAPI.m").read_text(encoding="utf-8")
workflow = (ROOT.parent / ".github" / "workflows" / "development.yml").read_text(encoding="utf-8")

checks = {
    "modpack browser exposes a ZIP import action": "importLocalModpackArchive" in ui and "Import ZIP" in ui,
    "document picker accepts ZIP and mrpack archives": "UIDocumentPickerDelegate" in ui and 'typeWithFilenameExtension:@"zip"' in ui and 'typeWithFilenameExtension:@"mrpack"' in ui,
    "document picker copies security-scoped files safely": all(token in ui for token in ("startAccessingSecurityScopedResource", "stopAccessingSecurityScopedResource", "NSFileCoordinator")),
    "local imports hand off the copied archive path": "ImportLocalModpackArchive" in ui and "archivePath" in ui,
    "launcher receives local archive imports": "ImportLocalModpackArchive" in nav and "importModpackArchiveAtPath" in nav,
    "download task declares the local archive importer": "importModpackArchiveAtPath" in task_header,
    "local archive import creates an independent profile directory": "importModpackArchiveAtPath" in task and "instancesBaseDirectory" in task and '"profiles/%@"' in task,
    "remote modpack imports also use the canonical instances root": "instancesBaseDirectory" in task and '"custom_gamedir"' not in task,
    "modpack parser validates the destination against the instances root": "instancesBaseDirectory" in modrinth and "isPath:destPath insideDirectory:instancesBase" in modrinth,
    "loader metadata is written inside the new instance": '"versions/%@"' in modrinth and 'getenv("GAME_DIR"), depInfo' not in modrinth,
    "profile gameDir is derived relative to the instances root": "relativeGameDir" in modrinth and 'newProfile[@"gameDir"] = relativeGameDir' in modrinth,
    "selected-profile reads and profile writes stay on the main thread": "dispatch_sync(dispatch_get_main_queue(), captureSelectedProfile)" in modrinth and "dispatch_sync(dispatch_get_main_queue(), createProfile)" in modrinth,
    "new profiles preserve Java, renderer and control preferences": all(token in modrinth for token in ("javaVersion", "renderer", "defaultTouchCtrl", "defaultGamepadCtrl", "javaArgs")),
    "CurseForge ZIP files are delegated to their official manifest parser": '"manifest.json"' in modrinth and '[curseForge downloader:downloader submitDownloadTasksFromPackage:packagePath toPath:destPath]' in modrinth,
    "failed and cancelled modpack installs remove their isolated destination, profile and temporary archive": "registerModpackFailureCleanupForDestination" in task and "removeItemAtPath:standardDestination" in task and "removeObjectForKey:profileName" in task and "removeItemAtPath:archivePath" in task,
    "modpack progress tracks download bytes and releases its setup sentinel": "completeModpackPreparation" in modrinth and "completeModpackPreparation" in task and "progress.totalUnitCount = indexFiles.count" not in modrinth,
    "CurseForge import uses the shared parser and provider key flow": "CurseForgeAPI *curseForge" in modrinth and "CurseForgeAPI.h" in task,
    "CI executes the local modpack import contracts": "test_zlauncher_local_modpack_import.py" in workflow,
}
failed = [name for name, passed in checks.items() if not passed]
for name, passed in checks.items():
    print(("PASS" if passed else "FAIL") + ": " + name)
if failed:
    sys.exit(1)
print(f"All {len(checks)} local modpack import contracts passed.")
