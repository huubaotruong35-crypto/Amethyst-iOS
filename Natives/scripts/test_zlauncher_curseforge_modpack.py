#!/usr/bin/env python3
"""Source contracts for the CurseForge modpack discovery-to-install pipeline."""
from pathlib import Path
import sys

ROOT = Path(__file__).resolve().parents[1]
REPO = ROOT.parent
api = (ROOT / "installer" / "modpack" / "CurseForgeAPI.m").read_text(encoding="utf-8")
task = (ROOT / "MinecraftResourceDownloadTask.m").read_text(encoding="utf-8")
modrinth = (ROOT / "installer" / "modpack" / "ModrinthAPI.m").read_text(encoding="utf-8")
utils = (ROOT / "installer" / "modpack" / "ModpackUtils.m").read_text(encoding="utf-8")
ui = (ROOT / "installer" / "ModpackInstallViewController.m").read_text(encoding="utf-8")
nav = (ROOT / "LauncherNavigationController.m").read_text(encoding="utf-8")
java_launcher = (ROOT / "JavaLauncher.m").read_text(encoding="utf-8")
workflow = (REPO / ".github" / "workflows" / "development.yml").read_text(encoding="utf-8")

checks = {
    "keeps the existing CurseForge mods class and adds the modpacks class":
        "ZLCurseForgeMinecraftModsClassID = 6" in api and "ZLCurseForgeMinecraftModpacksClassID = 4471" in api,
    "uses the official CurseForge key header and iOS Keychain storage":
        "x-api-key" in api and "SecItemCopyMatching" in api and "SecItemAdd" in api,
    "exposes a dedicated CurseForge modpack search class":
        'projectType isEqualToString:@"modpack"' in api and "ZLCurseForgeMinecraftModpacksClassID" in api,
    "resolves modpack files in batches through the official files endpoint":
        'postEndpoint:@"mods/files" body:@{@"fileIds": batchIDs}' in api and "offset += 50" in api,
    "bounds the root CurseForge manifest before extracting it":
        "archiveEntries.count > 10000" in api and 'manifestEntry.uncompressedSize > 2ULL * 1024ULL * 1024ULL' in api and "[archive extractData:manifestEntry error:&error]" in api,
    "parses dotted Minecraft versions with a literal-dot regex":
        'versionPattern = [NSRegularExpression regularExpressionWithPattern:@"^[0-9]+(?:\\\\.[0-9A-Za-z]+){1,3}$"' in api,
    "sends CurseForge loader filters only when a Minecraft version is selected":
        api.count("if (loaderType != nil && gameVersion.length > 0) params[@\"modLoaderType\"] = loaderType;") == 1 and "loaderName.lowercaseString" in api,
    "resolves missing distributable URLs through the official endpoint":
        'mods/%@/files/%@/download-url' in api and "downloadURLForModID" in api,
    "requires selected archive versions to have SHA-1 and bounded sizes":
        "ZLCurseForgeSHA1FromHashes" in api and "maximumFileBytes = 256ULL * 1024ULL * 1024ULL" in api and "maximumPackBytes = 8ULL" in api,
    "validates CurseForge manifests and required entries":
        'manifestType isEqualToString:@"minecraftModpack"' in api and "manifestVersion.integerValue != 1" in api and 'entry[@"required"]' in api,
    "does not install optional manifest files":
        "![entry[@\"required\"] boolValue]" in api,
    "checks HTTPS URLs, filenames, duplicate paths and destination symlinks":
        'downloadURL.scheme.lowercaseString isEqualToString:@"https"' in api and 'containsString:@"/"' in api and "seenPaths" in api and "ZLCurseForgePathHasSymlinkInPath" in api,
    "extracts only the existing hardened overrides folder":
        'extractDirectory:@"overrides"' in api and "isSafeRelativePath" in api and "S_IFLNK" in utils,
    "creates an isolated profile and preserves relevant local settings":
        'newProfile[@"gameDir"] = relativeGameDir' in api and "javaVersion" in api and "renderer" in api and "defaultTouchCtrl" in api and "javaArgs" in api,
    "records exact Forge or NeoForge requirements":
        'zlauncher.requiredLoaderVersionID' in api and 'zlauncher.requiredLoaderType' in api and 'zlauncher.requiredLoaderVersion' in api,
    "downloads Fabric and Quilt profile metadata inside the isolated instance":
        'versions/%@' in api and "loaderJSONURL" in api,
    "does not publish an empty CurseForge version list as successfully loaded":
        'versionDetailsLoaded"] = @(versions.count > 0)' in api,
    "extracts overrides before starting network file writes":
        api.index('extractDirectory:@"overrides"') < api.index("for (NSDictionary *item in downloadPlan)"),
    "creates the profile only on the main thread":
        "dispatch_sync(dispatch_get_main_queue(), createProfile)" in api,
    "routes a local CurseForge export ZIP to its provider parser":
        '[curseForge downloader:downloader submitDownloadTasksFromPackage:packagePath toPath:destPath]' in modrinth,
    "selects the CurseForge primary file and uses the ZIP archive extension":
        'selectedVersionInfo[@"primaryFile"]' in task and 'isCurseForge ? @"zip" : @"mrpack"' in task,
    "handles cached-download inline completion safely":
        "packagePreparedInline" in task,
    "removes temporary archives on failed or cancelled imports":
        "archivePath:(NSString *)archivePath" in task and "removeItemAtPath:archivePath error:nil" in task and "archivePath:packagePath" in task,
    "rolls back the new profile and restores the previous selection on failure":
        all(token in task for token in ("previousSelectedProfileName", "removeObjectForKey:profileName", "PLProfiles.current save", "removeItemAtPath:standardDestination")),
    "cleans up an isolated installation if import fails or is cancelled":
        "registerModpackFailureCleanupForDestination" in task and "removeItemAtPath:standardDestination" in task,
    "exposes provider switching and secure API-key entry":
        'initWithItems:@[@"Modrinth", @"CurseForge"]' in ui and "secureTextEntry = YES" in ui and "saveAPIKey:value error:&saveError" in ui,
    "uses provider-agnostic ModpackAPI installation":
        "ModpackAPI *installer = self.activeAPI" in ui and "installModpackFromDetail" in ui,
    "rejects a symlinked versions parent and resolves loader metadata inside the instance":
        'versionsAttributes[NSFileType] isEqualToString:NSFileTypeSymbolicLink' in nav and 'isPath:resolvedVersionDirectory insideDirectory:resolvedGameDirectory' in nav,
    "blocks launch until exact required Forge or NeoForge metadata is installed":
        "validateRequiredModpackLoaderForProfile" in nav and "requiredLoaderVersionID" in nav and "NSFileTypeRegular" in nav,
    "validates the resolved loader JSON ID before launch":
        "metadataID isEqualToString:requiredVersionID" in nav and "NSJSONSerialization JSONObjectWithData:jsonData" in nav,
    "runs installer JARs in the selected isolated profile":
        "gameDataDirectoryForProfile:selectedProfile error:&profileDirectoryError" in java_launcher and 'setenv("GAME_DIR", gameDir.UTF8String, 1)' in java_launcher,
    "snapshots the prior profile on the main thread for plain ZIP imports":
        "captureSelectedProfile" in modrinth and "dispatch_sync(dispatch_get_main_queue(), captureSelectedProfile)" in modrinth,
    "creates both Modrinth and plain ZIP profiles on the main thread":
        modrinth.count("dispatch_sync(dispatch_get_main_queue(), createProfile)") >= 2,
    "preserves local Java, renderer and controls preferences in Modrinth installs":
        all(token in modrinth for token in ("javaVersion", "renderer", "defaultTouchCtrl", "defaultGamepadCtrl", "javaArgs")),
    "bounds Modrinth index detection before extraction":
        'indexEntry.uncompressedSize <= 4ULL * 1024ULL * 1024ULL' in modrinth and 'indexEntry.posixPermissions & S_IFMT' in modrinth,
    "extracts Modrinth overrides before starting network writes":
        modrinth.index('extractDirectory:@"overrides"') < modrinth.index("for (NSDictionary *item in downloadPlan)"),
    "requires both spec-mandated SHA-1 and SHA-512 hashes for every Modrinth file":
        all(token in modrinth for token in (
            'NSString *sha1 = [hashes[@"sha1"] isKindOfClass:NSString.class] ? hashes[@"sha1"] : @"";',
            'NSString *sha512 = [hashes[@"sha512"] isKindOfClass:NSString.class] ? hashes[@"sha512"] : @"";',
            "sha1.length != 40",
            "sha512.length != 128",
            "NSString *sha = sha512;",
            '@"sha": sha',
        )),
    "rejects malformed hash hex and HTTPS download URLs containing credentials":
        all(token in modrinth for token in (
            'rangeOfCharacterFromSet:invalidHex',
            "url.user.length == 0",
            "url.password.length == 0",
        )),
    "declares the CurseForge parser before local export ZIP routing":
        '#import "CurseForgeAPI.h"' in modrinth and "CurseForgeAPI *curseForge = [CurseForgeAPI new]" in modrinth,
    "keeps plain-ZIP profile names in scope after main-thread creation":
        "createdProfileName = profileName;" in modrinth and "versionID, createdProfileName);" in modrinth,
    "does not use a UITextContentType symbol missing from the iOS SDK":
        "UITextContentTypeNone" not in ui and "secureTextEntry = YES" in ui,
    "runs this contract suite in CI":
        "test_zlauncher_curseforge_modpack.py" in workflow,
}
failed = [name for name, passed in checks.items() if not passed]
for name, passed in checks.items():
    print(("PASS" if passed else "FAIL") + ": " + name)
if failed:
    sys.exit(1)
print(f"All {len(checks)} CurseForge modpack contracts passed.")
