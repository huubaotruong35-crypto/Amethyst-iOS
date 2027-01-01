#import <UIKit/UIKit.h>
#import <stdint.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, ZLauncherFPSOverlayMode) {
    ZLauncherFPSOverlayModeNumber = 0,
    ZLauncherFPSOverlayModeChart = 1
};

@interface ZLauncherFPSOverlayView : UIView

- (void)updateWithFPS:(NSInteger)fps
              history:(NSArray<NSNumber *> *)history
   processMemoryBytes:(uint64_t)processMemoryBytes
           showMemory:(BOOL)showMemory
                 mode:(ZLauncherFPSOverlayMode)mode
              opacity:(CGFloat)opacity;

@end

NS_ASSUME_NONNULL_END
