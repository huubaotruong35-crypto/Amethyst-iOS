#import <UIKit/UIKit.h>

@interface LauncherTextEditorViewController : UIViewController <UITextViewDelegate>
- (instancetype)initWithFilePath:(NSString *)filePath rootDirectory:(NSString *)rootDirectory;
@end
