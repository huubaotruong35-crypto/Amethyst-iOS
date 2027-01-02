#!/usr/bin/env python3
"""Regression contracts for incremental installed-content manager updates."""
from pathlib import Path

root = Path("Natives")
library = (root / "LauncherContentLibraryViewController.m").read_text(encoding="utf-8")
workflow = Path(".github/workflows/development.yml").read_text(encoding="utf-8")

actions_start = library.index("- (void)showInstalledContentActionsForEntry:(NSDictionary *)entry {")
actions_end = library.index("- (void)exportInstalledEntryAtPath:", actions_start)
actions = library[actions_start:actions_end]
assert "[self updateInstalledContentEntryFromPath:path toPath:targetPath disabled:!disabled]" in actions
assert "[self removeInstalledContentEntryAtPath:path]" in actions
assert "[self reloadInstalledContent]" not in actions

update_start = library.index("- (void)updateInstalledContentEntryFromPath:")
update_end = library.index("- (void)removeInstalledContentEntryAtPath:", update_start)
update = library[update_start:update_end]
assert "indexOfInstalledContentEntryAtPath:sourcePath" in update
assert "attributesOfItemAtPath:destinationPath" in update
assert "self.installedEntries[index] = updated" in update
assert "reloadRowsAtIndexPaths:" in update

remove_start = library.index("- (void)removeInstalledContentEntryAtPath:")
remove_end = library.index("- (void)showInstalledContentActionsForEntry:", remove_start)
remove = library[remove_start:remove_end]
assert "indexOfInstalledContentEntryAtPath:path" in remove
assert "removeObjectAtIndex:index" in remove
assert "deleteRowsAtIndexPaths:" in remove
assert "[self updateEmptyState]" in remove

assert "- (NSUInteger)indexOfInstalledContentEntryAtPath:(NSString *)path" in library
assert "candidatePath isEqualToString:standardPath" in library
assert "python3 Natives/scripts/test_zlauncher_content_manager_incremental_updates.py" in workflow

print("All incremental installed-content manager contracts passed.")
