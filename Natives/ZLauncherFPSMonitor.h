#import <Foundation/Foundation.h>
#import <stdint.h>

NS_ASSUME_NONNULL_BEGIN

@interface ZLauncherFPSMonitor : NSObject

@property(nonatomic, readonly) NSInteger framesPerSecond;
@property(nonatomic, readonly) BOOL hasSample;
@property(nonatomic, copy, readonly) NSArray<NSNumber *> *frameHistory;
@property(nonatomic, readonly) uint64_t processMemoryBytes;

/// Samples renderer-submitted frames at most once per second.
/// Returns YES when a new sample or availability state was published.
- (BOOL)refreshIfNeededIncludingProcessMemory:(BOOL)includeProcessMemory;

@end

/// Called only after a renderer successfully submits a frame to its presentation path.
FOUNDATION_EXPORT void ZLRecordPresentedFrame(void);

/// Describes whether the active renderer exposes a frame-submission callback.
FOUNDATION_EXPORT void ZLSetFPSCaptureAvailable(BOOL available);

NS_ASSUME_NONNULL_END
