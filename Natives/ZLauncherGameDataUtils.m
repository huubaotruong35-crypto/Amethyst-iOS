#import "ZLauncherGameDataUtils.h"
#import "LauncherPreferences.h"
#include <string.h>

@implementation ZLauncherGameDataUtils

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
    NSString *gameDirectory = [self gameDataDirectoryForProfile:profile error:error];
    if (gameDirectory.length == 0) return nil;

    NSString *rawIdentifier = [versionIdentifier isKindOfClass:NSString.class] && versionIdentifier.length > 0
        ? versionIdentifier : @"latest-release";
    NSMutableCharacterSet *allowed = [NSMutableCharacterSet alphanumericCharacterSet];
    [allowed addCharactersInString:@"._-"];
    NSArray<NSString *> *parts = [rawIdentifier componentsSeparatedByCharactersInSet:[allowed invertedSet]];
    NSString *safeIdentifier = [[parts filteredArrayUsingPredicate:
        [NSPredicate predicateWithBlock:^BOOL(NSString *part, NSDictionary *bindings) {
            return part.length > 0;
        }]] componentsJoinedByString:@"_"];
    if (safeIdentifier.length == 0 || [safeIdentifier isEqualToString:@"."] ||
        [safeIdentifier isEqualToString:@".."]) {
        safeIdentifier = @"unknown-version";
    }
    if (safeIdentifier.length > 80) safeIdentifier = [safeIdentifier substringToIndex:80];

    NSString *configurationRoot = [gameDirectory stringByAppendingPathComponent:@".zlauncher/renderer/mobileglues"];
    NSString *configurationDirectory = [[configurationRoot stringByAppendingPathComponent:safeIdentifier]
        stringByStandardizingPath];
    if (![self isPath:configurationDirectory insideDirectory:gameDirectory]) {
        if (error) *error = [NSError errorWithDomain:@"ZLauncherGameData" code:4
            userInfo:@{NSLocalizedDescriptionKey:@"The renderer configuration path escapes the selected installation."}];
        return nil;
    }
    return configurationDirectory;
}

@end
