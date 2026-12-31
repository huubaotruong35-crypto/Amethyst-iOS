#import <Foundation/Foundation.h>

@interface ZLauncherNBTReader : NSObject
+ (NSDictionary *)readWorldMetadataAtPath:(NSString *)levelDatPath error:(NSError **)error;
+ (NSArray<NSDictionary *> *)readServerListAtPath:(NSString *)serversDatPath error:(NSError **)error;
@end
