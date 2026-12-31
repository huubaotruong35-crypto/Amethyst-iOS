#import <UIKit/UIKit.h>

@interface LauncherModrinthProjectViewController : UIViewController
- (instancetype)initWithProject:(NSDictionary *)project;
@property(nonatomic) BOOL isFavorite;
@property(nonatomic, copy) void (^onFavoriteToggle)(NSDictionary *project);
@property(nonatomic, copy) void (^onChooseVersions)(NSDictionary *project);
@end
