#include <string.h>

#import "MinecraftResourceDownloadTask.h"
#import "ModrinthAPI.h"
#import "PLProfiles.h"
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

@implementation ModrinthAPI

- (instancetype)init {
    return [super initWithURL:@"https://api.modrinth.com/v2"];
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

- (void)downloader:(MinecraftResourceDownloadTask *)downloader submitDownloadTasksFromPackage:(NSString *)packagePath toPath:(NSString *)destPath {
    NSError *error = nil;
    UZKArchive *archive = [[UZKArchive alloc] initWithPath:packagePath error:&error];
    if (!archive || error) {
        [downloader finishDownloadWithErrorString:[NSString stringWithFormat:@"Failed to open modpack package: %@", error.localizedDescription ?: @"invalid archive"]];
        return;
    }

    NSData *indexData = [archive extractDataFromFile:@"modrinth.index.json" error:&error];
    id parsedIndex = indexData ? [NSJSONSerialization JSONObjectWithData:indexData options:kNilOptions error:&error] : nil;
    if (error || ![parsedIndex isKindOfClass:NSDictionary.class]) {
        NSData *curseForgeManifest = [archive extractDataFromFile:@"manifest.json" error:nil];
        NSString *message = curseForgeManifest.length > 0
            ? @"This is a CurseForge export ZIP. Automatic downloads require the official CurseForge API and a user-configured API key, which is not set up yet. No files were installed."
            : @"This ZIP does not contain a root modrinth.index.json manifest. Import a Modrinth .mrpack (or a ZIP exported in Modrinth format). Raw ZIPs need a Minecraft version and loader selection before they can be installed.";
        [downloader finishDownloadWithErrorString:message];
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
            if ([url.scheme.lowercaseString isEqualToString:@"https"] && url.host.length > 0) {
                urlString = urlCandidate;
                break;
            }
        }
        if (urlString.length == 0) {
            [downloader finishDownloadWithErrorString:[NSString stringWithFormat:@"No valid HTTPS download URL was supplied for %@.", relativePath]];
            return;
        }

        NSDictionary *hashes = [indexFile[@"hashes"] isKindOfClass:NSDictionary.class] ? indexFile[@"hashes"] : @{};
        NSString *sha = [hashes[@"sha512"] isKindOfClass:NSString.class] ? hashes[@"sha512"] :
            ([hashes[@"sha256"] isKindOfClass:NSString.class] ? hashes[@"sha256"] :
             ([hashes[@"sha1"] isKindOfClass:NSString.class] ? hashes[@"sha1"] : @""));
        if (sha.length > 0) {
            NSRegularExpression *hexPattern = [NSRegularExpression regularExpressionWithPattern:@"^[0-9a-fA-F]+$" options:0 error:nil];
            NSUInteger expectedLength = sha.length == 128 ? 128 : (sha.length == 64 ? 64 : (sha.length == 40 ? 40 : 0));
            if (expectedLength == 0 || [hexPattern numberOfMatchesInString:sha options:0 range:NSMakeRange(0, sha.length)] != 1) {
                [downloader finishDownloadWithErrorString:[NSString stringWithFormat:@"The modpack published an unsupported checksum for %@.", relativePath]];
                return;
            }
        }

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

    [NSFileManager.defaultManager removeItemAtPath:packagePath error:nil];

    NSDictionary<NSString *, NSString *> *depInfo = [ModpackUtils infoForDependencies:dependencies];

    NSString *profileName = packName;
    NSUInteger suffix = 2;
    while (PLProfiles.current.profiles[profileName] != nil) {
        NSString *candidate = [NSString stringWithFormat:@"%@ (%lu)", packName, (unsigned long)suffix++];
        profileName = candidate;
        if (suffix > 10000) {
            [downloader finishDownloadWithErrorString:@"Too many installations already use this modpack name."];
            return;
        }
    }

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

    NSString *tmpIconPath = [NSTemporaryDirectory() stringByAppendingPathComponent:@"icon.png"];
    PLProfiles.current.profiles[profileName] = @{
        @"gameDir": relativeGameDir,
        @"name": profileName,
        @"lastVersionId": depInfo[@"id"] ?: minecraftVersion,
        @"icon": [NSString stringWithFormat:@"data:image/png;base64,%@",
            [[NSData dataWithContentsOfFile:tmpIconPath] base64EncodedStringWithOptions:0] ?: @""]
    }.mutableCopy;
    PLProfiles.current.selectedProfileName = profileName;
    [PLProfiles.current save];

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
