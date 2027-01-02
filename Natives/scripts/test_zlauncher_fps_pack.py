#!/usr/bin/env python3
"""Regression contracts for the one-tap iOS-safe Modrinth performance pack."""
from pathlib import Path
import sys

ROOT = Path(__file__).resolve().parents[1]
library = (ROOT / "LauncherContentLibraryViewController.m").read_text(encoding="utf-8")
workflow = (ROOT.parent / ".github" / "workflows" / "development.yml").read_text(encoding="utf-8")

checks = {
    "adds an accessible FPS-pack action to the Modrinth mods header":
        "fpsPackButton" in library
        and 'setTitle:@"1-Click FPS Pack"' in library
        and "installIOSFPSPack:" in library,
    "hides the action outside the Modrinth mods catalog":
        "BOOL showFPSPack" in library
        and "!self.showingCurseForge" in library
        and '[self.projectType isEqualToString:@"mod"]' in library
        and "self.fpsPackButton.hidden = !showFPSPack" in library,
    "requires one exact Minecraft version and a supported Fabric or Quilt loader":
        "Choose an exact Minecraft version first" in library
        and "Choose Fabric or Quilt" in library
        and 'isEqualToString:@"fabric"' in library
        and 'isEqualToString:@"quilt"' in library,
    "uses the curated client optimization projects":
        all(project_id in library for project_id in ("gvQqBUqZ", "uXXizFIs", "5ZwdcRci")),
    "rejects unapproved, non-mod or projects without supported client-side metadata":
        'projectStatus isEqualToString:@"approved"' in library
        and 'projectType isEqualToString:@"mod"' in library
        and 'clientSide isEqualToString:@"required"' in library
        and 'clientSide isEqualToString:@"optional"' in library
        and "!supportsClient" in library,
    "selects stable versions matching both the exact Minecraft version and loader":
        'NSString *versionType = [candidate[@"version_type"] isKindOfClass:NSString.class]' in library
        and 'if (![versionType isEqualToString:@"release"]) continue;' in library
        and "compatibleWithGameVersions:@[gameVersion]" in library
        and "candidateLoaders containsObject:loader" in library
        and "candidateGameVersions containsObject:gameVersion" in library,
    "accepts only HTTPS JARs with a provider SHA checksum":
        'downloadURL.scheme.lowercaseString isEqualToString:@"https"' in library
        and 'filename.pathExtension.lowercaseString isEqualToString:@"jar"' in library
        and "hasValidModrinthDigest" in library,
    "resolves the complete required-dependency graph before asking to install":
        "appendModrinthVersionToInstallPlan:bestVersion" in library
        and "visited:visited" in library
        and "presentInstallPlan:taggedPlan targetDirectory:targetDirectory" in library
        and 'tagged[@"zlauncher.iosFPSPack"] = @YES' in library,
    "keeps the existing resumable sequential dependency installer and disables the button while busy":
        "self.pendingInstallPlan = plan" in library
        and "persistPendingInstallPlan" in library
        and "downloadNextInstallPlanItem" in library
        and "self.fpsPackButton.enabled = showFPSPack" in library
        and "[self updateCatalogHeaderForCurrentMode]" in library,
    "does not automatically add Sodium while iOS translation paths remain unvalidated":
        "AANobbMI" not in library
        and "Sodium is not included" in library,
    "revalidates the selected installation as well as filters before displaying the install plan":
        "currentGameDirectory isEqualToString:gameDirectory" in library,
    "runs the FPS-pack regression contracts in CI":
        "test_zlauncher_fps_pack.py" in workflow,
}
failed = [name for name, passed in checks.items() if not passed]
for name, passed in checks.items():
    print(("PASS" if passed else "FAIL") + ": " + name)
if failed:
    sys.exit(1)
print(f"All {len(checks)} iOS FPS-pack contracts passed.")
