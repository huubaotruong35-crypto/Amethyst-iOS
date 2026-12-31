#import <UIKit/UIKit.h>

@interface LauncherLogViewerViewController : UIViewController <UISearchResultsUpdating>

- (instancetype)initWithFilePath:(NSString *)filePath
                         gameRoot:(NSString *)gameRoot
                    isCrashReport:(BOOL)isCrashReport;

@end
