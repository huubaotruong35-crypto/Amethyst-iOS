#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#include <stdint.h>

NS_ASSUME_NONNULL_BEGIN

BOOL ZLSDL3Prepare(NSString *libraryPath, NSError **error);
BOOL ZLSDL3IsActive(void);
BOOL ZLSDL3HasFPSCapture(void);
BOOL ZLSDL3IsGrabbing(void);

BOOL ZLSDL3PushKey(int glfwKey, int action, int mods);
BOOL ZLSDL3PushCharCodeUnit(uint16_t codeUnit);
BOOL ZLSDL3PushMouseButton(int glfwButton, int action);
BOOL ZLSDL3PushMouseMotion(double cursorX, double cursorY, double deltaX, double deltaY);
BOOL ZLSDL3PushScroll(double xOffset, double yOffset);
void ZLSDL3SetFramebufferSize(int width, int height);

BOOL ZLSDL3AdoptUIKitWindowIntoView(UIView *hostView);

NS_ASSUME_NONNULL_END
