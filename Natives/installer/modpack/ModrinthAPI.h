#import <Foundation/Foundation.h>
#import "ModpackAPI.h"

@interface ModrinthAPI : ModpackAPI
- (NSArray<NSDictionary *> *)loadCategoriesForProjectType:(NSString *)projectType;
@end
