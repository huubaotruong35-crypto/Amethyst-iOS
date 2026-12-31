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
    NSString *gameDirectory = [self gameDataDirectoryForProfile:profile error:error];
    if (gameDirectory.length == 0) return nil;

    NSString *configurationDirectory = [[gameDirectory stringByAppendingPathComponent:@".zlauncher/renderer/mobileglues"]
        stringByStandardizingPath];
    if (![self isPath:configurationDirectory insideDirectory:gameDirectory]) {
        if (error) *error = [NSError errorWithDomain:@"ZLauncherGameData" code:4
            userInfo:@{NSLocalizedDescriptionKey:@"The renderer configuration path escapes the selected installation."}];
        return nil;
    }
    return configurationDirectory;
}

@end
