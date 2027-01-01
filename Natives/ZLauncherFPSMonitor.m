#import "ZLauncherFPSMonitor.h"

#import <QuartzCore/QuartzCore.h>
#import <mach/mach.h>
#import <math.h>
#import <stdatomic.h>

static atomic_uint_fast64_t gZLPresentedFrameCount = ATOMIC_VAR_INIT(0);
static atomic_bool gZLFPSCaptureAvailable = ATOMIC_VAR_INIT(false);
static const NSUInteger ZLFPSHistoryLimit = 15;
static const NSTimeInterval ZLFPSSampleInterval = 1.0;

void ZLRecordPresentedFrame(void) {
    atomic_fetch_add_explicit(&gZLPresentedFrameCount, 1, memory_order_relaxed);
}

void ZLSetFPSCaptureAvailable(BOOL available) {
    atomic_store_explicit(&gZLFPSCaptureAvailable, available, memory_order_release);
}

@interface ZLauncherFPSMonitor ()
@property(nonatomic, readwrite) NSInteger framesPerSecond;
@property(nonatomic, readwrite) BOOL hasSample;
@property(nonatomic, copy, readwrite) NSArray<NSNumber *> *frameHistory;
@property(nonatomic, readwrite) uint64_t processMemoryBytes;
@property(nonatomic) CFTimeInterval lastSampleTime;
@property(nonatomic) uint64_t lastTotalFrameCount;
@end

@implementation ZLauncherFPSMonitor

- (instancetype)init {
    self = [super init];
    if (self) {
        _framesPerSecond = -1;
        _frameHistory = @[];
        _lastSampleTime = CACurrentMediaTime();
        _lastTotalFrameCount = atomic_load_explicit(&gZLPresentedFrameCount, memory_order_acquire);
    }
    return self;
}

- (BOOL)refreshIfNeededIncludingProcessMemory:(BOOL)includeProcessMemory {
    CFTimeInterval now = CACurrentMediaTime();
    CFTimeInterval elapsed = now - self.lastSampleTime;
    if (elapsed < ZLFPSSampleInterval) return NO;

    self.lastSampleTime = now;
    BOOL captureAvailable = atomic_load_explicit(&gZLFPSCaptureAvailable, memory_order_acquire);
    uint64_t totalFrames = atomic_load_explicit(&gZLPresentedFrameCount, memory_order_acquire);
    uint64_t newFrames = totalFrames - self.lastTotalFrameCount;
    self.lastTotalFrameCount = totalFrames;

    if (!captureAvailable || (totalFrames == 0 && !self.hasSample)) {
        self.framesPerSecond = -1;
        self.hasSample = NO;
        self.frameHistory = @[];
    } else {
        self.framesPerSecond = (NSInteger)llround((double)newFrames / MAX(elapsed, 0.001));
        self.hasSample = YES;

        NSMutableArray<NSNumber *> *history = [self.frameHistory mutableCopy] ?: [NSMutableArray new];
        [history addObject:@(self.framesPerSecond)];
        if (history.count > ZLFPSHistoryLimit) {
            [history removeObjectsInRange:NSMakeRange(0, history.count - ZLFPSHistoryLimit)];
        }
        self.frameHistory = history.copy;
    }

    if (includeProcessMemory) {
        mach_task_basic_info_data_t info = {0};
        mach_msg_type_number_t count = MACH_TASK_BASIC_INFO_COUNT;
        kern_return_t result = task_info(mach_task_self(),
                                         MACH_TASK_BASIC_INFO,
                                         (task_info_t)&info,
                                         &count);
        self.processMemoryBytes = result == KERN_SUCCESS ? (uint64_t)info.resident_size : 0;
    }

    return YES;
}

@end
