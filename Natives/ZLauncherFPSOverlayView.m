#import "ZLauncherFPSOverlayView.h"

#import <QuartzCore/QuartzCore.h>

@interface ZLFPSMiniChartView : UIView
@property(nonatomic, strong) CAShapeLayer *lineLayer;
@property(nonatomic, copy) NSArray<NSNumber *> *history;
@end

@implementation ZLFPSMiniChartView

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.opaque = NO;
        self.userInteractionEnabled = NO;
        _history = @[];
        _lineLayer = [CAShapeLayer layer];
        _lineLayer.fillColor = UIColor.clearColor.CGColor;
        _lineLayer.strokeColor = [UIColor colorWithWhite:1.0 alpha:0.95].CGColor;
        _lineLayer.lineWidth = 1.6;
        _lineLayer.lineCap = kCALineCapRound;
        _lineLayer.lineJoin = kCALineJoinRound;
        [self.layer addSublayer:_lineLayer];
    }
    return self;
}

- (void)setHistory:(NSArray<NSNumber *> *)history {
    _history = [history isKindOfClass:NSArray.class] ? history.copy : @[];
    [self setNeedsLayout];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    self.lineLayer.frame = self.bounds;

    if (self.history.count < 2 || CGRectGetWidth(self.bounds) <= 2.0 || CGRectGetHeight(self.bounds) <= 2.0) {
        self.lineLayer.path = nil;
        return;
    }

    NSInteger minimum = NSIntegerMax;
    NSInteger maximum = NSIntegerMin;
    for (NSNumber *value in self.history) {
        minimum = MIN(minimum, value.integerValue);
        maximum = MAX(maximum, value.integerValue);
    }
    CGFloat range = MAX(1.0, (CGFloat)(maximum - minimum));
    CGFloat width = CGRectGetWidth(self.bounds);
    CGFloat height = CGRectGetHeight(self.bounds);
    UIBezierPath *path = [UIBezierPath bezierPath];

    [self.history enumerateObjectsUsingBlock:^(NSNumber *value, NSUInteger index, BOOL *stop) {
        CGFloat x = self.history.count == 1 ? width * 0.5
            : 1.0 + (width - 2.0) * ((CGFloat)index / (CGFloat)(self.history.count - 1));
        CGFloat normalized = (value.integerValue - minimum) / range;
        CGFloat y = height - 1.5 - normalized * (height - 3.0);
        CGPoint point = CGPointMake(x, y);
        if (index == 0) [path moveToPoint:point];
        else [path addLineToPoint:point];
    }];
    self.lineLayer.path = path.CGPath;
}

@end

@interface ZLauncherFPSOverlayView ()
@property(nonatomic, strong) UILabel *fpsLabel;
@property(nonatomic, strong) UILabel *memoryLabel;
@property(nonatomic, strong) ZLFPSMiniChartView *chartView;
@end

@implementation ZLauncherFPSOverlayView

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.userInteractionEnabled = NO;
        self.isAccessibilityElement = YES;
        self.layer.cornerRadius = 10.0;
        self.layer.cornerCurve = kCACornerCurveContinuous;
        self.layer.borderWidth = 1.0;
        self.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.16].CGColor;
        self.backgroundColor = [UIColor colorWithWhite:0.04 alpha:0.78];

        _fpsLabel = [UILabel new];
        _fpsLabel.translatesAutoresizingMaskIntoConstraints = NO;
        _fpsLabel.font = [UIFont monospacedDigitSystemFontOfSize:12.0 weight:UIFontWeightSemibold];
        _fpsLabel.textColor = UIColor.whiteColor;
        _fpsLabel.text = @"FPS --";
        _fpsLabel.textAlignment = NSTextAlignmentCenter;
        [_fpsLabel setContentCompressionResistancePriority:UILayoutPriorityRequired
                                                    forAxis:UILayoutConstraintAxisHorizontal];

        _chartView = [ZLFPSMiniChartView new];
        _chartView.translatesAutoresizingMaskIntoConstraints = NO;
        _chartView.hidden = YES;

        _memoryLabel = [UILabel new];
        _memoryLabel.translatesAutoresizingMaskIntoConstraints = NO;
        _memoryLabel.font = [UIFont monospacedDigitSystemFontOfSize:10.0 weight:UIFontWeightMedium];
        _memoryLabel.textColor = [UIColor colorWithWhite:1.0 alpha:0.88];
        _memoryLabel.text = @"RAM --";
        _memoryLabel.hidden = YES;

        UIStackView *row = [[UIStackView alloc] initWithArrangedSubviews:@[_fpsLabel, _chartView, _memoryLabel]];
        row.translatesAutoresizingMaskIntoConstraints = NO;
        row.axis = UILayoutConstraintAxisHorizontal;
        row.alignment = UIStackViewAlignmentCenter;
        row.spacing = 7.0;
        [self addSubview:row];

        NSLayoutConstraint *chartWidthConstraint = [_chartView.widthAnchor constraintEqualToConstant:56.0];
        NSLayoutConstraint *chartHeightConstraint = [_chartView.heightAnchor constraintEqualToConstant:18.0];
        chartWidthConstraint.priority = UILayoutPriorityDefaultHigh;
        chartHeightConstraint.priority = UILayoutPriorityDefaultHigh;
        [NSLayoutConstraint activateConstraints:@[
            [row.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:9.0],
            [row.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-9.0],
            [row.topAnchor constraintEqualToAnchor:self.topAnchor constant:5.0],
            [row.bottomAnchor constraintEqualToAnchor:self.bottomAnchor constant:-5.0],
            chartWidthConstraint,
            chartHeightConstraint
        ]];
    }
    return self;
}

- (void)updateWithFPS:(NSInteger)fps
              history:(NSArray<NSNumber *> *)history
   processMemoryBytes:(uint64_t)processMemoryBytes
           showMemory:(BOOL)showMemory
                 mode:(ZLauncherFPSOverlayMode)mode
              opacity:(CGFloat)opacity {
    self.fpsLabel.text = fps >= 0
        ? [NSString stringWithFormat:@"FPS %ld", (long)fps]
        : @"FPS --";

    self.chartView.hidden = mode != ZLauncherFPSOverlayModeChart || history.count < 2;
    self.chartView.history = history ?: @[];
    self.memoryLabel.hidden = !showMemory;
    if (showMemory) {
        NSString *memory = processMemoryBytes > 0
            ? [NSByteCountFormatter stringFromByteCount:(long long)processMemoryBytes
                                             countStyle:NSByteCountFormatterCountStyleMemory]
            : @"--";
        self.memoryLabel.text = [NSString stringWithFormat:@"RAM %@", memory];
    }

    self.alpha = MIN(1.0, MAX(0.35, opacity));
    self.accessibilityLabel = showMemory
        ? [NSString stringWithFormat:@"%@, process memory %@", self.fpsLabel.text, self.memoryLabel.text]
        : self.fpsLabel.text;
    [self setNeedsLayout];
}

@end
