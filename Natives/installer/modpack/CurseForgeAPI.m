#import <Foundation/Foundation.h>
#import <Security/Security.h>
#include <sys/stat.h>
#import "AFNetworking.h"
#import "CurseForgeAPI.h"
#import "MinecraftResourceDownloadTask.h"
#import "PLProfiles.h"
#import "ZLauncherGameDataUtils.h"

static NSString * const ZLCurseForgeKeychainService = @"org.zlauncher.curseforge";
static NSString * const ZLCurseForgeKeychainAccount = @"api-key";
static const NSInteger ZLCurseForgeMinecraftGameID = 432;
static const NSInteger ZLCurseForgeMinecraftModsClassID = 6;
static const NSInteger ZLCurseForgeMinecraftModpacksClassID = 4471;

static BOOL ZLCurseForgePathHasSymlinkInPath(NSString *path, NSString *root) {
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

static BOOL ZLCurseForgeSafeVersionComponent(NSString *value) {
    if (![value isKindOfClass:NSString.class] || value.length == 0 || value.length > 128 ||
        [value isEqualToString:@"."] || [value isEqualToString:@".."]) return NO;
    NSCharacterSet *allowed = [NSCharacterSet characterSetWithCharactersInString:
        @"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._+-"];
    return [value rangeOfCharacterFromSet:allowed.invertedSet].location == NSNotFound;
}

static NSString *ZLCurseForgeSafeProfileName(NSString *value) {
    NSString *source = [value isKindOfClass:NSString.class]
        ? [value stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] : @"";
    if (source.length == 0) source = @"CurseForge Modpack";
    NSMutableString *safe = [NSMutableString new];
    NSCharacterSet *invalid = [NSCharacterSet characterSetWithCharactersInString:@"/\\\\:|<>?*"];
    for (NSUInteger index = 0; index < source.length; index++) {
        unichar character = [source characterAtIndex:index];
        if ([[NSCharacterSet controlCharacterSet] characterIsMember:character] ||
            [invalid characterIsMember:character]) {
            [safe appendString:@" "];
        } else {
            [safe appendFormat:@"%C", character];
        }
    }
    NSString *trimmed = [safe stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (trimmed.length > 80) trimmed = [trimmed substringToIndex:80];
    return trimmed.length > 0 ? trimmed : @"CurseForge Modpack";
}

static NSString *ZLCurseForgeSHA1FromHashes(NSArray *rawHashes) {
    if (![rawHashes isKindOfClass:NSArray.class]) return nil;
    NSCharacterSet *invalidHex = [NSCharacterSet characterSetWithCharactersInString:@"0123456789abcdefABCDEF"].invertedSet;
    for (id candidate in rawHashes) {
        if (![candidate isKindOfClass:NSDictionary.class]) continue;
        NSDictionary *hash = (NSDictionary *)candidate;
        NSString *value = [hash[@"value"] isKindOfClass:NSString.class] ? hash[@"value"] : @"";
        if ([hash[@"algo"] integerValue] == 1 && value.length == 40 &&
            [value rangeOfCharacterFromSet:invalidHex].location == NSNotFound) return value.lowercaseString;
    }
    return nil;
}


@interface CurseForgeAPI ()
@property(nonatomic, copy) NSDictionary<NSString *, NSString *> *lastSearchFilters;


@end

@implementation CurseForgeAPI

+ (NSDictionary *)keychainQuery {
    return @{
        (__bridge id)kSecClass: (__bridge id)kSecClassGenericPassword,
        (__bridge id)kSecAttrService: ZLCurseForgeKeychainService,
        (__bridge id)kSecAttrAccount: ZLCurseForgeKeychainAccount
    };
}

+ (NSString *)storedAPIKey {
    NSMutableDictionary *query = [[self keychainQuery] mutableCopy];
    query[(__bridge id)kSecReturnData] = @YES;
    query[(__bridge id)kSecMatchLimit] = (__bridge id)kSecMatchLimitOne;
    CFTypeRef result = NULL;
    OSStatus status = SecItemCopyMatching((__bridge CFDictionaryRef)query, &result);
    if (status != errSecSuccess || result == NULL) return nil;
    NSData *data = CFBridgingRelease(result);
    NSString *key = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
    return [key stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
}

+ (BOOL)hasAPIKey {
    return [self storedAPIKey].length > 0;
}

+ (BOOL)saveAPIKey:(NSString *)apiKey error:(NSError **)error {
    NSString *cleanKey = [apiKey stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (cleanKey.length < 12 || cleanKey.length > 512) {
        if (error) *error = [NSError errorWithDomain:@"ZLauncherCurseForge" code:1
            userInfo:@{NSLocalizedDescriptionKey:@"The CurseForge API key is empty or has an invalid length."}];
        return NO;
    }
    NSData *data = [cleanKey dataUsingEncoding:NSUTF8StringEncoding];
    NSDictionary *query = [self keychainQuery];
    NSDictionary *attributes = @{(__bridge id)kSecValueData:data};
    OSStatus status = SecItemUpdate((__bridge CFDictionaryRef)query, (__bridge CFDictionaryRef)attributes);
    if (status == errSecItemNotFound) {
        NSMutableDictionary *item = [query mutableCopy];
        item[(__bridge id)kSecValueData] = data;
        item[(__bridge id)kSecAttrAccessible] = (__bridge id)kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly;
        status = SecItemAdd((__bridge CFDictionaryRef)item, NULL);
    }
    if (status != errSecSuccess) {
        if (error) *error = [NSError errorWithDomain:NSOSStatusErrorDomain code:status
            userInfo:@{NSLocalizedDescriptionKey:@"iOS Keychain could not save the CurseForge API key."}];
        return NO;
    }
    return YES;
}

+ (void)removeAPIKey {
    SecItemDelete((__bridge CFDictionaryRef)[self keychainQuery]);
}

- (instancetype)init {
    return [super initWithURL:@"https://api.curseforge.com/v1"];
}

- (id)getEndpoint:(NSString *)endpoint params:(NSDictionary *)params {
    NSString *apiKey = [CurseForgeAPI storedAPIKey];
    if (apiKey.length == 0) {
        self.lastError = [NSError errorWithDomain:@"ZLauncherCurseForge" code:2
            userInfo:@{NSLocalizedDescriptionKey:@"CurseForge browsing needs an API key saved in the launcher. No request was sent."}];
        return nil;
    }

    self.lastError = nil;
    __block id responseObject = nil;
    dispatch_group_t group = dispatch_group_create();
    dispatch_group_enter(group);

    NSString *url = [self.baseURL stringByAppendingPathComponent:endpoint];
    AFHTTPSessionManager *manager = [AFHTTPSessionManager manager];
    manager.responseSerializer.acceptableContentTypes = [NSSet setWithObjects:@"application/json", @"text/json", nil];
    [manager.requestSerializer setValue:apiKey forHTTPHeaderField:@"x-api-key"];
    [manager GET:url parameters:params headers:nil progress:nil
         success:^(NSURLSessionTask *task, id response) {
        responseObject = response;
        dispatch_group_leave(group);
    } failure:^(NSURLSessionTask *task, NSError *requestError) {
        self.lastError = requestError;
        dispatch_group_leave(group);
    }];
    dispatch_group_wait(group, DISPATCH_TIME_FOREVER);
    return responseObject;
}


- (id)postEndpoint:(NSString *)endpoint body:(NSDictionary *)body {
    NSString *apiKey = [CurseForgeAPI storedAPIKey];
    if (apiKey.length == 0) {
        self.lastError = [NSError errorWithDomain:@"ZLauncherCurseForge" code:2
            userInfo:@{NSLocalizedDescriptionKey:@"CurseForge needs an API key saved in the launcher. No request was sent."}];
        return nil;
    }

    self.lastError = nil;
    __block id responseObject = nil;
    dispatch_group_t group = dispatch_group_create();
    dispatch_group_enter(group);

    NSString *url = [self.baseURL stringByAppendingPathComponent:endpoint];
    AFHTTPSessionManager *manager = [AFHTTPSessionManager manager];
    manager.requestSerializer = [AFJSONRequestSerializer serializer];
    manager.responseSerializer.acceptableContentTypes = [NSSet setWithObjects:@"application/json", @"text/json", nil];
    [manager.requestSerializer setValue:apiKey forHTTPHeaderField:@"x-api-key"];
    [manager POST:url parameters:body headers:nil progress:nil
          success:^(NSURLSessionTask *task, id response) {
        responseObject = response;
        dispatch_group_leave(group);
    } failure:^(NSURLSessionTask *task, NSError *requestError) {
        self.lastError = requestError;
        dispatch_group_leave(group);
    }];
    dispatch_group_wait(group, DISPATCH_TIME_FOREVER);
    return responseObject;
}

- (NSNumber *)modLoaderTypeForName:(NSString *)name {
    NSString *loader = [name isKindOfClass:NSString.class] ? name.lowercaseString : @"";
    if ([loader isEqualToString:@"forge"]) return @1;
    if ([loader isEqualToString:@"fabric"]) return @4;
    if ([loader isEqualToString:@"quilt"]) return @5;
    if ([loader isEqualToString:@"neoforge"]) return @6;
    return nil;
}

- (NSString *)downloadURLForModID:(NSNumber *)modID fileID:(NSNumber *)fileID {
    if (![modID isKindOfClass:NSNumber.class] || modID.longLongValue <= 0 ||
        ![fileID isKindOfClass:NSNumber.class] || fileID.longLongValue <= 0) {
        self.lastError = [NSError errorWithDomain:@"ZLauncherCurseForge" code:5
            userInfo:@{NSLocalizedDescriptionKey:@"The CurseForge file identifier is invalid."}];
        return nil;
    }

    NSDictionary *response = [self getEndpoint:
        [NSString stringWithFormat:@"mods/%@/files/%@/download-url", modID, fileID] params:nil];
    id rawValue = [response isKindOfClass:NSDictionary.class] ? response[@"data"] : nil;
    NSString *downloadURL = [rawValue isKindOfClass:NSString.class] ? rawValue : @"";
    NSURL *url = [NSURL URLWithString:downloadURL];
    if (url == nil || ![url.scheme.lowercaseString isEqualToString:@"https"] ||
        url.host.length == 0 || url.user.length > 0 || url.password.length > 0) {
        if (self.lastError == nil) {
            self.lastError = [NSError errorWithDomain:@"ZLauncherCurseForge" code:6
                userInfo:@{NSLocalizedDescriptionKey:@"CurseForge did not provide a distributable HTTPS download URL for this file."}];
        }
        return nil;
    }
    return downloadURL;
}

- (NSDictionary *)normalizedFileFromResponse:(NSDictionary *)rawFile
                                        modID:(NSNumber *)modID
                                  gameVersion:(NSString *)gameVersion
                                       loader:(NSString *)loader {
    if (![rawFile isKindOfClass:NSDictionary.class] ||
        ![rawFile[@"isAvailable"] respondsToSelector:@selector(boolValue)] ||
        ![rawFile[@"isAvailable"] boolValue]) return nil;

    NSNumber *fileID = [rawFile[@"id"] isKindOfClass:NSNumber.class] ? rawFile[@"id"] : nil;
    NSString *rawFilename = [rawFile[@"fileName"] isKindOfClass:NSString.class] ? rawFile[@"fileName"] : @"";
    NSString *filename = rawFilename.lastPathComponent;
    if (fileID == nil || fileID.longLongValue <= 0 || filename.length == 0 ||
        [filename isEqualToString:@"."] || [filename isEqualToString:@".."] ||
        [filename rangeOfCharacterFromSet:NSCharacterSet.controlCharacterSet].location != NSNotFound ||
        ![filename.pathExtension.lowercaseString isEqualToString:@"jar"]) return nil;

    NSArray<NSString *> *gameVersions = [rawFile[@"gameVersions"] isKindOfClass:NSArray.class]
        ? rawFile[@"gameVersions"] : @[];
    if (gameVersion.length > 0 && ![gameVersions containsObject:gameVersion]) return nil;

    NSString *downloadURL = [rawFile[@"downloadUrl"] isKindOfClass:NSString.class]
        ? rawFile[@"downloadUrl"] : @"";
    if (downloadURL.length > 0) {
        NSURL *url = [NSURL URLWithString:downloadURL];
        if (url == nil || ![url.scheme.lowercaseString isEqualToString:@"https"] ||
            url.host.length == 0 || url.user.length > 0 || url.password.length > 0) return nil;
    }

    NSMutableDictionary *hashes = [NSMutableDictionary new];
    NSArray *rawHashes = [rawFile[@"hashes"] isKindOfClass:NSArray.class] ? rawFile[@"hashes"] : @[];
    for (id candidate in rawHashes) {
        if (![candidate isKindOfClass:NSDictionary.class]) continue;
        NSDictionary *hash = (NSDictionary *)candidate;
        NSString *value = [hash[@"value"] isKindOfClass:NSString.class] ? hash[@"value"] : @"";
        if ([hash[@"algo"] integerValue] != 1 || value.length != 40) continue;
        NSCharacterSet *invalidHex = [NSCharacterSet characterSetWithCharactersInString:@"0123456789abcdefABCDEF"].invertedSet;
        if ([value rangeOfCharacterFromSet:invalidHex].location != NSNotFound) continue;
        hashes[@"sha1"] = value.lowercaseString;
        break;
    }
    if (![hashes[@"sha1"] isKindOfClass:NSString.class]) return nil;

    NSMutableArray<NSDictionary *> *requiredDependencies = [NSMutableArray new];
    NSArray *rawDependencies = [rawFile[@"dependencies"] isKindOfClass:NSArray.class]
        ? rawFile[@"dependencies"] : @[];
    for (id candidate in rawDependencies) {
        if (![candidate isKindOfClass:NSDictionary.class]) continue;
        NSDictionary *dependency = (NSDictionary *)candidate;
        if (![dependency[@"relationType"] respondsToSelector:@selector(integerValue)] ||
            [dependency[@"relationType"] integerValue] != 3) continue;

        NSNumber *dependencyModID = [dependency[@"modId"] isKindOfClass:NSNumber.class]
            ? dependency[@"modId"] : nil;
        NSNumber *dependencyFileID = [dependency[@"fileId"] isKindOfClass:NSNumber.class]
            ? dependency[@"fileId"] : nil;
        if (dependencyModID == nil || dependencyModID.longLongValue <= 0 ||
            (dependencyFileID != nil && dependencyFileID.longLongValue <= 0)) {
            self.lastError = [NSError errorWithDomain:@"ZLauncherCurseForge" code:7
                userInfo:@{NSLocalizedDescriptionKey:@"A required CurseForge dependency has no valid mod or file identifier. The file cannot be installed safely."}];
            return nil;
        }
        NSMutableDictionary *requiredDependency = [@{@"modId": dependencyModID} mutableCopy];
        if (dependencyFileID != nil) requiredDependency[@"fileId"] = dependencyFileID;
        [requiredDependencies addObject:requiredDependency];
    }

    NSMutableDictionary *normalized = [@{
        @"id": fileID.stringValue,
        @"fileId": fileID,
        @"modId": modID,
        @"filename": filename,
        @"url": downloadURL,
        @"size": [rawFile[@"fileLength"] isKindOfClass:NSNumber.class] ? rawFile[@"fileLength"] : @0,
        @"hashes": hashes,
        @"dependencies": requiredDependencies,
        @"game_versions": gameVersions,
        @"loaders": loader.length > 0 ? @[loader] : @[]
    } mutableCopy];
    NSString *displayName = [rawFile[@"displayName"] isKindOfClass:NSString.class]
        ? rawFile[@"displayName"] : filename;
    normalized[@"displayName"] = displayName;
    normalized[@"date_published"] = [rawFile[@"fileDate"] isKindOfClass:NSString.class] ? rawFile[@"fileDate"] : @"";
    return normalized;
}


- (NSDictionary *)normalizedModpackFileFromResponse:(NSDictionary *)rawFile
                                                 modID:(NSNumber *)modID
                                           gameVersion:(NSString *)gameVersion {
    if (![rawFile isKindOfClass:NSDictionary.class] ||
        ![rawFile[@"isAvailable"] respondsToSelector:@selector(boolValue)] ||
        ![rawFile[@"isAvailable"] boolValue]) return nil;

    NSNumber *fileID = [rawFile[@"id"] isKindOfClass:NSNumber.class] ? rawFile[@"id"] : nil;
    NSString *rawFilename = [rawFile[@"fileName"] isKindOfClass:NSString.class] ? rawFile[@"fileName"] : @"";
    if ([rawFilename containsString:@"/"] || [rawFilename containsString:@"\\"] ||
        [rawFilename rangeOfCharacterFromSet:NSCharacterSet.controlCharacterSet].location != NSNotFound) return nil;
    NSString *filename = rawFilename.lastPathComponent;
    if (fileID.longLongValue <= 0 || filename.length == 0 ||
        ![filename.pathExtension.lowercaseString isEqualToString:@"zip"] ||
        ![ModpackUtils isSafeRelativePath:filename]) return nil;

    NSArray<NSString *> *rawVersions = [rawFile[@"gameVersions"] isKindOfClass:NSArray.class]
        ? rawFile[@"gameVersions"] : @[];
    if (gameVersion.length > 0 && ![rawVersions containsObject:gameVersion]) return nil;

    NSMutableArray<NSString *> *gameVersions = [NSMutableArray new];
    NSMutableArray<NSString *> *loaders = [NSMutableArray new];
    NSRegularExpression *versionPattern = [NSRegularExpression regularExpressionWithPattern:@"^[0-9]+(?:\\.[0-9A-Za-z]+){1,3}$" options:0 error:nil];
    for (id value in rawVersions) {
        if (![value isKindOfClass:NSString.class]) continue;
        NSString *candidate = (NSString *)value;
        NSRange range = NSMakeRange(0, candidate.length);
        if ([versionPattern numberOfMatchesInString:candidate options:0 range:range] == 1) {
            if (![gameVersions containsObject:candidate]) [gameVersions addObject:candidate];
            continue;
        }
        NSString *lower = candidate.lowercaseString;
        if (([lower isEqualToString:@"forge"] || [lower isEqualToString:@"fabric"] ||
             [lower isEqualToString:@"quilt"] || [lower isEqualToString:@"neoforge"]) &&
            ![loaders containsObject:lower]) [loaders addObject:lower];
    }
    if (gameVersions.count == 0 && gameVersion.length > 0) [gameVersions addObject:gameVersion];

    NSNumber *rawLoaderType = [rawFile[@"modLoaderType"] isKindOfClass:NSNumber.class]
        ? rawFile[@"modLoaderType"] : nil;
    NSString *reportedLoader = nil;
    switch (rawLoaderType.integerValue) {
        case 1: reportedLoader = @"forge"; break;
        case 4: reportedLoader = @"fabric"; break;
        case 5: reportedLoader = @"quilt"; break;
        case 6: reportedLoader = @"neoforge"; break;
        default: break;
    }
    if (reportedLoader.length > 0 && ![loaders containsObject:reportedLoader]) [loaders addObject:reportedLoader];

    NSNumber *fileLength = [rawFile[@"fileLength"] isKindOfClass:NSNumber.class] ? rawFile[@"fileLength"] : nil;
    if (fileLength == nil || fileLength.longLongValue <= 0 ||
        fileLength.unsignedLongLongValue > 2ULL * 1024ULL * 1024ULL * 1024ULL) return nil;
    NSString *sha1 = ZLCurseForgeSHA1FromHashes(rawFile[@"hashes"]);
    if (sha1.length != 40) return nil;

    NSString *downloadURL = [rawFile[@"downloadUrl"] isKindOfClass:NSString.class] ? rawFile[@"downloadUrl"] : @"";
    if (downloadURL.length > 0) {
        NSURL *url = [NSURL URLWithString:downloadURL];
        if (url == nil || ![url.scheme.lowercaseString isEqualToString:@"https"] ||
            url.host.length == 0 || url.user.length > 0 || url.password.length > 0) return nil;
    }

    return @{
        @"id": fileID.stringValue,
        @"fileId": fileID,
        @"modId": modID,
        @"filename": filename,
        @"displayName": [rawFile[@"displayName"] isKindOfClass:NSString.class] ? rawFile[@"displayName"] : filename,
        @"url": downloadURL,
        @"size": fileLength,
        @"hashes": @{@"sha1": sha1},
        @"game_versions": gameVersions,
        @"loaders": loaders,
        @"date_published": [rawFile[@"fileDate"] isKindOfClass:NSString.class] ? rawFile[@"fileDate"] : @""
    };
}

- (void)loadModpackDetailsForModID:(NSNumber *)modID
                           filters:(NSDictionary *)filters
                              item:(NSMutableDictionary *)item {
    NSString *gameVersion = [filters[@"mcVersion"] isKindOfClass:NSString.class] ? filters[@"mcVersion"] : @"";
    NSString *loaderName = [filters[@"loader"] isKindOfClass:NSString.class] ? filters[@"loader"] : @"";
    NSMutableDictionary *params = [@{@"pageSize": @50, @"index": @0} mutableCopy];
    if (gameVersion.length > 0) params[@"gameVersion"] = gameVersion;
    NSNumber *loaderType = [self modLoaderTypeForName:loaderName];
    // CurseForge requires a game version whenever a mod-loader filter is sent.
    if (loaderType != nil && gameVersion.length > 0) params[@"modLoaderType"] = loaderType;

    NSDictionary *response = [self getEndpoint:[NSString stringWithFormat:@"mods/%@/files", modID] params:params];
    NSArray *files = [response[@"data"] isKindOfClass:NSArray.class] ? response[@"data"] : nil;
    if (files == nil) {
        item[@"versionDetailsLoaded"] = @NO;
        return;
    }

    NSMutableArray<NSDictionary *> *versions = [NSMutableArray new];
    for (id candidate in files) {
        if (![candidate isKindOfClass:NSDictionary.class]) continue;
        NSDictionary *normalized = [self normalizedModpackFileFromResponse:candidate modID:modID gameVersion:gameVersion];
        if (normalized == nil) continue;
        if (loaderName.length > 0 &&
            ![normalized[@"loaders"] containsObject:loaderName.lowercaseString]) continue;
        NSString *displayName = normalized[@"displayName"] ?: normalized[@"filename"];
        [versions addObject:@{
            @"id": [normalized[@"fileId"] stringValue],
            @"version_number": displayName,
            @"name": displayName,
            @"game_versions": normalized[@"game_versions"] ?: @[],
            @"loaders": normalized[@"loaders"] ?: @[],
            @"date_published": normalized[@"date_published"] ?: @"",
            @"primaryFile": normalized
        }];
    }

    item[@"versionDetails"] = versions;
    item[@"versionDetailsLoaded"] = @(versions.count > 0);
    if (versions.count == 0 && self.lastError == nil) {
        self.lastError = [NSError errorWithDomain:@"ZLauncherCurseForge" code:12
            userInfo:@{NSLocalizedDescriptionKey:@"CurseForge returned no available, checksummed ZIP versions for this modpack and filter."}];
    }
}


- (NSArray<NSDictionary *> *)loadCategories {
    return [self loadCategoriesForProjectType:@"mod"];
}

- (NSArray<NSDictionary *> *)loadCategoriesForProjectType:(NSString *)projectType {
    BOOL isModpack = [projectType isEqualToString:@"modpack"];
    if (projectType.length > 0 && !isModpack && ![projectType isEqualToString:@"mod"]) {
        self.lastError = [NSError errorWithDomain:@"ZLauncherCurseForge" code:13
            userInfo:@{NSLocalizedDescriptionKey:@"This CurseForge catalog class is not supported by the current browser."}];
        return nil;
    }
    self.lastError = nil;
    NSInteger classID = isModpack ? ZLCurseForgeMinecraftModpacksClassID : ZLCurseForgeMinecraftModsClassID;
    NSDictionary *response = [self getEndpoint:@"categories" params:@{
        @"gameId": @(ZLCurseForgeMinecraftGameID), @"classId": @(classID)
    }];
    NSArray *rawCategories = [response isKindOfClass:NSDictionary.class] &&
        [response[@"data"] isKindOfClass:NSArray.class] ? response[@"data"] : nil;
    if (rawCategories == nil) return nil;
    NSMutableArray<NSDictionary *> *categories = [NSMutableArray new];
    for (id candidate in rawCategories) {
        if (![candidate isKindOfClass:NSDictionary.class]) continue;
        NSDictionary *raw = (NSDictionary *)candidate;
        NSNumber *categoryID = [raw[@"id"] isKindOfClass:NSNumber.class] ? raw[@"id"] : nil;
        NSString *name = [raw[@"name"] isKindOfClass:NSString.class] ? raw[@"name"] : @"";
        if (categoryID.longLongValue <= 0 || name.length == 0) continue;
        [categories addObject:@{@"value":categoryID.stringValue, @"name":name}];
    }
    [categories sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
        return [a[@"name"] localizedCaseInsensitiveCompare:b[@"name"]];
    }];
    return categories;
}

- (NSMutableArray *)searchModWithFilters:(NSDictionary<NSString *,NSString *> *)filters
                      previousPageResult:(NSMutableArray *)previousResult {
    NSDictionary *safeFilters = [filters isKindOfClass:NSDictionary.class] ? [filters copy] : @{};
    self.lastSearchFilters = safeFilters;
    self.lastError = nil;

    NSString *projectType = [safeFilters[@"projectType"] isKindOfClass:NSString.class]
        ? safeFilters[@"projectType"] : @"";
    NSString *minecraftVersion = [safeFilters[@"mcVersion"] isKindOfClass:NSString.class]
        ? safeFilters[@"mcVersion"] : @"";
    NSString *loaderName = [safeFilters[@"loader"] isKindOfClass:NSString.class]
        ? safeFilters[@"loader"] : @"";
    NSString *query = [safeFilters[@"name"] isKindOfClass:NSString.class] ? safeFilters[@"name"] : @"";
    NSString *sortMode = [safeFilters[@"sort"] isKindOfClass:NSString.class] ? safeFilters[@"sort"] : @"relevance";

    BOOL isModpack = [projectType isEqualToString:@"modpack"];
    if (projectType.length > 0 && ![projectType isEqualToString:@"mod"] && !isModpack) {
        self.lastError = [NSError errorWithDomain:@"ZLauncherCurseForge" code:3
            userInfo:@{NSLocalizedDescriptionKey:@"This CurseForge catalog class is not supported by the current browser."}];
        return nil;
    }

    NSInteger classID = isModpack ? ZLCurseForgeMinecraftModpacksClassID : ZLCurseForgeMinecraftModsClassID;
    NSMutableDictionary *params = [@{
        @"gameId": @(ZLCurseForgeMinecraftGameID),
        @"classId": @(classID),
        @"pageSize": @50,
        @"index": @([previousResult isKindOfClass:NSMutableArray.class] ? previousResult.count : 0),
        @"sortOrder": @"desc"
    } mutableCopy];
    NSInteger sortField = [sortMode isEqualToString:@"downloads"] ? 6 :
        ([sortMode isEqualToString:@"updated"] ? 3 :
         ([sortMode isEqualToString:@"newest"] ? 11 :
          ([sortMode isEqualToString:@"rating"] ? 12 :
           ([sortMode isEqualToString:@"name"] ? 4 : 2))));
    params[@"sortField"] = @(sortField);
    NSString *categoryValue = [safeFilters[@"category"] isKindOfClass:NSString.class] ? safeFilters[@"category"] : @"";
    NSScanner *categoryScanner = [NSScanner scannerWithString:categoryValue];
    long long categoryID = 0;
    if (categoryValue.length > 0 && [categoryScanner scanLongLong:&categoryID] &&
        categoryScanner.isAtEnd && categoryID > 0) params[@"categoryId"] = @(categoryID);
    if (query.length > 0) params[@"searchFilter"] = query;
    if (minecraftVersion.length > 0) params[@"gameVersion"] = minecraftVersion;
    NSNumber *loaderType = [self modLoaderTypeForName:loaderName];
    // The official API requires a game version whenever a loader filter is sent.
    if (loaderType != nil && minecraftVersion.length > 0) params[@"modLoaderType"] = loaderType;

    NSDictionary *response = [self getEndpoint:@"mods/search" params:params];
    NSArray *hits = [response[@"data"] isKindOfClass:NSArray.class] ? response[@"data"] : nil;
    if (hits == nil) return nil;

    NSMutableArray *results = previousResult ?: [NSMutableArray new];
    for (id candidate in hits) {
        if (![candidate isKindOfClass:NSDictionary.class]) continue;
        NSDictionary *mod = (NSDictionary *)candidate;
        NSNumber *modID = [mod[@"id"] isKindOfClass:NSNumber.class] ? mod[@"id"] : nil;
        if (modID == nil || modID.longLongValue <= 0) continue;
        NSDictionary *logo = [mod[@"logo"] isKindOfClass:NSDictionary.class] ? mod[@"logo"] : @{};
        NSDictionary *links = [mod[@"links"] isKindOfClass:NSDictionary.class] ? mod[@"links"] : @{};
        NSArray *rawAuthors = [mod[@"authors"] isKindOfClass:NSArray.class] ? mod[@"authors"] : @[];
        NSString *authorName = @"CurseForge";
        for (id author in rawAuthors) {
            if ([author isKindOfClass:NSDictionary.class] &&
                [author[@"name"] isKindOfClass:NSString.class] && [author[@"name"] length] > 0) {
                authorName = author[@"name"];
                break;
            }
        }
        NSArray *rawCategories = [mod[@"categories"] isKindOfClass:NSArray.class] ? mod[@"categories"] : @[];
        NSMutableArray<NSString *> *categoryNames = [NSMutableArray new];
        for (id category in rawCategories) {
            if (![category isKindOfClass:NSDictionary.class]) continue;
            NSString *name = [category[@"name"] isKindOfClass:NSString.class] ? category[@"name"] : nil;
            if (name.length > 0) [categoryNames addObject:name];
        }
                NSMutableDictionary *item = [@{
            @"apiSource": @2,
            @"id": [NSString stringWithFormat:@"curseforge:%@", modID],
            @"title": [mod[@"name"] isKindOfClass:NSString.class] ? mod[@"name"] : @"Untitled CurseForge project",
            @"description": [mod[@"summary"] isKindOfClass:NSString.class] ? mod[@"summary"] : @"",
            @"downloads": [mod[@"downloadCount"] isKindOfClass:NSNumber.class] ? mod[@"downloadCount"] : @0,
            @"author": authorName,
            @"categories": categoryNames,
            @"imageUrl": [logo[@"url"] isKindOfClass:NSString.class] ? logo[@"url"] :
                ([logo[@"thumbnailUrl"] isKindOfClass:NSString.class] ? logo[@"thumbnailUrl"] : @""),
            @"websiteUrl": [links[@"websiteUrl"] isKindOfClass:NSString.class] ? links[@"websiteUrl"] : @"",
            @"isModpack": @(isModpack),
            @"zlauncher.searchFilters": safeFilters
        } mutableCopy];
        [results addObject:item];
    }

    NSDictionary *pagination = [response[@"pagination"] isKindOfClass:NSDictionary.class] ? response[@"pagination"] : @{};
    NSUInteger index = [pagination[@"index"] unsignedIntegerValue];
    NSUInteger count = [pagination[@"resultCount"] unsignedIntegerValue];
    NSUInteger total = [pagination[@"totalCount"] unsignedIntegerValue];
    self.reachedLastPage = count == 0 || index + count >= total;
    return results;
}

- (NSDictionary *)loadCompatibleFileForModID:(NSNumber *)modID
                                preferredFileID:(NSNumber *)preferredFileID
                                    gameVersion:(NSString *)gameVersion
                                         loader:(NSString *)loader {
    self.lastError = nil;
    if (![modID isKindOfClass:NSNumber.class] || modID.longLongValue <= 0 ||
        (preferredFileID != nil && (![preferredFileID isKindOfClass:NSNumber.class] || preferredFileID.longLongValue <= 0)) ||
        ![gameVersion isKindOfClass:NSString.class] || gameVersion.length == 0 ||
        ![loader isKindOfClass:NSString.class] || loader.length == 0) {
        self.lastError = [NSError errorWithDomain:@"ZLauncherCurseForge" code:8
            userInfo:@{NSLocalizedDescriptionKey:@"CurseForge dependency resolution needs a mod ID, exact Minecraft version and loader."}];
        return nil;
    }

    NSNumber *loaderType = [self modLoaderTypeForName:loader];
    if (loaderType == nil) {
        self.lastError = [NSError errorWithDomain:@"ZLauncherCurseForge" code:9
            userInfo:@{NSLocalizedDescriptionKey:@"The selected mod loader is not supported by the CurseForge API integration."}];
        return nil;
    }

    NSMutableDictionary *params = [@{
        @"pageSize": @50,
        @"index": @0,
        @"gameVersion": gameVersion,
        @"modLoaderType": loaderType
    } mutableCopy];

    NSUInteger pageIndex = 0;
    for (NSUInteger page = 0; page < 10; page++) {
        params[@"index"] = @(pageIndex);
        NSDictionary *response = [self getEndpoint:
            [NSString stringWithFormat:@"mods/%@/files", modID] params:params];
        NSArray *files = [response[@"data"] isKindOfClass:NSArray.class] ? response[@"data"] : nil;
        if (files == nil) return nil;

        for (id candidate in files) {
            if (![candidate isKindOfClass:NSDictionary.class]) continue;
            NSDictionary *rawFile = (NSDictionary *)candidate;
            NSNumber *candidateFileID = [rawFile[@"id"] isKindOfClass:NSNumber.class] ? rawFile[@"id"] : nil;
            if (preferredFileID != nil &&
                (![preferredFileID isKindOfClass:NSNumber.class] || candidateFileID.longLongValue != preferredFileID.longLongValue)) {
                continue;
            }
            self.lastError = nil;
            NSDictionary *normalized = [self normalizedFileFromResponse:rawFile
                                                                    modID:modID
                                                              gameVersion:gameVersion
                                                                   loader:loader];
            if (normalized == nil) continue;

            NSString *downloadURL = [normalized[@"url"] isKindOfClass:NSString.class]
                ? normalized[@"url"] : @"";
            if (downloadURL.length == 0) {
                downloadURL = [self downloadURLForModID:modID fileID:normalized[@"fileId"]] ?: @"";
                if (downloadURL.length == 0) return nil;
                NSMutableDictionary *resolved = [normalized mutableCopy];
                resolved[@"url"] = downloadURL;
                return resolved;
            }
            return normalized;
        }

        NSDictionary *pagination = [response[@"pagination"] isKindOfClass:NSDictionary.class] ? response[@"pagination"] : @{};
        NSUInteger resultCount = [pagination[@"resultCount"] unsignedIntegerValue];
        NSUInteger totalCount = [pagination[@"totalCount"] unsignedIntegerValue];
        if (resultCount == 0) break;
        pageIndex += resultCount;
        if (pageIndex >= totalCount) break;
    }

    if (self.lastError == nil) {
        NSString *reason = preferredFileID != nil
            ? [NSString stringWithFormat:@"Required CurseForge file #%@ is unavailable or incompatible with Minecraft %@ / %@.", preferredFileID, gameVersion, loader]
            : [NSString stringWithFormat:@"No distributable CurseForge JAR matches Minecraft %@ with %@.", gameVersion, loader];
        self.lastError = [NSError errorWithDomain:@"ZLauncherCurseForge" code:10
            userInfo:@{NSLocalizedDescriptionKey:reason}];
    }
    return nil;
}

- (void)loadDetailsOfMod:(NSMutableDictionary *)item {
    NSString *rawID = [item[@"id"] isKindOfClass:NSString.class] ? item[@"id"] : @"";
    if ([rawID hasPrefix:@"curseforge:"]) rawID = [rawID substringFromIndex:@"curseforge:".length];
    NSCharacterSet *digits = NSCharacterSet.decimalDigitCharacterSet;
    if (rawID.length == 0 || [rawID rangeOfCharacterFromSet:digits.invertedSet].location != NSNotFound) {
        self.lastError = [NSError errorWithDomain:@"ZLauncherCurseForge" code:4
            userInfo:@{NSLocalizedDescriptionKey:@"The CurseForge project ID is invalid."}];
        item[@"versionDetailsLoaded"] = @NO;
        return;
    }
    NSNumber *modID = @((long long)rawID.longLongValue);

    NSDictionary *searchFilters = [item[@"zlauncher.searchFilters"] isKindOfClass:NSDictionary.class]
        ? item[@"zlauncher.searchFilters"] : (self.lastSearchFilters ?: @{});
    BOOL isModpack = [item[@"isModpack"] boolValue] ||
        [searchFilters[@"projectType"] isEqualToString:@"modpack"];
    if (isModpack) {
        [self loadModpackDetailsForModID:modID filters:searchFilters item:item];
        return;
    }
    NSString *minecraftVersion = [searchFilters[@"mcVersion"] isKindOfClass:NSString.class]
        ? searchFilters[@"mcVersion"] : @"";
    NSString *loaderName = [searchFilters[@"loader"] isKindOfClass:NSString.class]
        ? searchFilters[@"loader"] : @"";

    NSMutableDictionary *params = [@{@"pageSize": @50, @"index": @0} mutableCopy];
    if (minecraftVersion.length > 0) params[@"gameVersion"] = minecraftVersion;
    NSNumber *loaderType = [self modLoaderTypeForName:loaderName];
    if (loaderType != nil && minecraftVersion.length > 0) params[@"modLoaderType"] = loaderType;

    NSDictionary *response = [self getEndpoint:[NSString stringWithFormat:@"mods/%@/files", rawID] params:params];
    NSArray *files = [response[@"data"] isKindOfClass:NSArray.class] ? response[@"data"] : nil;
    if (files == nil) {
        item[@"versionDetailsLoaded"] = @NO;
        return;
    }

    NSMutableArray<NSDictionary *> *versions = [NSMutableArray new];
    for (id candidate in files) {
        if (![candidate isKindOfClass:NSDictionary.class]) continue;
        NSDictionary *rawFile = (NSDictionary *)candidate;
        self.lastError = nil;
        NSDictionary *normalizedFile = [self normalizedFileFromResponse:rawFile
                                                                  modID:modID
                                                            gameVersion:minecraftVersion
                                                                 loader:loaderName];
        if (normalizedFile == nil) continue;

        NSString *filename = normalizedFile[@"filename"];
        NSString *displayName = normalizedFile[@"displayName"] ?: filename;
        [versions addObject:@{
            @"id": [normalizedFile[@"fileId"] stringValue],
            @"version_number": displayName,
            @"name": displayName,
            @"game_versions": normalizedFile[@"game_versions"] ?: @[],
            @"loaders": normalizedFile[@"loaders"] ?: @[],
            @"date_published": normalizedFile[@"date_published"] ?: @"",
            @"primaryFile": normalizedFile,
            @"dependencies": normalizedFile[@"dependencies"] ?: @[]
        }];
    }

    item[@"versionDetails"] = versions;
    item[@"versionDetailsLoaded"] = @YES;
    if (versions.count == 0 && self.lastError == nil) {
        self.lastError = [NSError errorWithDomain:@"ZLauncherCurseForge" code:11
            userInfo:@{NSLocalizedDescriptionKey:@"CurseForge returned no available, checksummed JAR files for this project and filter."}];
    }
}
- (void)downloader:(MinecraftResourceDownloadTask *)downloader
submitDownloadTasksFromPackage:(NSString *)packagePath
            toPath:(NSString *)destPath {
    if (![CurseForgeAPI hasAPIKey]) {
        [downloader finishDownloadWithErrorString:@"Importing a CurseForge modpack requires your own API key. Add it in the modpack browser first. The archive was not installed."];
        return;
    }

    NSError *error = nil;
    UZKArchive *archive = [[UZKArchive alloc] initWithPath:packagePath error:&error];
    NSArray<UZKFileInfo *> *archiveEntries = archive ? [archive listFileInfo:&error] : nil;
    UZKFileInfo *manifestEntry = nil;
    NSUInteger manifestMatches = 0;
    if (![archiveEntries isKindOfClass:NSArray.class] || archiveEntries.count > 10000) {
        error = error ?: [NSError errorWithDomain:@"ZLauncherCurseForge" code:14
            userInfo:@{NSLocalizedDescriptionKey:@"The CurseForge ZIP is unreadable or contains too many archive entries."}];
    } else {
        for (UZKFileInfo *entry in archiveEntries) {
            if (![entry.filename isEqualToString:@"manifest.json"]) continue;
            manifestMatches += 1;
            manifestEntry = entry;
        }
        if (manifestMatches != 1 || manifestEntry.isDirectory ||
            manifestEntry.isEncryptedWithPassword ||
            (manifestEntry.posixPermissions & S_IFMT) == S_IFLNK ||
            manifestEntry.uncompressedSize == 0 ||
            manifestEntry.uncompressedSize > 2ULL * 1024ULL * 1024ULL) {
            error = [NSError errorWithDomain:@"ZLauncherCurseForge" code:15
                userInfo:@{NSLocalizedDescriptionKey:@"The CurseForge ZIP must contain exactly one small, unencrypted, regular root manifest.json file."}];
        }
    }
    NSData *manifestData = archive && manifestEntry && error == nil
        ? [archive extractData:manifestEntry error:&error] : nil;
    id parsed = manifestData && manifestData.length <= 2ULL * 1024ULL * 1024ULL
        ? [NSJSONSerialization JSONObjectWithData:manifestData options:kNilOptions error:&error] : nil;
    if (!archive || error || ![parsed isKindOfClass:NSDictionary.class]) {
        [NSFileManager.defaultManager removeItemAtPath:destPath error:nil];
        [downloader finishDownloadWithErrorString:error.localizedDescription ?: @"The ZIP is not a valid CurseForge modpack export. No files were installed."];
        return;
    }

    NSDictionary *manifest = (NSDictionary *)parsed;
    NSString *manifestType = [manifest[@"manifestType"] isKindOfClass:NSString.class] ? manifest[@"manifestType"] : @"";
    NSNumber *manifestVersion = [manifest[@"manifestVersion"] isKindOfClass:NSNumber.class] ? manifest[@"manifestVersion"] : nil;
    NSString *packName = ZLCurseForgeSafeProfileName(manifest[@"name"]);
    NSString *overridesName = [manifest[@"overrides"] isKindOfClass:NSString.class] ? manifest[@"overrides"] : @"";
    NSDictionary *minecraft = [manifest[@"minecraft"] isKindOfClass:NSDictionary.class] ? manifest[@"minecraft"] : nil;
    NSString *minecraftVersion = [minecraft[@"version"] isKindOfClass:NSString.class] ? minecraft[@"version"] : nil;
    NSArray *manifestFiles = [manifest[@"files"] isKindOfClass:NSArray.class] ? manifest[@"files"] : nil;
    NSArray *modLoaders = [minecraft[@"modLoaders"] isKindOfClass:NSArray.class] ? minecraft[@"modLoaders"] : @[];
    if (![manifestType isEqualToString:@"minecraftModpack"] || manifestVersion.integerValue != 1 ||
        minecraft == nil || !ZLCurseForgeSafeVersionComponent(minecraftVersion) ||
        manifestFiles == nil || manifestFiles.count > 2000 ||
        ![overridesName isEqualToString:@"overrides"]) {
        [NSFileManager.defaultManager removeItemAtPath:destPath error:nil];
        [downloader finishDownloadWithErrorString:@"This CurseForge manifest is missing required Minecraft fields or uses an unsupported manifest version. No files were installed."];
        return;
    }

    NSString *loaderID = nil;
    for (id candidate in modLoaders) {
        if (![candidate isKindOfClass:NSDictionary.class]) continue;
        NSDictionary *loader = (NSDictionary *)candidate;
        NSString *candidateID = [loader[@"id"] isKindOfClass:NSString.class] ? loader[@"id"] : nil;
        if (candidateID.length == 0) continue;
        if (loaderID == nil || [loader[@"primary"] boolValue]) loaderID = candidateID;
        if ([loader[@"primary"] boolValue]) break;
    }

    NSMutableDictionary *dependencies = [@{@"minecraft": minecraftVersion} mutableCopy];
    NSString *requiredLoaderType = nil;
    NSString *requiredLoaderVersion = nil;
    NSString *profileVersionID = minecraftVersion;
    if (loaderID.length > 0) {
        NSRange separator = [loaderID rangeOfString:@"-"];
        NSString *loaderName = separator.location == NSNotFound ? @"" : [[loaderID substringToIndex:separator.location] lowercaseString];
        NSString *loaderVersion = separator.location == NSNotFound ? @"" : [loaderID substringFromIndex:separator.location + 1];
        if (!ZLCurseForgeSafeVersionComponent(loaderVersion)) {
            [NSFileManager.defaultManager removeItemAtPath:destPath error:nil];
            [downloader finishDownloadWithErrorString:@"The CurseForge manifest contains an invalid mod-loader version. No files were installed."];
            return;
        }
        if ([loaderName isEqualToString:@"fabric"]) {
            dependencies[@"fabric-loader"] = loaderVersion;
        } else if ([loaderName isEqualToString:@"quilt"]) {
            dependencies[@"quilt-loader"] = loaderVersion;
        } else if ([loaderName isEqualToString:@"forge"]) {
            dependencies[@"forge"] = loaderVersion;
            requiredLoaderType = @"Forge";
            requiredLoaderVersion = loaderVersion;
        } else if ([loaderName isEqualToString:@"neoforge"]) {
            requiredLoaderType = @"NeoForge";
            requiredLoaderVersion = loaderVersion;
            profileVersionID = [NSString stringWithFormat:@"neoforge-%@", loaderVersion];
        } else {
            [NSFileManager.defaultManager removeItemAtPath:destPath error:nil];
            [downloader finishDownloadWithErrorString:[NSString stringWithFormat:@"The CurseForge pack requires the unsupported loader %@. No mod files were installed.", loaderName.length > 0 ? loaderName : loaderID]];
            return;
        }
        if (requiredLoaderType.length > 0 && [loaderName isEqualToString:@"forge"]) {
            NSDictionary *forgeInfo = [ModpackUtils infoForDependencies:dependencies];
            profileVersionID = [forgeInfo[@"id"] isKindOfClass:NSString.class] ? forgeInfo[@"id"] : minecraftVersion;
        } else if (requiredLoaderType.length == 0) {
            NSDictionary *loaderInfo = [ModpackUtils infoForDependencies:dependencies];
            profileVersionID = [loaderInfo[@"id"] isKindOfClass:NSString.class] ? loaderInfo[@"id"] : minecraftVersion;
        }
    }
    if (!ZLCurseForgeSafeVersionComponent(profileVersionID)) {
        [NSFileManager.defaultManager removeItemAtPath:destPath error:nil];
        [downloader finishDownloadWithErrorString:@"The modpack's resolved Minecraft version identifier is invalid."];
        return;
    }

    NSString *instancesBase = [ZLauncherGameDataUtils instancesBaseDirectory];
    NSString *standardBase = instancesBase.stringByStandardizingPath;
    NSString *standardDestination = destPath.stringByStandardizingPath;
    if (instancesBase.length == 0 || !destPath.isAbsolutePath ||
        [standardDestination isEqualToString:standardBase] ||
        ![ZLauncherGameDataUtils isPath:standardDestination insideDirectory:standardBase] ||
        ZLCurseForgePathHasSymlinkInPath(standardDestination, standardBase)) {
        [NSFileManager.defaultManager removeItemAtPath:destPath error:nil];
        [downloader finishDownloadWithErrorString:@"The modpack installation folder is outside the validated installations directory or crosses a symbolic link."];
        return;
    }
    BOOL isDirectory = NO;
    if (![NSFileManager.defaultManager fileExistsAtPath:standardDestination isDirectory:&isDirectory]) {
        if (![NSFileManager.defaultManager createDirectoryAtPath:standardDestination withIntermediateDirectories:YES attributes:nil error:&error]) {
            [downloader finishDownloadWithErrorString:error.localizedDescription ?: @"Could not create the modpack installation folder."];
            return;
        }
        isDirectory = YES;
    }
    NSDictionary *rootAttributes = [NSFileManager.defaultManager attributesOfItemAtPath:standardDestination error:&error];
    if (!isDirectory || [rootAttributes[NSFileType] isEqualToString:NSFileTypeSymbolicLink] ||
        ZLCurseForgePathHasSymlinkInPath(standardDestination, standardBase)) {
        [downloader finishDownloadWithErrorString:@"The modpack installation folder is not a safe directory."];
        return;
    }

    NSMutableArray<NSDictionary *> *requiredEntries = [NSMutableArray new];
    NSMutableDictionary<NSString *, NSNumber *> *expectedModIDs = [NSMutableDictionary new];
    NSMutableSet<NSString *> *seenManifestFiles = [NSMutableSet new];
    for (id candidate in manifestFiles) {
        if (![candidate isKindOfClass:NSDictionary.class]) {
            [downloader finishDownloadWithErrorString:@"The CurseForge manifest contains an invalid file entry."];
            return;
        }
        NSDictionary *entry = (NSDictionary *)candidate;
        if ([entry[@"required"] respondsToSelector:@selector(boolValue)] && ![entry[@"required"] boolValue]) continue;
        NSNumber *modID = [entry[@"projectID"] isKindOfClass:NSNumber.class] ? entry[@"projectID"] : nil;
        NSNumber *fileID = [entry[@"fileID"] isKindOfClass:NSNumber.class] ? entry[@"fileID"] : nil;
        if (modID.longLongValue <= 0 || fileID.longLongValue <= 0) {
            [downloader finishDownloadWithErrorString:@"A required CurseForge manifest file has an invalid project ID or file ID."];
            return;
        }
        NSString *key = [NSString stringWithFormat:@"%@:%@", modID, fileID];
        if ([seenManifestFiles containsObject:key]) continue;
        [seenManifestFiles addObject:key];
        expectedModIDs[key] = modID;
        [requiredEntries addObject:@{@"modId": modID, @"fileId": fileID, @"key": key}];
    }

    NSMutableDictionary<NSString *, NSDictionary *> *metadataByKey = [NSMutableDictionary new];
    for (NSUInteger offset = 0; offset < requiredEntries.count; offset += 50) {
        if (downloader.progress.cancelled) return;
        NSUInteger end = MIN(offset + 50, requiredEntries.count);
        NSMutableArray<NSNumber *> *batchIDs = [NSMutableArray new];
        for (NSUInteger index = offset; index < end; index++) [batchIDs addObject:requiredEntries[index][@"fileId"]];
        NSDictionary *response = [self postEndpoint:@"mods/files" body:@{@"fileIds": batchIDs}];
        NSArray *items = [response[@"data"] isKindOfClass:NSArray.class] ? response[@"data"] : nil;
        if (items == nil) {
            [NSFileManager.defaultManager removeItemAtPath:standardDestination error:nil];
            [downloader finishDownloadWithErrorString:self.lastError.localizedDescription ?: @"CurseForge could not resolve the modpack's required file metadata."];
            return;
        }
        for (id raw in items) {
            if (![raw isKindOfClass:NSDictionary.class]) continue;
            NSNumber *rawFileID = [raw[@"id"] isKindOfClass:NSNumber.class] ? raw[@"id"] : nil;
            NSNumber *rawModID = [raw[@"modId"] isKindOfClass:NSNumber.class] ? raw[@"modId"] : nil;
            if (rawFileID.longLongValue <= 0 || rawModID.longLongValue <= 0) continue;
            NSString *key = [NSString stringWithFormat:@"%@:%@", rawModID, rawFileID];
            if ([expectedModIDs[key] isEqualToNumber:rawModID]) metadataByKey[key] = raw;
        }
    }

    NSMutableArray<NSDictionary *> *downloadPlan = [NSMutableArray new];
    NSMutableSet<NSString *> *seenPaths = [NSMutableSet new];
    unsigned long long totalBytes = 0;
    const unsigned long long maximumFileBytes = 256ULL * 1024ULL * 1024ULL;
    const unsigned long long maximumPackBytes = 8ULL * 1024ULL * 1024ULL * 1024ULL;
    for (NSDictionary *entry in requiredEntries) {
        if (downloader.progress.cancelled) return;
        NSString *key = entry[@"key"];
        NSDictionary *rawFile = metadataByKey[key];
        if (![rawFile isKindOfClass:NSDictionary.class] ||
            ![rawFile[@"isAvailable"] respondsToSelector:@selector(boolValue)] || ![rawFile[@"isAvailable"] boolValue]) {
            [NSFileManager.defaultManager removeItemAtPath:standardDestination error:nil];
            [downloader finishDownloadWithErrorString:[NSString stringWithFormat:@"A required CurseForge file %@ is unavailable. The modpack was not installed.", key]];
            return;
        }

        NSString *rawFilename = [rawFile[@"fileName"] isKindOfClass:NSString.class] ? rawFile[@"fileName"] : @"";
        if ([rawFilename containsString:@"/"] || [rawFilename containsString:@"\\"] ||
            [rawFilename rangeOfCharacterFromSet:NSCharacterSet.controlCharacterSet].location != NSNotFound) {
            [NSFileManager.defaultManager removeItemAtPath:standardDestination error:nil];
            [downloader finishDownloadWithErrorString:@"A CurseForge file contains an unsafe filename. The modpack was not installed."];
            return;
        }
        NSString *filename = rawFilename.lastPathComponent;
        if (filename.length == 0 || ![filename.pathExtension.lowercaseString isEqualToString:@"jar"] ||
            ![ModpackUtils isSafeRelativePath:[@"mods/" stringByAppendingString:filename]]) {
            [NSFileManager.defaultManager removeItemAtPath:standardDestination error:nil];
            [downloader finishDownloadWithErrorString:[NSString stringWithFormat:@"The required CurseForge file %@ is not a supported mod JAR.", filename.length > 0 ? filename : key]];
            return;
        }

        NSString *canonical = [[filename precomposedStringWithCanonicalMapping] lowercaseString];
        if ([seenPaths containsObject:canonical]) {
            [NSFileManager.defaultManager removeItemAtPath:standardDestination error:nil];
            [downloader finishDownloadWithErrorString:[NSString stringWithFormat:@"Two required CurseForge files use the same filename: %@.", filename]];
            return;
        }
        [seenPaths addObject:canonical];

        NSNumber *fileLength = [rawFile[@"fileLength"] isKindOfClass:NSNumber.class] ? rawFile[@"fileLength"] : nil;
        NSString *sha1 = ZLCurseForgeSHA1FromHashes(rawFile[@"hashes"]);
        if (fileLength == nil || fileLength.longLongValue <= 0 ||
            fileLength.unsignedLongLongValue > maximumFileBytes ||
            totalBytes > maximumPackBytes - fileLength.unsignedLongLongValue || sha1.length != 40) {
            [NSFileManager.defaultManager removeItemAtPath:standardDestination error:nil];
            [downloader finishDownloadWithErrorString:[NSString stringWithFormat:@"The required CurseForge file %@ is missing a valid size or SHA-1 checksum.", filename]];
            return;
        }
        totalBytes += fileLength.unsignedLongLongValue;

        NSString *url = [rawFile[@"downloadUrl"] isKindOfClass:NSString.class] ? rawFile[@"downloadUrl"] : @"";
        if (url.length == 0) {
            url = [self downloadURLForModID:entry[@"modId"] fileID:entry[@"fileId"]] ?: @"";
        }
        NSURL *downloadURL = [NSURL URLWithString:url];
        if (downloadURL == nil || ![downloadURL.scheme.lowercaseString isEqualToString:@"https"] ||
            downloadURL.host.length == 0 || downloadURL.user.length > 0 || downloadURL.password.length > 0) {
            [NSFileManager.defaultManager removeItemAtPath:standardDestination error:nil];
            [downloader finishDownloadWithErrorString:[NSString stringWithFormat:@"CurseForge did not provide a valid HTTPS download URL for %@.", filename]];
            return;
        }

        NSString *modsDirectory = [standardDestination stringByAppendingPathComponent:@"mods"];
        NSString *target = [[modsDirectory stringByAppendingPathComponent:filename] stringByStandardizingPath];
        if (![ZLauncherGameDataUtils isPath:target insideDirectory:standardDestination] ||
            ZLCurseForgePathHasSymlinkInPath(target, standardDestination) ||
            ZLCurseForgePathHasSymlinkInPath(modsDirectory, standardDestination)) {
            [NSFileManager.defaultManager removeItemAtPath:standardDestination error:nil];
            [downloader finishDownloadWithErrorString:@"A CurseForge mod destination crosses an unsafe path."];
            return;
        }

        [downloadPlan addObject:@{
            @"url": url, @"sha": sha1, @"size": fileLength,
            @"name": filename, @"destination": target
        }];
    }

    if (downloader.progress.cancelled) return;

    // Extract overrides before queuing network writes so an archive cannot race
    // a downloaded mod file at the same destination.
    [ModpackUtils archive:archive extractDirectory:@"overrides" toPath:standardDestination error:&error];
    if (error) {
        [downloader finishDownloadWithErrorString:[NSString stringWithFormat:@"Failed to safely extract CurseForge overrides: %@", error.localizedDescription]];
        return;
    }
    [NSFileManager.defaultManager removeItemAtPath:packagePath error:nil];

    for (NSDictionary *item in downloadPlan) {
        if (downloader.progress.cancelled) return;
        NSURLSessionDownloadTask *downloadTask = [downloader createDownloadTask:item[@"url"]
                                                                            size:[item[@"size"] unsignedLongLongValue]
                                                                            sha:item[@"sha"]
                                                                        altName:item[@"name"]
                                                                         toPath:item[@"destination"]];
        if (downloadTask) [downloadTask resume];
        else if (downloader.progress.cancelled) return;
    }

    if (downloader.progress.cancelled) return;

    NSString *relativeGameDir = [standardDestination substringFromIndex:standardBase.length + 1];
    if (![ModpackUtils isSafeRelativePath:relativeGameDir]) {
        [NSFileManager.defaultManager removeItemAtPath:standardDestination error:nil];
        [downloader finishDownloadWithErrorString:@"The new CurseForge installation path is invalid."];
        return;
    }

    __block BOOL profileCreated = NO;
    __block NSString *profileCreationError = nil;
    void (^createProfile)(void) = ^{
        if (downloader.progress.cancelled) return;
        NSString *profileName = packName;
        NSString *baseName = profileName;
        NSUInteger suffix = 2;
        while (PLProfiles.current.profiles[profileName] != nil) {
            profileName = [NSString stringWithFormat:@"%@ (%lu)", baseName, (unsigned long)suffix++];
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
        newProfile[@"lastVersionId"] = profileVersionID;
        newProfile[@"zlauncher.modpackProvider"] = @"CurseForge";
        if (requiredLoaderType.length > 0) {
            newProfile[@"zlauncher.requiredLoaderType"] = requiredLoaderType;
            newProfile[@"zlauncher.requiredLoaderVersion"] = requiredLoaderVersion ?: @"";
            newProfile[@"zlauncher.requiredLoaderVersionID"] = profileVersionID;
        }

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

    NSDictionary *loaderInfo = [ModpackUtils infoForDependencies:dependencies];
    NSString *loaderJSONURL = [loaderInfo[@"json"] isKindOfClass:NSString.class] ? loaderInfo[@"json"] : nil;
    if (loaderJSONURL.length > 0) {
        NSString *versionDirectory = [standardDestination stringByAppendingPathComponent:
            [NSString stringWithFormat:@"versions/%@", profileVersionID]];
        NSString *jsonPath = [versionDirectory stringByAppendingPathComponent:
            [NSString stringWithFormat:@"%@.json", profileVersionID]];
        if (![ZLauncherGameDataUtils isPath:jsonPath insideDirectory:standardDestination]) {
            [downloader finishDownloadWithErrorString:@"The Fabric/Quilt version metadata path is invalid."];
            return;
        }
        __block BOOL completedInline = NO;
        NSURLSessionDownloadTask *metadataTask = [downloader createDownloadTask:loaderJSONURL
                                                                           size:0
                                                                            sha:nil
                                                                        altName:nil
                                                                         toPath:jsonPath
                                                                       success:^{
            completedInline = YES;
            [downloader completeModpackPreparation];
        }];
        if (metadataTask) [metadataTask resume];
        else if (!completedInline && !downloader.progress.cancelled) [downloader completeModpackPreparation];
    } else {
        [downloader completeModpackPreparation];
    }
}


@end
