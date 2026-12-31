#import <Foundation/Foundation.h>

@interface ZLauncherNBTReader : NSObject
+ (NSDictionary *)readWorldMetadataAtPath:(NSString *)levelDatPath error:(NSError **)error;
+ (NSArray<NSDictionary *> *)readServerListAtPath:(NSString *)serversDatPath error:(NSError **)error;
+ (BOOL)writeServerList:(NSArray<NSDictionary *> *)servers toPath:(NSString *)outputPath error:(NSError **)error;
@end
