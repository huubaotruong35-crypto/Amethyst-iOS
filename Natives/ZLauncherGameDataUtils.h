#import <Foundation/Foundation.h>

@interface ZLauncherGameDataUtils : NSObject
+ (NSString *)instancesBaseDirectory;
+ (NSString *)gameDataDirectoryForProfile:(NSDictionary *)profile error:(NSError **)error;
+ (NSString *)gameDataDirectoryForProfile:(NSDictionary *)profile
                        versionIdentifier:(NSString *)versionIdentifier
                                    error:(NSError **)error;
+ (NSString *)baseGameVersionIdentifierForVersion:(NSString *)versionIdentifier
                           installationDirectory:(NSString *)installationDirectory;
+ (NSString *)mobileGluesConfigurationDirectoryForProfile:(NSDictionary *)profile error:(NSError **)error;
+ (NSString *)mobileGluesConfigurationDirectoryForProfile:(NSDictionary *)profile
                                        versionIdentifier:(NSString *)versionIdentifier
                                                    error:(NSError **)error;
+ (BOOL)isPath:(NSString *)path insideDirectory:(NSString *)directory;
@end
