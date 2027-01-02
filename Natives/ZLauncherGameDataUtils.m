#import "ZLauncherGameDataUtils.h"
#import "LauncherPreferences.h"
#include <string.h>
#include <errno.h>
#include <sys/stat.h>


static BOOL ZLVersionDataError(NSError **error, NSInteger code, NSString *message) {
    if (error) *error = [NSError errorWithDomain:@"ZLauncherGameData" code:code
        userInfo:@{NSLocalizedDescriptionKey:message}];
    return NO;
}

static BOOL ZLValidateVersionDataTreeAtPath(NSString *path, NSString *root, NSError **error) {
    NSMutableArray<NSDictionary *> *pending = [NSMutableArray arrayWithObject:@{@"path":path, @"depth":@0}];
    NSUInteger inspected = 0;
    while (pending.count > 0) {
        NSDictionary *item = pending.lastObject;
        [pending removeLastObject];
        NSString *current = item[@"path"];
        NSUInteger depth = [item[@"depth"] unsignedIntegerValue];
        if (++inspected > 50000 || depth > 64 ||
            ![ZLauncherGameDataUtils isPath:current insideDirectory:root]) {
            return ZLVersionDataError(error, 20, @"The legacy game data is too large or contains an unsafe path. The original data was left untouched.");
        }
        struct stat info;
        if (lstat(current.fileSystemRepresentation, &info) != 0) {
            if (error) *error = [NSError errorWithDomain:NSPOSIXErrorDomain code:errno userInfo:nil];
            return NO;
        }
        if (S_ISLNK(info.st_mode)) {
            return ZLVersionDataError(error, 21, @"A symbolic link was found in the legacy game data. It was not copied into a version folder.");
        }
        if (S_ISDIR(info.st_mode)) {
            NSArray<NSString *> *children = [NSFileManager.defaultManager contentsOfDirectoryAtPath:current error:error];
            if (![children isKindOfClass:NSArray.class]) return NO;
            for (NSString *child in children) {
                [pending addObject:@{@"path":[current stringByAppendingPathComponent:child], @"depth":@(depth + 1)}];
            }
        } else if (!S_ISREG(info.st_mode)) {
            return ZLVersionDataError(error, 22, @"A special file was found in the legacy game data. It was not copied.");
        }
    }
    return YES;
}

static BOOL ZLCopyLegacyVersionDataItem(NSString *name, NSString *sourceRoot,
                                        NSString *versionRoot, NSError **error) {
    NSString *source = [sourceRoot stringByAppendingPathComponent:name];
    NSString *destination = [versionRoot stringByAppendingPathComponent:name];
    struct stat sourceInfo;
    if (lstat(source.fileSystemRepresentation, &sourceInfo) != 0) {
        return errno == ENOENT ? YES : ZLVersionDataError(error, errno, @"Could not inspect the existing shared game data.");
    }
    struct stat destinationInfo;
    if (lstat(destination.fileSystemRepresentation, &destinationInfo) == 0) {
        if (S_ISLNK(destinationInfo.st_mode) ||
            (!S_ISDIR(destinationInfo.st_mode) && !S_ISREG(destinationInfo.st_mode)) ||
            !ZLValidateVersionDataTreeAtPath(destination, versionRoot, error)) {
            return ZLVersionDataError(error, 23, @"Existing version data is unsafe and was not overwritten.");
        }
        return YES;
    }
    if (errno != ENOENT) return ZLVersionDataError(error, errno, @"Could not inspect the target version data folder.");
    if (![ZLauncherGameDataUtils isPath:source insideDirectory:sourceRoot] ||
        ![ZLauncherGameDataUtils isPath:destination insideDirectory:versionRoot] ||
        !ZLValidateVersionDataTreeAtPath(source, sourceRoot, error)) return NO;
    NSString *staging = [versionRoot stringByAppendingPathComponent:
        [NSString stringWithFormat:@".zlauncher-migration-%@", NSUUID.UUID.UUIDString]];
    if (![ZLauncherGameDataUtils isPath:staging insideDirectory:versionRoot]) {
        return ZLVersionDataError(error, 27, @"The migration staging path failed validation.");
    }
    NSFileManager *manager = NSFileManager.defaultManager;
    NSError *copyError = nil;
    if (![manager copyItemAtPath:source toPath:staging error:&copyError]) {
        if (error) *error = copyError;
        return NO;
    }
    if (!ZLValidateVersionDataTreeAtPath(staging, versionRoot, error)) {
        [manager removeItemAtPath:staging error:nil];
        return NO;
    }
    if (![manager moveItemAtPath:staging toPath:destination error:&copyError]) {
        [manager removeItemAtPath:staging error:nil];
        if (error) *error = copyError;
        return NO;
    }
    return YES;
}

static NSString *ZLResolvedVersionIdentifier(NSString *raw) {
    NSString *resolved = [raw isKindOfClass:NSString.class] ? raw : @"";
    if ([resolved isEqualToString:@"latest-release"]) {
        NSString *latest = getPrefObject(@"internal.latest_version.release");
        if (latest.length > 0) resolved = latest;
    } else if ([resolved isEqualToString:@"latest-snapshot"]) {
        NSString *latest = getPrefObject(@"internal.latest_version.snapshot");
        if (latest.length > 0) resolved = latest;
    }

    NSCharacterSet *pathSeparators = [NSCharacterSet characterSetWithCharactersInString:@"/\\:"];
    if (resolved.length == 0 || resolved.length > 128 ||
        [resolved rangeOfCharacterFromSet:pathSeparators].location != NSNotFound ||
        [resolved rangeOfCharacterFromSet:NSCharacterSet.controlCharacterSet].location != NSNotFound ||
        [resolved isEqualToString:@"."] || [resolved isEqualToString:@".."]) return nil;
    return resolved;
}

static BOOL ZLMigrateSharedVersionDataIfNeeded(NSDictionary *profile, NSString *base,
                                                NSString *versionRoot, NSString *versionID,
                                                NSError **error) {
    NSString *markerPath = [versionRoot stringByAppendingPathComponent:@".zlauncher-version-data-v1.json"];
    struct stat markerInfo;
    if (lstat(markerPath.fileSystemRepresentation, &markerInfo) == 0) {
        if (S_ISLNK(markerInfo.st_mode) || !S_ISREG(markerInfo.st_mode)) {
            return ZLVersionDataError(error, 24, @"The version-data migration marker is unsafe.");
        }
        NSData *data = [NSData dataWithContentsOfFile:markerPath];
        NSDictionary *marker = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
        if ([marker isKindOfClass:NSDictionary.class] &&
            [marker[@"formatVersion"] integerValue] == 1 &&
            [marker[@"versionIdentifier"] isEqualToString:versionID]) return YES;
        return ZLVersionDataError(error, 25, @"The version-data migration marker is invalid. Existing data was not changed.");
    }
    if (errno != ENOENT) return ZLVersionDataError(error, errno, @"Could not inspect the version-data migration marker.");

    NSString *sourceVersion = [profile[@"versionIsolationSourceVersion"] isKindOfClass:NSString.class]
        ? profile[@"versionIsolationSourceVersion"]
        : ([profile[@"lastVersionId"] isKindOfClass:NSString.class] ? profile[@"lastVersionId"] : @"");
    sourceVersion = ZLResolvedVersionIdentifier(sourceVersion) ?: sourceVersion;
    if ([sourceVersion isEqualToString:versionID]) {
        // Migrate the old shared data only into the version it belonged to.
        // New versions start clean instead of inheriting incompatible mods/config.
        for (NSString *name in @[@"saves", @"mods", @"config", @"resourcepacks", @"shaderpacks",
                                 @"screenshots", @"options.txt", @"optionsof.txt", @"servers.dat"]) {
            if (!ZLCopyLegacyVersionDataItem(name, base, versionRoot, error)) return NO;
        }
    }

    NSDictionary *marker = @{
        @"formatVersion":@1,
        @"versionIdentifier":versionID,
        @"legacySourceVersion":sourceVersion ?: @"",
        @"createdAt":[NSDate date].description ?: @""
    };
    NSError *serializationError = nil;
    NSData *markerData = [NSJSONSerialization dataWithJSONObject:marker options:0 error:&serializationError];
    if (!markerData || ![markerData writeToFile:markerPath options:NSDataWritingAtomic error:&serializationError]) {
        if (error) *error = serializationError ?: [NSError errorWithDomain:@"ZLauncherGameData" code:26
            userInfo:@{NSLocalizedDescriptionKey:@"Could not save the version-data migration marker."}];
        return NO;
    }
    NSLog(@"[ZLauncher] Created isolated game data for Minecraft %@. The shared source folder remains intact.", versionID);
    return YES;
}

@implementation ZLauncherGameDataUtils

+ (NSString *)baseGameVersionIdentifierForVersion:(NSString *)versionIdentifier
                           installationDirectory:(NSString *)installationDirectory {
    NSString *current = ZLResolvedVersionIdentifier(versionIdentifier);
    if (current.length == 0 || installationDirectory.length == 0) return nil;

    NSString *versionsRoot = [[installationDirectory stringByAppendingPathComponent:@"versions"] stringByStandardizingPath];
    if (![self isPath:versionsRoot insideDirectory:installationDirectory]) return nil;

    struct stat versionsInfo;
    if (lstat(versionsRoot.fileSystemRepresentation, &versionsInfo) != 0) {
        return errno == ENOENT ? current : nil;
    }
    if (S_ISLNK(versionsInfo.st_mode) || !S_ISDIR(versionsInfo.st_mode)) return nil;

    NSCharacterSet *unsafeCharacters = [NSCharacterSet characterSetWithCharactersInString:@"/\\:"];
    NSMutableSet<NSString *> *visited = [NSMutableSet set];

    // Loader profiles can inherit through another generated profile. Bound the
    // walk and reject cycles, path traversal, symlinks and oversized metadata.
    for (NSUInteger depth = 0; depth < 8; depth++) {
        if (current.length == 0 || current.length > 128 ||
            [current rangeOfCharacterFromSet:unsafeCharacters].location != NSNotFound ||
            [current rangeOfCharacterFromSet:NSCharacterSet.controlCharacterSet].location != NSNotFound ||
            [current isEqualToString:@"."] || [current isEqualToString:@".."] ||
            [visited containsObject:current]) return nil;
        [visited addObject:current];

        NSString *versionDirectory = [[versionsRoot stringByAppendingPathComponent:current] stringByStandardizingPath];
        if (![self isPath:versionDirectory insideDirectory:versionsRoot]) return nil;
        struct stat versionInfo;
        if (lstat(versionDirectory.fileSystemRepresentation, &versionInfo) != 0) {
            return errno == ENOENT ? current : nil;
        }
        if (S_ISLNK(versionInfo.st_mode) || !S_ISDIR(versionInfo.st_mode)) return nil;

        NSString *jsonPath = [versionDirectory stringByAppendingPathComponent:
            [NSString stringWithFormat:@"%@.json", current]];
        if (![self isPath:jsonPath insideDirectory:versionDirectory]) return nil;
        struct stat jsonInfo;
        if (lstat(jsonPath.fileSystemRepresentation, &jsonInfo) != 0) {
            return errno == ENOENT ? current : nil;
        }
        if (S_ISLNK(jsonInfo.st_mode) || !S_ISREG(jsonInfo.st_mode) ||
            jsonInfo.st_size <= 0 || jsonInfo.st_size > 2 * 1024 * 1024) return nil;

        NSData *jsonData = [NSData dataWithContentsOfFile:jsonPath
                                                  options:NSDataReadingMappedIfSafe
                                                    error:nil];
        NSDictionary *json = jsonData
            ? [NSJSONSerialization JSONObjectWithData:jsonData options:0 error:nil] : nil;
        if (![json isKindOfClass:NSDictionary.class]) return current;

        NSString *parent = [json[@"inheritsFrom"] isKindOfClass:NSString.class]
            ? json[@"inheritsFrom"] : nil;
        if (parent.length == 0) return current;
        current = parent;
    }

    return current;
}


+ (BOOL)isPath:(NSString *)path insideDirectory:(NSString *)directory {
    if (path.length == 0 || directory.length == 0) return NO;
    // Resolve symbolic links before checking containment. Lexical normalization
    // alone can allow a path inside the root to point outside the installation.
    NSString *root = [directory stringByResolvingSymlinksInPath].stringByStandardizingPath;
    NSString *target = [path stringByResolvingSymlinksInPath].stringByStandardizingPath;
    if ([root isEqualToString:@"/"]) return NO;
    return [target isEqualToString:root] || [target hasPrefix:[root stringByAppendingString:@"/"]];
}

+ (NSString *)instancesBaseDirectory {
    const char *home = getenv("AME_HOME");
    if (home == NULL || strlen(home) == 0) return nil;
    NSString *directoryName = getPrefObject(@"general.game_directory");
    if (![directoryName isKindOfClass:NSString.class] || directoryName.length == 0) directoryName = @"minecraft";
    NSString *instancesRoot = [[NSString stringWithFormat:@"%s/instances", home] stringByStandardizingPath];
    NSString *base = [[instancesRoot stringByAppendingPathComponent:directoryName] stringByStandardizingPath];
    if (![self isPath:base insideDirectory:instancesRoot] || [base isEqualToString:instancesRoot]) return nil;
    return base;
}

+ (NSString *)gameDataDirectoryForProfile:(NSDictionary *)profile error:(NSError **)error {
    NSString *base = [self instancesBaseDirectory];
    if (base.length == 0) {
        if (error) *error = [NSError errorWithDomain:@"ZLauncherGameData" code:1
            userInfo:@{NSLocalizedDescriptionKey:@"The configured instances directory is unavailable or invalid."}];
        return nil;
    }
    NSString *relative = profile[@"gameDir"];
    if (![relative isKindOfClass:NSString.class] || relative.length == 0) relative = @".";
    if ([relative isAbsolutePath]) {
        if (error) *error = [NSError errorWithDomain:@"ZLauncherGameData" code:2
            userInfo:@{NSLocalizedDescriptionKey:@"The installation game-data path must be relative."}];
        return nil;
    }
    NSString *target = [[base stringByAppendingPathComponent:relative] stringByStandardizingPath];
    if (![self isPath:target insideDirectory:base]) {
        if (error) *error = [NSError errorWithDomain:@"ZLauncherGameData" code:3
            userInfo:@{NSLocalizedDescriptionKey:@"The installation game-data path escapes the configured instances directory."}];
        return nil;
    }
    return target;
}

+ (NSString *)gameDataDirectoryForProfile:(NSDictionary *)profile
                        versionIdentifier:(NSString *)versionIdentifier
                                    error:(NSError **)error {
    NSString *base = [self gameDataDirectoryForProfile:profile error:error];
    if (base.length == 0) return nil;
    id isolation = profile[@"versionIsolation"];
    if ([isolation isKindOfClass:NSNumber.class] && ![isolation boolValue]) return base;

    NSString *resolvedVersion = ZLResolvedVersionIdentifier(versionIdentifier);
    if (resolvedVersion.length == 0) {
        ZLVersionDataError(error, 5, @"Select a valid Minecraft version before opening its isolated data folder.");
        return nil;
    }
    NSString *versionDataRoot = [[base stringByAppendingPathComponent:@"version-data"] stringByStandardizingPath];
    NSString *versionDirectory = [[versionDataRoot stringByAppendingPathComponent:resolvedVersion] stringByStandardizingPath];
    if (![self isPath:versionDataRoot insideDirectory:base] ||
        ![self isPath:versionDirectory insideDirectory:base] ||
        [versionDirectory isEqualToString:base]) {
        ZLVersionDataError(error, 6, @"The selected Minecraft version data path escaped the installation directory.");
        return nil;
    }

    NSError *directoryError = nil;
    if (![NSFileManager.defaultManager createDirectoryAtPath:versionDirectory
                                 withIntermediateDirectories:YES attributes:nil error:&directoryError]) {
        if (error) *error = directoryError;
        return nil;
    }
    struct stat rootInfo, versionInfo;
    if (lstat(versionDataRoot.fileSystemRepresentation, &rootInfo) != 0 ||
        !S_ISDIR(rootInfo.st_mode) || S_ISLNK(rootInfo.st_mode) ||
        lstat(versionDirectory.fileSystemRepresentation, &versionInfo) != 0 ||
        !S_ISDIR(versionInfo.st_mode) || S_ISLNK(versionInfo.st_mode)) {
        ZLVersionDataError(error, 7, @"The version data folder is not a safe regular directory.");
        return nil;
    }
    if (!ZLMigrateSharedVersionDataIfNeeded(profile ?: @{}, base, versionDirectory, resolvedVersion, error)) return nil;
    return versionDirectory;
}

+ (NSString *)mobileGluesConfigurationDirectoryForProfile:(NSDictionary *)profile error:(NSError **)error {
    NSString *versionIdentifier = [profile[@"lastVersionId"] isKindOfClass:NSString.class]
        ? profile[@"lastVersionId"] : @"latest-release";
    return [self mobileGluesConfigurationDirectoryForProfile:profile
                                            versionIdentifier:versionIdentifier
                                                        error:error];
}

+ (NSString *)mobileGluesConfigurationDirectoryForProfile:(NSDictionary *)profile
                                        versionIdentifier:(NSString *)versionIdentifier
                                                    error:(NSError **)error {
    NSString *gameDirectory = [self gameDataDirectoryForProfile:profile
                                              versionIdentifier:versionIdentifier
                                                          error:error];
    if (gameDirectory.length == 0) return nil;
    NSString *configurationDirectory = [[gameDirectory stringByAppendingPathComponent:@".zlauncher/renderer/mobileglues"]
        stringByStandardizingPath];
    if (![self isPath:configurationDirectory insideDirectory:gameDirectory]) {
        if (error) *error = [NSError errorWithDomain:@"ZLauncherGameData" code:4
            userInfo:@{NSLocalizedDescriptionKey:@"The renderer configuration path escapes the selected installation."}];
        return nil;
    }
    return configurationDirectory;
}

@end
