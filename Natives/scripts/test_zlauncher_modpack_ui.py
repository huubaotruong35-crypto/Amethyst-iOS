#!/usr/bin/env python3
"""Source-level UI contracts for the iOS modpack browser."""
from pathlib import Path
import sys

source_path = Path(__file__).resolve().parents[1] / "installer" / "ModpackInstallViewController.m"
source = source_path.read_text(encoding="utf-8")
checks = {
    "uses the shared Z Launcher theme": all(token in source for token in ("ZLApplyThemeToViewController", "ZLThemeBackgroundColor", "ZLThemeSurfaceColor")),
    "renders dedicated modpack cards": "ZLModpackCardCell" in source,
    "replaces private context-menu APIs with an explicit details screen": "ZLModpackDetailViewController" in source and "_UIContextMenuStyle" not in source and "_presentMenuAtLocation" not in source and "UIContextMenuInteraction" not in source,
    "shows project author and download metadata": "downloads" in source and "author" in source and "downloadLabel" in source,
    "shows supported Minecraft versions and loaders before install": "game_versions" in source and "loaders" in source and "versionDetails" in source,
    "offers Modrinth and CurseForge as explicit providers": 'initWithItems:@[@"Modrinth", @"CurseForge"]' in source and "changeProvider:" in source,
    "stores the user's CurseForge key via the Keychain API": "manageCurseForgeAPIKey" in source and "saveAPIKey:value error:&saveError" in source and "removeAPIKey" in source,
    "uses provider-specific APIs for search and version details": "ModpackAPI *api = useCurseForge" in source and "self.showingCurseForge ? (ModpackAPI *)[CurseForgeAPI new]" in source,
    "installs the selected version through the provider-agnostic ModpackAPI": "installModpackFromDetail" in source and "onInstallVersion" in source and "ModpackAPI *installer = self.activeAPI" in source,
    "guards asynchronous searches against stale results": "searchGeneration" in source and "generation != self.searchGeneration" in source,
    "keeps failures visible without auto-closing the browser": "errorMessage" in source and "actionClose];" not in source,
    "paginates from the visible tail without mutating shared results off-main": "willDisplayCell" in source and "previousResults = previousPage ? self.list.mutableCopy" in source,
    "keeps the Zalith-like sidebar by pushing into the existing detail navigation": "pushViewController:browser" in Path(__file__).resolve().parents[1].joinpath("LauncherContentLibraryViewController.m").read_text(encoding="utf-8"),
    "prevents automatic retry loops after a failed next page": "paginationFailed" in source and "retryPagination" in source and "!self.paginationFailed" in source,
    "returns to the library pane before handing off the installer": "popToViewController:destination" in source and "transitionCoordinator" in source,
    "isolates details loading from catalog searches and ignores a dismissed request": "isLoadingDetails" in source and "detailsGeneration" in source,
}
failed = [name for name, passed in checks.items() if not passed]
for name, passed in checks.items():
    print(("PASS" if passed else "FAIL") + ": " + name)
if failed:
    sys.exit(1)
print(f"All {len(checks)} modpack UI contracts passed.")
