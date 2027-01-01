#import <UIKit/UIKit.h>
#import <QuickLook/QuickLook.h>

@interface LauncherFileManagerViewController : UITableViewController <UIDocumentPickerDelegate, QLPreviewControllerDataSource>
- (instancetype)initWithRootDirectory:(NSString *)rootDirectory currentDirectory:(NSString *)currentDirectory;
@end
