#import <Foundation/Foundation.h>
#import <Security/Security.h>
#import "AFNetworking.h"
#import "CurseForgeAPI.h"

static NSString * const ZLCurseForgeKeychainService = @"org.zlauncher.curseforge";
static NSString * const ZLCurseForgeKeychainAccount = @"api-key";
static const NSInteger ZLCurseForgeMinecraftGameID = 432;
static const NSInteger ZLCurseForgeMinecraftModsClassID = 6;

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

- (NSArray<NSDictionary *> *)loadCategories {
    self.lastError = nil;
    NSDictionary *response = [self getEndpoint:@"categories" params:@{
        @"gameId": @(ZLCurseForgeMinecraftGameID), @"classId": @(ZLCurseForgeMinecraftModsClassID)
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

    if (projectType.length > 0 && ![projectType isEqualToString:@"mod"]) {
        self.lastError = [NSError errorWithDomain:@"ZLauncherCurseForge" code:3
            userInfo:@{NSLocalizedDescriptionKey:@"CurseForge currently exposes Minecraft mods. Use Modrinth for modpacks, resource packs and shaders."}];
        return nil;
    }

    NSMutableDictionary *params = [@{
        @"gameId": @(ZLCurseForgeMinecraftGameID),
        @"classId": @(ZLCurseForgeMinecraftModsClassID),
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
            @"isModpack": @NO,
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
@end
