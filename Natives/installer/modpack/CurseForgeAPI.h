#import <Foundation/Foundation.h>
#import "ModpackAPI.h"

@interface CurseForgeAPI : ModpackAPI

+ (BOOL)hasAPIKey;
+ (NSString *)storedAPIKey;
+ (BOOL)saveAPIKey:(NSString *)apiKey error:(NSError **)error;
+ (void)removeAPIKey;

@end
