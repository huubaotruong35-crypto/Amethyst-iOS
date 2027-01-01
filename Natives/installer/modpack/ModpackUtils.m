#import "installer/FabricUtils.h"
#import "ModpackUtils.h"
#import "ZLauncherGameDataUtils.h"
#import <sys/stat.h>

static NSError *ZLauncherModpackArchiveError(NSInteger code, NSString *message) {
    return [NSError errorWithDomain:@"ZLauncherModpackArchive"
                               code:code
                           userInfo:@{NSLocalizedDescriptionKey: message ?: @"The modpack archive could not be extracted safely."}];
}

static BOOL ZLauncherIsSafeModpackRelativePath(NSString *path) {
    if (![path isKindOfClass:NSString.class] || path.length == 0 || path.length > 1024) return NO;
    if ([path hasPrefix:@"/"] || [path containsString:@"\\"] || [path containsString:@":"] ||
        [path rangeOfString:@"\0"].location != NSNotFound) return NO;

    NSString *trimmed = path;
    while ([trimmed hasSuffix:@"/"]) trimmed = [trimmed substringToIndex:trimmed.length - 1];
    if (trimmed.length == 0) return NO;
    for (NSString *component in [trimmed componentsSeparatedByString:@"/"]) {
        if (component.length == 0 || [component isEqualToString:@"."] || [component isEqualToString:@".."]) return NO;
    }
    return YES;
}

static BOOL ZLauncherHasSymlinkInPath(NSString *path, NSString *root) {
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

@implementation ModpackUtils

+ (BOOL)isSafeRelativePath:(NSString *)path {
    return ZLauncherIsSafeModpackRelativePath(path);
}

+ (void)archive:(UZKArchive *)archive extractDirectory:(NSString *)dir toPath:(NSString *)path error:(NSError *__autoreleasing*)error {
    if (error) *error = nil;
    if (![archive isKindOfClass:UZKArchive.class] ||
        ![@[@"overrides", @"client-overrides"] containsObject:dir] ||
        ![path isKindOfClass:NSString.class] || !path.isAbsolutePath) {
        if (error) *error = ZLauncherModpackArchiveError(1, @"The modpack extraction destination or archive section is invalid.");
        return;
    }

    NSFileManager *manager = NSFileManager.defaultManager;
    NSError *operationError = nil;
    BOOL isDirectory = NO;
    if (![manager fileExistsAtPath:path isDirectory:&isDirectory]) {
        if (![manager createDirectoryAtPath:path withIntermediateDirectories:YES attributes:nil error:&operationError]) {
            if (error) *error = operationError ?: ZLauncherModpackArchiveError(2, @"Unable to create the modpack installation folder.");
            return;
        }
        isDirectory = YES;
    }
    NSDictionary *rootAttributes = [manager attributesOfItemAtPath:path error:&operationError];
    if (!isDirectory || [rootAttributes[NSFileType] isEqualToString:NSFileTypeSymbolicLink] ||
        ZLauncherHasSymlinkInPath(path, path)) {
        if (error) *error = operationError ?: ZLauncherModpackArchiveError(3, @"The modpack installation folder is not a safe directory.");
        return;
    }

    NSArray<UZKFileInfo *> *archiveEntries = [archive listFileInfo:&operationError];
    if (![archiveEntries isKindOfClass:NSArray.class]) {
        if (error) *error = operationError ?: ZLauncherModpackArchiveError(4, @"Unable to read the modpack archive entries.");
        return;
    }
    if (archiveEntries.count > 10000) {
        if (error) *error = ZLauncherModpackArchiveError(5, @"This modpack contains too many archive entries (limit: 10,000).");
        return;
    }

    NSString *prefix = [dir stringByAppendingString:@"/"];
    NSMutableArray<NSDictionary *> *plan = [NSMutableArray array];
    NSMutableSet<NSString *> *seenFiles = [NSMutableSet set];
    NSMutableSet<NSString *> *seenDirectories = [NSMutableSet set];
    unsigned long long totalBytes = 0;
    const unsigned long long maximumFileBytes = 256ULL * 1024ULL * 1024ULL;
    const unsigned long long maximumTotalBytes = 1024ULL * 1024ULL * 1024ULL;

    for (UZKFileInfo *entry in archiveEntries) {
        NSString *archiveName = entry.filename;
        if (![archiveName isKindOfClass:NSString.class]) continue;
        NSString *trimmedArchiveName = archiveName;
        while ([trimmedArchiveName hasSuffix:@"/"]) {
            trimmedArchiveName = [trimmedArchiveName substringToIndex:trimmedArchiveName.length - 1];
        }
        if ([trimmedArchiveName isEqualToString:dir]) continue;
        if (![archiveName hasPrefix:prefix]) continue;

        NSString *relative = [archiveName substringFromIndex:prefix.length];
        while ([relative hasSuffix:@"/"]) relative = [relative substringToIndex:relative.length - 1];
        if (!ZLauncherIsSafeModpackRelativePath(relative)) {
            operationError = ZLauncherModpackArchiveError(6, [NSString stringWithFormat:@"Unsafe path in modpack archive: %@", archiveName]);
            break;
        }
        if (entry.isEncryptedWithPassword) {
            operationError = ZLauncherModpackArchiveError(7, [NSString stringWithFormat:@"Password-protected entries are not supported: %@", relative]);
            break;
        }
        if ((entry.posixPermissions & S_IFMT) == S_IFLNK) {
            operationError = ZLauncherModpackArchiveError(8, [NSString stringWithFormat:@"Symbolic links are not allowed in modpacks: %@", relative]);
            break;
        }

        NSString *canonical = [[relative precomposedStringWithCanonicalMapping] lowercaseString];
        if (entry.isDirectory || [archiveName hasSuffix:@"/"]) {
            if ([seenFiles containsObject:canonical]) {
                operationError = ZLauncherModpackArchiveError(9, [NSString stringWithFormat:@"A directory conflicts with a file in the modpack archive: %@", relative]);
                break;
            }
            // ZIP creators commonly repeat directory entries; they are safe to collapse.
            [seenDirectories addObject:canonical];
        } else {
            if ([seenFiles containsObject:canonical] || [seenDirectories containsObject:canonical]) {
                operationError = ZLauncherModpackArchiveError(9, [NSString stringWithFormat:@"Duplicate path in modpack archive: %@", relative]);
                break;
            }
            [seenFiles addObject:canonical];
        }

        if (!entry.isDirectory) {
            if (entry.uncompressedSize > maximumFileBytes ||
                totalBytes > maximumTotalBytes - entry.uncompressedSize) {
                operationError = ZLauncherModpackArchiveError(10, @"The modpack overrides exceed the safe extraction limits (256 MB per file, 1 GB total).");
                break;
            }
            totalBytes += entry.uncompressedSize;
        }
        [plan addObject:@{@"info":entry, @"relative":relative, @"directory":@(entry.isDirectory || [archiveName hasSuffix:@"/"])}];
    }

    if (!operationError) {
        for (NSString *file in seenFiles) {
            NSArray<NSString *> *components = [file componentsSeparatedByString:@"/"];
            if (components.count > 1) {
                NSMutableArray<NSString *> *parents = [NSMutableArray array];
                for (NSUInteger index = 0; index + 1 < components.count; index++) {
                    [parents addObject:components[index]];
                    NSString *parent = [[parents componentsJoinedByString:@"/"] lowercaseString];
                    if ([seenFiles containsObject:parent]) {
                        operationError = ZLauncherModpackArchiveError(11, [NSString stringWithFormat:@"A file conflicts with a child path in the modpack: %@", file]);
                        break;
                    }
                }
            }
            if (operationError) break;

            NSString *directoryPrefix = [file stringByAppendingString:@"/"];
            for (NSString *directory in seenDirectories) {
                if ([directory hasPrefix:directoryPrefix]) {
                    operationError = ZLauncherModpackArchiveError(12, [NSString stringWithFormat:@"A file is also used as a parent directory in the modpack: %@", file]);
                    break;
                }
            }
            if (operationError) break;
        }
    }

    if (operationError) {
        if (error) *error = operationError;
        return;
    }

    for (NSDictionary *item in plan) {
        if (operationError) break;
        NSString *relative = item[@"relative"];
        NSString *target = [[path stringByAppendingPathComponent:relative] stringByStandardizingPath];
        if (![ZLauncherGameDataUtils isPath:target insideDirectory:path] ||
            ZLauncherHasSymlinkInPath(target, path) ||
            ZLauncherHasSymlinkInPath(target.stringByDeletingLastPathComponent, path)) {
            operationError = ZLauncherModpackArchiveError(12, [NSString stringWithFormat:@"A modpack path escaped or crossed a symbolic link: %@", relative]);
            break;
        }

        if ([item[@"directory"] boolValue]) {
            if (![manager createDirectoryAtPath:target withIntermediateDirectories:YES attributes:nil error:&operationError]) break;
            continue;
        }

        NSString *parent = target.stringByDeletingLastPathComponent;
        if (![manager createDirectoryAtPath:parent withIntermediateDirectories:YES attributes:nil error:&operationError]) break;
        if (ZLauncherHasSymlinkInPath(parent, path)) {
            operationError = ZLauncherModpackArchiveError(13, [NSString stringWithFormat:@"A modpack destination contains a symbolic link: %@", relative]);
            break;
        }

        UZKFileInfo *info = item[@"info"];
        NSData *data = [archive extractData:info error:&operationError];
        if (!data || data.length != info.uncompressedSize) {
            if (!operationError) operationError = ZLauncherModpackArchiveError(14, [NSString stringWithFormat:@"Extracted size did not match archive metadata: %@", relative]);
            break;
        }
        if (![data writeToFile:target options:NSDataWritingAtomic error:&operationError]) break;
        NSLog(@"[ModpackDL] Extracted %@/%@", dir, relative);
    }

    if (operationError && error) *error = operationError;
}


+ (void)archive:(UZKArchive *)archive extractGameContentsToPath:(NSString *)path error:(NSError **)error {
    if (error) *error = nil;
    if (![archive isKindOfClass:UZKArchive.class] || ![path isKindOfClass:NSString.class] || !path.isAbsolutePath) {
        if (error) *error = ZLauncherModpackArchiveError(30, @"The ZIP archive or installation destination is invalid.");
        return;
    }

    NSFileManager *manager = NSFileManager.defaultManager;
    NSString *instancesBase = [ZLauncherGameDataUtils instancesBaseDirectory];
    BOOL isDirectory = NO;
    NSError *operationError = nil;
    if (instancesBase.length == 0 || ![ZLauncherGameDataUtils isPath:path insideDirectory:instancesBase] ||
        [path.stringByStandardizingPath isEqualToString:instancesBase.stringByStandardizingPath]) {
        if (error) *error = ZLauncherModpackArchiveError(31, @"The ZIP destination is outside the installations directory.");
        return;
    }
    if (![manager fileExistsAtPath:path isDirectory:&isDirectory]) {
        if (![manager createDirectoryAtPath:path withIntermediateDirectories:YES attributes:nil error:&operationError]) {
            if (error) *error = operationError ?: ZLauncherModpackArchiveError(32, @"Unable to create the installation folder.");
            return;
        }
        isDirectory = YES;
    }
    NSDictionary *rootAttributes = [manager attributesOfItemAtPath:path error:&operationError];
    if (!isDirectory || [rootAttributes[NSFileType] isEqualToString:NSFileTypeSymbolicLink] ||
        ZLauncherHasSymlinkInPath(path, instancesBase)) {
        if (error) *error = operationError ?: ZLauncherModpackArchiveError(33, @"The ZIP destination is not a safe app-owned directory.");
        return;
    }

    NSArray<UZKFileInfo *> *entries = [archive listFileInfo:&operationError];
    if (![entries isKindOfClass:NSArray.class] || entries.count > 10000) {
        if (error) *error = operationError ?: ZLauncherModpackArchiveError(34, @"The ZIP is unreadable or contains more than 10,000 entries.");
        return;
    }

    NSSet<NSString *> *allowedRoots = [NSSet setWithArray:@[
        @"mods", @"config", @"resourcepacks", @"shaderpacks",
        @"defaultconfigs", @"kubejs", @"scripts"
    ]];
    NSSet<NSString *> *allowedRootFiles = [NSSet setWithArray:@[
        @"options.txt", @"optionsof.txt", @"optionsshaders.txt"
    ]];
    NSMutableArray<NSDictionary *> *plan = [NSMutableArray array];
    NSMutableSet<NSString *> *seenFiles = [NSMutableSet set];
    NSMutableSet<NSString *> *seenDirectories = [NSMutableSet set];
    unsigned long long totalBytes = 0;
    const unsigned long long maximumFileBytes = 256ULL * 1024ULL * 1024ULL;
    const unsigned long long maximumTotalBytes = 1024ULL * 1024ULL * 1024ULL;

    for (UZKFileInfo *entry in entries) {
        NSString *archiveName = [entry.filename isKindOfClass:NSString.class] ? entry.filename : nil;
        if (archiveName.length == 0) continue;
        NSString *trimmed = archiveName;
        while ([trimmed hasSuffix:@"/"]) trimmed = [trimmed substringToIndex:trimmed.length - 1];
        if (trimmed.length == 0) continue;

        NSArray<NSString *> *components = [trimmed componentsSeparatedByString:@"/"];
        NSUInteger rootIndex = 0;
        if (components.count > 0 &&
            ![allowedRoots containsObject:components[0].lowercaseString] &&
            ![allowedRootFiles containsObject:components[0].lowercaseString]) {
            if (components.count < 2 ||
                ![allowedRoots containsObject:components[1].lowercaseString] &&
                ![allowedRootFiles containsObject:components[1].lowercaseString]) {
                continue; // Ignore documentation and unrelated archive files.
            }
            rootIndex = 1; // Support ZIPs wrapped in one top-level pack folder or .minecraft/.
        }

        NSString *relative = [[components subarrayWithRange:NSMakeRange(rootIndex, components.count - rootIndex)] componentsJoinedByString:@"/"];
        if (![self isSafeRelativePath:relative]) {
            operationError = ZLauncherModpackArchiveError(35, [NSString stringWithFormat:@"Unsafe path in ZIP archive: %@", archiveName]);
            break;
        }
        NSArray<NSString *> *relativeParts = [relative componentsSeparatedByString:@"/"];
        NSString *topLevel = relativeParts.firstObject.lowercaseString;
        BOOL isRootFile = relativeParts.count == 1 && [allowedRootFiles containsObject:topLevel];
        if (![allowedRoots containsObject:topLevel] && !isRootFile) continue;
        if (entry.isEncryptedWithPassword) {
            operationError = ZLauncherModpackArchiveError(36, [NSString stringWithFormat:@"Password-protected ZIP entries are not supported: %@", relative]);
            break;
        }
        if ((entry.posixPermissions & S_IFMT) == S_IFLNK) {
            operationError = ZLauncherModpackArchiveError(37, [NSString stringWithFormat:@"Symbolic links are not allowed in ZIP imports: %@", relative]);
            break;
        }

        NSString *canonical = [[relative precomposedStringWithCanonicalMapping] lowercaseString];
        BOOL directoryEntry = entry.isDirectory || [archiveName hasSuffix:@"/"];
        if (directoryEntry) {
            if ([seenFiles containsObject:canonical]) {
                operationError = ZLauncherModpackArchiveError(38, [NSString stringWithFormat:@"A directory conflicts with a file in the ZIP: %@", relative]);
                break;
            }
            [seenDirectories addObject:canonical];
        } else {
            if ([seenFiles containsObject:canonical] || [seenDirectories containsObject:canonical]) {
                operationError = ZLauncherModpackArchiveError(38, [NSString stringWithFormat:@"Duplicate ZIP path: %@", relative]);
                break;
            }
            [seenFiles addObject:canonical];
            if (entry.uncompressedSize > maximumFileBytes ||
                totalBytes > maximumTotalBytes - entry.uncompressedSize) {
                operationError = ZLauncherModpackArchiveError(39, @"The ZIP exceeds safe extraction limits (256 MB per file, 1 GB total).");
                break;
            }
            totalBytes += entry.uncompressedSize;
        }
        [plan addObject:@{@"info":entry, @"relative":relative, @"directory":@(directoryEntry)}];
    }

    if (!operationError && plan.count == 0) {
        operationError = ZLauncherModpackArchiveError(44, @"This ZIP contains no supported game content. Include mods, config, resourcepacks, shaderpacks, or a supported options file.");
    }

    if (!operationError) {
        for (NSString *file in seenFiles) {
            NSArray<NSString *> *parts = [file componentsSeparatedByString:@"/"];
            NSMutableArray<NSString *> *parents = [NSMutableArray array];
            for (NSUInteger index = 0; index + 1 < parts.count; index++) {
                [parents addObject:parts[index]];
                if ([seenFiles containsObject:[parents componentsJoinedByString:@"/"]]) {
                    operationError = ZLauncherModpackArchiveError(40, [NSString stringWithFormat:@"A ZIP file conflicts with a child path: %@", file]);
                    break;
                }
            }
            if (operationError) break;

            NSString *directoryPrefix = [file stringByAppendingString:@"/"];
            for (NSString *directory in seenDirectories) {
                if ([directory hasPrefix:directoryPrefix]) {
                    operationError = ZLauncherModpackArchiveError(45, [NSString stringWithFormat:@"A ZIP file is also used as a parent directory: %@", file]);
                    break;
                }
            }
            if (operationError) break;
        }
    }
    if (operationError) {
        if (error) *error = operationError;
        return;
    }

    for (NSDictionary *item in plan) {
        NSString *relative = item[@"relative"];
        NSString *target = [[path stringByAppendingPathComponent:relative] stringByStandardizingPath];
        if (![ZLauncherGameDataUtils isPath:target insideDirectory:path] ||
            ZLauncherHasSymlinkInPath(target, path) ||
            ZLauncherHasSymlinkInPath(target.stringByDeletingLastPathComponent, path)) {
            operationError = ZLauncherModpackArchiveError(41, [NSString stringWithFormat:@"A ZIP destination escaped the installation or crossed a symbolic link: %@", relative]);
            break;
        }
        if ([item[@"directory"] boolValue]) {
            if (![manager createDirectoryAtPath:target withIntermediateDirectories:YES attributes:nil error:&operationError]) break;
            continue;
        }

        NSString *parent = target.stringByDeletingLastPathComponent;
        if (![manager createDirectoryAtPath:parent withIntermediateDirectories:YES attributes:nil error:&operationError]) break;
        if (ZLauncherHasSymlinkInPath(parent, path)) {
            operationError = ZLauncherModpackArchiveError(42, [NSString stringWithFormat:@"A ZIP destination contains a symbolic link: %@", relative]);
            break;
        }
        UZKFileInfo *info = item[@"info"];
        NSData *data = [archive extractData:info error:&operationError];
        if (!data || data.length != info.uncompressedSize) {
            if (!operationError) operationError = ZLauncherModpackArchiveError(43, [NSString stringWithFormat:@"Extracted size did not match ZIP metadata: %@", relative]);
            break;
        }
        if (![data writeToFile:target options:NSDataWritingAtomic error:&operationError]) break;
    }

    if (operationError && error) *error = operationError;
}

+ (NSDictionary *)infoForDependencies:(NSDictionary *)dependency {
    NSMutableDictionary *info = [NSMutableDictionary new];
    NSString *minecraftVersion = dependency[@"minecraft"];
    if (dependency[@"forge"]) {
        info[@"id"] = [NSString stringWithFormat:@"%@-forge-%@", minecraftVersion, dependency[@"forge"]];
    } else if (dependency[@"fabric-loader"]) {
        info[@"id"] = [NSString stringWithFormat:@"fabric-loader-%@-%@", dependency[@"fabric-loader"], minecraftVersion];
        info[@"json"] = [NSString stringWithFormat:FabricUtils.endpoints[@"Fabric"][@"json"], minecraftVersion, dependency[@"fabric-loader"]];
    } else if (dependency[@"quilt-loader"]) {
        info[@"id"] = [NSString stringWithFormat:@"quilt-loader-%@-%@", dependency[@"quilt-loader"], minecraftVersion];
        info[@"json"] = [NSString stringWithFormat:FabricUtils.endpoints[@"Quilt"][@"json"], minecraftVersion, dependency[@"quilt-loader"]];
    }
    return info;
}

@end
