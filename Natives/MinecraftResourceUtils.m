#include <CommonCrypto/CommonDigest.h>

#import "authenticator/BaseAuthenticator.h"
#import "LauncherNavigationController.h"
#import "LauncherPreferences.h"
#import "MinecraftResourceUtils.h"
#import "ios_uikit_bridge.h"
#import "utils.h"

@implementation MinecraftResourceUtils

// Handle inheritsFrom
+ (void)processVersion:(NSMutableDictionary *)json inheritsFrom:(NSMutableDictionary *)inheritsFrom {
    if (![json isKindOfClass:NSMutableDictionary.class] ||
        ![inheritsFrom isKindOfClass:NSMutableDictionary.class]) {
        return;
    }

    [self insertSafety:inheritsFrom from:json arr:@[
        @"assetIndex", @"assets", @"id",
        @"inheritsFrom",
        @"mainClass", @"minecraftArguments",
        @"optifineLib", @"releaseTime", @"time", @"type"
    ]];

    // A child version may omit arguments entirely. In that case retain the
    // parent arguments instead of assigning nil into an NSMutableDictionary.
    id childArguments = json[@"arguments"];
    if ([childArguments isKindOfClass:NSDictionary.class]) {
        inheritsFrom[@"arguments"] = childArguments;
    }

    NSMutableArray *parentLibraries = [inheritsFrom[@"libraries"] isKindOfClass:NSArray.class]
        ? [inheritsFrom[@"libraries"] mutableCopy] : [NSMutableArray new];
    NSArray *childLibraries = [json[@"libraries"] isKindOfClass:NSArray.class] ? json[@"libraries"] : @[];

    for (id childLibrary in childLibraries) {
        if (![childLibrary isKindOfClass:NSDictionary.class]) continue;
        NSString *childName = [childLibrary[@"name"] isKindOfClass:NSString.class] ? childLibrary[@"name"] : @"";
        if (childName.length == 0) continue;

        NSRange childSeparator = [childName rangeOfString:@":" options:NSBackwardsSearch];
        if (childSeparator.location == NSNotFound) {
            // Preserve non-Maven entries without trying to slice with NSNotFound.
            [parentLibraries addObject:childLibrary];
            continue;
        }
        NSString *childIdentity = [childName substringToIndex:childSeparator.location];

        BOOL replaced = NO;
        for (NSUInteger index = 0; index < parentLibraries.count; index++) {
            id parentLibrary = parentLibraries[index];
            if (![parentLibrary isKindOfClass:NSDictionary.class]) continue;
            NSString *parentName = [parentLibrary[@"name"] isKindOfClass:NSString.class] ? parentLibrary[@"name"] : @"";
            NSRange parentSeparator = [parentName rangeOfString:@":" options:NSBackwardsSearch];
            if (parentSeparator.location == NSNotFound) continue;
            NSString *parentIdentity = [parentName substringToIndex:parentSeparator.location];

            if ([parentIdentity isEqualToString:childIdentity]) {
                parentLibraries[index] = childLibrary;
                replaced = YES;
                break;
            }
        }
        if (!replaced) [parentLibraries addObject:childLibrary];
    }

    inheritsFrom[@"libraries"] = parentLibraries;
}
+ (void)insertSafety:(NSMutableDictionary *)targetVer from:(NSDictionary *)fromVer arr:(NSArray *)arr {
    for (NSString *key in arr) {
        id value = fromVer[key];
        if (value == nil || value == NSNull.null) continue;
        if (([value isKindOfClass:NSString.class] && [value length] > 0) || targetVer[key] == nil) {
            targetVer[key] = value;
        } else {
            NSLog(@"[MCDL] insertSafety: keeping inherited value for %@", key);
        }
    }
}

+ (NSInteger)numberOfArgsToSkipForArg:(NSString *)arg {
    if (![arg isKindOfClass:NSString.class]) {
        // Skip non-string arg
        return 1;
    } else if ([arg hasPrefix:@"-cp"]) {
        // Skip "-cp <classpath>"
        return 2;
    } else if ([arg hasPrefix:@"-Djava.library.path="]) {
        return 1;
    } else if ([arg hasPrefix:@"-XX:HeapDumpPath"]) {
        return 1;
    } else {
        return 0;
    }
}

+ (void)tweakVersionJson:(NSMutableDictionary *)json {
    const char *globalDirectory = getenv("GAME_DIR");
    NSString *gameDirectory = globalDirectory ? [NSString stringWithUTF8String:globalDirectory] : @"";
    [self tweakVersionJson:json gameDirectory:gameDirectory];
}

+ (void)tweakVersionJson:(NSMutableDictionary *)json gameDirectory:(NSString *)gameDirectory {
    if (![json isKindOfClass:NSMutableDictionary.class]) return;

    // Exclude some libraries, while tolerating incomplete legacy/custom metadata.
    NSMutableArray *libraries = [json[@"libraries"] isKindOfClass:NSArray.class]
        ? [json[@"libraries"] mutableCopy] : [NSMutableArray new];
    json[@"libraries"] = libraries;

    for (NSUInteger index = 0; index < libraries.count; index++) {
        id value = libraries[index];
        if (![value isKindOfClass:NSDictionary.class]) {
            [libraries removeObjectAtIndex:index--];
            continue;
        }
        if (![value isKindOfClass:NSMutableDictionary.class]) {
            libraries[index] = [value mutableCopy];
        }
    }

    for (NSMutableDictionary *library in libraries) {
        NSString *name = [library[@"name"] isKindOfClass:NSString.class] ? library[@"name"] : @"";
        if (name.length == 0) {
            library[@"skip"] = @YES;
            continue;
        }

        NSDictionary *downloads = [library[@"downloads"] isKindOfClass:NSDictionary.class] ? library[@"downloads"] : @{};
        library[@"skip"] = @(
            // Exclude platform-dependent libraries and LWJGL handled by the native port.
            downloads[@"classifiers"] != nil ||
            library[@"natives"] != nil ||
            [name hasPrefix:@"org.lwjgl"]
        );

        NSArray<NSString *> *parts = [name componentsSeparatedByString:@":"];
        if (parts.count < 3) continue;
        NSString *versionStr = parts[2];
        NSArray<NSString *> *version = [versionStr componentsSeparatedByString:@"."];

        if ([name hasPrefix:@"net.java.dev.jna:jna:"]) {
            // Keep the bundled JNA when the requested version is malformed or too new.
            if (version.count < 3) continue;
            uint32_t bundledVer = 5 << 16 | 13 << 8 | 0;
            uint32_t requiredVer = (char)version[0].intValue << 16 |
                                   (char)version[1].intValue << 8 |
                                   (char)version[2].intValue;
            if (requiredVer > bundledVer) {
                NSLog(@"[MCDL] Warning: JNA version required by %@ is %@ > 5.13.0, skipping JNA replacement.", json[@"id"], versionStr);
                continue;
            }
            library[@"name"] = @"net.java.dev.jna:jna:5.13.0";
            if (![library[@"downloads"] isKindOfClass:NSMutableDictionary.class]) {
                library[@"downloads"] = [downloads mutableCopy];
            }
            NSMutableDictionary *mutableDownloads = library[@"downloads"];
            NSMutableDictionary *artifact = [mutableDownloads[@"artifact"] isKindOfClass:NSDictionary.class]
                ? [mutableDownloads[@"artifact"] mutableCopy] : [NSMutableDictionary new];
            artifact[@"path"] = @"net/java/dev/jna/jna/5.13.0/jna-5.13.0.jar";
            artifact[@"url"] = @"https://repo1.maven.org/maven2/net/java/dev/jna/jna/5.13.0/jna-5.13.0.jar";
            artifact[@"sha1"] = @"1200e7ebeedbe0d10062093f32925a912020e747";
            mutableDownloads[@"artifact"] = artifact;
        } else if ([name hasPrefix:@"org.ow2.asm:asm-all:"]) {
            // Legacy mod loaders rely on ASM 5.0.4; never index malformed versions.
            if (version.count == 0 || version[0].intValue >= 5) continue;
            library[@"name"] = @"org.ow2.asm:asm-all:5.0.4";
            if (![library[@"downloads"] isKindOfClass:NSMutableDictionary.class]) {
                library[@"downloads"] = [downloads mutableCopy];
            }
            NSMutableDictionary *mutableDownloads = library[@"downloads"];
            NSMutableDictionary *artifact = [mutableDownloads[@"artifact"] isKindOfClass:NSDictionary.class]
                ? [mutableDownloads[@"artifact"] mutableCopy] : [NSMutableDictionary new];
            artifact[@"path"] = @"org/ow2/asm/asm-all/5.0.4/asm-all-5.0.4.jar";
            artifact[@"sha1"] = @"e6244859997b3d4237a552669279780876228909";
            artifact[@"url"] = @"https://repo1.maven.org/maven2/org/ow2/asm/asm-all/5.0.4/asm-all-5.0.4.jar";
            mutableDownloads[@"artifact"] = artifact;
        }
    }

    // Add the client as a library when the manifest exposes a client download.
    NSMutableDictionary *client = [NSMutableDictionary new];
    client[@"downloads"] = [NSMutableDictionary new];
    id clientArtifact = [json[@"downloads"] isKindOfClass:NSDictionary.class] ? json[@"downloads"][@"client"] : nil;
    if (![clientArtifact isKindOfClass:NSDictionary.class]) {
        client[@"downloads"][@"artifact"] = [NSMutableDictionary new];
        client[@"skip"] = @YES;
    } else {
        client[@"downloads"][@"artifact"] = [clientArtifact mutableCopy];
    }
    if ([json[@"id"] isKindOfClass:NSString.class]) {
        client[@"downloads"][@"artifact"][@"path"] = [NSString stringWithFormat:@"../versions/%1$@/%1$@.jar", json[@"id"]];
        client[@"name"] = [NSString stringWithFormat:@"%@.jar", json[@"id"]];
        [libraries addObject:client];
    }

    // Parse Forge 1.17+ additional JVM arguments only when the metadata shape is valid.
    NSDictionary *arguments = [json[@"arguments"] isKindOfClass:NSDictionary.class] ? json[@"arguments"] : nil;
    NSArray *jvmArguments = [arguments[@"jvm"] isKindOfClass:NSArray.class] ? arguments[@"jvm"] : nil;
    if (![json[@"inheritsFrom"] isKindOfClass:NSString.class] || jvmArguments == nil) return;

    NSMutableArray *processedArguments = [NSMutableArray new];
    NSMutableDictionary *mutableArguments = [arguments mutableCopy];
    mutableArguments[@"jvm_processed"] = processedArguments;
    json[@"arguments"] = mutableArguments;
    NSDictionary *varArgMap = @{
        @"${classpath_separator}": @":",
        @"${library_directory}": [NSString stringWithFormat:@"%@/libraries", gameDirectory ?: @""],
        @"${version_name}": json[@"id"] ?: @""
    };

    int argsToSkip = 0;
    for (id argument in jvmArguments) {
        if (argsToSkip > 0) {
            argsToSkip--;
            continue;
        }
        if (![argument isKindOfClass:NSString.class]) {
            // Rule-based entries are launcher/platform-specific and are intentionally omitted.
            continue;
        }
        NSInteger argumentsToSkipIncludingCurrent = [self numberOfArgsToSkipForArg:argument];
        if (argumentsToSkipIncludingCurrent > 0) {
            // The skip count includes the current argument itself.
            argsToSkip = (int)argumentsToSkipIncludingCurrent - 1;
            continue;
        }

        NSString *argumentString = argument;
        for (NSString *key in varArgMap) {
            argumentString = [argumentString stringByReplacingOccurrencesOfString:key withString:varArgMap[key]];
        }
        [processedArguments addObject:argumentString];
    }
}
+ (NSObject *)findVersion:(NSString *)version inList:(NSArray *)list {
    return [list filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"(id == %@)", version]].firstObject;
}

+ (NSObject *)findNearestVersion:(NSObject *)version expectedType:(int)type {
    if (type != TYPE_RELEASE && type != TYPE_SNAPSHOT) {
        // Only support finding for releases and snapshot for now
        return nil;
    }

    if ([version isKindOfClass:NSString.class]){
        // Find in inheritsFrom
        NSDictionary *versionDict = parseJSONFromFile([NSString stringWithFormat:@"%1$s/versions/%2$@/%2$@.json", getenv("GAME_DIR"), version]);
        NSAssert(versionDict != nil, @"version should not be null");
        if (versionDict[@"inheritsFrom"] == nil) {
            // How then?
            return nil; 
        }
        NSObject *inheritsFrom = [self findVersion:versionDict[@"inheritsFrom"] inList:remoteVersionList];
        if (type == TYPE_RELEASE) {
            return inheritsFrom;
        } else if (type == TYPE_SNAPSHOT) {
            return [self findNearestVersion:inheritsFrom expectedType:type];
        }
    }

    NSString *versionType = [version valueForKey:@"type"];
    int index = [remoteVersionList indexOfObject:(NSDictionary *)version];
    if ([versionType isEqualToString:@"release"] && type == TYPE_SNAPSHOT) {
        // Returns the (possible) latest snapshot for the version
        NSDictionary *result = remoteVersionList[index + 1];
        // Sometimes, a release is followed with another release (1.16->1.16.1), go lower in this case
        if ([result[@"type"] isEqualToString:@"release"]) {
            return [self findNearestVersion:result expectedType:type];
        }
        return result;
    } else if ([versionType isEqualToString:@"snapshot"] && type == TYPE_RELEASE) {
        while (remoteVersionList.count > abs(index)) {
            // In case the snapshot has yet attached to a release, perform a reverse find
            NSDictionary *result = remoteVersionList[abs(index)];
            // Returns the corresponding release for the snapshot, or latest release if none found
            if ([result[@"type"] isEqualToString:@"release"]) {
                return result;
            }
            // Continue to decrement, later abs() it
            index--;
        }
    }

    // No idea on handling everything else
    return nil;
}

@end
