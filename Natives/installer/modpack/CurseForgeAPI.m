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
    NSString *loader = name.lowercaseString;
    if ([loader isEqualToString:@"forge"]) return @1;
    if ([loader isEqualToString:@"fabric"]) return @4;
    if ([loader isEqualToString:@"quilt"]) return @5;
    if ([loader isEqualToString:@"neoforge"]) return @6;
    return nil;
}

- (NSMutableArray *)searchModWithFilters:(NSDictionary<NSString *,NSString *> *)filters
                      previousPageResult:(NSMutableArray *)previousResult {
    self.lastSearchFilters = [filters copy] ?: @{};
    self.lastError = nil;
    if (![filters[@"projectType"] isEqualToString:@"mod"] &&
        ![filters[@"projectType"] isEqualToString:@""]) {
        self.lastError = [NSError errorWithDomain:@"ZLauncherCurseForge" code:3
            userInfo:@{NSLocalizedDescriptionKey:@"The CurseForge provider currently exposes Minecraft mods. Use Modrinth for resource packs and shaders."}];
        return nil;
    }

    NSMutableDictionary *params = [@{
        @"gameId": @(ZLCurseForgeMinecraftGameID),
        @"classId": @(ZLCurseForgeMinecraftModsClassID),
        @"pageSize": @50,
        @"index": @(previousResult.count),
        @"sortOrder": @"desc"
    } mutableCopy];
    NSString *sortMode = filters[@"sort"];
    NSInteger sortField = [sortMode isEqualToString:@"downloads"] ? 6 :
        ([sortMode isEqualToString:@"updated"] ? 3 : 2);
    params[@"sortField"] = @(sortField);
    NSString *query = filters[@"name"];
    if (query.length > 0) params[@"searchFilter"] = query;
    if (filters[@"mcVersion"].length > 0) params[@"gameVersion"] = filters[@"mcVersion"];
    NSNumber *loaderType = [self modLoaderTypeForName:filters[@"loader"]];
    // CurseForge requires a Minecraft gameVersion whenever modLoaderType is sent.
    if (loaderType && filters[@"mcVersion"].length > 0) params[@"modLoaderType"] = loaderType;

    NSDictionary *response = [self getEndpoint:@"mods/search" params:params];
    NSArray *hits = [response[@"data"] isKindOfClass:NSArray.class] ? response[@"data"] : nil;
    if (!hits) return nil;

    NSMutableArray *results = previousResult ?: [NSMutableArray new];
    for (NSDictionary *mod in hits) {
        if (![mod isKindOfClass:NSDictionary.class]) continue;
        NSNumber *modID = [mod[@"id"] isKindOfClass:NSNumber.class] ? mod[@"id"] : nil;
        if (!modID) continue;
        NSDictionary *logo = [mod[@"logo"] isKindOfClass:NSDictionary.class] ? mod[@"logo"] : @{};
        NSDictionary *links = [mod[@"links"] isKindOfClass:NSDictionary.class] ? mod[@"links"] : @{};
        NSMutableDictionary *item = [@{
            @"apiSource": @2,
            @"id": [NSString stringWithFormat:@"curseforge:%@", modID],
            @"title": [mod[@"name"] isKindOfClass:NSString.class] ? mod[@"name"] : @"Untitled CurseForge project",
            @"description": [mod[@"summary"] isKindOfClass:NSString.class] ? mod[@"summary"] : @"",
            @"downloads": [mod[@"downloadCount"] isKindOfClass:NSNumber.class] ? mod[@"downloadCount"] : @0,
            @"imageUrl": [logo[@"url"] isKindOfClass:NSString.class] ? logo[@"url"] :
                ([logo[@"thumbnailUrl"] isKindOfClass:NSString.class] ? logo[@"thumbnailUrl"] : @""),
            @"websiteUrl": [links[@"websiteUrl"] isKindOfClass:NSString.class] ? links[@"websiteUrl"] : @"",
            @"isModpack": @NO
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

    // Snapshot the filters used by this search. A newer search can update the
    // shared API instance while this project's file list is still loading.
    NSDictionary *searchFilters = [self.lastSearchFilters copy] ?: @{};
    NSMutableDictionary *params = [@{@"pageSize": @50, @"index": @0} mutableCopy];
    if (searchFilters[@"mcVersion"].length > 0) params[@"gameVersion"] = searchFilters[@"mcVersion"];
    NSNumber *loaderType = [self modLoaderTypeForName:searchFilters[@"loader"]];
    if (loaderType && searchFilters[@"mcVersion"].length > 0) params[@"modLoaderType"] = loaderType;

    NSDictionary *response = [self getEndpoint:[NSString stringWithFormat:@"mods/%@/files", rawID] params:params];
    NSArray *files = [response[@"data"] isKindOfClass:NSArray.class] ? response[@"data"] : nil;
    if (!files) {
        item[@"versionDetailsLoaded"] = @NO;
        return;
    }

    NSMutableArray *versions = [NSMutableArray new];
    NSString *selectedLoader = searchFilters[@"mcVersion"].length > 0
        ? searchFilters[@"loader"] : nil;
    for (NSDictionary *file in files) {
        if (![file isKindOfClass:NSDictionary.class] || ![file[@"isAvailable"] boolValue]) continue;
        NSString *rawFilename = [file[@"fileName"] isKindOfClass:NSString.class] ? file[@"fileName"] : @"";
        NSString *filename = [rawFilename lastPathComponent];
        NSString *downloadURL = [file[@"downloadUrl"] isKindOfClass:NSString.class] ? file[@"downloadUrl"] : @"";
        NSURL *fileURL = [NSURL URLWithString:downloadURL];
        if (filename.length == 0 || ![filename.pathExtension.lowercaseString isEqualToString:@"jar"] ||
            ![fileURL.scheme.lowercaseString isEqualToString:@"https"]) continue;

        NSMutableDictionary *hashes = [NSMutableDictionary new];
        for (NSDictionary *hash in [file[@"hashes"] isKindOfClass:NSArray.class] ? file[@"hashes"] : @[]) {
            if ([hash[@"algo"] integerValue] == 1 && [hash[@"value"] isKindOfClass:NSString.class]) {
                hashes[@"sha1"] = hash[@"value"];
            }
        }
        // Only present files that can pass the launcher's checksum verification.
        if (hashes[@"sha1"].length == 0) continue;
        NSArray *gameVersions = [file[@"gameVersions"] isKindOfClass:NSArray.class] ? file[@"gameVersions"] : @[];
        if (self.lastSearchFilters[@"mcVersion"].length > 0 &&
            ![gameVersions containsObject:self.lastSearchFilters[@"mcVersion"]]) continue;

        NSDictionary *normalizedFile = @{
            @"filename": filename,
            @"url": downloadURL,
            @"size": [file[@"fileLength"] isKindOfClass:NSNumber.class] ? file[@"fileLength"] : @0,
            @"hashes": hashes
        };
        NSArray *dependencies = [file[@"dependencies"] isKindOfClass:NSArray.class] ? file[@"dependencies"] : @[];
        NSMutableArray *requiredDependencies = [NSMutableArray new];
        for (NSDictionary *dependency in dependencies) {
            if ([dependency[@"relationType"] integerValue] == 3) [requiredDependencies addObject:dependency];
        }
        [versions addObject:@{
            @"id": [NSString stringWithFormat:@"%@", file[@"id"] ?: @""],
            @"version_number": [file[@"displayName"] isKindOfClass:NSString.class] ? file[@"displayName"] : filename,
            @"name": [file[@"displayName"] isKindOfClass:NSString.class] ? file[@"displayName"] : filename,
            @"game_versions": gameVersions,
            @"loaders": selectedLoader.length > 0 ? @[selectedLoader] : @[],
            @"date_published": [file[@"fileDate"] isKindOfClass:NSString.class] ? file[@"fileDate"] : @"",
            @"primaryFile": normalizedFile,
            @"dependencies": requiredDependencies
        }];
    }

    item[@"versionDetails"] = versions;
    item[@"versionDetailsLoaded"] = @YES;
}

@end
