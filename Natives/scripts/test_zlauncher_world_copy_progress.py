#!/usr/bin/env python3
"""Regression contracts for cancellable, byte-progress world import/backup/restore."""
from pathlib import Path
import sys

ROOT = Path(__file__).resolve().parents[1]
world = (ROOT / "LauncherWorldManagerViewController.m").read_text(encoding="utf-8")
workflow = (ROOT.parent / ".github" / "workflows" / "development.yml").read_text(encoding="utf-8")

checks = {
    "world preflight reports byte totals and supports cancellation while enumerating":
        "- (BOOL)validateImportedWorldAtURL:(NSURL *)source error:(NSError **)error totalBytes:(unsigned long long *)totalBytesOut progress:(NSProgress *)progress" in world
        and "if (totalBytesOut) *totalBytesOut = totalBytes;" in world
        and "World validation was cancelled." in world,
    "import, duplicate, backup and restore use one shared streaming copier":
        "- (BOOL)copyWorldAtPath:(NSString *)sourcePath" in world
        and "copyWorldAtPath:coordinatedURL.path" in world
        and "copyWorldAtPath:sourcePath toPath:stagingPath" in world
        and "copyWorldAtPath:sourcePath toPath:stagingWorld" in world
        and "copyWorldAtPath:sourcePath toPath:duplicateStagingPath" in world,
    "duplicate exposes byte progress and can be cancelled before its staged copy commits":
        "Cancel duplicate" in world
        and "Duplicated %@ of %@ (%lu%%)" in world
        and "World duplication was cancelled" in world
        and "Duplicate cancelled" in world
        and "cancelDuplicateAction.enabled = NO" in world
        and "removeItemAtPath:duplicateStagingPath error:nil" in world,
    "copy streams bounded chunks rather than using a single blocking recursive copy":
        "readDataOfLength:chunkSize" in world
        and "const NSUInteger chunkSize = 1024 * 1024" in world
        and "writeData:chunk" in world,
    "copy checks cancellation between chunks and advances byte progress":
        "progress.cancelled" in world
        and "progress.completedUnitCount" in world
        and "progress.totalUnitCount" in world
        and "fileBytesCopied != expectedSize" in world,
    "copy rechecks containment and symbolic links while traversing":
        "NSURLIsSymbolicLinkKey" in world
        and "isPath:targetPath insideDirectory:destinationRoot" in world
        and "isPath:itemPath insideDirectory:sourceRoot" in world,
    "import exposes cancel and reports bytes copied":
        "Cancel import" in world
        and "Copied %@ of %@ (%lu%%)" in world
        and "World import was cancelled" in world,
    "backup exposes cancel and keeps staging isolated until validation":
        "Cancel backup" in world
        and "validateImportedWorldAtURL:[NSURL fileURLWithPath:stagingWorld" in world
        and "moveItemAtPath:staging toPath:destination" in world
        and "cancelAction.enabled = NO" in world,
    "restore exposes cancel and keeps the pre-restore rollback path":
        "Cancel restore" in world
        and "preRestoreWorld" in world
        and "moveItemAtPath:preRestoreWorld toPath:destination" in world
        and "cancelAction.enabled = NO" in world,
    "cancelled work removes only staging and never commits a partial world":
        "removeItemAtPath:stagingPath error:nil" in world
        and "removeItemAtPath:staging error:nil" in world
        and "if (copyProgress.cancelled)" in world
        and world.count("cancelAction.enabled = NO") + world.count("cancelDuplicateAction.enabled = NO") == 4,
    "CI executes the world-copy regression contracts":
        "test_zlauncher_world_copy_progress.py" in workflow,
}
failed = [name for name, passed in checks.items() if not passed]
for name, passed in checks.items():
    print(("PASS" if passed else "FAIL") + ": " + name)
if failed:
    sys.exit(1)
print(f"All {len(checks)} world-copy progress contracts passed.")
