#import <UIKit/UIKit.h>

FOUNDATION_EXPORT NSString * const ZLauncherThemeDidChangeNotification;

UIColor *ZLThemePrimaryColor(void);
UIColor *ZLThemePrimaryContainerColor(void);
UIColor *ZLThemeAccentColor(void);
UIColor *ZLThemeBackgroundColor(void);
UIColor *ZLThemeSurfaceColor(void);
UIColor *ZLThemeSurfaceVariantColor(void);
UIColor *ZLThemeTextColor(void);
UIColor *ZLThemeSecondaryTextColor(void);
UIColor *ZLThemeOutlineColor(void);
UIColor *ZLThemeShadowColor(void);
UIUserInterfaceStyle ZLThemeUserInterfaceStyle(void);

void ZLApplyThemeToNavigationController(UINavigationController *navigationController);
void ZLApplyThemeToViewController(UIViewController *viewController);
void ZLApplyThemeToWindow(UIWindow *window);
void ZLNotifyThemeChanged(void);
