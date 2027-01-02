#include <dirent.h>
#include <dlfcn.h>
#include <errno.h>
#include <libgen.h>
#include <mach/mach.h>
#include <mach/task.h>
#include <spawn.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

#include "utils.h"

#import "ios_uikit_bridge.h"
#import "JavaLauncher.h"
#import "LauncherPreferences.h"
#import "LauncherPrefManageJREViewController.h"
#import "MinecraftOptionUtils.h"
#import "PLLogOutputView.h"
#import "PLProfiles.h"
#import "ZLauncherGameDataUtils.h"
#import "ZLauncherSDL3Bridge.h"
#include "ZLauncherRendererPolicy.h"
#import "external/UnzipKit/UZKArchive.h"

#define fm NSFileManager.defaultManager

extern char **environ;

BOOL validateVirtualMemorySpace(size_t size) {
    size <<= 20; // convert to MB
    void *map = mmap(0, size, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
    // check if process successfully maps and unmaps a contiguous range
    if(map == MAP_FAILED || munmap(map, size) != 0)
        return NO;
    return YES;
}

void init_loadDefaultEnv() {
    /* Define default env */

    // Silent Caciocavallo NPE error in locating Android-only lib
    setenv("LD_LIBRARY_PATH", "", 1);

    // Ignore mipmap for performance(?) seems does not affect iOS
    //setenv("LIBGL_MIPMAP", "3", 1);

    // Disable overloaded functions hack for Minecraft 1.17+
    setenv("LIBGL_NOINTOVLHACK", "1", 1);

    // Fix white color on banner and sheep, since GL4ES 1.1.5
    setenv("LIBGL_NORMALIZE", "1", 1);

    // Renderer-specific variables are resolved after the selected installation is known.
    unsetenv("MESA_GL_VERSION_OVERRIDE");
    unsetenv("MG_DIR_PATH");
    unsetenv("RENDERER");

    // Runs JVM in a separate thread
    setenv("HACK_IGNORE_START_ON_FIRST_THREAD", "1", 1);
}

void init_loadCustomEnv() {
    NSString *envvars = getPrefObject(@"java.env_variables");
    if (envvars == nil) return;
    NSLog(@"[JavaLauncher] Reading custom environment variables");
    for (NSString *line in [envvars componentsSeparatedByCharactersInSet:NSCharacterSet.whitespaceCharacterSet]) {
        if (![line containsString:@"="]) {
            NSLog(@"[JavaLauncher] Warning: skipped empty value custom env variable: %@", line);
            continue;
        }
        NSRange range = [line rangeOfString:@"="];
        NSString *key = [line substringToIndex:range.location];
        NSString *value = [line substringFromIndex:range.location+range.length];
        setenv(key.UTF8String, value.UTF8String, 1);
        NSLog(@"[JavaLauncher] Added custom env variable: %@", line);
    }
}

static BOOL init_loadCustomJvmFlags(int *argc,
                                    const char **argv,
                                    size_t argLimit,
                                    NSMutableArray<NSString *> *retainedArguments) {
    if (argc == NULL || argv == NULL || retainedArguments == nil || argLimit == 0 || *argc < -1) {
        return NO;
    }

    id rawJvmArgs = [PLProfiles resolveKeyForCurrentProfile:@"javaArgs"];
    if (![rawJvmArgs isKindOfClass:NSString.class]) return YES;

    NSString *jvmargs = [(NSString *)rawJvmArgs stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
    if (jvmargs.length == 0) return YES;
    jvmargs = [@" " stringByAppendingString:jvmargs];

    NSLog(@"[JavaLauncher] Reading custom JVM flags");
    NSArray<NSString *> *argsToPurge = @[@"Xms", @"Xmx", @"d32", @"d64"];
    for (NSString *arg in [jvmargs componentsSeparatedByString:@" -"]) {
        NSString *jvmarg = [arg stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
        if (jvmarg.length == 0) continue;
        BOOL ignore = NO;
        for (NSString *argToPurge in argsToPurge) {
            if ([jvmarg hasPrefix:argToPurge]) {
                NSLog(@"[JavaLauncher] Ignored JVM flag: -%@", jvmarg);
                ignore = YES;
                break;
            }
        }
        if (ignore) continue;

        // Keep 32 slots available for the launcher's classpath and main-class tail.
        if ((size_t)(*argc + 1) >= argLimit) {
            NSLog(@"[JavaLauncher] Rejected custom JVM flags: argument vector limit (%zu) reached", argLimit);
            return NO;
        }

        NSString *argument = [@"-" stringByAppendingString:jvmarg];
        [retainedArguments addObject:argument];
        const char *argumentUTF8 = retainedArguments.lastObject.UTF8String;
        if (argumentUTF8 == NULL) return NO;
        argv[++*argc] = argumentUTF8;

        NSLog(@"[JavaLauncher] Added custom JVM flag: %s", argumentUTF8);
    }
    return YES;
}


static NSString *ZLRendererName(const char *name) {
    return name ? [NSString stringWithUTF8String:name] : nil;
}

static ZLRendererKind ZLRendererKindForName(NSString *renderer) {
    if ([renderer isEqualToString:ZLRendererName(RENDERER_NAME_GL4ES)]) return ZLRendererKindGL4ES;
    if ([renderer isEqualToString:ZLRendererName(RENDERER_NAME_MTL_ANGLE)]) return ZLRendererKindANGLE;
    if ([renderer isEqualToString:ZLRendererName(RENDERER_NAME_MOBILEGLUES)]) return ZLRendererKindMobileGlues;
    return ZLRendererKindOther;
}

static BOOL ZLParseMinecraftVersion(NSString *version, NSInteger *majorOut, NSInteger *minorOut, NSInteger *patchOut) {
    if (![version isKindOfClass:NSString.class] || version.length == 0) return NO;

    // Forge IDs start with the Minecraft version (1.20.1-forge-47.2.0).
    // Fabric/Quilt IDs end with it (fabric-loader-0.20.1-26.2).
    // NeoForge IDs may contain only their loader version, so use inheritsFrom
    // metadata below instead of guessing from a number that looks similar.
    NSString *pattern = nil;
    if ([version hasPrefix:@"fabric-loader-"] || [version hasPrefix:@"quilt-loader-"]) {
        pattern = @"([0-9]+)\\.([0-9]+)(?:\\.([0-9]+))?$";
    } else if ([version hasPrefix:@"neoforge-"]) {
        return NO;
    } else {
        pattern = @"^([0-9]+)\\.([0-9]+)(?:\\.([0-9]+))?";
    }

    NSRegularExpression *expression = [NSRegularExpression regularExpressionWithPattern:pattern
                                                                                 options:0 error:nil];
    NSTextCheckingResult *match = [expression firstMatchInString:version
                                                          options:0
                                                            range:NSMakeRange(0, version.length)];
    if (!match || match.numberOfRanges < 3) return NO;
    NSInteger major = [[version substringWithRange:[match rangeAtIndex:1]] integerValue];
    NSInteger minor = [[version substringWithRange:[match rangeAtIndex:2]] integerValue];
    NSInteger patch = match.numberOfRanges > 3 && [match rangeAtIndex:3].location != NSNotFound
        ? [[version substringWithRange:[match rangeAtIndex:3]] integerValue] : 0;
    if (major <= 0 || minor < 0 || patch < 0) return NO;
    if (majorOut) *majorOut = major;
    if (minorOut) *minorOut = minor;
    if (patchOut) *patchOut = patch;
    return YES;
}

static NSArray<NSDictionary *> *ZLRendererModRecordsFromJAR(NSString *jarPath) {
    NSError *archiveError = nil;
    UZKArchive *archive = [[UZKArchive alloc] initWithPath:jarPath error:&archiveError];
    if (!archive) return @[];

    NSArray<UZKFileInfo *> *entries = [archive listFileInfo:&archiveError];
    if (![entries isKindOfClass:NSArray.class]) return @[];

    NSMutableDictionary<NSString *, UZKFileInfo *> *metadataEntries = [NSMutableDictionary dictionary];
    NSSet<NSString *> *metadataPaths = [NSSet setWithArray:@[
        @"fabric.mod.json",
        @"quilt.mod.json",
        @"META-INF/mods.toml",
        @"META-INF/neoforge.mods.toml"
    ]];

    for (UZKFileInfo *entry in entries) {
        NSString *name = [entry.filename isKindOfClass:NSString.class] ? entry.filename : @"";
        if (![metadataPaths containsObject:name]) continue;
        if (entry.uncompressedSize == 0 || entry.uncompressedSize > 128 * 1024) continue;
        metadataEntries[name] = entry;
    }

    NSMutableArray<NSDictionary *> *records = [NSMutableArray array];
    NSSet<NSString *> *supportedRendererModIDs = [NSSet setWithArray:@[@"sodium", @"embeddium", @"iris", @"optifine", @"indium", @"distanthorizons", @"distant_horizons"]];

    UZKFileInfo *fabricEntry = metadataEntries[@"fabric.mod.json"];
    if (fabricEntry) {
        NSError *readError = nil;
        NSData *data = [archive extractDataFromFile:fabricEntry.filename error:&readError];
        id parsed = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:&readError] : nil;
        if ([parsed isKindOfClass:NSDictionary.class]) {
            NSDictionary *json = parsed;
            NSString *modID = [json[@"id"] isKindOfClass:NSString.class]
                ? [json[@"id"] lowercaseString] : nil;
            NSString *version = [json[@"version"] isKindOfClass:NSString.class]
                ? json[@"version"] : @"unknown";
            if (modID.length > 0 && [supportedRendererModIDs containsObject:modID]) {
                [records addObject:@{@"id": modID, @"version": version, @"loader": @"fabric"}];
            }
        }
    }

    UZKFileInfo *quiltEntry = metadataEntries[@"quilt.mod.json"];
    if (quiltEntry) {
        NSError *readError = nil;
        NSData *data = [archive extractDataFromFile:quiltEntry.filename error:&readError];
        id parsed = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:&readError] : nil;
        NSDictionary *root = [parsed isKindOfClass:NSDictionary.class] ? parsed : nil;
        NSDictionary *loader = [root[@"quilt_loader"] isKindOfClass:NSDictionary.class]
            ? root[@"quilt_loader"] : nil;
        NSString *modID = [loader[@"id"] isKindOfClass:NSString.class]
            ? [loader[@"id"] lowercaseString] : nil;
        NSString *version = [loader[@"version"] isKindOfClass:NSString.class]
            ? loader[@"version"] : @"unknown";
        if (modID.length > 0 && [supportedRendererModIDs containsObject:modID]) {
            [records addObject:@{@"id": modID, @"version": version, @"loader": @"quilt"}];
        }
    }

    for (NSString *tomlPath in @[@"META-INF/mods.toml", @"META-INF/neoforge.mods.toml"]) {
        UZKFileInfo *tomlEntry = metadataEntries[tomlPath];
        if (!tomlEntry) continue;
        NSError *readError = nil;
        NSData *data = [archive extractDataFromFile:tomlEntry.filename error:&readError];
        NSString *toml = data ? [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] : nil;
        if (toml.length == 0) continue;

        NSRegularExpression *idExpression =
            [NSRegularExpression regularExpressionWithPattern:@"(?m)^\\s*modId\\s*=\\s*[\"']([A-Za-z0-9_.-]+)[\"']"
                                                        options:0 error:nil];
        NSArray<NSTextCheckingResult *> *matches =
            [idExpression matchesInString:toml options:0 range:NSMakeRange(0, toml.length)];
        for (NSTextCheckingResult *match in matches) {
            if (match.numberOfRanges < 2) continue;
            NSString *modID = [[toml substringWithRange:[match rangeAtIndex:1]] lowercaseString];
            if (![supportedRendererModIDs containsObject:modID]) continue;
            if ([records indexOfObjectPassingTest:^BOOL(NSDictionary *record, NSUInteger idx, BOOL *stop) {
                return [record[@"id"] isEqualToString:modID];
            }] != NSNotFound) continue;
            [records addObject:@{@"id": modID, @"version": @"declared in mods.toml", @"loader": @"forge"}];
        }
    }

    return records;
}

static NSString *ZLDetectRendererMod(NSString *gameDirectory) {
    NSString *modsDirectory = [gameDirectory stringByAppendingPathComponent:@"mods"];
    BOOL isDirectory = NO;
    if (![fm fileExistsAtPath:modsDirectory isDirectory:&isDirectory] || !isDirectory) return nil;

    NSArray<NSString *> *files =
        [[fm contentsOfDirectoryAtPath:modsDirectory error:nil] sortedArrayUsingSelector:@selector(localizedCaseInsensitiveCompare:)];
    if (![files isKindOfClass:NSArray.class]) return nil;

    NSUInteger inspectedJARs = 0;
    const unsigned long long maximumJARBytes = 256ULL * 1024ULL * 1024ULL;
    for (NSString *file in files) {
        if (![file.pathExtension.lowercaseString isEqualToString:@"jar"]) continue;
        if (++inspectedJARs > 128) break;

        NSString *path = [[modsDirectory stringByAppendingPathComponent:file] stringByStandardizingPath];
        if (![ZLauncherGameDataUtils isPath:path insideDirectory:modsDirectory]) continue;

        NSDictionary *attributes = [fm attributesOfItemAtPath:path error:nil];
        if (![attributes[NSFileType] isEqualToString:NSFileTypeRegular]) continue;
        unsigned long long fileSize = [attributes[NSFileSize] unsignedLongLongValue];
        if (fileSize == 0 || fileSize > maximumJARBytes) continue;

        NSURL *url = [NSURL fileURLWithPath:path];
        NSNumber *isSymbolicLink = nil;
        [url getResourceValue:&isSymbolicLink forKey:NSURLIsSymbolicLinkKey error:nil];
        if (isSymbolicLink.boolValue) continue;

        for (NSDictionary *record in ZLRendererModRecordsFromJAR(path)) {
            NSString *modID = record[@"id"];
            NSString *version = record[@"version"];
            NSString *loader = record[@"loader"];
            return [NSString stringWithFormat:@"%@ %@ (%@, metadata)", modID, version ?: @"unknown", loader ?: @"unknown"];
        }
    }
    return nil;
}


// The window/input backend is separate from the OpenGL renderer.
// Minecraft 26.3 moved from GLFW to SDL3. The launcher must not combine
// LWJGL Java classes and native libraries from different releases.
static NSDictionary *ZLLoadVersionJSON(NSString *versionID, NSString *gameDirectory, NSUInteger depth) {
    if (depth > 8 || versionID.length == 0 ||
        [versionID containsString:@"/"] || [versionID containsString:@"\\"] ||
        [versionID isEqualToString:@"."] || [versionID isEqualToString:@".."]) {
        return nil;
    }

    NSString *versionsRoot = [gameDirectory stringByAppendingPathComponent:@"versions"];
    NSString *jsonPath = [[versionsRoot stringByAppendingPathComponent:
        [NSString stringWithFormat:@"%@/%@.json", versionID, versionID]] stringByStandardizingPath];
    if (![ZLauncherGameDataUtils isPath:jsonPath insideDirectory:versionsRoot]) return nil;

    NSData *data = [NSData dataWithContentsOfFile:jsonPath options:NSDataReadingMappedIfSafe error:nil];
    if (data.length == 0) return nil;
    id parsed = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
    if (![parsed isKindOfClass:NSDictionary.class]) return nil;

    NSMutableDictionary *resolved = [parsed mutableCopy];
    NSString *parentID = [resolved[@"inheritsFrom"] isKindOfClass:NSString.class]
        ? resolved[@"inheritsFrom"] : nil;
    if (parentID.length > 0) {
        NSDictionary *parent = ZLLoadVersionJSON(parentID, gameDirectory, depth + 1);
        NSArray *parentLibraries = [parent[@"libraries"] isKindOfClass:NSArray.class]
            ? parent[@"libraries"] : @[];
        NSArray *childLibraries = [resolved[@"libraries"] isKindOfClass:NSArray.class]
            ? resolved[@"libraries"] : @[];
        NSMutableArray *mergedLibraries = [parentLibraries mutableCopy];
        for (id child in childLibraries) {
            if (![child isKindOfClass:NSDictionary.class]) continue;
            NSString *childName = [child[@"name"] isKindOfClass:NSString.class] ? child[@"name"] : @"";
            if (childName.length == 0) continue;
            BOOL replaced = NO;
            for (NSUInteger index = 0; index < mergedLibraries.count; index++) {
                NSDictionary *existing = [mergedLibraries[index] isKindOfClass:NSDictionary.class]
                    ? mergedLibraries[index] : nil;
                NSString *existingName = [existing[@"name"] isKindOfClass:NSString.class]
                    ? existing[@"name"] : @"";
                NSArray *a = [childName componentsSeparatedByString:@":"];
                NSArray *b = [existingName componentsSeparatedByString:@":"];
                if (a.count >= 2 && b.count >= 2 &&
                    [a[0] isEqualToString:b[0]] && [a[1] isEqualToString:b[1]]) {
                    mergedLibraries[index] = child;
                    replaced = YES;
                    break;
                }
            }
            if (!replaced) [mergedLibraries addObject:child];
        }
        resolved[@"libraries"] = mergedLibraries;
    }
    return resolved;
}

static NSDictionary *ZLResolveWindowBackend(NSString *versionID, NSString *gameDirectory) {
    NSDictionary *versionJSON = ZLLoadVersionJSON(versionID, gameDirectory, 0);
    NSArray *libraries = [versionJSON[@"libraries"] isKindOfClass:NSArray.class]
        ? versionJSON[@"libraries"] : @[];

    BOOL hasSDL = NO;
    BOOL hasGLFW = NO;
    NSMutableSet<NSString *> *lwjglVersions = [NSMutableSet set];
    for (id item in libraries) {
        if (![item isKindOfClass:NSDictionary.class]) continue;
        NSString *name = [item[@"name"] isKindOfClass:NSString.class] ? item[@"name"] : nil;
        if (name.length == 0) continue;
        NSArray<NSString *> *parts = [name componentsSeparatedByString:@":"];
        if (parts.count < 3 || ![parts[0] isEqualToString:@"org.lwjgl"]) continue;

        NSString *artifact = parts[1];
        NSString *version = parts[2];
        if ([artifact isEqualToString:@"lwjgl"] && version.length > 0) {
            [lwjglVersions addObject:version];
        } else if ([artifact isEqualToString:@"lwjgl-sdl"]) {
            hasSDL = YES;
            if (version.length > 0) [lwjglVersions addObject:version];
        } else if ([artifact isEqualToString:@"lwjgl-glfw"]) {
            hasGLFW = YES;
            if (version.length > 0) [lwjglVersions addObject:version];
        }
    }

    NSInteger major = 0, minor = 0, patch = 0;
    NSString *baseGameVersionID = [ZLauncherGameDataUtils
        baseGameVersionIdentifierForVersion:versionID installationDirectory:gameDirectory] ?: versionID;
    BOOL knownVersion = ZLParseMinecraftVersion(baseGameVersionID, &major, &minor, &patch);
    BOOL requiresSDLByVersion = knownVersion &&
        (major > 26 || (major == 26 && minor >= 3));
    NSString *backend = nil;
    NSString *reason = nil;

    if (hasSDL || requiresSDLByVersion) {
        backend = @"SDL3";
        reason = hasSDL ? @"version JSON declares org.lwjgl:lwjgl-sdl"
                        : @"Minecraft 26.3+ uses SDL3";
    } else {
        backend = @"GLFW";
        reason = hasGLFW ? @"version JSON declares org.lwjgl:lwjgl-glfw"
                         : @"legacy GLFW window backend";
    }

    NSString *requiredLWJGL = nil;
    if (lwjglVersions.count == 1) {
        requiredLWJGL = lwjglVersions.anyObject;
    } else if (lwjglVersions.count > 1) {
        requiredLWJGL = @"conflicting";
    } else if (knownVersion && major == 26 && minor == 2) {
        requiredLWJGL = @"3.4.1";
        reason = [reason stringByAppendingString:@"; Minecraft 26.2 requires LWJGL 3.4.1"];
    } else if (requiresSDLByVersion) {
        requiredLWJGL = @"3.4.3";
    }

    return @{
        @"backend": backend,
        @"reason": reason ?: @"unknown",
        @"requiredLWJGL": requiredLWJGL ?: @"",
        @"versionJSONFound": @(versionJSON != nil),
        @"versionID": versionID ?: @"unknown"
    };
}

static NSString *ZLValidateBundledLWJGLRuntime(NSString *runtimeSuffix, BOOL requireSDL3) {
    BOOL is341 = [runtimeSuffix isEqualToString:@"341"];
    BOOL is343 = [runtimeSuffix isEqualToString:@"343"];
    if (!is341 && !is343) return @"The selected LWJGL runtime version is not supported by this build.";
    if (requireSDL3 && !is343) return @"SDL3 requires the separately bundled LWJGL 3.4.3 runtime.";
    if (requireSDL3) {
        if (@available(iOS 15.0, *)) {
            // MoltenVK 1.4.2 requires iOS 15 or newer.
        } else {
            return @"Minecraft 26.3+ needs the SDL3/Vulkan runtime, which requires iOS 15 or newer.";
        }
    }
    NSString *bundlePath = NSBundle.mainBundle.bundlePath;
    NSString *librariesDirectory = [NSString stringWithFormat:@"libs%@", runtimeSuffix];
    NSString *frameworksDirectory = [NSString stringWithFormat:@"Frameworks%@", runtimeSuffix];
    NSString *manifestPath = [bundlePath stringByAppendingPathComponent:
        [librariesDirectory stringByAppendingPathComponent:@"manifest.json"]];
    NSData *manifestData = [NSData dataWithContentsOfFile:manifestPath];
    id parsed = manifestData ? [NSJSONSerialization JSONObjectWithData:manifestData options:0 error:nil] : nil;
    if (![parsed isKindOfClass:NSDictionary.class]) {
        return [NSString stringWithFormat:@"The LWJGL %@ runtime manifest is missing or invalid. Rebuild the matching Java and native bundle.",
            is341 ? @"3.4.1" : @"3.4.3"];
    }
    NSDictionary *manifest = parsed;
    NSString *expectedVersion = is341 ? @"3.4.1" : @"3.4.3";
    if (![manifest[@"lwjglVersion"] isEqualToString:expectedVersion] ||
        ![manifest[@"glfwBridge"] isEqualToString:@"zlauncher-ios"]) {
        return [NSString stringWithFormat:@"The bundled LWJGL %@ Java/native pair or iOS GLFW bridge does not match its manifest.", expectedVersion];
    }
    if (requireSDL3 &&
        (![manifest[@"sdlVersion"] isEqualToString:@"3.4.16"] ||
         ![manifest[@"moltenVKVersion"] isEqualToString:@"1.4.2"] ||
         ![manifest[@"vulkanLibrary"] isEqualToString:@"Frameworks/MoltenVK.framework/MoltenVK"])) {
        return @"The SDL3 runtime manifest does not match LWJGL 3.4.3, SDL 3.4.16 and MoltenVK 1.4.2.";
    }
    NSString *jarPath = [bundlePath stringByAppendingPathComponent:
        [librariesDirectory stringByAppendingPathComponent:@"lwjgl.jar"]];
    BOOL jarIsDirectory = NO;
    if (![NSFileManager.defaultManager fileExistsAtPath:jarPath isDirectory:&jarIsDirectory] || jarIsDirectory) {
        return [NSString stringWithFormat:@"The LWJGL %@ Java archive is missing. The game was not started.", expectedVersion];
    }
    NSArray<NSString *> *nativeLibraries = [manifest[@"nativeLibraries"] isKindOfClass:NSArray.class]
        ? manifest[@"nativeLibraries"] : @[];
    if (nativeLibraries.count < 4 || nativeLibraries.count > 16) {
        return @"The LWJGL runtime manifest has an invalid native-library list.";
    }
    for (id rawName in nativeLibraries) {
        if (![rawName isKindOfClass:NSString.class]) return @"The LWJGL runtime manifest contains an invalid native-library name.";
        NSString *name = (NSString *)rawName;
        if (name.length == 0 || [name containsString:@"/"] || [name containsString:@"\\"] ||
            ![name.pathExtension.lowercaseString isEqualToString:@"dylib"]) {
            return @"The LWJGL runtime manifest contains an unsafe native-library path.";
        }
        NSString *path = [bundlePath stringByAppendingPathComponent:
            [frameworksDirectory stringByAppendingPathComponent:name]];
        BOOL isDirectory = NO;
        if (![NSFileManager.defaultManager fileExistsAtPath:path isDirectory:&isDirectory] || isDirectory) {
            return [NSString stringWithFormat:@"LWJGL %@ is incomplete. Missing %@. The game was not started.", expectedVersion, name];
        }
    }
    if (is341) {
        NSString *spvcPath = [bundlePath stringByAppendingPathComponent:@"Frameworks341/libspirv-cross.dylib"];
        BOOL isDirectory = NO;
        if (![NSFileManager.defaultManager fileExistsAtPath:spvcPath isDirectory:&isDirectory] || isDirectory) {
            return @"The Minecraft 26.2 runtime is incomplete. Its SPIRV-Cross native library is missing.";
        }
    }
    if (requireSDL3) {
        NSString *moltenVKPath = [bundlePath stringByAppendingPathComponent:@"Frameworks/MoltenVK.framework/MoltenVK"];
        BOOL isDirectory = NO;
        if (![NSFileManager.defaultManager fileExistsAtPath:moltenVKPath isDirectory:&isDirectory] || isDirectory) {
            return @"The SDL3 runtime is incomplete. MoltenVK is missing. The game was not started.";
        }
    }
    return nil;
}

static NSString *ZLWindowBackendPreflightError(NSDictionary *selection) {
    NSString *backend = selection[@"backend"];
    NSString *required = selection[@"requiredLWJGL"];

    if ([required isEqualToString:@"conflicting"]) {
        return @"The selected Minecraft profile declares conflicting LWJGL versions. Review its version metadata before launching.";
    }

    if ([backend isEqualToString:@"SDL3"]) {
        if (![required isEqualToString:@"3.4.3"]) {
            return [NSString stringWithFormat:@"Minecraft %@ requires SDL3 with a compatible LWJGL version, but this build supports the verified LWJGL 3.4.3 iOS runtime only. The game was not started.", selection[@"versionID"] ?: @"unknown"];
        }
        return ZLValidateBundledLWJGLRuntime(@"343", YES);
    }
    if ([required isEqualToString:@"3.4.1"]) {
        return ZLValidateBundledLWJGLRuntime(@"341", NO);
    }
    if ([required isEqualToString:@"3.4.3"]) {
        return ZLValidateBundledLWJGLRuntime(@"343", NO);
    }
    if (required.length > 0 && ![required isEqualToString:@"3.3.3"]) {
        return [NSString stringWithFormat:@"Minecraft %@ declares LWJGL %@, but this iOS build only bundles matched LWJGL 3.3.3 GLFW and 3.4.3 GLFW/SDL3 runtimes. This exact runtime is not bundled.",
            selection[@"versionID"] ?: @"unknown", required];
    }
    return nil;
}

static BOOL ZLRendererLibraryExists(NSString *rendererLibrary) {
    if (rendererLibrary.length == 0) return NO;
    NSString *frameworkDirectory = [NSBundle.mainBundle.bundlePath stringByAppendingPathComponent:@"Frameworks"];
    NSString *path = [frameworkDirectory stringByAppendingPathComponent:rendererLibrary];
    return [fm fileExistsAtPath:path];
}

static NSString *ZLRendererOverrideForVersion(NSString *minecraftVersion) {
    if (minecraftVersion.length == 0) return nil;
    NSDictionary *profile = PLProfiles.current.selectedProfile;
    NSDictionary *overrides = [profile[@"rendererOverrides"] isKindOfClass:NSDictionary.class]
        ? profile[@"rendererOverrides"] : nil;
    NSString *value = [overrides[minecraftVersion] isKindOfClass:NSString.class]
        ? overrides[minecraftVersion] : nil;
    if (value.length == 0) return nil;

    // Only allow renderer keys that this iOS build actually exposes.
    if (![getRendererKeys(NO) containsObject:value]) {
        NSLog(@"[Graphics] Ignoring unavailable per-version renderer override %@ for %@.", value, minecraftVersion);
        return nil;
    }
    return value;
}

static NSString *ZLResolveRenderer(NSString *requestedRenderer,
                                   NSString *minecraftVersion,
                                   NSString *gameDirectory,
                                   NSString *installationDirectory,
                                   NSString **selectionReason) {
    NSString *requested = [requestedRenderer isKindOfClass:NSString.class] ? requestedRenderer : @"auto";
    BOOL automatic = requested.length == 0 || [requested isEqualToString:@"auto"];
    NSString *candidate = requested;
    NSString *reason = automatic ? @"automatic compatibility policy" : @"profile renderer setting";

    NSString *perVersionOverride = ZLRendererOverrideForVersion(minecraftVersion);
    if (perVersionOverride.length > 0) {
        requested = perVersionOverride;
        candidate = perVersionOverride;
        automatic = [perVersionOverride isEqualToString:@"auto"];
        reason = automatic ? @"per-version automatic policy" : @"per-version renderer override";
    }

    // Older profiles can contain the Android Zink option. Do not try to load
    // the unvalidated OSMesa/Zink path on iOS; switch to the compatibility policy.
    if ([requested isEqualToString:ZLRendererName(RENDERER_NAME_VK_ZINK)]) {
        requested = @"auto";
        candidate = requested;
        automatic = YES;
        reason = @"legacy Zink override disabled on iOS; using automatic selection";
    }

    NSInteger major = 0, minor = 0, patch = 0;
    NSString *baseGameVersionID = [ZLauncherGameDataUtils
        baseGameVersionIdentifierForVersion:minecraftVersion installationDirectory:installationDirectory]
        ?: minecraftVersion;
    BOOL knownVersion = ZLParseMinecraftVersion(baseGameVersionID, &major, &minor, &patch);

    if (automatic) {
        NSString *rendererMod = ZLDetectRendererMod(gameDirectory);
        ZLRendererAutoChoice choice = ZLChooseAutoRenderer(
            (int)major, (int)minor, (int)patch, knownVersion, rendererMod.length > 0);

        switch (choice) {
            case ZLRendererAutoGL4ES:
                candidate = ZLRendererName(RENDERER_NAME_GL4ES);
                reason = rendererMod.length > 0
                    ? @"legacy Minecraft version before 1.17; MobileGlues needs the unavailable SFPEW layer"
                    : @"legacy Minecraft version before 1.17";
                break;
            case ZLRendererAutoANGLE:
                candidate = ZLRendererName(RENDERER_NAME_MTL_ANGLE);
                reason = @"Minecraft 1.20.2 or newer";
                break;
            case ZLRendererAutoMobileGlues:
            default:
                candidate = ZLRendererName(RENDERER_NAME_MOBILEGLUES);
                reason = rendererMod.length > 0
                    ? [NSString stringWithFormat:@"detected renderer mod hint: %@", rendererMod]
                    : knownVersion ? @"MobileGlues compatibility fallback" : @"unknown version; MobileGlues fallback";
                break;
        }
    }

    ZLRendererKind candidateKind = ZLRendererKindForName(candidate);
    if (!ZLRendererSupportsMinecraftVersion(candidateKind,
                                            (int)major, (int)minor, (int)patch, knownVersion)) {
        NSString *compatibilityError = candidateKind == ZLRendererKindANGLE
            ? @"The iOS ANGLE renderer requires Minecraft 1.17 or newer."
            : @"MobileGlues requires Minecraft 1.17 or newer on iOS because SFPEW is not bundled.";
        if (selectionReason) *selectionReason = compatibilityError;
        return nil;
    }

    if (ZLRendererLibraryExists(candidate)) {
        if (selectionReason) *selectionReason = reason;
        return candidate;
    }

    NSLog(@"[Graphics] Renderer %@ is not bundled; searching an available fallback.", candidate);
    NSArray<NSString *> *fallbacks = (knownVersion && major == 1 && minor < 17)
        ? @[
            ZLRendererName(RENDERER_NAME_GL4ES),
            ZLRendererName(RENDERER_NAME_MTL_ANGLE),
            ZLRendererName(RENDERER_NAME_MOBILEGLUES)
        ]
        : @[
            ZLRendererName(RENDERER_NAME_MOBILEGLUES),
            ZLRendererName(RENDERER_NAME_MTL_ANGLE),
            ZLRendererName(RENDERER_NAME_GL4ES)
        ];
    for (NSString *fallback in fallbacks) {
        ZLRendererKind fallbackKind = ZLRendererKindForName(fallback);
        if (!ZLRendererSupportsMinecraftVersion(fallbackKind,
                                                (int)major, (int)minor, (int)patch, knownVersion)) {
            continue;
        }
        if (ZLRendererLibraryExists(fallback)) {
            if (selectionReason) {
                *selectionReason = [NSString stringWithFormat:@"%@; requested library missing, fallback selected", reason];
            }
            return fallback;
        }
    }

    if (selectionReason) *selectionReason = @"no bundled renderer library is compatible with this Minecraft version";
    return nil;
}

static void *ZLMoltenVKHandle = NULL;

int launchJVM(NSString *username, id launchTarget, int width, int height, int minVersion) {
    NSLog(@"[JavaLauncher] Beginning JVM launch");
    // JIT is required for Minecraft's JVM, not for opening or configuring Z Launcher.
    if (!isJITEnabled(false)) {
        NSLog(@"[JavaLauncher] Refusing game launch because JIT is not active.");
        UIKit_returnToSplitView();
        showDialog(localize(@"jit.required.title", nil),
                   localize(@"jit.required.game_launch", nil));
        return 1;
    }


    init_loadDefaultEnv();
    init_loadCustomEnv();

    DeviceGetJITFlags(YES); // refresh JIT flags right after loading env
    BOOL requiresTXMWorkaround = DeviceHasJITFlags(JIT_FLAG_FORCE_MIRRORED | JIT_FLAG_HAS_TXM);
    BOOL jit26AlwaysAttached = getPrefBool(@"debug.debug_always_attached_jit");
    if (requiresTXMWorkaround) {
        static void *result;
        if(!result) result = JIT26CreateRegionLegacy(getpagesize());
        if ((uintptr_t)result != (uintptr_t)0x690000E0) {
            munmap(result, getpagesize());
            // we can't continue since legacy script only allows calling breakpoint once
            NSString *inBundleScriptPath = [NSBundle.mainBundle pathForResource:@"UniversalJIT26" ofType:@"js"];
            NSString *lcAppInfoPath = [NSBundle.mainBundle.bundlePath stringByAppendingPathComponent:@"LCAppInfo.plist"];
            NSMutableDictionary *lcAppInfo = [NSMutableDictionary dictionaryWithContentsOfFile:lcAppInfoPath];
            if(lcAppInfo) {
                // if this is inside LiveContainer, we assign script ourselves and prompt user to restart Amethyst
                lcAppInfo[@"jitLaunchScriptJs"] = [[NSData dataWithContentsOfFile:inBundleScriptPath] base64EncodedStringWithOptions:0];
                if([lcAppInfo writeToFile:lcAppInfoPath atomically:YES]) {
                    showDialog(localize(@"Error", nil), @"Amethyst was launched with a legacy script. We have updated the script to Universal, please restart LiveContainer to continue.");
                    [PLLogOutputView handleExitCode:1];
                    return 1;
                }
            }
            [NSFileManager.defaultManager copyItemAtPath:inBundleScriptPath toPath:[NSString stringWithFormat:@"%s/UniversalJIT26.js", getenv("AME_HOME")] error:nil];
            showDialog(localize(@"Error", nil), @"Support for legacy script has been removed. Please switch to Universal JIT script. To import it, long-press on Amethyst when enabling JIT in StikDebug and tap \"Assign Script\", then go to Amethyst's Documents directory and pick it. (on sideloaded StikDebug, the builtin script is named Amethyst-MeloNX.js)");
            [PLLogOutputView handleExitCode:1];
            return 1;
        }
        JIT26SendJITScript([NSString stringWithContentsOfFile:[NSBundle.mainBundle pathForResource:@"UniversalJIT26Extension" ofType:@"js"] encoding:NSUTF8StringEncoding error:nil]);
        JIT26SetDetachAfterFirstBr(!jit26AlwaysAttached);
        // make sure we don't get stuck in EXC_BAD_ACCESS
        task_set_exception_ports(mach_task_self(), EXC_MASK_BAD_ACCESS, 0, EXCEPTION_DEFAULT, MACHINE_THREAD_STATE);
    }
    if (!requiresTXMWorkaround || jit26AlwaysAttached) {
        if (jit26AlwaysAttached) {
            // Only allow StikDebug to catch our breakpoints to prevent any stutters
            task_set_exception_ports(mach_task_self(), EXC_MASK_ALL & ~EXC_MASK_BREAKPOINT, 0,
                EXCEPTION_DEFAULT, THREAD_STATE_NONE);
        }
        // Activate Library Validation bypass for external runtime and dylibs (JNA, etc)
        init_bypassDyldLibValidation();
    } else {
        NSLog(@"[DyldLVBypass] Hook disabled! Loading unsigned dylib will cause code signature error.");
    }

    BOOL launchJar = NO;
    NSString *gameDir;
    NSString *versionGameDirectory;
    NSString *defaultJRETag;
    NSString *vulkanLibraryPath = nil;
    NSString *sdlLibraryPath = nil;
    NSString *versionedFrameworksPath = nil;
    NSString *versionedLibrariesPath = nil;
    BOOL usesVersionedLWJGL = NO;
    NSCAssert(launchTarget, @"Unexpected nil launchTarget");
    if ([launchTarget isKindOfClass:NSDictionary.class]) {
        // Get preferred Java version from current profile
        int preferredJavaVersion = [PLProfiles resolveKeyForCurrentProfile:@"javaVersion"].intValue;
        if (preferredJavaVersion > 0) {
            if (minVersion > preferredJavaVersion) {
                NSLog(@"[JavaLauncher] Profile's preferred Java version (%d) does not meet the minimum version (%d), dropping request", preferredJavaVersion, minVersion);
            } else {
                NSDebugLog(@"[PLProfiles] Applying javaVersion");
                minVersion = preferredJavaVersion;
            }
        }
        if (minVersion <= 8) {
            defaultJRETag = @"1_16_5_older";
        } else {
            defaultJRETag = @"1_17_newer";
        }

        // Resolve and validate the profile's game-data path before choosing the renderer.
        NSError *gameDirectoryError = nil;
        NSDictionary *selectedProfile = PLProfiles.current.selectedProfile;
        gameDir = [ZLauncherGameDataUtils gameDataDirectoryForProfile:selectedProfile
                                                                 error:&gameDirectoryError];
        if (gameDir.length == 0) {
            NSLog(@"[JavaLauncher] Refusing to launch with an invalid installation path: %@",
                  gameDirectoryError.localizedDescription ?: @"missing selected profile");
            UIKit_returnToSplitView();
            showDialog(localize(@"Error", nil),
                       gameDirectoryError.localizedDescription ?: @"The selected installation folder is invalid.");
            return 1;
        }

        NSString *versionIdentifier = [launchTarget isKindOfClass:NSDictionary.class]
            ? (launchTarget[@"id"] ?: selectedProfile[@"lastVersionId"]) : selectedProfile[@"lastVersionId"];
        NSError *versionDataError = nil;
        versionGameDirectory = [ZLauncherGameDataUtils gameDataDirectoryForProfile:selectedProfile
                                                                  versionIdentifier:versionIdentifier
                                                                              error:&versionDataError];
        if (versionGameDirectory.length == 0) {
            UIKit_returnToSplitView();
            showDialog(localize(@"Version data unavailable", nil),
                       versionDataError.localizedDescription ?: @"Could not prepare this Minecraft version's isolated data folder.");
            return 1;
        }
        setenv("GAME_DIR", gameDir.UTF8String, 1);
        NSDictionary *windowBackend = ZLResolveWindowBackend(versionIdentifier, gameDir);
        NSString *requiredLWJGL = [windowBackend[@"requiredLWJGL"] isKindOfClass:NSString.class]
            ? windowBackend[@"requiredLWJGL"] : @"";
        usesVersionedLWJGL = [requiredLWJGL isEqualToString:@"3.4.1"] ||
            [requiredLWJGL isEqualToString:@"3.4.3"] ||
            [windowBackend[@"backend"] isEqualToString:@"SDL3"];
        if ([requiredLWJGL isEqualToString:@"3.4.1"]) {
            versionedFrameworksPath = [NSBundle.mainBundle.bundlePath stringByAppendingPathComponent:@"Frameworks341"];
            versionedLibrariesPath = [NSBundle.mainBundle.bundlePath stringByAppendingPathComponent:@"libs341"];
        } else if ([requiredLWJGL isEqualToString:@"3.4.3"] ||
                   [windowBackend[@"backend"] isEqualToString:@"SDL3"]) {
            versionedFrameworksPath = [NSBundle.mainBundle.bundlePath stringByAppendingPathComponent:@"Frameworks343"];
            versionedLibrariesPath = [NSBundle.mainBundle.bundlePath stringByAppendingPathComponent:@"libs343"];
        }
        NSString *backendError = ZLWindowBackendPreflightError(windowBackend);
        if ([windowBackend[@"backend"] isEqualToString:@"SDL3"] && backendError.length == 0) {
            vulkanLibraryPath = [NSBundle.mainBundle.bundlePath
                stringByAppendingPathComponent:@"Frameworks/MoltenVK.framework/MoltenVK"];
            sdlLibraryPath = [NSBundle.mainBundle.bundlePath
                stringByAppendingPathComponent:@"Frameworks343/libSDL3.dylib"];
        }
        NSLog(@"[Graphics] Minecraft %@ | window backend=%@ | reason=%@ | LWJGL required=%@ | version JSON=%@",
              versionIdentifier ?: @"unknown",
              windowBackend[@"backend"] ?: @"unknown",
              windowBackend[@"reason"] ?: @"unknown",
              [windowBackend[@"requiredLWJGL"] length] > 0 ? windowBackend[@"requiredLWJGL"] : @"(bundle default)",
              [windowBackend[@"versionJSONFound"] boolValue] ? @"found" : @"not found");
        if (backendError.length > 0) {
            UIKit_returnToSplitView();
            showDialog(localize(@"Unsupported Minecraft version", nil), backendError);
            return 1;
        }

        // Initialize the SDL3 input/window bridge before the JVM starts the
        // LWJGL SDL backend. All native input callbacks then route to SDL3.
        if (sdlLibraryPath.length > 0) {
            NSError *sdlBridgeError = nil;
            if (!ZLSDL3Prepare(sdlLibraryPath, &sdlBridgeError)) {
                UIKit_returnToSplitView();
                showDialog(localize(@"SDL3 initialization failed", nil),
                           sdlBridgeError.localizedDescription ?: @"Could not initialize the SDL3 iOS bridge.");
                return 1;
            }
        }

        NSString *requestedRenderer = [PLProfiles resolveKeyForCurrentProfile:@"renderer"];
        if (![requestedRenderer isKindOfClass:NSString.class] ||
            requestedRenderer.length == 0 || [requestedRenderer isEqualToString:@"(default)"]) {
            requestedRenderer = getPrefObject(@"video.renderer");
        }
        NSString *rendererReason = nil;
        NSString *renderer = ZLResolveRenderer(requestedRenderer, versionIdentifier, versionGameDirectory, gameDir, &rendererReason);
        if (renderer.length == 0) {
            UIKit_returnToSplitView();
            showDialog(localize(@"Renderer compatibility", nil), rendererReason.length > 0 ? rendererReason : @"No bundled renderer library is compatible with this Minecraft version.");
            return 1;
        }

        NSLog(@"[Graphics] Minecraft %@ | requested=%@ | selected=%@ | reason=%@",
              versionIdentifier ?: @"unknown", requestedRenderer ?: @"auto", renderer, rendererReason ?: @"unknown");
        setenv("RENDERER", renderer.UTF8String, 1);

        if ([renderer isEqualToString:ZLRendererName(RENDERER_NAME_MOBILEGLUES)]) {
            NSError *mobileGluesPathError = nil;
            NSString *mobileGluesDirectory =
                [ZLauncherGameDataUtils mobileGluesConfigurationDirectoryForProfile:selectedProfile
                                                                    versionIdentifier:versionIdentifier
                                                                                error:&mobileGluesPathError];
            if (mobileGluesDirectory.length == 0 ||
                ![fm createDirectoryAtPath:mobileGluesDirectory
               withIntermediateDirectories:YES
                                attributes:nil
                                     error:&mobileGluesPathError]) {
                UIKit_returnToSplitView();
                showDialog(localize(@"Error", nil),
                           mobileGluesPathError.localizedDescription ?: @"Could not prepare MobileGlues settings.");
                return 1;
            }
            // MG_MULTIDRAW_MODE belongs to the pre-2.0 renderer UI. MobileGlues
            // 2.x ignores it and reads per-profile MultiDraw orders from config.json.
            if (getenv("MG_MULTIDRAW_MODE") != NULL) {
                unsetenv("MG_MULTIDRAW_MODE");
                NSLog(@"[Graphics] Ignoring legacy MG_MULTIDRAW_MODE; MobileGlues 2.x uses config.json MultiDraw order settings.");
            }
            setenv("MG_DIR_PATH", mobileGluesDirectory.UTF8String, 1);
        } else {
            unsetenv("MG_DIR_PATH");
        }

        if ([renderer isEqualToString:ZLRendererName(RENDERER_NAME_VK_ZINK)]) {
            setenv("MESA_GL_VERSION_OVERRIDE", "4.1", 1);
        } else {
            unsetenv("MESA_GL_VERSION_OVERRIDE");
        }
    } else {
        defaultJRETag = @"execute_jar";
        launchJar = YES;

        // Installer JARs must target the currently selected installation, not the
        // launcher's shared legacy GAME_DIR. This is essential for isolated modpack
        // profiles that need their exact Forge/NeoForge version installed in-place.
        NSDictionary *selectedProfile = PLProfiles.current.selectedProfile;
        NSError *profileDirectoryError = nil;
        NSString *profileGameDirectory = selectedProfile
            ? [ZLauncherGameDataUtils gameDataDirectoryForProfile:selectedProfile error:&profileDirectoryError]
            : nil;
        if (profileGameDirectory.length > 0) {
            gameDir = profileGameDirectory;
        } else if (selectedProfile != nil) {
            UIKit_returnToSplitView();
            showDialog(localize(@"Error", nil),
                       profileDirectoryError.localizedDescription ?: @"The selected installation folder is invalid. The installer was not started.");
            return 1;
        } else {
            const char *legacyGameDirectory = getenv("GAME_DIR");
            gameDir = legacyGameDirectory ? [NSString stringWithUTF8String:legacyGameDirectory] : nil;
        }

        if (gameDir.length == 0 || ![gameDir isAbsolutePath]) {
            UIKit_returnToSplitView();
            showDialog(localize(@"Error", nil), @"No valid installation folder is selected for this installer.");
            return 1;
        }
        setenv("GAME_DIR", gameDir.UTF8String, 1);
        NSLog(@"[JavaLauncher] Installer target installation: %@", gameDir);
    }
    NSLog(@"[JavaLauncher] Looking for Java %d or later", minVersion);
    [LauncherPrefManageJREViewController registerInstalledRuntimeSelectionsForProfilePicker];
    NSString *javaHome = getSelectedJavaHome(defaultJRETag, minVersion);

    if (javaHome == nil) {
        UIKit_returnToSplitView();
        BOOL isExecuteJar = [defaultJRETag isEqualToString:@"execute_jar"];
        showDialog(localize(@"Error", nil), [NSString stringWithFormat:localize(@"java.error.missing_runtime", nil),
            isExecuteJar ? [launchTarget lastPathComponent] : PLProfiles.current.selectedProfile[@"lastVersionId"], minVersion]);
        return 1;
    } else if ([javaHome hasPrefix:@(getenv("AME_HOME"))]) {
        // Copy libawt_xawt.dylib
        NSString *dest = [NSString stringWithFormat:@"%@/lib/libawt_xawt.dylib", javaHome];
        NSString *source = [NSString stringWithFormat:@"%@/Frameworks/libawt_xawt.dylib", NSBundle.mainBundle.bundlePath];
        NSError *error;
        [fm removeItemAtPath:dest error:nil];
        [fm copyItemAtPath:source toPath:dest error:&error];
        if (error) {
            NSLog(@"[JavaLauncher] Copy libawt_xawt.dylib failed: %@", error.localizedDescription);
        }
    }

    setenv("JAVA_HOME", javaHome.UTF8String, 1);
    NSLog(@"[JavaLauncher] JAVA_HOME has been set to %@", javaHome);

    int allocmem;
    if (getPrefBool(@"java.auto_ram")) {
        CGFloat autoRatio = getEntitlementValue(@"com.apple.private.memorystatus") ? 0.4 : 0.25;
        allocmem = roundf((NSProcessInfo.processInfo.physicalMemory >> 20) * autoRatio);
    } else {
        allocmem = getPrefInt(@"java.allocated_memory");
    }
    if (launchJar && allocmem > 768) {
        NSLog(@"[Installer] Capping the installer JVM heap from %d MB to 768 MB to leave room for native buffers and iOS memory overhead.", allocmem);
        allocmem = 768;
    }
    NSLog(@"[JavaLauncher] Max RAM allocation is set to %d MB", allocmem);
    if (!validateVirtualMemorySpace(allocmem)) {
        UIKit_returnToSplitView();
        if (getEntitlementValue(@"com.apple.developer.kernel.increased-memory-limit")) {
            showDialog(localize(@"Error", nil), @"Insufficient contiguous virtual memory space. Lower memory allocation and try again.");
        } else {
            showDialog(localize(@"Error", nil), @"Insufficient contiguous virtual memory space. Increased Memory Limit entitlement is missing, please add it via GetMoreRam app.");
        }
        return 1;
    }

    // Setup options.txt
    NSString *optionsGameDirectory = launchJar ? gameDir : (versionGameDirectory ?: gameDir);
    [MinecraftOptionUtils setupOptionsAtGameDir:optionsGameDirectory];
    
    int margc = -1;
    const char *margv[1000];
    const size_t margvCapacity = sizeof(margv) / sizeof(margv[0]);
    const size_t margvTailReserve = 32;
    const size_t margvCustomLimit = margvCapacity - margvTailReserve;

    margv[++margc] = [NSString stringWithFormat:@"%@/bin/java", javaHome].UTF8String;
    margv[++margc] = "-XstartOnFirstThread";
    if (!launchJar) {
        margv[++margc] = "-Djava.system.class.loader=net.kdt.pojavlaunch.PojavClassLoader";
    }
    margv[++margc] = "-Xms128M";
    margv[++margc] = [NSString stringWithFormat:@"-Xmx%dM", allocmem].UTF8String;
    NSString *frameworksPath = [NSBundle.mainBundle.bundlePath stringByAppendingPathComponent:@"Frameworks"];
    NSString *nativeLibrarySearchPath = usesVersionedLWJGL && versionedFrameworksPath.length > 0
        ? [NSString stringWithFormat:@"%@:%@", versionedFrameworksPath, frameworksPath]
        : frameworksPath;
    margv[++margc] = [NSString stringWithFormat:@"-Djava.library.path=%@", nativeLibrarySearchPath].UTF8String;
    margv[++margc] = [NSString stringWithFormat:@"-Dorg.lwjgl.librarypath=%@", nativeLibrarySearchPath].UTF8String;
    NSString *effectiveGameDirectory = launchJar ? gameDir : (versionGameDirectory ?: gameDir);
    margv[++margc] = [NSString stringWithFormat:@"-Duser.dir=%@", effectiveGameDirectory].UTF8String;
    margv[++margc] = [NSString stringWithFormat:@"-Duser.home=%s", getenv("AME_HOME")].UTF8String;
    margv[++margc] = [NSString stringWithFormat:@"-Duser.timezone=%@", NSTimeZone.localTimeZone.name].UTF8String;
    margv[++margc] = [NSString stringWithFormat:@"-DUIScreen.maximumFramesPerSecond=%d", (int)UIScreen.mainScreen.maximumFramesPerSecond].UTF8String;
    margv[++margc] = "-Dorg.lwjgl.glfw.checkThread0=false";
    margv[++margc] = "-Dorg.lwjgl.system.allocator=system";
    if (vulkanLibraryPath.length > 0) {
        if (ZLMoltenVKHandle == NULL) {
            ZLMoltenVKHandle = dlopen(vulkanLibraryPath.fileSystemRepresentation, RTLD_NOW | RTLD_GLOBAL);
        }
        if (ZLMoltenVKHandle == NULL) {
            const char *loadError = dlerror();
            UIKit_returnToSplitView();
            showDialog(localize(@"Vulkan runtime error", nil),
                       [NSString stringWithFormat:@"Could not load the bundled MoltenVK framework: %s",
                        loadError ?: "unknown dynamic loader error"]);
            return 1;
        }
        margv[++margc] = [NSString stringWithFormat:@"-Dorg.lwjgl.vulkan.libname=%@", vulkanLibraryPath].UTF8String;
        margv[++margc] = [NSString stringWithFormat:@"-Dorg.lwjgl.sdl.libname=%@", sdlLibraryPath].UTF8String;
    }
    //margv[++margc] = "-Dorg.lwjgl.util.NoChecks=true";
    margv[++margc] = "-Dlog4j2.formatMsgNoLookups=true";

    // The renderer has already been selected and checked against bundled libraries.
    const char *glLibName = getenv("RENDERER");
    if (glLibName && strcmp(glLibName, "auto") != 0) {
        margv[++margc] = [NSString stringWithFormat:@"-Dorg.lwjgl.opengl.libname=%s", glLibName].UTF8String;
    }

    NSString *librariesPath = [NSString stringWithFormat:@"%@/libs", NSBundle.mainBundle.bundlePath];
    margv[++margc] = [NSString stringWithFormat:@"-javaagent:%@/patchjna_agent.jar=", librariesPath].UTF8String;
    if(getPrefBool(@"general.cosmetica")) {
        margv[++margc] = [NSString stringWithFormat:@"-javaagent:%@/arc_dns_injector.jar=23.95.137.176", librariesPath].UTF8String;
    }

    // Workaround random stack guard allocation crashes
    margv[++margc] = "-XX:+UnlockExperimentalVMOptions";
    margv[++margc] = "-XX:+DisablePrimordialThreadGuardPages";

    // On iOS 26, use mirror mapped JIT by default
    if (@available(iOS 26.0, *)) {
        margv[++margc] = "-XX:+MirrorMappedCodeCache";
    }

    // Disable Forge 1.16.x early progress window
    margv[++margc] = "-Dfml.earlyprogresswindow=false";

    // Load java
    NSString *libjlipath8 = [NSString stringWithFormat:@"%@/lib/jli/libjli.dylib", javaHome]; // java 8
    NSString *libjlipath11 = [NSString stringWithFormat:@"%@/lib/libjli.dylib", javaHome]; // java 11+
    BOOL isJava8 = [fm fileExistsAtPath:libjlipath8];

    // Determine the actual runtime major version from its release metadata.
    // Folder names may be user-defined for imported runtimes.
    NSString *runtimeReleasePath = [javaHome stringByAppendingPathComponent:@"release"];
    NSString *runtimeRelease = [NSString stringWithContentsOfFile:runtimeReleasePath
                                                          encoding:NSUTF8StringEncoding
                                                             error:nil];
    NSString *runtimeVersion = nil;
    for (NSString *line in [runtimeRelease componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet]) {
        if (![line hasPrefix:@"JAVA_VERSION="]) continue;
        runtimeVersion = [line substringFromIndex:@"JAVA_VERSION=".length];
        if (runtimeVersion.length >= 2 && [runtimeVersion hasPrefix:@"\""] && [runtimeVersion hasSuffix:@"\""]) {
            runtimeVersion = [runtimeVersion substringWithRange:NSMakeRange(1, runtimeVersion.length - 2)];
        }
        break;
    }
    BOOL isJava25 = [runtimeVersion hasPrefix:@"25."];

    setenv("INTERNAL_JLI_PATH", (isJava8 ? libjlipath8 : libjlipath11).UTF8String, 1);
    void* libjli = dlopen(getenv("INTERNAL_JLI_PATH"), RTLD_GLOBAL);

    if (!libjli) {
        const char *error = dlerror();
        NSLog(@"[Init] JLI lib = NULL: %s", error);
        UIKit_returnToSplitView();
        showDialog(localize(@"Error", nil), @(error));
        return 1;
    }

    // Setup Caciocavallo
    margv[++margc] = "-Djava.awt.headless=false";
    margv[++margc] = "-Dcacio.font.fontmanager=sun.awt.X11FontManager";
    margv[++margc] = "-Dcacio.font.fontscaler=sun.font.FreetypeFontScaler";
    margv[++margc] = [NSString stringWithFormat:@"-Dcacio.managed.screensize=%dx%d", width, height].UTF8String;
    margv[++margc] = "-Dswing.defaultlaf=javax.swing.plaf.metal.MetalLookAndFeel";
    if (isJava8) {
        // Setup Caciocavallo
        margv[++margc] = "-Dawt.toolkit=net.java.openjdk.cacio.ctc.CTCToolkit";
        margv[++margc] = "-Djava.awt.graphicsenv=net.java.openjdk.cacio.ctc.CTCGraphicsEnvironment";
    } else {
        // Required by Cosmetica to inject DNS
        margv[++margc] = "--add-opens=java.base/java.net=ALL-UNNAMED";

        // Setup Caciocavallo
        margv[++margc] = "-Dawt.toolkit=com.github.caciocavallosilano.cacio.ctc.CTCToolkit";
        margv[++margc] = "-Djava.awt.graphicsenv=com.github.caciocavallosilano.cacio.ctc.CTCGraphicsEnvironment";

        // Required by Caciocavallo17 to access internal API
        margv[++margc] = "--add-exports=java.desktop/java.awt=ALL-UNNAMED";
        margv[++margc] = "--add-exports=java.desktop/java.awt.peer=ALL-UNNAMED";
        margv[++margc] = "--add-exports=java.desktop/sun.awt.image=ALL-UNNAMED";
        margv[++margc] = "--add-exports=java.desktop/sun.java2d=ALL-UNNAMED";
        margv[++margc] = "--add-exports=java.desktop/java.awt.dnd.peer=ALL-UNNAMED";
        margv[++margc] = "--add-exports=java.desktop/sun.awt=ALL-UNNAMED";
        margv[++margc] = "--add-exports=java.desktop/sun.awt.event=ALL-UNNAMED";
        margv[++margc] = "--add-exports=java.desktop/sun.awt.datatransfer=ALL-UNNAMED";
        margv[++margc] = "--add-exports=java.desktop/sun.font=ALL-UNNAMED";
        margv[++margc] = "--add-exports=java.base/sun.security.action=ALL-UNNAMED";
        margv[++margc] = "--add-opens=java.base/java.util=ALL-UNNAMED";
        margv[++margc] = "--add-opens=java.desktop/java.awt=ALL-UNNAMED";
        margv[++margc] = "--add-opens=java.desktop/sun.font=ALL-UNNAMED";
        margv[++margc] = "--add-opens=java.desktop/sun.java2d=ALL-UNNAMED";
        margv[++margc] = "--add-opens=java.base/java.lang.reflect=ALL-UNNAMED";

        // TODO: workaround, will be removed once the startup part works without PLaunchApp
        margv[++margc] = "--add-exports=cpw.mods.bootstraplauncher/cpw.mods.bootstraplauncher=ALL-UNNAMED";
    }

    // Add Caciocavallo bootclasspath
    NSString *cacio_classpath = [NSString stringWithFormat:@"-Xbootclasspath/%s", isJava8 ? "p" : "a"];
    NSString *cacio_libs_path = [NSString stringWithFormat:@"%@/libs_caciocavallo%s", NSBundle.mainBundle.bundlePath, isJava8 ? "" : "17"];
    NSArray *files = [fm contentsOfDirectoryAtPath:cacio_libs_path error:nil];
    for(NSString *file in files) {
        if ([file hasSuffix:@".jar"]) {
            cacio_classpath = [NSString stringWithFormat:@"%@:%@/%@", cacio_classpath, cacio_libs_path, file];
        }
    }
    margv[++margc] = cacio_classpath.UTF8String;

    // This compatibility flag is known to break Java 25. For older runtimes,
    // keep the existing jailed-device fallback when extended VA is unavailable.
    if (!isJava25 &&
        (!getenv("JVM_KEEP_UseCompressedClassPointers") ||
         !getEntitlementValue(@"com.apple.developer.kernel.extended-virtual-addressing"))) {
        margv[++margc] = "-XX:-UseCompressedClassPointers";
    }

    id launchArguments = [launchTarget isKindOfClass:NSDictionary.class] ? launchTarget[@"arguments"] : nil;
    id rawManifestJvmArgs = [launchArguments isKindOfClass:NSDictionary.class]
        ? launchArguments[@"jvm_processed"] : nil;
    if ([rawManifestJvmArgs isKindOfClass:NSArray.class]) {
        NSArray *manifestJvmArgs = (NSArray *)rawManifestJvmArgs;
        NSUInteger manifestArgCount = 0;
        for (id argument in manifestJvmArgs) {
            if ([argument isKindOfClass:NSString.class]) ++manifestArgCount;
        }

        const size_t currentArgCount = (size_t)(margc + 1);
        if (currentArgCount > margvCustomLimit ||
            (size_t)manifestArgCount > margvCustomLimit - currentArgCount) {
            UIKit_returnToSplitView();
            showDialog(localize(@"Error", nil),
                       @"This installation contains too many JVM arguments to launch safely. Review its version arguments and remove unnecessary options.");
            return 1;
        }

        for (id argument in manifestJvmArgs) {
            if (![argument isKindOfClass:NSString.class]) continue;
            margv[++margc] = [(NSString *)argument UTF8String];
        }
    } else if (rawManifestJvmArgs != nil) {
        NSLog(@"[JavaLauncher] Ignoring malformed jvm_processed argument list.");
    }

    NSMutableArray<NSString *> *retainedCustomJvmArguments = [NSMutableArray array];
    if (!init_loadCustomJvmFlags(&margc, margv, margvCustomLimit, retainedCustomJvmArguments)) {
        UIKit_returnToSplitView();
        showDialog(localize(@"Error", nil),
                   @"This profile has too many custom JVM arguments to launch safely. Remove unnecessary options in Java Settings and try again.");
        return 1;
    }
    NSLog(@"[Init] Found JLI lib");

    NSString *classpath = usesVersionedLWJGL && versionedLibrariesPath.length > 0
        ? [NSString stringWithFormat:@"%@/*:%@/*", versionedLibrariesPath, librariesPath]
        : [NSString stringWithFormat:@"%@/*", librariesPath];
    if (launchJar) {
        classpath = [classpath stringByAppendingFormat:@":%@", launchTarget];
    }
    margv[++margc] = "-cp";
    margv[++margc] = classpath.UTF8String;
    margv[++margc] = "net.kdt.pojavlaunch.PojavLauncher";

    if (launchJar) {
        margv[++margc] = "-jar";
    } else {
        margv[++margc] = username.UTF8String;
    }

    if ([launchTarget isKindOfClass:NSDictionary.class]) {
        margv[++margc] = [launchTarget[@"id"] UTF8String];
    } else {
        margv[++margc] = [launchTarget UTF8String];
    }
    //margv[++margc] = "ghidra.GhidraRun";

    pJLI_Launch = (JLI_Launch_func *)dlsym(libjli, "JLI_Launch");

    if (NULL == pJLI_Launch) {
        NSLog(@"[Init] JLI_Launch = NULL");
        return -2;
    }

    NSLog(@"[Init] Calling JLI_Launch");

    // Cr4shed known issue: exit after crash dump,
    // reset signal handler so that JVM can catch them
    signal(SIGSEGV, SIG_DFL);
    signal(SIGPIPE, SIG_DFL);
    signal(SIGBUS, SIG_DFL);
    signal(SIGILL, SIG_DFL);
    signal(SIGFPE, SIG_DFL);

    // Free split VC
    tmpRootVC = nil;

    return pJLI_Launch(++margc, margv,
                   0, NULL, // sizeof(const_jargs) / sizeof(char *), const_jargs,
                   0, NULL, // sizeof(const_appclasspath) / sizeof(char *), const_appclasspath,
                   // These values are ignored in Java 17, so keep it anyways
                   "1.8.0-internal",
                   "1.8",

                   "java", "openjdk",
                   /* (const_jargs != NULL) ? JNI_TRUE : */ JNI_FALSE,
                   JNI_TRUE, JNI_FALSE, JNI_TRUE);
}
