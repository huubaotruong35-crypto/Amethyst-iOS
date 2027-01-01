#import <Foundation/Foundation.h>
#import "ModpackAPI.h"

@interface CurseForgeAPI : ModpackAPI

+ (BOOL)hasAPIKey;
+ (NSString *)storedAPIKey;
+ (BOOL)saveAPIKey:(NSString *)apiKey error:(NSError **)error;
+ (void)removeAPIKey;
- (NSString *)downloadURLForModID:(NSNumber *)modID fileID:(NSNumber *)fileID;
- (NSDictionary *)loadCompatibleFileForModID:(NSNumber *)modID preferredFileID:(NSNumber *)preferredFileID gameVersion:(NSString *)gameVersion loader:(NSString *)loader;

@end
