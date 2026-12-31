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
