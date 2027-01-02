#include <CommonCrypto/CommonDigest.h>
#include <string.h>

#import "authenticator/BaseAuthenticator.h"
#import "installer/modpack/ModpackAPI.h"
#import "installer/modpack/ModrinthAPI.h"
#import "installer/modpack/CurseForgeAPI.h"
#import "AFNetworking.h"
#import "LauncherNavigationController.h"
#import "LauncherPreferences.h"
#import "PLProfiles.h"
#import "MinecraftResourceDownloadTask.h"
#import "ZLauncherGameDataUtils.h"
#import "MinecraftResourceUtils.h"
#import "ios_uikit_bridge.h"
#import "utils.h"

static BOOL ZLPathIsInsideDirectory(NSString *path, NSString *directory) {
    // Use the shared canonical-path guard so existing symlinks in any parent
    // component cannot redirect a library or asset write outside this profile.
    return [ZLauncherGameDataUtils isPath:path insideDirectory:directory];
}

static NSDictionary<NSString *, NSString *> *ZLComputeFileDigests(NSString *path) {
    NSFileHandle *handle = [NSFileHandle fileHandleForReadingAtPath:path];
    if (!handle) return nil;

    CC_SHA1_CTX sha1;
    CC_SHA256_CTX sha256;
    CC_SHA512_CTX sha512;
    CC_SHA1_Init(&sha1);
    CC_SHA256_Init(&sha256);
    CC_SHA512_Init(&sha512);

    while (YES) {
        @autoreleasepool {
            NSData *chunk = [handle readDataOfLength:1024 * 1024];
            if (chunk.length == 0) break;
            CC_SHA1_Update(&sha1, chunk.bytes, (CC_LONG)chunk.length);
            CC_SHA256_Update(&sha256, chunk.bytes, (CC_LONG)chunk.length);
            CC_SHA512_Update(&sha512, chunk.bytes, (CC_LONG)chunk.length);
        }
    }
    [handle closeFile];

    unsigned char d1[CC_SHA1_DIGEST_LENGTH];
    unsigned char d256[CC_SHA256_DIGEST_LENGTH];
    unsigned char d512[CC_SHA512_DIGEST_LENGTH];
    CC_SHA1_Final(d1, &sha1);
    CC_SHA256_Final(d256, &sha256);
    CC_SHA512_Final(d512, &sha512);

    NSMutableString *s1 = [NSMutableString stringWithCapacity:CC_SHA1_DIGEST_LENGTH * 2];
    NSMutableString *s256 = [NSMutableString stringWithCapacity:CC_SHA256_DIGEST_LENGTH * 2];
    NSMutableString *s512 = [NSMutableString stringWithCapacity:CC_SHA512_DIGEST_LENGTH * 2];
    for (NSUInteger i = 0; i < CC_SHA1_DIGEST_LENGTH; i++) [s1 appendFormat:@"%02x", d1[i]];
    for (NSUInteger i = 0; i < CC_SHA256_DIGEST_LENGTH; i++) [s256 appendFormat:@"%02x", d256[i]];
    for (NSUInteger i = 0; i < CC_SHA512_DIGEST_LENGTH; i++) [s512 appendFormat:@"%02x", d512[i]];
    return @{@"sha1": s1, @"sha256": s256, @"sha512": s512};
}

static NSString *ZLNormalizedExpectedDigest(NSString *digest) {
    NSString *normalized = digest.lowercaseString;
    if (normalized.length == 0) return nil;
    NSCharacterSet *hex = [NSCharacterSet characterSetWithCharactersInString:@"0123456789abcdef"];
    if ([normalized rangeOfCharacterFromSet:hex.invertedSet].location != NSNotFound) return nil;
    if (normalized.length != 40 && normalized.length != 64 && normalized.length != 128) return nil;
    return normalized;
}

@interface MinecraftResourceDownloadTask ()
@property AFURLSessionManager* manager;
@end

@implementation MinecraftResourceDownloadTask

- (NSString *)resolvedGameDirectory {
    NSString *directory = self.gameDirectory;
    if (directory.length == 0) {
        const char *fallback = getenv("GAME_DIR");
        directory = fallback ? [NSString stringWithUTF8String:fallback] : nil;
    }
    if (directory.length == 0 || ![directory isAbsolutePath]) return nil;
    return directory.stringByStandardizingPath;
}

- (instancetype)init {
    self = [super init];
    // TODO: implement background download
    NSURLSessionConfiguration *configuration = [NSURLSessionConfiguration defaultSessionConfiguration];
    configuration.timeoutIntervalForRequest = 86400;
    //backgroundSessionConfigurationWithIdentifier:@"net.kdt.pojavlauncher.downloadtask"];
    self.manager = [[AFURLSessionManager alloc] initWithSessionConfiguration:configuration];
    self.fileList = [NSMutableArray new];
    self.progressList = [NSMutableArray new];
    return self;
}

// Add file to the queue
- (BOOL)verifyFileAtPath:(NSString *)path expectedSize:(NSUInteger)expectedSize digest:(NSString *)expectedDigest {
    NSDictionary *attributes = [NSFileManager.defaultManager attributesOfItemAtPath:path error:nil];
    unsigned long long actualSize = [attributes[NSFileSize] unsignedLongLongValue];
    if (expectedSize > 0 && actualSize != expectedSize) {
        NSLog(@"[MCDL] Size mismatch for %@ (expected %llu, got %llu)", path.lastPathComponent,
              (unsigned long long)expectedSize, actualSize);
        return NO;
    }

    NSString *normalizedDigest = ZLNormalizedExpectedDigest(expectedDigest ?: @"");
    if (expectedDigest.length > 0 && normalizedDigest.length == 0) {
        NSLog(@"[MCDL] Rejecting an unsupported checksum format for %@", path.lastPathComponent);
        return NO;
    }
    if (normalizedDigest.length == 0) {
        if (expectedSize == 0) {
            NSLog(@"[MCDL] Warning: %@ has no publisher checksum or expected size. Accepting only a non-empty file received over HTTPS.", path.lastPathComponent);
            return actualSize > 0;
        }
        NSLog(@"[MCDL] No publisher checksum for %@; verifying the exact published size.", path.lastPathComponent);
        return actualSize == expectedSize;
    }

    NSDictionary *digests = ZLComputeFileDigests(path);
    NSString *algorithm = normalizedDigest.length == 128 ? @"sha512" :
                          normalizedDigest.length == 64 ? @"sha256" : @"sha1";
    NSString *actualDigest = digests[algorithm];
    BOOL matches = [actualDigest isEqualToString:normalizedDigest];
    if (!matches) {
        NSLog(@"[MCDL] %@ mismatch for %@ (expected %@, got %@)", algorithm.uppercaseString,
              path.lastPathComponent, normalizedDigest, actualDigest ?: @"unavailable");
    } else if (getPrefBool(@"general.debug_logging")) {
        NSLog(@"[MCDL] %@ verified for %@", algorithm.uppercaseString, path.lastPathComponent);
    }
    return matches;
}

- (BOOL)installDownloadedFileAtPath:(NSString *)downloadPath toPath:(NSString *)path error:(NSError **)error {
    NSFileManager *fileManager = NSFileManager.defaultManager;
    NSString *backupPath = [path stringByAppendingFormat:@".zlauncher-backup-%@", NSUUID.UUID.UUIDString];
    BOOL hadExistingFile = [fileManager fileExistsAtPath:path];

    if (hadExistingFile && ![fileManager moveItemAtPath:path toPath:backupPath error:error]) {
        return NO;
    }

    if (![fileManager moveItemAtPath:downloadPath toPath:path error:error]) {
        if (hadExistingFile) {
            NSError *restoreError = nil;
            [fileManager moveItemAtPath:backupPath toPath:path error:&restoreError];
            if (restoreError) NSLog(@"[MCDL] Failed to restore previous file %@: %@", path, restoreError.localizedDescription);
        }
        return NO;
    }

    if (hadExistingFile) [fileManager removeItemAtPath:backupPath error:nil];
    return YES;
}

// Add file to the queue. Downloads are staged beside the destination and only replace
// the installed copy after the publisher's size/checksum metadata has been verified.
- (NSURLSessionDownloadTask *)createDownloadTask:(NSString *)url size:(NSUInteger)size sha:(NSString *)sha altName:(NSString *)altName toPath:(NSString *)path success:(void (^)(void))success {
    NSURL *downloadURL = [NSURL URLWithString:url ?: @""];
    if (!downloadURL || ![@[@"https"] containsObject:downloadURL.scheme.lowercaseString]) {
        [self finishDownloadWithErrorString:[NSString stringWithFormat:@"Invalid HTTPS download URL for %@", altName ?: path.lastPathComponent]];
        return nil;
    }

    BOOL fileExists = [NSFileManager.defaultManager fileExistsAtPath:path];
    BOOL hasPublisherIntegrityMetadata = sha.length > 0 || size > 0;
    if (fileExists && hasPublisherIntegrityMetadata &&
        [self verifyFileAtPath:path expectedSize:size digest:sha]) {
        if (success) success();
        return nil;
    } else if (![self checkAccessWithDialog:YES]) {
        return nil;
    }

    NSString *name = altName ?: path.lastPathComponent;
    NSString *directory = path.stringByDeletingLastPathComponent;
    NSError *directoryError = nil;
    if (![NSFileManager.defaultManager createDirectoryAtPath:directory
                                 withIntermediateDirectories:YES
                                                  attributes:nil
                                                       error:&directoryError]) {
        [self finishDownloadWithErrorString:directoryError.localizedDescription ?: @"Could not create the download directory."];
        return nil;
    }

    NSString *stagingPath = [directory stringByAppendingPathComponent:
        [NSString stringWithFormat:@".%@.zlauncher-download-%@", path.lastPathComponent, NSUUID.UUID.UUIDString]];
    NSURLRequest *request = [NSURLRequest requestWithURL:downloadURL];
    __block NSProgress *progress;
    __block NSUInteger responseContentLength = 0;
    __block NSURLSessionDownloadTask *task = nil;
    task = [self.manager downloadTaskWithRequest:request progress:nil
    destination:^NSURL * _Nonnull(NSURL * _Nonnull targetPath, NSURLResponse * _Nonnull response) {
        NSLog(@"[MCDL] Downloading %@", name);
        progress = [self.manager downloadProgressForTask:task];
        if (!size && response.expectedContentLength > 0) {
            responseContentLength = (NSUInteger)response.expectedContentLength;
        }
        if (!size && task) {
            [self addDownloadTaskToProgress:task size:response.expectedContentLength];
            [self.fileList addObject:name];
        }
        [NSFileManager.defaultManager removeItemAtPath:stagingPath error:nil];
        return [NSURL fileURLWithPath:stagingPath];
    } completionHandler:^(NSURLResponse * _Nonnull response, NSURL * _Nullable filePath, NSError * _Nullable error) {
        if (self.progress.cancelled) {
            [NSFileManager.defaultManager removeItemAtPath:stagingPath error:nil];
            return;
        }
        if (error != nil) {
            [NSFileManager.defaultManager removeItemAtPath:stagingPath error:nil];
            [self finishDownloadWithError:error file:name];
            return;
        }
        if (![response isKindOfClass:NSHTTPURLResponse.class] ||
            ![response.URL.scheme.lowercaseString isEqualToString:@"https"] ||
            ((NSHTTPURLResponse *)response).statusCode < 200 ||
            ((NSHTTPURLResponse *)response).statusCode >= 300 ||
            filePath == nil) {
            NSInteger statusCode = [response isKindOfClass:NSHTTPURLResponse.class]
                ? ((NSHTTPURLResponse *)response).statusCode : 0;
            [NSFileManager.defaultManager removeItemAtPath:stagingPath error:nil];
            [self finishDownloadWithErrorString:[NSString stringWithFormat:@"Download failed for %@ (HTTP %ld).", name, (long)statusCode]];
            return;
        }

        NSUInteger integritySize = size > 0 ? size : responseContentLength;
        if (![self verifyFileAtPath:stagingPath expectedSize:integritySize digest:sha]) {
            [NSFileManager.defaultManager removeItemAtPath:stagingPath error:nil];
            [self finishDownloadWithErrorString:[NSString stringWithFormat:@"Integrity verification failed for %@. The installed copy was preserved.", name]];
            return;
        }

        NSError *installError = nil;
        if (![self installDownloadedFileAtPath:stagingPath toPath:path error:&installError]) {
            [NSFileManager.defaultManager removeItemAtPath:stagingPath error:nil];
            [self finishDownloadWithErrorString:[NSString stringWithFormat:@"Could not safely install %@: %@", name, installError.localizedDescription ?: @"unknown file error"]];
            return;
        }

        progress.totalUnitCount = progress.completedUnitCount;
        if (success) success();
    }];

    if (size && task) {
        [self addDownloadTaskToProgress:task size:size];
        [self.fileList addObject:name];
    }

    return task;
}

- (NSURLSessionDownloadTask *)createDownloadTask:(NSString *)url size:(NSUInteger)size sha:(NSString *)sha altName:(NSString *)altName toPath:(NSString *)path {
    return [self createDownloadTask:url size:size sha:sha altName:altName toPath:path success:nil];
}

- (void)addDownloadTaskToProgress:(NSURLSessionDownloadTask *)task size:(NSInteger)size {
    NSProgress *progress = [self.manager downloadProgressForTask:task];
    NSUInteger fileSize = size>0 ? size : 1;
    progress.kind = NSProgressKindFile;
    if (size > 0) {
        progress.totalUnitCount = fileSize;
    }
    [self.progressList addObject:progress];
    [self.progress addChild:progress withPendingUnitCount:fileSize];
    self.progress.totalUnitCount += fileSize;
    self.textProgress.totalUnitCount = self.progress.totalUnitCount;
}

- (void)downloadVersionMetadata:(NSDictionary *)version success:(void (^)())success {
    // Download base json
    NSString *versionStr = version[@"id"];
    if ([versionStr isEqualToString:@"latest-release"]) {
        versionStr = getPrefObject(@"internal.latest_version.release");
    } else if ([versionStr isEqualToString:@"latest-snapshot"]) {
        versionStr = getPrefObject(@"internal.latest_version.snapshot");
    }

    NSString *gameDirectory = [self resolvedGameDirectory];
    NSCharacterSet *versionIDCharacters = [NSCharacterSet characterSetWithCharactersInString:@"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._-"];
    if (gameDirectory.length == 0 || versionStr.length == 0 ||
        [versionStr rangeOfCharacterFromSet:versionIDCharacters.invertedSet].location != NSNotFound ||
        [versionStr isEqualToString:@"."] || [versionStr isEqualToString:@".."]) {
        [self finishDownloadWithErrorString:@"The selected installation folder or Minecraft version ID is invalid."];
        return;
    }
    NSString *versionDirectory = [[gameDirectory stringByAppendingPathComponent:[NSString stringWithFormat:@"versions/%@", versionStr]] stringByStandardizingPath];
    NSString *path = [[versionDirectory stringByAppendingPathComponent:[versionStr stringByAppendingString:@".json"]] stringByStandardizingPath];
    if (![ZLauncherGameDataUtils isPath:path insideDirectory:gameDirectory]) {
        [self finishDownloadWithErrorString:@"The selected Minecraft version path failed installation boundary validation."];
        return;
    }
    // Find it again to resolve latest-*
    version = (id)[MinecraftResourceUtils findVersion:versionStr inList:remoteVersionList];

    void(^completionBlock)(void) = ^{
        self.metadata = parseJSONFromFile(path);
        if (self.metadata[@"NSErrorObject"]) {
            [self finishDownloadWithErrorString:[self.metadata[@"NSErrorObject"] localizedDescription]];
            return;
        }
        if (self.metadata[@"inheritsFrom"]) {
            NSString *parentID = [self.metadata[@"inheritsFrom"] isKindOfClass:NSString.class] ? self.metadata[@"inheritsFrom"] : @"";
            NSCharacterSet *parentIDCharacters = [NSCharacterSet characterSetWithCharactersInString:@"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._-"];
            NSString *parentPath = nil;
            if (parentID.length > 0 &&
                [parentID rangeOfCharacterFromSet:parentIDCharacters.invertedSet].location == NSNotFound &&
                ![parentID isEqualToString:@"."] && ![parentID isEqualToString:@".."]) {
                parentPath = [[gameDirectory stringByAppendingPathComponent:[NSString stringWithFormat:@"versions/%@/%@.json", parentID, parentID]] stringByStandardizingPath];
            }
            NSMutableDictionary *inheritsFromDict = parentPath && [ZLauncherGameDataUtils isPath:parentPath insideDirectory:gameDirectory]
                ? parseJSONFromFile(parentPath) : nil;
            if (inheritsFromDict) {
                [MinecraftResourceUtils processVersion:self.metadata inheritsFrom:inheritsFromDict];
                self.metadata = inheritsFromDict;
            }
        }
        [MinecraftResourceUtils tweakVersionJson:self.metadata gameDirectory:gameDirectory];
        success();
    };

    if (!version) {
        // This is likely local version, check if json exists and has inheritsFrom
        NSMutableDictionary *json = parseJSONFromFile(path);
        if (json[@"NSErrorObject"]) {
            [self finishDownloadWithErrorString:[json[@"NSErrorObject"] localizedDescription]];
            return;
        } else if (json[@"inheritsFrom"]) {
            version = (id)[MinecraftResourceUtils findVersion:json[@"inheritsFrom"] inList:remoteVersionList];
            NSString *parentID = [json[@"inheritsFrom"] isKindOfClass:NSString.class] ? json[@"inheritsFrom"] : @"";
            NSCharacterSet *parentIDCharacters = [NSCharacterSet characterSetWithCharactersInString:@"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._-"];
            if (parentID.length == 0 ||
                [parentID rangeOfCharacterFromSet:parentIDCharacters.invertedSet].location != NSNotFound ||
                [parentID isEqualToString:@"."] || [parentID isEqualToString:@".."]) {
                [self finishDownloadWithErrorString:@"The inherited Minecraft version ID is invalid."];
                return;
            }
            path = [[gameDirectory stringByAppendingPathComponent:[NSString stringWithFormat:@"versions/%@/%@.json", parentID, parentID]] stringByStandardizingPath];
            if (![ZLauncherGameDataUtils isPath:path insideDirectory:gameDirectory]) {
                [self finishDownloadWithErrorString:@"The inherited Minecraft version path failed installation boundary validation."];
                return;
            }
        } else {
            completionBlock();
            return;
        }
    }

    versionStr = version[@"id"];
    NSString *url = version[@"url"];
    NSString *sha = url.stringByDeletingLastPathComponent.lastPathComponent;
    NSUInteger size = [version[@"size"] unsignedLongLongValue];

    NSURLSessionDownloadTask *task = [self createDownloadTask:url size:size sha:sha altName:nil toPath:path success:completionBlock];
    [task resume];
}

#pragma mark - Minecraft installation

- (void)downloadAssetMetadataWithSuccess:(void (^)())success {
    NSDictionary *assetIndex = self.metadata[@"assetIndex"];
    if (!assetIndex) {
        success();
        return;
    }
    NSString *name = [NSString stringWithFormat:@"assets/indexes/%@.json", assetIndex[@"id"]];
    NSString *gameDirectory = [self resolvedGameDirectory];
    if (gameDirectory.length == 0) {
        [self finishDownloadWithErrorString:@"The installation game directory is unavailable for asset metadata."];
        return;
    }
    NSString *path = [[gameDirectory stringByAppendingPathComponent:name] stringByStandardizingPath];
    if (![ZLauncherGameDataUtils isPath:path insideDirectory:gameDirectory]) {
        [self finishDownloadWithErrorString:@"The asset index path failed installation boundary validation."];
        return;
    }
    NSString *url = assetIndex[@"url"];
    NSString *sha = url.stringByDeletingLastPathComponent.lastPathComponent;
    NSUInteger size = [assetIndex[@"size"] unsignedLongLongValue];
    NSURLSessionDownloadTask *task = [self createDownloadTask:url size:size sha:sha altName:name toPath:path success:^{
        self.metadata[@"assetIndexObj"] = parseJSONFromFile(path);
        success();
    }];
    [task resume];
}

- (NSArray *)downloadClientLibraries {
    NSMutableArray *tasks = [NSMutableArray new];
    NSString *gameDirectory = [self resolvedGameDirectory];
    if (gameDirectory.length == 0) {
        [self finishDownloadWithErrorString:@"The Minecraft game directory is not available."];
        return nil;
    }

    NSArray *libraries = [self.metadata[@"libraries"] isKindOfClass:NSArray.class] ? self.metadata[@"libraries"] : @[];
    for (id libraryValue in libraries) {
        if (![libraryValue isKindOfClass:NSDictionary.class]) continue;
        NSDictionary *library = libraryValue;
        NSString *name = [library[@"name"] isKindOfClass:NSString.class] ? library[@"name"] : @"";
        if ([library[@"skip"] respondsToSelector:@selector(boolValue)] && [library[@"skip"] boolValue]) {
            NSLog(@"[MCDL] Skipped library %@", name);
            continue;
        }

        id artifactValue = [library[@"downloads"] isKindOfClass:NSDictionary.class]
            ? library[@"downloads"][@"artifact"] : nil;
        NSDictionary *artifact = [artifactValue isKindOfClass:NSDictionary.class] ? artifactValue : nil;

        if (artifact == nil && [name containsString:@":"]) {
            NSLog(@"[MCDL] Unknown artifact object for %@, attempting to generate one", name);
            NSArray<NSString *> *libParts = [name componentsSeparatedByString:@":"];
            if (libParts.count < 3 || libParts[0].length == 0 || libParts[1].length == 0 || libParts[2].length == 0) {
                [self finishDownloadWithErrorString:[NSString stringWithFormat:@"Invalid Maven coordinate for library %@.", name]];
                return nil;
            }

            NSString *baseURL = [library[@"url"] isKindOfClass:NSString.class] && [library[@"url"] length] > 0
                ? library[@"url"] : @"https://libraries.minecraft.net/";
            baseURL = [baseURL stringByReplacingOccurrencesOfString:@"http://" withString:@"https://"];
            if (![baseURL hasSuffix:@"/"]) baseURL = [baseURL stringByAppendingString:@"/"];

            NSString *groupPath = [libParts[0] stringByReplacingOccurrencesOfString:@"." withString:@"/"];
            NSString *artifactName = libParts[1];
            NSString *version = libParts[2];
            NSString *classifier = libParts.count > 3 ? libParts[3] : @"";
            NSString *fileName = classifier.length > 0
                ? [NSString stringWithFormat:@"%@-%@-%@.jar", artifactName, version, classifier]
                : [NSString stringWithFormat:@"%@-%@.jar", artifactName, version];
            NSString *relativePath = [NSString stringWithFormat:@"%@/%@/%@/%@", groupPath, artifactName, version, fileName];

            NSMutableDictionary *generated = [@{
                @"path": relativePath,
                @"url": [baseURL stringByAppendingString:relativePath]
            } mutableCopy];

            NSArray *checksums = [library[@"checksums"] isKindOfClass:NSArray.class] ? library[@"checksums"] : @[];
            NSString *preferredChecksum = nil;
            for (NSNumber *digestLengthNumber in @[@128, @64, @40]) {
                NSUInteger digestLength = digestLengthNumber.unsignedIntegerValue;
                for (id checksum in checksums) {
                    NSString *normalized = [checksum isKindOfClass:NSString.class] ? ZLNormalizedExpectedDigest(checksum) : nil;
                    if (normalized.length == digestLength) {
                        preferredChecksum = normalized;
                        break;
                    }
                }
                if (preferredChecksum.length > 0) break;
            }
            if (preferredChecksum.length > 0) {
                generated[preferredChecksum.length == 128 ? @"sha512" :
                          preferredChecksum.length == 64 ? @"sha256" : @"sha1"] = preferredChecksum;
            }
            artifact = generated;
        }

        NSString *relativePath = [artifact[@"path"] isKindOfClass:NSString.class] ? artifact[@"path"] : @"";
        NSString *url = [artifact[@"url"] isKindOfClass:NSString.class] ? artifact[@"url"] : @"";
        if (relativePath.length == 0 || url.length == 0) {
            [self finishDownloadWithErrorString:[NSString stringWithFormat:@"Library %@ has no valid artifact path or download URL.", name]];
            return nil;
        }

        NSString *targetPath = [[gameDirectory stringByAppendingPathComponent:
            [NSString stringWithFormat:@"libraries/%@", relativePath]] stringByStandardizingPath];
        if (!ZLPathIsInsideDirectory(targetPath, gameDirectory)) {
            [self finishDownloadWithErrorString:[NSString stringWithFormat:@"Library %@ contains an unsafe install path.", name]];
            return nil;
        }

        NSString *sha = nil;
        NSDictionary<NSString *, NSNumber *> *digestLengths = @{
            @"sha512": @128, @"sha256": @64, @"sha1": @40
        };
        for (NSString *algorithm in @[@"sha512", @"sha256", @"sha1"]) {
            id candidate = artifact[algorithm];
            if (![candidate isKindOfClass:NSString.class] || [candidate length] == 0) continue;
            NSString *normalized = ZLNormalizedExpectedDigest(candidate);
            if (normalized == nil || normalized.length != digestLengths[algorithm].unsignedIntegerValue) {
                [self finishDownloadWithErrorString:[NSString stringWithFormat:@"Library %@ published an invalid %@ checksum.", name, algorithm.uppercaseString]];
                return nil;
            }
            sha = normalized;
            break;
        }
        NSUInteger size = [artifact[@"size"] respondsToSelector:@selector(unsignedLongLongValue)]
            ? [artifact[@"size"] unsignedLongLongValue] : 0;

        NSURLSessionDownloadTask *task = [self createDownloadTask:url
                                                            size:size
                                                             sha:sha
                                                         altName:name.length > 0 ? name : relativePath
                                                           toPath:targetPath
                                                         success:nil];
        if (task) {
            [tasks addObject:task];
        } else if (self.progress.cancelled) {
            return nil;
        }
    }
    return tasks;
}

- (NSArray *)downloadClientAssets {
    NSMutableArray *tasks = [NSMutableArray new];
    NSDictionary *assets = [self.metadata[@"assetIndexObj"] isKindOfClass:NSDictionary.class]
        ? self.metadata[@"assetIndexObj"] : nil;
    if (!assets) return @[];

    NSString *gameDirectory = [self resolvedGameDirectory];
    if (gameDirectory.length == 0) {
        [self finishDownloadWithErrorString:@"The Minecraft game directory is not available for asset installation."];
        return nil;
    }

    NSDictionary *objects = [assets[@"objects"] isKindOfClass:NSDictionary.class] ? assets[@"objects"] : @{};
    BOOL mapToResources = [assets[@"map_to_resources"] respondsToSelector:@selector(boolValue)]
        ? [assets[@"map_to_resources"] boolValue] : NO;

    for (id nameValue in objects) {
        if (![nameValue isKindOfClass:NSString.class]) continue;
        NSString *name = nameValue;
        NSDictionary *object = [objects[name] isKindOfClass:NSDictionary.class] ? objects[name] : nil;
        id hashValue = object[@"hash"];
        NSString *hash = [hashValue isKindOfClass:NSString.class]
            ? [(NSString *)hashValue lowercaseString] : @"";
        if (hash.length != 40 || ZLNormalizedExpectedDigest(hash) == nil) {
            [self finishDownloadWithErrorString:[NSString stringWithFormat:@"Asset %@ has an invalid SHA-1 hash.", name]];
            return nil;
        }

        NSString *pathname = [NSString stringWithFormat:@"%@/%@", [hash substringToIndex:2], hash];
        NSString *relativePath = mapToResources
            ? [NSString stringWithFormat:@"resources/%@", name]
            : [NSString stringWithFormat:@"assets/objects/%@", pathname];
        NSString *path = [[gameDirectory stringByAppendingPathComponent:relativePath] stringByStandardizingPath];
        if (!ZLPathIsInsideDirectory(path, gameDirectory)) {
            [self finishDownloadWithErrorString:[NSString stringWithFormat:@"Asset %@ contains an unsafe install path.", name]];
            return nil;
        }

        NSUInteger size = [object[@"size"] respondsToSelector:@selector(unsignedLongLongValue)]
            ? [object[@"size"] unsignedLongLongValue] : 0;

        /* Special case for 1.19+: avoid the macOS icon path that triggers Cocoa. */
        if ([name hasSuffix:@"/minecraft.icns"]) {
            [NSFileManager.defaultManager removeItemAtPath:path error:nil];
            continue;
        }

        NSString *url = [NSString stringWithFormat:@"https://resources.download.minecraft.net/%@", pathname];
        NSURLSessionDownloadTask *task = [self createDownloadTask:url size:size sha:hash altName:name toPath:path success:nil];
        if (task) {
            [tasks addObject:task];
        } else if (self.progress.cancelled) {
            return nil;
        }
    }
    return tasks;
}

- (void)downloadVersion:(NSDictionary *)version {
    [self prepareForDownload];
    [self downloadVersionMetadata:version success:^{
        [self downloadAssetMetadataWithSuccess:^{
            NSArray *libTasks = [self downloadClientLibraries];
            NSArray *assetTasks = [self downloadClientAssets];
            // Drop the 1 byte we set initially
            self.progress.totalUnitCount--;
            self.textProgress.totalUnitCount--;
            if (self.progress.totalUnitCount == 0) {
                // We have nothing to download, invoke completion observer
                self.progress.totalUnitCount = 1;
                self.progress.completedUnitCount = 1;
                self.textProgress.totalUnitCount = 1;
                self.textProgress.completedUnitCount = 1;
                return;
            }
            [libTasks makeObjectsPerformSelector:@selector(resume)];
            [assetTasks makeObjectsPerformSelector:@selector(resume)];
            [self.metadata removeObjectForKey:@"assetIndexObj"];
        }];
    }];
}

#pragma mark - Modpack installation

- (void)registerModpackFailureCleanupForDestination:(NSString *)destination archivePath:(NSString *)archivePath {
    NSString *instancesBase = [ZLauncherGameDataUtils instancesBaseDirectory].stringByStandardizingPath;
    NSString *standardDestination = [destination stringByStandardizingPath];
    if (instancesBase.length == 0 || standardDestination.length == 0 ||
        [standardDestination isEqualToString:instancesBase] ||
        ![ZLauncherGameDataUtils isPath:standardDestination insideDirectory:instancesBase]) return;

    __block NSString *previousSelectedProfileName = nil;
    void (^capturePreviousProfile)(void) = ^{
        previousSelectedProfileName = [PLProfiles.current.selectedProfileName copy];
    };
    if (NSThread.isMainThread) capturePreviousProfile();
    else dispatch_sync(dispatch_get_main_queue(), capturePreviousProfile);
    void (^previousHandler)(void) = self.handleError;
    self.handleError = ^{
        void (^rollbackProfile)(void) = ^{
            BOOL removedProfile = NO;
            NSArray<NSString *> *profileNames = [PLProfiles.current.profiles.allKeys copy];
            for (NSString *profileName in profileNames) {
                NSDictionary *profile = PLProfiles.current.profiles[profileName];
                NSString *relativeGameDir = [profile[@"gameDir"] isKindOfClass:NSString.class]
                    ? profile[@"gameDir"] : @"";
                if (relativeGameDir.length == 0 || relativeGameDir.isAbsolutePath) continue;
                NSString *profilePath = [[instancesBase stringByAppendingPathComponent:relativeGameDir]
                    stringByStandardizingPath];
                if (![profilePath isEqualToString:standardDestination]) continue;
                [PLProfiles.current.profiles removeObjectForKey:profileName];
                removedProfile = YES;
            }
            if (removedProfile) {
                if (previousSelectedProfileName.length > 0 &&
                    PLProfiles.current.profiles[previousSelectedProfileName] != nil) {
                    PLProfiles.current.selectedProfileName = previousSelectedProfileName;
                } else {
                    PLProfiles.current.selectedProfileName = PLProfiles.current.profiles.allKeys.firstObject;
                }
                [PLProfiles.current save];
            }
            [NSFileManager.defaultManager removeItemAtPath:standardDestination error:nil];
            if ([archivePath isKindOfClass:NSString.class] && archivePath.isAbsolutePath) {
                [NSFileManager.defaultManager removeItemAtPath:archivePath error:nil];
            }
        };
        if (NSThread.isMainThread) rollbackProfile();
        else dispatch_sync(dispatch_get_main_queue(), rollbackProfile);
        if (previousHandler) previousHandler();
    };
}

- (void)importModpackArchiveAtPath:(NSString *)archivePath {
    [self prepareForDownload];
    if (![archivePath isKindOfClass:NSString.class] || !archivePath.isAbsolutePath) {
        [self finishDownloadWithErrorString:@"The selected modpack archive path is invalid."];
        return;
    }
    NSDictionary *archiveAttributes = [NSFileManager.defaultManager attributesOfItemAtPath:archivePath error:nil];
    if (![archiveAttributes[NSFileType] isEqualToString:NSFileTypeRegular]) {
        [self finishDownloadWithErrorString:@"The selected modpack archive is missing or is not a regular file."];
        return;
    }
    NSString *instancesBase = [ZLauncherGameDataUtils instancesBaseDirectory];
    if (instancesBase.length == 0) {
        [self finishDownloadWithErrorString:@"The installations directory is unavailable."];
        return;
    }
    NSString *relativeDirectory = [NSString stringWithFormat:@"profiles/%@",
        NSUUID.UUID.UUIDString.lowercaseString];
    NSString *destination = [[instancesBase stringByAppendingPathComponent:relativeDirectory]
        stringByStandardizingPath];
    if (![ZLauncherGameDataUtils isPath:destination insideDirectory:instancesBase] ||
        [destination isEqualToString:instancesBase] ||
        [NSFileManager.defaultManager fileExistsAtPath:destination]) {
        [self finishDownloadWithErrorString:@"A safe, unique folder for the imported modpack could not be created."];
        return;
    }
    [self registerModpackFailureCleanupForDestination:destination archivePath:archivePath];
    ModrinthAPI *installer = [ModrinthAPI new];
    [installer downloader:self submitDownloadTasksFromPackage:archivePath toPath:destination];
}

- (void)downloadModpackFromAPI:(ModpackAPI *)api detail:(NSDictionary *)modDetail atIndex:(NSUInteger)selectedVersion {
    [self prepareForDownload];

    NSString *url = nil;
    NSUInteger size = 0;
    NSString *sha = nil;
    BOOL isCurseForge = [api isKindOfClass:CurseForgeAPI.class];
    if (isCurseForge) {
        NSArray *versions = [modDetail[@"versionDetails"] isKindOfClass:NSArray.class] ? modDetail[@"versionDetails"] : @[];
        if (selectedVersion >= versions.count || ![versions[selectedVersion] isKindOfClass:NSDictionary.class]) {
            [self finishDownloadWithErrorString:@"The selected CurseForge modpack version is no longer available."];
            return;
        }
        NSDictionary *selectedVersionInfo = versions[selectedVersion];
        NSDictionary *primaryFile = [selectedVersionInfo[@"primaryFile"] isKindOfClass:NSDictionary.class]
            ? selectedVersionInfo[@"primaryFile"] : @{};
        NSNumber *modID = [primaryFile[@"modId"] isKindOfClass:NSNumber.class] ? primaryFile[@"modId"] : nil;
        NSNumber *fileID = [primaryFile[@"fileId"] isKindOfClass:NSNumber.class] ? primaryFile[@"fileId"] : nil;
        size = [primaryFile[@"size"] isKindOfClass:NSNumber.class] ? [primaryFile[@"size"] unsignedLongLongValue] : 0;
        NSDictionary *hashes = [primaryFile[@"hashes"] isKindOfClass:NSDictionary.class] ? primaryFile[@"hashes"] : @{};
        sha = [hashes[@"sha1"] isKindOfClass:NSString.class] ? hashes[@"sha1"] : nil;
        url = [primaryFile[@"url"] isKindOfClass:NSString.class] ? primaryFile[@"url"] : nil;
        if (url.length == 0 && modID.longLongValue > 0 && fileID.longLongValue > 0) {
            url = [(CurseForgeAPI *)api downloadURLForModID:modID fileID:fileID];
        }
    } else {
        url = [modDetail[@"versionUrls"] isKindOfClass:NSArray.class] && selectedVersion < [modDetail[@"versionUrls"] count]
            ? modDetail[@"versionUrls"][selectedVersion] : nil;
        size = [modDetail[@"versionSizes"] isKindOfClass:NSArray.class] && selectedVersion < [modDetail[@"versionSizes"] count]
            ? [modDetail[@"versionSizes"][selectedVersion] unsignedLongLongValue] : 0;
        sha = [modDetail[@"versionHashes"] isKindOfClass:NSArray.class] && selectedVersion < [modDetail[@"versionHashes"] count] &&
            [modDetail[@"versionHashes"][selectedVersion] isKindOfClass:NSString.class]
            ? modDetail[@"versionHashes"][selectedVersion] : nil;
    }

    if (![url isKindOfClass:NSString.class] || url.length == 0 || sha.length == 0) {
        [self finishDownloadWithErrorString:isCurseForge
            ? @"CurseForge could not provide a downloadable ZIP with a SHA-1 checksum for this version."
            : @"The selected modpack version is missing its download URL or checksum."];
        return;
    }

    NSString *title = [modDetail[@"title"] isKindOfClass:NSString.class] ? modDetail[@"title"] : @"Modpack";
    NSString *lowerTitle = title.lowercaseString;
    NSString *slug = [lowerTitle stringByReplacingOccurrencesOfString:@"[^a-z0-9]+" withString:@"-" options:NSRegularExpressionSearch range:NSMakeRange(0, lowerTitle.length)];
    slug = [slug stringByTrimmingCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@"-"]];
    if (slug.length > 48) slug = [slug substringToIndex:48];
    if (slug.length == 0) slug = @"modpack";

    NSString *instancesBase = [ZLauncherGameDataUtils instancesBaseDirectory];
    if (instancesBase.length == 0) {
        [self finishDownloadWithErrorString:@"The installations directory is unavailable. The modpack was not installed."];
        return;
    }
    NSString *installationFolder = [NSString stringWithFormat:@"%@-%@", slug, NSUUID.UUID.UUIDString.lowercaseString];
    NSString *profilesRoot = [instancesBase stringByAppendingPathComponent:@"profiles"];
    NSString *installationPath = [profilesRoot stringByAppendingPathComponent:installationFolder];
    NSString *packageExtension = isCurseForge ? @"zip" : @"mrpack";
    NSString *packagePath = [NSTemporaryDirectory() stringByAppendingPathComponent:
        [NSString stringWithFormat:@"zlauncher-modpack-%@.%@", NSUUID.UUID.UUIDString, packageExtension]];

    if (![installationPath isAbsolutePath] ||
        [installationPath isEqualToString:instancesBase] ||
        ![ZLauncherGameDataUtils isPath:installationPath insideDirectory:instancesBase]) {
        [self finishDownloadWithErrorString:@"The modpack installation path failed validation."];
        return;
    }

    [self registerModpackFailureCleanupForDestination:installationPath archivePath:packagePath];

    __block BOOL packagePreparedInline = NO;
    NSURLSessionDownloadTask *task = [self createDownloadTask:url size:size sha:sha altName:nil toPath:packagePath success:^{
        packagePreparedInline = YES;
        [api downloader:self submitDownloadTasksFromPackage:packagePath toPath:installationPath];
    }];
    if (task) [task resume];
    else if (!packagePreparedInline && !self.progress.cancelled && !self.progress.finished) {
        [self finishDownloadWithErrorString:@"The modpack archive could not be queued for download."];
    }
}

#pragma mark - Utilities

- (void)completeModpackPreparation {
    NSProgress *progress = self.progress;
    if (!progress || progress.cancelled) return;
    // prepareForDownload contributes one sentinel unit. Manifest entry counts are not byte
    // progress and previously prevented the parent progress from finishing after downloads.
    if (progress.totalUnitCount > progress.completedUnitCount) {
        progress.totalUnitCount -= 1;
    }
    if (self.textProgress.totalUnitCount > 0) self.textProgress.totalUnitCount -= 1;
    if (progress.totalUnitCount <= progress.completedUnitCount) {
        progress.totalUnitCount = MAX(1, progress.completedUnitCount);
        progress.completedUnitCount = progress.totalUnitCount;
        self.textProgress.totalUnitCount = MAX(1, self.textProgress.completedUnitCount);
        self.textProgress.completedUnitCount = self.textProgress.totalUnitCount;
    }
}

- (void)prepareForDownload {
    // Create a fake progress which is used to update completedUnitCount properly
    // (completedUnitCount does not update unless subprogress completes)
    self.textProgress = [NSProgress new];
    self.textProgress.kind = NSProgressKindFile;
    self.textProgress.fileOperationKind = NSProgressFileOperationKindDownloading;
    self.textProgress.totalUnitCount = -1;

    self.progress = [NSProgress new];
    // Push 1 byte so it won't accidentally finish after downloading assets index
    self.progress.totalUnitCount = 1;
    [self.fileList removeAllObjects];
    [self.progressList removeAllObjects];
}

- (void)finishDownloadWithErrorString:(NSString *)error {
    [self.progress cancel];
    [self.manager invalidateSessionCancelingTasks:YES resetSession:YES];
    showDialog(localize(@"Error", nil), error);
    if (self.handleError) self.handleError();
}

- (void)cancelDownloads {
    if (self.progress.cancelled || self.progress.finished) return;
    [self.progress cancel];
    [self.manager invalidateSessionCancelingTasks:YES resetSession:YES];
    if (self.handleError) self.handleError();
}

- (void)finishDownloadWithError:(NSError *)error file:(NSString *)file {
    NSString *errorStr = [NSString stringWithFormat:localize(@"launcher.mcl.error_download", NULL), file, error.localizedDescription];
    NSLog(@"[MCDL] Error: %@ %@", errorStr, NSThread.callStackSymbols);
    [self finishDownloadWithErrorString:errorStr];
}

// Check if the account has permission to download
- (BOOL)checkAccessWithDialog:(BOOL)show {
    // for now
    BOOL accessible = [BaseAuthenticator.current.authData[@"username"] hasPrefix:@"Demo."] || BaseAuthenticator.current.authData[@"xboxGamertag"] != nil;
    if (!accessible) {
        [self.progress cancel];
        if (show) {
            [self finishDownloadWithErrorString:@"Minecraft can't be legally installed when logged in with a local account. Please switch to an online account to continue."];
        }
    }
    return accessible;
}

// Check SHA of the file
- (BOOL)checkSHAIgnorePref:(NSString *)sha forFile:(NSString *)path altName:(NSString *)altName logSuccess:(BOOL)logSuccess {
    if (sha.length == 0) {
        // When sha = skip, only check for file existence
        BOOL existence = [NSFileManager.defaultManager fileExistsAtPath:path];
        if (existence) {
            NSLog(@"[MCDL] Warning: couldn't find SHA for %@, have to assume it's good.", path);
        }
        return existence;
    }

    NSData *data = [NSData dataWithContentsOfFile:path];
    if (data == nil) {
        NSLog(@"[MCDL] SHA1 checker: file doesn't exist: %@", altName ? altName : path.lastPathComponent);
        return NO;
    }

    unsigned char digest[CC_SHA1_DIGEST_LENGTH];
    CC_SHA1(data.bytes, (CC_LONG)data.length, digest);
    NSMutableString *localSHA = [NSMutableString stringWithCapacity:CC_SHA1_DIGEST_LENGTH * 2];
    for(int i = 0; i < CC_SHA1_DIGEST_LENGTH; i++) {
        [localSHA appendFormat:@"%02x", digest[i]];
    }

    BOOL check = [sha isEqualToString:localSHA];
    if (!check || (getPrefBool(@"general.debug_logging") && logSuccess)) {
        NSLog(@"[MCDL] SHA1 %@ for %@%@",
          (check ? @"passed" : @"failed"), 
          (altName ? altName : path.lastPathComponent),
          (check ? @"" : [NSString stringWithFormat:@" (expected: %@, got: %@)", sha, localSHA]));
    }
    return check;
}

- (BOOL)checkSHA:(NSString *)sha forFile:(NSString *)path altName:(NSString *)altName logSuccess:(BOOL)logSuccess {
    if (getPrefBool(@"general.check_sha")) {
        return [self checkSHAIgnorePref:sha forFile:path altName:altName logSuccess:logSuccess];
    } else {
        return [NSFileManager.defaultManager fileExistsAtPath:path];
    }
}

- (BOOL)checkSHA:(NSString *)sha forFile:(NSString *)path altName:(NSString *)altName {
    return [self checkSHA:sha forFile:path altName:altName logSuccess:altName==nil];
}

@end
