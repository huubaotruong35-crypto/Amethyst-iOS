#import "config.h"
#import "utils.h"
#import "LauncherPreferences.h"
#import "PLPreferences.h"
#import "UIKit+hook.h"
#import "ZLauncherGameDataUtils.h"
#include <stdint.h>
#import <CoreFoundation/CoreFoundation.h>

static PLPreferences* pref;

void loadPreferences(BOOL reset) {
    assert(getenv("AME_HOME"));
    if (reset) {
        [pref reset];
    } else {
        pref = [[PLPreferences alloc] initWithAutomaticMigrator];
    }
}

void toggleIsolatedPref(BOOL forceEnable) {
    if (!pref.instancePath) {
        pref.instancePath = [NSString stringWithFormat:@"%s/launcher_preferences.plist", getenv("GAME_DIR")];
    }
    [pref toggleIsolationForced:forceEnable];
}

id getPrefObject(NSString *key) {
    return [pref getObject:key];
}
BOOL getPrefBool(NSString *key) {
    return [getPrefObject(key) boolValue];
}
float getPrefFloat(NSString *key) {
    return [getPrefObject(key) floatValue];
}
NSInteger getPrefInt(NSString *key) {
    return [getPrefObject(key) intValue];
}

void setPrefObject(NSString *key, id value) {
    [pref setObject:key value:value];
}
void setPrefBool(NSString *key, BOOL value) {
    setPrefObject(key, @(value));
}
void setPrefFloat(NSString *key, float value) {
    setPrefObject(key, @(value));
}
void setPrefInt(NSString *key, NSInteger value) {
    setPrefObject(key, @(value));
}

void resetWarnings() {
    for (int i = 0; i < pref.globalPref[@"warnings"].count; i++) {
        NSString *key = pref.globalPref[@"warnings"].allKeys[i];
        pref.globalPref[@"warnings"][key] = @YES;
    }
}

#pragma mark Safe area

CGRect getSafeArea(CGRect screenBounds) {
    UIEdgeInsets safeArea = UIEdgeInsetsFromString(getPrefObject(@"control.control_safe_area"));
    if (screenBounds.size.width < screenBounds.size.height) {
        safeArea = UIEdgeInsetsMake(safeArea.right, safeArea.top, safeArea.left, safeArea.bottom);
    }
    return UIEdgeInsetsInsetRect(screenBounds, safeArea);
}

void setSafeArea(CGSize screenSize, CGRect frame) {
    UIEdgeInsets safeArea;
    // TODO: make safe area consistent across opposite orientations?
    if (screenSize.width < screenSize.height) {
        safeArea = UIEdgeInsetsMake(
            frame.origin.x,
            screenSize.height - CGRectGetMaxY(frame),
            screenSize.width - CGRectGetMaxX(frame),
            frame.origin.y);
    } else {
        safeArea = UIEdgeInsetsMake(
            frame.origin.y,
            frame.origin.x,
            screenSize.height - CGRectGetMaxY(frame),
            screenSize.width - CGRectGetMaxX(frame));
    }
    setPrefObject(@"control.control_safe_area", NSStringFromUIEdgeInsets(safeArea));
}

UIEdgeInsets getDefaultSafeArea() {
    UIEdgeInsets safeArea = UIApplication.sharedApplication.windows.firstObject.safeAreaInsets;
    CGSize screenSize = UIScreen.mainScreen.bounds.size;
    if (screenSize.width < screenSize.height) {
        safeArea.left = safeArea.top;
        safeArea.right = safeArea.bottom;
    }
    safeArea.top = safeArea.bottom = 0;
    return safeArea;
}

#pragma mark Java runtime


static NSInteger ZLJavaMajorFromKey(id rawKey) {
    NSString *key = nil;
    if ([rawKey isKindOfClass:NSString.class]) {
        key = (NSString *)rawKey;
    } else if ([rawKey isKindOfClass:NSNumber.class]) {
        key = [(NSNumber *)rawKey stringValue];
    } else {
        return 0;
    }
    if (key.length == 0 || [key isEqualToString:@"0"]) return 0;
    NSCharacterSet *nonDigits = NSCharacterSet.decimalDigitCharacterSet.invertedSet;
    if ([key rangeOfCharacterFromSet:nonDigits].location != NSNotFound) return 0;
    NSInteger major = key.integerValue;
    return major > 0 ? major : 0;
}

static NSDictionary<NSString *, NSString *> *ZLJavaReleaseValuesAtPath(NSString *releasePath) {
    NSDictionary *attributes = [NSFileManager.defaultManager attributesOfItemAtPath:releasePath error:nil];
    if (![attributes[NSFileType] isEqualToString:NSFileTypeRegular] ||
        [attributes[NSFileSize] unsignedLongLongValue] == 0) return nil;

    NSString *contents = [NSString stringWithContentsOfFile:releasePath
                                                   encoding:NSUTF8StringEncoding
                                                      error:nil];
    if (contents.length == 0) return nil;

    NSMutableDictionary<NSString *, NSString *> *values = [NSMutableDictionary new];
    for (NSString *line in [contents componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet]) {
        NSRange separator = [line rangeOfString:@"="];
        if (separator.location == NSNotFound || separator.location == 0 ||
            separator.location + 1 >= line.length) continue;
        NSString *key = [line substringToIndex:separator.location];
        NSString *value = [[line substringFromIndex:separator.location + 1]
            stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        if (value.length >= 2 && [value hasPrefix:@"\""] && [value hasSuffix:@"\""]) {
            value = [value substringWithRange:NSMakeRange(1, value.length - 2)];
        }
        if (key.length > 0 && value.length > 0) values[key] = value;
    }
    return values;
}

static BOOL ZLJavaRuntimeHasArm64MachO(NSString *path) {
    NSDictionary *attributes = [NSFileManager.defaultManager attributesOfItemAtPath:path error:nil];
    if (![attributes[NSFileType] isEqualToString:NSFileTypeRegular] ||
        [attributes[NSFileSize] unsignedLongLongValue] < 8) return NO;

    NSFileHandle *handle = [NSFileHandle fileHandleForReadingAtPath:path];
    if (!handle) return NO;
    NSData *header = [handle readDataOfLength:8];
    [handle closeFile];
    if (header.length != 8) return NO;

    const uint8_t *bytes = header.bytes;
    uint32_t cpuType = (uint32_t)bytes[4] |
        ((uint32_t)bytes[5] << 8) |
        ((uint32_t)bytes[6] << 16) |
        ((uint32_t)bytes[7] << 24);
    return bytes[0] == 0xcf && bytes[1] == 0xfa &&
        bytes[2] == 0xed && bytes[3] == 0xfe &&
        cpuType == 0x0100000C;
}

static NSString *ZLJavaRuntimePathForMajor(NSDictionary *runtimePreferences,
                                           NSInteger major,
                                           NSString *ameHome,
                                           BOOL *isExternalRuntime) {
    if (isExternalRuntime) *isExternalRuntime = NO;
    NSString *majorKey = [@(major) stringValue];
    id rawRuntimeName = runtimePreferences[majorKey];
    if (![rawRuntimeName isKindOfClass:NSString.class]) return nil;
    NSString *runtimeName = (NSString *)rawRuntimeName;
    if (runtimeName.length == 0) return nil;

    NSString *runtimeRoot = nil;
    NSString *directoryName = nil;
    if ([runtimeName isEqualToString:@"internal"]) {
        runtimeRoot = [NSBundle.mainBundle.bundlePath stringByAppendingPathComponent:@"java_runtimes"];
        directoryName = [NSString stringWithFormat:@"java-%ld-openjdk", (long)major];
    } else {
        if (runtimeName.isAbsolutePath || [runtimeName containsString:@"/"] ||
            [runtimeName containsString:@"\\"] || [runtimeName isEqualToString:@"."] ||
            [runtimeName isEqualToString:@".."] ||
            [runtimeName rangeOfCharacterFromSet:NSCharacterSet.controlCharacterSet].location != NSNotFound) return nil;
        if (ameHome.length == 0) return nil;
        runtimeRoot = [ameHome stringByAppendingPathComponent:@"java_runtimes"];
        directoryName = runtimeName;
        if (isExternalRuntime) *isExternalRuntime = YES;
    }

    NSString *candidatePath = [[runtimeRoot stringByAppendingPathComponent:directoryName] stringByStandardizingPath];
    if (![ZLauncherGameDataUtils isPath:candidatePath insideDirectory:runtimeRoot] ||
        [candidatePath isEqualToString:runtimeRoot]) return nil;
    NSDictionary *attributes = [NSFileManager.defaultManager attributesOfItemAtPath:candidatePath error:nil];
    if (![attributes[NSFileType] isEqualToString:NSFileTypeDirectory]) return nil;
    return candidatePath;
}

static BOOL ZLJavaRuntimeIsUsableAtPath(NSString *candidatePath,
                                       NSInteger major,
                                       BOOL isExternalRuntime) {
    NSDictionary *release = ZLJavaReleaseValuesAtPath([candidatePath stringByAppendingPathComponent:@"release"]);
    if (![release[@"OS_NAME"] isEqualToString:@"Darwin"] ||
        ![release[@"OS_ARCH"] isEqualToString:@"aarch64"]) return NO;

    NSString *javaVersion = release[@"JAVA_VERSION"];
    NSString *expectedVersionPrefix = major == 8
        ? @"1.8."
        : [NSString stringWithFormat:@"%ld.", (long)major];
    if (javaVersion.length == 0 || ![javaVersion hasPrefix:expectedVersionPrefix]) return NO;

    NSString *jvmPath = [candidatePath stringByAppendingPathComponent:@"lib/server/libjvm.dylib"];
    NSString *awtPath = [candidatePath stringByAppendingPathComponent:@"lib/libawt_xawt.dylib"];
    NSString *jliRelativePath = major == 8 ? @"lib/jli/libjli.dylib" : @"lib/libjli.dylib";
    NSString *jliPath = [candidatePath stringByAppendingPathComponent:jliRelativePath];
    if (!ZLJavaRuntimeHasArm64MachO(jvmPath) || !ZLJavaRuntimeHasArm64MachO(jliPath)) return NO;

    if (!ZLJavaRuntimeHasArm64MachO(awtPath)) {
        NSString *bundledAwt = [NSBundle.mainBundle.bundlePath stringByAppendingPathComponent:
            @"Frameworks/libawt_xawt.dylib"];
        if (!isExternalRuntime || !ZLJavaRuntimeHasArm64MachO(bundledAwt)) return NO;
    }
    return YES;
}

static NSString *ZLRuntimeHomePath(void) {
    const char *rawHome = getenv("AME_HOME");
    if (rawHome == NULL || rawHome[0] == '\0') return nil;
    return [NSString stringWithUTF8String:rawHome];
}

BOOL ZLJavaRuntimeIsUsableForMajor(NSString *runtimeName, NSInteger major) {
    if (![runtimeName isKindOfClass:NSString.class] || runtimeName.length == 0 || major <= 0) return NO;

    NSDictionary *runtimePreferences = @{[@(major) stringValue]: runtimeName};
    BOOL isExternalRuntime = NO;
    NSString *candidatePath = ZLJavaRuntimePathForMajor(runtimePreferences, major,
                                                         ZLRuntimeHomePath(), &isExternalRuntime);
    return candidatePath.length > 0 &&
        ZLJavaRuntimeIsUsableAtPath(candidatePath, major, isExternalRuntime);
}

NSString* getSelectedJavaHome(NSString* defaultJRETag, int minVersion) {
    if (minVersion <= 0) return nil;
    id rawPreferences = getPrefObject(@"java.java_homes");
    NSDictionary<NSString *, id> *preferences = [rawPreferences isKindOfClass:NSDictionary.class]
        ? rawPreferences : @{};
    NSDictionary *defaultSelections = [preferences[@"0"] isKindOfClass:NSDictionary.class]
        ? preferences[@"0"] : @{};
    id rawPreferredMajor = defaultJRETag.length > 0 ? defaultSelections[defaultJRETag] : nil;
    NSInteger preferredMajor = ZLJavaMajorFromKey(rawPreferredMajor);
    NSString *ameHome = ZLRuntimeHomePath();

    NSMutableArray<NSNumber *> *fallbackMajors = [NSMutableArray new];
    for (id key in preferences.allKeys) {
        NSInteger major = ZLJavaMajorFromKey(key);
        if (major >= minVersion && major != preferredMajor) {
            [fallbackMajors addObject:@(major)];
        }
    }
    [fallbackMajors sortUsingSelector:@selector(compare:)];

    NSMutableArray<NSNumber *> *orderedMajors = [NSMutableArray new];
    if (preferredMajor >= minVersion) [orderedMajors addObject:@(preferredMajor)];
    [orderedMajors addObjectsFromArray:fallbackMajors];

    for (NSNumber *majorNumber in orderedMajors) {
        NSInteger major = majorNumber.integerValue;
        BOOL isExternalRuntime = NO;
        NSString *candidatePath = ZLJavaRuntimePathForMajor(preferences, major, ameHome, &isExternalRuntime);
        if (candidatePath.length == 0 ||
            !ZLJavaRuntimeIsUsableAtPath(candidatePath, major, isExternalRuntime)) {
            NSLog(@"[JavaRuntime] Skipping incomplete or incompatible Java %ld runtime.", (long)major);
            continue;
        }
        if (major != preferredMajor) {
            NSLog(@"[JavaRuntime] Falling back to Java %ld because the preferred runtime is unavailable or incompatible.",
                  (long)major);
        }
        return candidatePath;
    }

    NSLog(@"[JavaRuntime] No valid Darwin arm64 Java runtime >= %d is installed.", minVersion);
    return nil;
}

#pragma mark Renderer
static BOOL ZLRendererIsSelectableOnIOS(NSString *rendererKey) {
    if ([rendererKey isEqualToString:@"auto"]) return YES;

    // The current iOS bundle contains an OSMesa binary labelled as the old
    // Zink option, but there is no validated iOS Zink/MoltenVK runtime path.
    // Keep legacy profile values readable, but do not advertise this as a
    // working renderer until it passes device-side Vulkan conformance tests.
    if ([rendererKey isEqualToString:@ RENDERER_NAME_VK_ZINK]) return NO;

    NSString *frameworks = [NSBundle.mainBundle.bundlePath stringByAppendingPathComponent:@"Frameworks"];
    NSString *libraryPath = [frameworks stringByAppendingPathComponent:rendererKey];
    BOOL isDirectory = NO;
    return [NSFileManager.defaultManager fileExistsAtPath:libraryPath isDirectory:&isDirectory] && !isDirectory;
}

NSArray* getRendererKeys(BOOL containsDefault) {
    NSArray<NSString *> *allKeys = @[
        @"auto",
        @ RENDERER_NAME_GL4ES,
        @ RENDERER_NAME_MTL_ANGLE,
        @ RENDERER_NAME_MOBILEGLUES,
        @ RENDERER_NAME_VK_ZINK
    ];
    NSMutableArray *array = [NSMutableArray array];
    for (NSString *key in allKeys) {
        if (ZLRendererIsSelectableOnIOS(key)) [array addObject:key];
    }

    if (containsDefault) [array insertObject:@"(default)" atIndex:0];
    return array;
}

NSArray* getRendererNames(BOOL containsDefault) {
    NSArray<NSString *> *allKeys = @[
        @"auto",
        @ RENDERER_NAME_GL4ES,
        @ RENDERER_NAME_MTL_ANGLE,
        @ RENDERER_NAME_MOBILEGLUES,
        @ RENDERER_NAME_VK_ZINK
    ];
    NSArray<NSString *> *allNames = @[
        localize(@"preference.title.renderer.debug.auto", nil),
        localize(@"preference.title.renderer.debug.gl4es", nil),
        localize(@"preference.title.renderer.debug.angle", nil),
        localize(@"preference.title.renderer.debug.mg", nil),
        [localize(@"preference.title.renderer.debug.zink", nil) stringByAppendingString:@" (not validated on iOS)"]
    ];
    NSMutableArray *array = [NSMutableArray array];
    for (NSUInteger index = 0; index < allKeys.count; index++) {
        if (ZLRendererIsSelectableOnIOS(allKeys[index])) [array addObject:allNames[index]];
    }

    if (containsDefault) [array insertObject:@"(default)" atIndex:0];
    return array;
}
