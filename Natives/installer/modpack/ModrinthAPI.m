#include <string.h>
#include <sys/stat.h>

#import "MinecraftResourceDownloadTask.h"
#import "ModrinthAPI.h"
#import "CurseForgeAPI.h"
#import "PLProfiles.h"
#import "LauncherPreferences.h"
#import "ZLauncherGameDataUtils.h"

static BOOL ZLauncherIsSafeVersionComponent(NSString *value) {
    if (![value isKindOfClass:NSString.class] || value.length == 0 || value.length > 96 ||
        [value isEqualToString:@"."] || [value isEqualToString:@".."]) return NO;
    NSCharacterSet *allowed = [NSCharacterSet characterSetWithCharactersInString:
        @"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._+-"];
    return [value rangeOfCharacterFromSet:allowed.invertedSet].location == NSNotFound;
}

static BOOL ZLauncherModpackPathHasSymlink(NSString *path, NSString *root) {
    NSString *rootPath = root.stringByStandardizingPath;
    NSString *cursor = path.stringByStandardizingPath;
    while ([ZLauncherGameDataUtils isPath:cursor insideDirectory:rootPath]) {
        NSDictionary *attributes = [NSFileManager.defaultManager attributesOfItemAtPath:cursor error:nil];
        if ([attributes[NSFileType] isEqualToString:NSFileTypeSymbolicLink]) return YES;
        if ([cursor isEqualToString:rootPath]) return NO;
        NSString *parent = cursor.stringByDeletingLastPathComponent;
        if (parent.length == 0 || [parent isEqualToString:cursor]) break;
        cursor = parent;
    }
    return YES;
}


static NSError *ZLRawModpackImportError(NSInteger code, NSString *message) {
    return [NSError errorWithDomain:@"ZLauncherRawModpack"
                               code:code
                           userInfo:@{NSLocalizedDescriptionKey:message ?: @"The ZIP modpack could not be imported."}];
}

static BOOL ZLCopyRawPackVersionMetadata(NSString *sourceRoot,
                                         NSString *destinationRoot,
                                         NSString *versionID,
                                         NSUInteger depth,
                                         NSMutableSet<NSString *> *visited,
                                         NSError **error) {
    if (depth > 8 || !ZLauncherIsSafeVersionComponent(versionID) || [visited containsObject:versionID]) {
        if (error) *error = ZLRawModpackImportError(1, @"The selected installation has invalid or cyclic version inheritance metadata.");
        return NO;
    }
    [visited addObject:versionID];

    NSString *relative = [NSString stringWithFormat:@"versions/%@/%@.json", versionID, versionID];
    NSString *sourcePath = [[sourceRoot stringByAppendingPathComponent:relative] stringByStandardizingPath];
    NSString *destinationPath = [[destinationRoot stringByAppendingPathComponent:relative] stringByStandardizingPath];
    if (![ZLauncherGameDataUtils isPath:sourcePath insideDirectory:sourceRoot] ||
        ![ZLauncherGameDataUtils isPath:destinationPath insideDirectory:destinationRoot] ||
        ZLauncherModpackPathHasSymlink(sourcePath, sourceRoot) ||
        ZLauncherModpackPathHasSymlink(sourcePath.stringByDeletingLastPathComponent, sourceRoot)) {
        if (error) *error = ZLRawModpackImportError(2, [NSString stringWithFormat:@"Version metadata for %@ is missing or crosses an unsafe path.", versionID]);
        return NO;
    }

    NSDictionary *attributes = [NSFileManager.defaultManager attributesOfItemAtPath:sourcePath error:nil];
    if (![attributes[NSFileType] isEqualToString:NSFileTypeRegular] ||
        [attributes[NSFileSize] unsignedLongLongValue] > 8ULL * 1024ULL * 1024ULL) {
        if (error) *error = ZLRawModpackImportError(3, [NSString stringWithFormat:@"Version metadata for %@ is missing or exceeds the safe size limit.", versionID]);
        return NO;
    }
    NSData *data = [NSData dataWithContentsOfFile:sourcePath options:NSDataReadingMappedIfSafe error:error];
    id parsed = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:error] : nil;
    if (![parsed isKindOfClass:NSDictionary.class]) {
        if (error && !*error) *error = ZLRawModpackImportError(4, [NSString stringWithFormat:@"Version metadata for %@ is not valid JSON.", versionID]);
        return NO;
    }

    NSString *parentID = [parsed[@"inheritsFrom"] isKindOfClass:NSString.class] ? parsed[@"inheritsFrom"] : nil;
    NSString *destinationDirectory = destinationPath.stringByDeletingLastPathComponent;
    if (![NSFileManager.defaultManager createDirectoryAtPath:destinationDirectory
                                 withIntermediateDirectories:YES
                                                  attributes:nil
                                                       error:error]) return NO;
    if (![data writeToFile:destinationPath options:NSDataWritingAtomic error:error]) return NO;

    if (parentID.length > 0) {
        return ZLCopyRawPackVersionMetadata(sourceRoot, destinationRoot, parentID,
                                            depth + 1, visited, error);
    }
    return YES;
}

static NSString *ZLSafeImportedPackProfileName(NSString *filename) {
    NSString *candidate = [filename stringByDeletingPathExtension];
    NSMutableCharacterSet *allowed = [[NSCharacterSet alphanumericCharacterSet] mutableCopy];
    [allowed addCharactersInString:@" _-()."];
    NSMutableString *clean = [NSMutableString string];
    for (NSUInteger index = 0; index < candidate.length; index++) {
        unichar character = [candidate characterAtIndex:index];
        if ([allowed characterIsMember:character]) [clean appendFormat:@"%C", character];
        else [clean appendString:@" "];
    }
    NSString *trimmed = [clean stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    while ([trimmed containsString:@"  "]) trimmed = [trimmed stringByReplacingOccurrencesOfString:@"  " withString:@" "];
    if (trimmed.length > 36) trimmed = [trimmed substringToIndex:36];
    return trimmed.length > 0 ? [@"Imported · " stringByAppendingString:trimmed] : @"Imported ZIP";
}

@implementation ModrinthAPI

- (instancetype)init {
    return [super initWithURL:@"https://api.modrinth.com/v2"];
}

- (NSArray<NSDictionary *> *)loadCategoriesForProjectType:(NSString *)projectType {
    self.lastError = nil;
    NSArray *rawCategories = [self getEndpoint:@"tag/category" params:nil];
    if (![rawCategories isKindOfClass:NSArray.class]) return nil;
    NSMutableArray<NSDictionary *> *categories = [NSMutableArray new];
    NSString *requestedType = [projectType isKindOfClass:NSString.class] ? projectType : @"mod";
    NSCharacterSet *allowed = [NSCharacterSet characterSetWithCharactersInString:@"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_-"];
    for (id candidate in rawCategories) {
        if (![candidate isKindOfClass:NSDictionary.class]) continue;
        NSDictionary *raw = (NSDictionary *)candidate;
        NSString *name = [raw[@"name"] isKindOfClass:NSString.class] ? raw[@"name"] : @"";
        NSString *categoryType = [raw[@"project_type"] isKindOfClass:NSString.class] ? raw[@"project_type"] : @"";
        if (name.length == 0 || (categoryType.length > 0 && ![categoryType isEqualToString:requestedType])) continue;
        if ([name rangeOfCharacterFromSet:allowed.invertedSet].location != NSNotFound) continue;
        [categories addObject:@{@"value":name, @"name":name.capitalizedString, @"projectType":categoryType}];
    }
    [categories sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
        return [a[@"name"] localizedCaseInsensitiveCompare:b[@"name"]];
    }];
    return categories;
}

- (NSMutableArray *)searchModWithFilters:(NSDictionary<NSString *, NSString *> *)searchFilters previousPageResult:(NSMutableArray *)modrinthSearchResult {
    int limit = 50;
    self.lastError = nil;

    NSMutableString *facetString = [NSMutableString new];
    [facetString appendString:@"["];
    NSString *projectType = searchFilters[@"projectType"];
    if (projectType.length == 0) {
        projectType = [searchFilters[@"isModpack"] boolValue] ? @"modpack" : @"mod";
    }
    [facetString appendFormat:@"[\"project_type:%@\"]", projectType];
    if (searchFilters[@"mcVersion"].length > 0) {
        [facetString appendFormat:@",[\"versions:%@\"]", searchFilters[@"mcVersion"]];
    }
    if (searchFilters[@"loader"].length > 0) {
        [facetString appendFormat:@",[\"categories:%@\"]", searchFilters[@"loader"]];
    }
    NSString *category = [searchFilters[@"category"] isKindOfClass:NSString.class] ? searchFilters[@"category"] : @"";
    NSCharacterSet *allowedCategoryCharacters = [NSCharacterSet characterSetWithCharactersInString:@"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_-"];
    if (category.length > 0 && [category rangeOfCharacterFromSet:allowedCategoryCharacters.invertedSet].location == NSNotFound) {
        [facetString appendFormat:@",[\"categories:%@\"]", category];
    }
    [facetString appendString:@"]"];

    NSDictionary *params = @{
        @"facets": facetString,
        @"query": searchFilters[@"name"] ?: @"",
        @"limit": @(limit),
        @"index": searchFilters[@"sort"] ?: @"relevance",
        @"offset": @(modrinthSearchResult.count)
    };
    NSDictionary *response = [self getEndpoint:@"search" params:params];
    if (!response) return nil;

    NSMutableArray *result = modrinthSearchResult ?: [NSMutableArray new];
    for (NSDictionary *hit in response[@"hits"]) {
        BOOL isModpack = [hit[@"project_type"] isEqualToString:@"modpack"];
        [result addObject:@{
            @"apiSource": @(1), // Constant MODRINTH
            @"isModpack": @(isModpack),
            @"id": hit[@"project_id"],
            @"title": hit[@"title"],
            @"description": hit[@"description"],
            @"imageUrl": hit[@"icon_url"],
            @"downloads": hit[@"downloads"] ?: @0,
            @"author": hit[@"author"] ?: @"",
            @"categories": [hit[@"categories"] isKindOfClass:NSArray.class] ? hit[@"categories"] : @[],
            @"projectType": hit[@"project_type"] ?: @"mod"
        }.mutableCopy];
    }
    self.reachedLastPage = result.count >= [response[@"total_hits"] unsignedLongValue];
    return result;
}

- (void)loadDetailsOfMod:(NSMutableDictionary *)item {
    self.lastError = nil;
    NSArray *response = [self getEndpoint:[NSString stringWithFormat:@"project/%@/version", item[@"id"]] params:nil];
    if (![response isKindOfClass:NSArray.class]) return;

    NSMutableArray *names = [NSMutableArray new];
    NSMutableArray *mcNames = [NSMutableArray new];
    NSMutableArray *urls = [NSMutableArray new];
    NSMutableArray *hashes = [NSMutableArray new];
    NSMutableArray *sizes = [NSMutableArray new];
    NSMutableArray *versionDetails = [NSMutableArray new];

    for (NSDictionary *version in response) {
        NSArray *files = [version[@"files"] isKindOfClass:NSArray.class] ? version[@"files"] : @[];
        NSDictionary *selectedFile = nil;
        for (NSDictionary *candidate in files) {
            if ([candidate[@"primary"] boolValue]) {
                selectedFile = candidate;
                break;
            }
        }
        if (selectedFile == nil) selectedFile = files.firstObject;
        if (![selectedFile isKindOfClass:NSDictionary.class]) continue;

        NSArray *gameVersions = [version[@"game_versions"] isKindOfClass:NSArray.class] ? version[@"game_versions"] : @[];
        NSArray *loaders = [version[@"loaders"] isKindOfClass:NSArray.class] ? version[@"loaders"] : @[];
        NSDictionary *fileHashes = [selectedFile[@"hashes"] isKindOfClass:NSDictionary.class] ? selectedFile[@"hashes"] : @{};

        [names addObject:version[@"name"] ?: version[@"version_number"] ?: @"Version"];
        [mcNames addObject:gameVersions.firstObject ?: @"Unknown"];
        [urls addObject:selectedFile[@"url"] ?: @""];
        NSString *preferredHash = [fileHashes[@"sha512"] isKindOfClass:NSString.class] ? fileHashes[@"sha512"] :
            ([fileHashes[@"sha256"] isKindOfClass:NSString.class] ? fileHashes[@"sha256"] :
             ([fileHashes[@"sha1"] isKindOfClass:NSString.class] ? fileHashes[@"sha1"] : @""));
        [hashes addObject:preferredHash];
        [sizes addObject:selectedFile[@"size"] ?: @0];

        [versionDetails addObject:@{
            @"id": version[@"id"] ?: @"",
            @"project_id": version[@"project_id"] ?: item[@"id"] ?: @"",
            @"name": version[@"name"] ?: @"Version",
            @"version_number": version[@"version_number"] ?: @"",
            @"game_versions": gameVersions,
            @"loaders": loaders,
            @"dependencies": version[@"dependencies"] ?: @[],
            @"files": files,
            @"primaryFile": selectedFile
        }];
    }

    item[@"versionNames"] = names;
    item[@"mcVersionNames"] = mcNames;
    item[@"versionSizes"] = sizes;
    item[@"versionUrls"] = urls;
    item[@"versionHashes"] = hashes;
    item[@"versionDetails"] = versionDetails;
    item[@"versionDetailsLoaded"] = @(YES);
}


- (void)installPlainGameArchiveAtPath:(NSString *)packagePath
                      destinationPath:(NSString *)destPath
                           downloader:(MinecraftResourceDownloadTask *)downloader {
    NSError *workError = nil;
    __block NSDictionary *selectedProfile = nil;
    void (^captureSelectedProfile)(void) = ^{
        selectedProfile = [PLProfiles.current.selectedProfile copy] ?: @{};
    };
    if (NSThread.isMainThread) captureSelectedProfile();
    else dispatch_sync(dispatch_get_main_queue(), captureSelectedProfile);
    NSString *sourceGameDirectory = [ZLauncherGameDataUtils gameDataDirectoryForProfile:selectedProfile error:&workError];
    NSString *versionID = [selectedProfile[@"lastVersionId"] isKindOfClass:NSString.class]
        ? selectedProfile[@"lastVersionId"] : nil;
    if ([versionID isEqualToString:@"latest-release"]) versionID = getPrefObject(@"internal.latest_version.release");
    else if ([versionID isEqualToString:@"latest-snapshot"]) versionID = getPrefObject(@"internal.latest_version.snapshot");

    NSString *instancesBase = [ZLauncherGameDataUtils instancesBaseDirectory];
    if (sourceGameDirectory.length == 0 || instancesBase.length == 0 ||
        ![ZLauncherGameDataUtils isPath:sourceGameDirectory insideDirectory:instancesBase] ||
        !ZLauncherIsSafeVersionComponent(versionID)) {
        [NSFileManager.defaultManager removeItemAtPath:destPath error:nil];
        [NSFileManager.defaultManager removeItemAtPath:packagePath error:nil];
        [downloader finishDownloadWithErrorString:workError.localizedDescription ?: @"A plain ZIP uses the currently selected installation's Minecraft version and loader. Select a valid installed version first, then import again."];
        return;
    }

    NSString *sourceVersionJSON = [[sourceGameDirectory stringByAppendingPathComponent:
        [NSString stringWithFormat:@"versions/%@/%@.json", versionID, versionID]] stringByStandardizingPath];
    if (![ZLauncherGameDataUtils isPath:sourceVersionJSON insideDirectory:sourceGameDirectory] ||
        ![NSFileManager.defaultManager fileExistsAtPath:sourceVersionJSON]) {
        [NSFileManager.defaultManager removeItemAtPath:destPath error:nil];
        [NSFileManager.defaultManager removeItemAtPath:packagePath error:nil];
        [downloader finishDownloadWithErrorString:[NSString stringWithFormat:@"The selected installation does not have metadata for %@ yet. Install that Minecraft version and its loader before importing a plain ZIP.", versionID]];
        return;
    }

    UZKArchive *archive = [[UZKArchive alloc] initWithPath:packagePath error:&workError];
    if (!archive || workError) {
        [NSFileManager.defaultManager removeItemAtPath:destPath error:nil];
        [NSFileManager.defaultManager removeItemAtPath:packagePath error:nil];
        [downloader finishDownloadWithErrorString:workError.localizedDescription ?: @"The ZIP archive could not be opened."];
        return;
    }

    if (![NSFileManager.defaultManager createDirectoryAtPath:destPath
                                withIntermediateDirectories:YES
                                                 attributes:nil
                                                      error:&workError]) {
        [NSFileManager.defaultManager removeItemAtPath:packagePath error:nil];
        [downloader finishDownloadWithErrorString:workError.localizedDescription ?: @"Could not create an isolated installation for this ZIP."];
        return;
    }

    [ModpackUtils archive:archive extractGameContentsToPath:destPath error:&workError];
    if (!workError) {
        NSMutableSet<NSString *> *visited = [NSMutableSet set];
        if (!ZLCopyRawPackVersionMetadata(sourceGameDirectory, destPath, versionID, 0, visited, &workError) && !workError) {
            workError = ZLRawModpackImportError(5, @"Could not copy the selected Minecraft version metadata into the new installation.");
        }
    }
    if (workError) {
        [NSFileManager.defaultManager removeItemAtPath:destPath error:nil];
        [NSFileManager.defaultManager removeItemAtPath:packagePath error:nil];
        [downloader finishDownloadWithErrorString:workError.localizedDescription ?: @"The ZIP import failed. No partial installation was kept."];
        return;
    }

    NSString *standardBase = instancesBase.stringByStandardizingPath;
    NSString *standardDestination = destPath.stringByStandardizingPath;
    if (![ZLauncherGameDataUtils isPath:standardDestination insideDirectory:standardBase] ||
        standardDestination.length <= standardBase.length + 1) {
        [NSFileManager.defaultManager removeItemAtPath:destPath error:nil];
        [NSFileManager.defaultManager removeItemAtPath:packagePath error:nil];
        [downloader finishDownloadWithErrorString:@"The new ZIP installation path could not be made relative to the installations directory."];
        return;
    }

    NSString *relativeGameDir = [standardDestination substringFromIndex:standardBase.length + 1];
    if (![ModpackUtils isSafeRelativePath:relativeGameDir]) {
        [NSFileManager.defaultManager removeItemAtPath:destPath error:nil];
        [NSFileManager.defaultManager removeItemAtPath:packagePath error:nil];
        [downloader finishDownloadWithErrorString:@"The imported ZIP installation path failed validation."];
        return;
    }

    __block BOOL profileCreated = NO;
    __block NSString *profileCreationError = nil;
    __block NSString *createdProfileName = nil;
    void (^createProfile)(void) = ^{
        if (downloader.progress.cancelled) return;
        NSString *profileName = ZLSafeImportedPackProfileName(packagePath.lastPathComponent);
        NSString *baseName = profileName;
        NSUInteger suffix = 2;
        while (PLProfiles.current.profiles[profileName] != nil) {
            profileName = [NSString stringWithFormat:@"%@ (%lu)", baseName, (unsigned long)suffix++];
            if (suffix > 10000) {
                profileCreationError = @"Too many installations already use imported ZIP names.";
                return;
            }
        }
        createdProfileName = profileName;

        NSMutableDictionary *newProfile = [NSMutableDictionary dictionary];
        for (NSString *key in @[@"javaVersion", @"renderer", @"defaultTouchCtrl", @"defaultGamepadCtrl", @"javaArgs"]) {
            id value = selectedProfile[key];
            if (value != nil) newProfile[key] = value;
        }
        newProfile[@"gameDir"] = relativeGameDir;
        newProfile[@"name"] = profileName;
        newProfile[@"lastVersionId"] = versionID;
        PLProfiles.current.profiles[profileName] = newProfile;
        PLProfiles.current.selectedProfileName = profileName;
        [PLProfiles.current save];
        profileCreated = YES;
    };
    if (NSThread.isMainThread) createProfile();
    else dispatch_sync(dispatch_get_main_queue(), createProfile);
    if (!profileCreated) {
        if (!downloader.progress.cancelled) {
            [downloader finishDownloadWithErrorString:profileCreationError ?: @"The imported ZIP profile could not be created safely."];
        }
        return;
    }

    [NSFileManager.defaultManager removeItemAtPath:packagePath error:nil];
    NSLog(@"[ZLauncherModpack] Imported plain ZIP %@ using Minecraft %@ from the previously selected profile into isolated installation %@.",
          packagePath.lastPathComponent, versionID, createdProfileName);
    [downloader completeModpackPreparation];
}

- (void)downloader:(MinecraftResourceDownloadTask *)downloader submitDownloadTasksFromPackage:(NSString *)packagePath toPath:(NSString *)destPath {
    NSError *error = nil;
    UZKArchive *archive = [[UZKArchive alloc] initWithPath:packagePath error:&error];
    NSArray<UZKFileInfo *> *archiveEntries = archive ? [archive listFileInfo:&error] : nil;
    if (!archive || error || ![archiveEntries isKindOfClass:NSArray.class] || archiveEntries.count > 10000) {
        [downloader finishDownloadWithErrorString:[NSString stringWithFormat:@"Failed to inspect modpack archive: %@", error.localizedDescription ?: @"invalid ZIP or too many entries"]];
        return;
    }

    UZKFileInfo *indexEntry = nil;
    NSUInteger indexMatches = 0;
    NSUInteger curseForgeManifestMatches = 0;
    for (UZKFileInfo *entry in archiveEntries) {
        if ([entry.filename isEqualToString:@"modrinth.index.json"]) {
            indexMatches += 1;
            indexEntry = entry;
        } else if ([entry.filename isEqualToString:@"manifest.json"]) {
            curseForgeManifestMatches += 1;
        }
    }

    NSData *indexData = nil;
    id parsedIndex = nil;
    if (indexMatches == 1 && indexEntry && !indexEntry.isDirectory &&
        !indexEntry.isEncryptedWithPassword &&
        (indexEntry.posixPermissions & S_IFMT) != S_IFLNK &&
        indexEntry.uncompressedSize > 0 &&
        indexEntry.uncompressedSize <= 4ULL * 1024ULL * 1024ULL) {
        indexData = [archive extractData:indexEntry error:&error];
        if (indexData.length > 0 && indexData.length <= 4ULL * 1024ULL * 1024ULL) {
            parsedIndex = [NSJSONSerialization JSONObjectWithData:indexData options:kNilOptions error:&error];
        }
    }

    if (indexMatches > 1) {
        [downloader finishDownloadWithErrorString:@"The ZIP contains duplicate Modrinth index files and cannot be imported safely."];
        return;
    }

    if (error || ![parsedIndex isKindOfClass:NSDictionary.class]) {
        if (curseForgeManifestMatches > 0) {
            CurseForgeAPI *curseForge = [CurseForgeAPI new];
            [curseForge downloader:downloader submitDownloadTasksFromPackage:packagePath toPath:destPath];
        } else if (indexMatches > 0) {
            [downloader finishDownloadWithErrorString:@"The ZIP contains modrinth.index.json, but the manifest is invalid, encrypted, too large or unsupported. The archive was not installed."];
        } else {
            // A plain game-folder ZIP is imported into a new isolated profile using the
            // currently selected Minecraft version and loader. The version JSON chain is
            // copied, while libraries and assets are downloaded/verified by the normal
            // launcher path when that installation is first started.
            [self installPlainGameArchiveAtPath:packagePath destinationPath:destPath downloader:downloader];
        }
        return;
    }

    NSDictionary *indexDict = parsedIndex;
    NSArray *indexFiles = [indexDict[@"files"] isKindOfClass:NSArray.class] ? indexDict[@"files"] : nil;
    NSDictionary *dependencies = [indexDict[@"dependencies"] isKindOfClass:NSDictionary.class] ? indexDict[@"dependencies"] : nil;
    NSString *packName = [indexDict[@"name"] isKindOfClass:NSString.class] ? [indexDict[@"name"] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] : nil;
    NSString *minecraftVersion = [dependencies[@"minecraft"] isKindOfClass:NSString.class] ? dependencies[@"minecraft"] : nil;
    NSNumber *formatVersion = [indexDict[@"formatVersion"] isKindOfClass:NSNumber.class] ? indexDict[@"formatVersion"] : nil;
    if (formatVersion.integerValue != 1 ||
        ![indexDict[@"game"] isKindOfClass:NSString.class] ||
        ![indexDict[@"game"] isEqualToString:@"minecraft"] ||
        indexFiles == nil || dependencies == nil || packName.length == 0 ||
        packName.length > 80 || !ZLauncherIsSafeVersionComponent(minecraftVersion)) {
        [downloader finishDownloadWithErrorString:@"This .mrpack manifest is missing required Minecraft fields or uses an unsupported format version."];
        return;
    }

    NSString *fabricVersion = [dependencies[@"fabric-loader"] isKindOfClass:NSString.class] ? dependencies[@"fabric-loader"] : nil;
    NSString *quiltVersion = [dependencies[@"quilt-loader"] isKindOfClass:NSString.class] ? dependencies[@"quilt-loader"] : nil;
    if ((dependencies[@"fabric-loader"] && !ZLauncherIsSafeVersionComponent(fabricVersion)) ||
        (dependencies[@"quilt-loader"] && !ZLauncherIsSafeVersionComponent(quiltVersion)) ||
        (fabricVersion.length > 0 && quiltVersion.length > 0)) {
        [downloader finishDownloadWithErrorString:@"The modpack contains an invalid or conflicting loader version declaration."];
        return;
    }

    if (dependencies[@"forge"] || dependencies[@"neoforge"]) {
        [downloader finishDownloadWithErrorString:@"This modpack requires Forge or NeoForge. Z Launcher can download and run their installers manually, but automatic Forge/NeoForge installation from .mrpack files is not yet connected. No modpack files were installed."];
        return;
    }

    NSString *instancesBase = [ZLauncherGameDataUtils instancesBaseDirectory];
    if (instancesBase.length == 0 ||
        ![destPath isKindOfClass:NSString.class] || !destPath.isAbsolutePath ||
        [destPath.stringByStandardizingPath isEqualToString:instancesBase.stringByStandardizingPath] ||
        ![ZLauncherGameDataUtils isPath:destPath insideDirectory:instancesBase] ||
        ZLauncherModpackPathHasSymlink(destPath, instancesBase)) {
        [downloader finishDownloadWithErrorString:@"The modpack installation folder is outside the validated instances directory or crosses a symbolic link."];
        return;
    }

    BOOL isDirectory = NO;
    if (![NSFileManager.defaultManager fileExistsAtPath:destPath isDirectory:&isDirectory]) {
        if (![NSFileManager.defaultManager createDirectoryAtPath:destPath withIntermediateDirectories:YES attributes:nil error:&error]) {
            [downloader finishDownloadWithErrorString:[NSString stringWithFormat:@"Could not create the modpack installation folder: %@", error.localizedDescription ?: @"unknown filesystem error"]];
            return;
        }
        isDirectory = YES;
    }
    NSDictionary *rootAttributes = [NSFileManager.defaultManager attributesOfItemAtPath:destPath error:&error];
    if (!isDirectory || [rootAttributes[NSFileType] isEqualToString:NSFileTypeSymbolicLink] ||
        ZLauncherModpackPathHasSymlink(destPath, destPath)) {
        [downloader finishDownloadWithErrorString:@"The modpack installation folder is not a safe directory."];
        return;
    }

    NSMutableArray<NSDictionary *> *downloadPlan = [NSMutableArray array];
    NSMutableSet<NSString *> *seenPaths = [NSMutableSet set];
    unsigned long long totalPublishedBytes = 0;
    const unsigned long long maximumPackFileBytes = 2ULL * 1024ULL * 1024ULL * 1024ULL;
    const unsigned long long maximumPackBytes = 20ULL * 1024ULL * 1024ULL * 1024ULL;

    for (id candidate in indexFiles) {
        if (![candidate isKindOfClass:NSDictionary.class]) {
            [downloader finishDownloadWithErrorString:@"The modpack manifest contains an invalid file entry."];
            return;
        }
        NSDictionary *indexFile = candidate;
        NSDictionary *environment = [indexFile[@"env"] isKindOfClass:NSDictionary.class] ? indexFile[@"env"] : @{};
        NSString *clientEnvironment = [environment[@"client"] isKindOfClass:NSString.class] ? environment[@"client"] : @"required";
        if ([clientEnvironment isEqualToString:@"unsupported"]) continue;

        NSString *relativePath = [indexFile[@"path"] isKindOfClass:NSString.class] ? indexFile[@"path"] : nil;
        if (![ModpackUtils isSafeRelativePath:relativePath]) {
            [downloader finishDownloadWithErrorString:[NSString stringWithFormat:@"The modpack contains an unsafe file path: %@", relativePath ?: @"(missing)"]];
            return;
        }
        NSString *canonicalPath = [[relativePath precomposedStringWithCanonicalMapping] lowercaseString];
        if ([seenPaths containsObject:canonicalPath]) {
            [downloader finishDownloadWithErrorString:[NSString stringWithFormat:@"The modpack lists the same file path more than once: %@", relativePath]];
            return;
        }
        [seenPaths addObject:canonicalPath];

        NSArray *downloadURLs = [indexFile[@"downloads"] isKindOfClass:NSArray.class] ? indexFile[@"downloads"] : @[];
        NSString *urlString = nil;
        for (id urlCandidate in downloadURLs) {
            if (![urlCandidate isKindOfClass:NSString.class]) continue;
            NSURL *url = [NSURL URLWithString:urlCandidate];
            if ([url.scheme.lowercaseString isEqualToString:@"https"] && url.host.length > 0 &&
                url.user.length == 0 && url.password.length == 0) {
                urlString = urlCandidate;
                break;
            }
        }
        if (urlString.length == 0) {
            [downloader finishDownloadWithErrorString:[NSString stringWithFormat:@"No valid credential-free HTTPS download URL was supplied for %@.", relativePath]];
            return;
        }

        NSDictionary *hashes = [indexFile[@"hashes"] isKindOfClass:NSDictionary.class] ? indexFile[@"hashes"] : @{};
        NSString *sha1 = [hashes[@"sha1"] isKindOfClass:NSString.class] ? hashes[@"sha1"] : @"";
        NSString *sha512 = [hashes[@"sha512"] isKindOfClass:NSString.class] ? hashes[@"sha512"] : @"";
        NSCharacterSet *invalidHex = [NSCharacterSet characterSetWithCharactersInString:@"0123456789abcdefABCDEF"].invertedSet;
        if (sha1.length != 40 || sha512.length != 128 ||
            [sha1 rangeOfCharacterFromSet:invalidHex].location != NSNotFound ||
            [sha512 rangeOfCharacterFromSet:invalidHex].location != NSNotFound) {
            [downloader finishDownloadWithErrorString:[NSString stringWithFormat:@"The Modrinth modpack file %@ is missing its required SHA-1/SHA-512 hashes or contains malformed checksum data.", relativePath]];
            return;
        }
        // Verify against the stronger mandatory digest; SHA-1 is validated for
        // format compatibility with the published Modrinth index specification.
        NSString *sha = sha512;

        NSNumber *fileSize = [indexFile[@"fileSize"] isKindOfClass:NSNumber.class] ? indexFile[@"fileSize"] : nil;
        if (!fileSize || fileSize.longLongValue < 0 ||
            fileSize.unsignedLongLongValue > maximumPackFileBytes ||
            totalPublishedBytes > maximumPackBytes - fileSize.unsignedLongLongValue) {
            [downloader finishDownloadWithErrorString:[NSString stringWithFormat:@"The published file size is missing, invalid, or exceeds the safe modpack limit: %@.", relativePath]];
            return;
        }
        totalPublishedBytes += fileSize.unsignedLongLongValue;

        NSString *filePath = [[destPath stringByAppendingPathComponent:relativePath] stringByStandardizingPath];
        if (![ZLauncherGameDataUtils isPath:filePath insideDirectory:destPath] ||
            ZLauncherModpackPathHasSymlink(filePath, destPath) ||
            ZLauncherModpackPathHasSymlink(filePath.stringByDeletingLastPathComponent, destPath)) {
            [downloader finishDownloadWithErrorString:[NSString stringWithFormat:@"The modpack file path escapes the installation or crosses a symbolic link: %@", relativePath]];
            return;
        }
        NSDictionary *existingAttributes = [NSFileManager.defaultManager attributesOfItemAtPath:filePath error:nil];
        if ([existingAttributes[NSFileType] isEqualToString:NSFileTypeDirectory]) {
            [downloader finishDownloadWithErrorString:[NSString stringWithFormat:@"A folder already exists where the modpack expects a file: %@", relativePath]];
            return;
        }

        [downloadPlan addObject:@{
            @"path": relativePath,
            @"url": urlString,
            @"sha": sha,
            @"size": fileSize,
            @"destination": filePath
        }];
    }

    for (NSString *filePath in seenPaths) {
        NSArray<NSString *> *components = [filePath componentsSeparatedByString:@"/"];
        if (components.count < 2) continue;
        NSMutableArray<NSString *> *parents = [NSMutableArray array];
        for (NSUInteger index = 0; index + 1 < components.count; index++) {
            [parents addObject:components[index]];
            NSString *parent = [[parents componentsJoinedByString:@"/"] lowercaseString];
            if ([seenPaths containsObject:parent]) {
                [downloader finishDownloadWithErrorString:[NSString stringWithFormat:@"A modpack file conflicts with a child path: %@", filePath]];
                return;
            }
        }
    }

    if (downloader.progress.cancelled) return;

    // Extract both override trees before network writes. This prevents concurrent
    // downloads from racing with archive files that target the same instance path.
    [ModpackUtils archive:archive extractDirectory:@"overrides" toPath:destPath error:&error];
    if (error) {
        [downloader finishDownloadWithErrorString:[NSString stringWithFormat:@"Failed to extract overrides from modpack package: %@", error.localizedDescription]];
        return;
    }

    [ModpackUtils archive:archive extractDirectory:@"client-overrides" toPath:destPath error:&error];
    if (error) {
        [downloader finishDownloadWithErrorString:[NSString stringWithFormat:@"Failed to extract client-overrides from modpack package: %@", error.localizedDescription]];
        return;
    }

    if (downloader.progress.cancelled) return;

    for (NSDictionary *item in downloadPlan) {
        if (downloader.progress.cancelled) return;
        NSURLSessionDownloadTask *task = [downloader createDownloadTask:item[@"url"]
                                                                    size:(NSUInteger)[item[@"size"] unsignedLongLongValue]
                                                                    sha:item[@"sha"]
                                                                altName:item[@"path"]
                                                                 toPath:item[@"destination"]];
        if (task) {
            // createDownloadTask registers the byte-counted NSProgress child and display row.
            [task resume];
        } else if (downloader.progress.cancelled) {
            return;
        }
    }

    [NSFileManager.defaultManager removeItemAtPath:packagePath error:nil];

    NSDictionary<NSString *, NSString *> *depInfo = [ModpackUtils infoForDependencies:dependencies];

    NSString *standardBase = instancesBase.stringByStandardizingPath;
    NSString *standardDestination = destPath.stringByStandardizingPath;
    if (![ZLauncherGameDataUtils isPath:standardDestination insideDirectory:standardBase] ||
        standardDestination.length <= standardBase.length + 1) {
        [downloader finishDownloadWithErrorString:@"The new modpack profile path could not be made relative to the installations directory."];
        return;
    }
    NSString *relativeGameDir = [standardDestination substringFromIndex:standardBase.length + 1];
    if (![ModpackUtils isSafeRelativePath:relativeGameDir]) {
        [downloader finishDownloadWithErrorString:@"The new modpack profile contains an unsafe game-data path."];
        return;
    }

    __block BOOL profileCreated = NO;
    __block NSString *profileCreationError = nil;
    void (^createProfile)(void) = ^{
        if (downloader.progress.cancelled) return;
        NSString *profileName = packName;
        NSUInteger suffix = 2;
        while (PLProfiles.current.profiles[profileName] != nil) {
            profileName = [NSString stringWithFormat:@"%@ (%lu)", packName, (unsigned long)suffix++];
            if (suffix > 10000) {
                profileCreationError = @"Too many installations already use this modpack name.";
                return;
            }
        }

        NSDictionary *selectedProfile = [PLProfiles.current.selectedProfile copy] ?: @{};
        NSMutableDictionary *newProfile = [NSMutableDictionary new];
        for (NSString *key in @[@"javaVersion", @"renderer", @"defaultTouchCtrl", @"defaultGamepadCtrl", @"javaArgs"]) {
            id value = selectedProfile[key];
            if (value != nil) newProfile[key] = value;
        }
        newProfile[@"gameDir"] = relativeGameDir;
        newProfile[@"name"] = profileName;
        newProfile[@"lastVersionId"] = depInfo[@"id"] ?: minecraftVersion;
        newProfile[@"zlauncher.modpackProvider"] = @"Modrinth";

        NSString *tmpIconPath = [NSTemporaryDirectory() stringByAppendingPathComponent:@"icon.png"];
        NSData *iconData = [NSData dataWithContentsOfFile:tmpIconPath];
        if (iconData.length > 0) {
            newProfile[@"icon"] = [NSString stringWithFormat:@"data:image/png;base64,%@", [iconData base64EncodedStringWithOptions:0]];
        }

        PLProfiles.current.profiles[profileName] = newProfile;
        PLProfiles.current.selectedProfileName = profileName;
        [PLProfiles.current save];
        profileCreated = YES;
    };
    if (NSThread.isMainThread) createProfile();
    else dispatch_sync(dispatch_get_main_queue(), createProfile);
    if (!profileCreated) {
        if (!downloader.progress.cancelled) {
            [downloader finishDownloadWithErrorString:profileCreationError ?: @"The modpack profile could not be created safely."];
        }
        return;
    }

    if ([depInfo[@"json"] isKindOfClass:NSString.class] && [depInfo[@"json"] length] > 0) {
        NSString *versionDirectory = [destPath stringByAppendingPathComponent:
            [NSString stringWithFormat:@"versions/%@", depInfo[@"id"]]];
        NSString *jsonPath = [versionDirectory stringByAppendingPathComponent:
            [NSString stringWithFormat:@"%@.json", depInfo[@"id"]]];
        NSURLSessionDownloadTask *task = [downloader createDownloadTask:depInfo[@"json"]
                                                                    size:0
                                                                     sha:nil
                                                                 altName:nil
                                                                   toPath:jsonPath
                                                                 success:^{
            [downloader completeModpackPreparation];
        }];
        if (task) {
            [task resume];
        } else if (!downloader.progress.cancelled) {
            [downloader completeModpackPreparation];
        }
    } else {
        [downloader completeModpackPreparation];
    }
}

@end
