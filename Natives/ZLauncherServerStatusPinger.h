#import <Foundation/Foundation.h>

@interface ZLauncherServerStatusPinger : NSObject
+ (NSString *)normalizedAddress:(NSString *)address error:(NSError **)error;
+ (NSDictionary *)pingAddress:(NSString *)address error:(NSError **)error;
@end
