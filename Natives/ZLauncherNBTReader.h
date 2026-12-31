#import <Foundation/Foundation.h>

@interface ZLauncherNBTReader : NSObject
+ (NSDictionary *)readWorldMetadataAtPath:(NSString *)levelDatPath error:(NSError **)error;
@end
