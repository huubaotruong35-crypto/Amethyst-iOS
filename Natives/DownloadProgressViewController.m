#import <objc/runtime.h>
#import "DownloadProgressViewController.h"
#import "ZLauncherTheme.h"

static void *CellProgressObserverContext = &CellProgressObserverContext;
static void *TotalProgressObserverContext = &TotalProgressObserverContext;

@interface ZLDownloadProgressRingView : UIView
- (void)setFractionCompleted:(double)fraction finished:(BOOL)finished;
@end

@implementation ZLDownloadProgressRingView {
    CAShapeLayer *_trackLayer;
    CAShapeLayer *_progressLayer;
    double _fractionCompleted;
    BOOL _finished;
}

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (!self) return nil;
    self.backgroundColor = UIColor.clearColor;
    _trackLayer = [CAShapeLayer layer];
    _trackLayer.fillColor = UIColor.clearColor.CGColor;
    _trackLayer.strokeColor = [ZLThemeOutlineColor() colorWithAlphaComponent:0.45].CGColor;
    _trackLayer.lineWidth = 3.0;
    _trackLayer.lineCap = kCALineCapRound;
    [self.layer addSublayer:_trackLayer];

    _progressLayer = [CAShapeLayer layer];
    _progressLayer.fillColor = UIColor.clearColor.CGColor;
    _progressLayer.strokeColor = ZLThemePrimaryColor().CGColor;
    _progressLayer.lineWidth = 3.0;
    _progressLayer.lineCap = kCALineCapRound;
    _progressLayer.strokeEnd = 0.0;
    [self.layer addSublayer:_progressLayer];
    self.isAccessibilityElement = YES;
    return self;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGRect ringRect = CGRectInset(self.bounds, 4.0, 4.0);
    UIBezierPath *path = [UIBezierPath bezierPathWithArcCenter:CGPointMake(CGRectGetMidX(self.bounds), CGRectGetMidY(self.bounds))
                                                        radius:MIN(CGRectGetWidth(ringRect), CGRectGetHeight(ringRect)) * 0.5
                                                    startAngle:(CGFloat)(-M_PI_2)
                                                      endAngle:(CGFloat)(M_PI * 1.5)
                                                     clockwise:YES];
    _trackLayer.frame = self.bounds;
    _trackLayer.path = path.CGPath;
    _progressLayer.frame = self.bounds;
    _progressLayer.path = path.CGPath;
}

- (void)setFractionCompleted:(double)fraction finished:(BOOL)finished {
    _fractionCompleted = MIN(1.0, MAX(0.0, fraction));
    _finished = finished;
    _progressLayer.strokeEnd = _fractionCompleted;
    _progressLayer.strokeColor = (finished ? UIColor.systemGreenColor : ZLThemePrimaryColor()).CGColor;
    self.accessibilityLabel = finished
        ? @"Download complete"
        : [NSString stringWithFormat:@"Download %.0f percent complete", _fractionCompleted * 100.0];
}

@end

@interface DownloadProgressViewController ()
@property NSInteger fileListCount;
@property(nonatomic, assign) BOOL observingTotalProgress;
@property(nonatomic, strong) NSMutableSet<NSProgress *> *observedCellProgresses;
@property(nonatomic, strong) UIView *progressHeader;
@property(nonatomic, strong) UILabel *totalHeadlineLabel;
@property(nonatomic, strong) UILabel *totalSubtitleLabel;
@property(nonatomic, strong) UILabel *percentLabel;
@property(nonatomic, strong) UIProgressView *totalProgressView;
@end

@implementation DownloadProgressViewController

- (instancetype)initWithTask:(MinecraftResourceDownloadTask *)task {
    self = [super initWithStyle:UITableViewStyleInsetGrouped];
    if (self) {
        self.task = task;
        self.observedCellProgresses = [NSMutableSet new];
    }
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    ZLApplyThemeToViewController(self);
    self.view.backgroundColor = ZLThemeBackgroundColor();
    self.tableView.backgroundColor = ZLThemeBackgroundColor();
    self.tableView.separatorStyle = UITableViewCellSeparatorStyleNone;
    self.tableView.rowHeight = 68.0;
    self.tableView.estimatedRowHeight = 72.0;
    self.tableView.keyboardDismissMode = UIScrollViewKeyboardDismissModeInteractive;
    self.tableView.allowsSelection = NO;

    self.title = @"Installing";
    self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Cancel"
                                                                             style:UIBarButtonItemStylePlain
                                                                            target:self
                                                                            action:@selector(actionCancel)];
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemClose
                                                                                           target:self
                                                                                           action:@selector(actionClose)];
    [self buildProgressHeader];
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    if (self.progressHeader && fabs(self.progressHeader.frame.size.width - self.tableView.bounds.size.width) > 0.5) {
        CGRect frame = self.progressHeader.frame;
        frame.size.width = self.tableView.bounds.size.width;
        self.progressHeader.frame = frame;
        self.tableView.tableHeaderView = self.progressHeader;
    }
}

- (void)buildProgressHeader {
    UIView *header = [[UIView alloc] initWithFrame:CGRectMake(0.0, 0.0, self.tableView.bounds.size.width, 112.0)];
    header.backgroundColor = ZLThemeBackgroundColor();

    self.totalHeadlineLabel = [UILabel new];
    self.totalHeadlineLabel.translatesAutoresizingMaskIntoConstraints = NO;
    self.totalHeadlineLabel.font = [UIFont systemFontOfSize:15.0 weight:UIFontWeightBold];
    self.totalHeadlineLabel.textColor = ZLThemeTextColor();
    self.totalHeadlineLabel.text = @"Preparing your installation";

    self.percentLabel = [UILabel new];
    self.percentLabel.translatesAutoresizingMaskIntoConstraints = NO;
    self.percentLabel.font = [UIFont monospacedDigitSystemFontOfSize:13.0 weight:UIFontWeightBold];
    self.percentLabel.textColor = ZLThemePrimaryColor();
    self.percentLabel.textAlignment = NSTextAlignmentRight;
    self.percentLabel.text = @"0%";

    UIStackView *topRow = [[UIStackView alloc] initWithArrangedSubviews:@[self.totalHeadlineLabel, self.percentLabel]];
    topRow.translatesAutoresizingMaskIntoConstraints = NO;
    topRow.axis = UILayoutConstraintAxisHorizontal;
    topRow.alignment = UIStackViewAlignmentCenter;
    topRow.distribution = UIStackViewDistributionFill;

    self.totalSubtitleLabel = [UILabel new];
    self.totalSubtitleLabel.translatesAutoresizingMaskIntoConstraints = NO;
    self.totalSubtitleLabel.font = [UIFont systemFontOfSize:12.0 weight:UIFontWeightRegular];
    self.totalSubtitleLabel.textColor = ZLThemeSecondaryTextColor();
    self.totalSubtitleLabel.text = @"Fetching required files…";
    self.totalSubtitleLabel.numberOfLines = 1;
    self.totalSubtitleLabel.lineBreakMode = NSLineBreakByTruncatingTail;

    self.totalProgressView = [[UIProgressView alloc] initWithProgressViewStyle:UIProgressViewStyleDefault];
    self.totalProgressView.translatesAutoresizingMaskIntoConstraints = NO;
    self.totalProgressView.progressTintColor = ZLThemePrimaryColor();
    self.totalProgressView.trackTintColor = [ZLThemeOutlineColor() colorWithAlphaComponent:0.35];
    self.totalProgressView.progress = 0.0;

    UIStackView *content = [[UIStackView alloc] initWithArrangedSubviews:@[topRow, self.totalSubtitleLabel, self.totalProgressView]];
    content.translatesAutoresizingMaskIntoConstraints = NO;
    content.axis = UILayoutConstraintAxisVertical;
    content.spacing = 8.0;
    [header addSubview:content];

    [NSLayoutConstraint activateConstraints:@[
        [content.leadingAnchor constraintEqualToAnchor:header.leadingAnchor constant:15.0],
        [content.trailingAnchor constraintEqualToAnchor:header.trailingAnchor constant:-15.0],
        [content.topAnchor constraintEqualToAnchor:header.topAnchor constant:12.0],
        [content.bottomAnchor constraintEqualToAnchor:header.bottomAnchor constant:-12.0],
        [self.totalProgressView.heightAnchor constraintEqualToConstant:4.0],
        [self.percentLabel.widthAnchor constraintGreaterThanOrEqualToConstant:46.0]
    ]];

    self.progressHeader = header;
    self.tableView.tableHeaderView = header;
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    if (!self.observingTotalProgress && self.task.textProgress != nil) {
        [self.task.textProgress addObserver:self
                                 forKeyPath:@"fractionCompleted"
                                    options:NSKeyValueObservingOptionInitial
                                    context:TotalProgressObserverContext];
        self.observingTotalProgress = YES;
    }
    [self.tableView reloadData];
}

- (void)removeObserverForFileProgress:(NSProgress *)progress {
    if (!progress) return;
    objc_setAssociatedObject(progress, @"cell", nil, OBJC_ASSOCIATION_ASSIGN);
    @try {
        [progress removeObserver:self forKeyPath:@"fractionCompleted" context:CellProgressObserverContext];
    } @catch (NSException *exception) {
        NSLog(@"[ZLauncher] File progress observer cleanup: %@", exception.reason);
    }
    [self.observedCellProgresses removeObject:progress];
}

- (void)viewDidDisappear:(BOOL)animated {
    [super viewDidDisappear:animated];
    if (self.observingTotalProgress && self.task.textProgress != nil) {
        @try {
            [self.task.textProgress removeObserver:self forKeyPath:@"fractionCompleted" context:TotalProgressObserverContext];
        } @catch (NSException *exception) {
            NSLog(@"[ZLauncher] Download progress observer cleanup: %@", exception.reason);
        }
        self.observingTotalProgress = NO;
    }

    for (NSProgress *progress in self.observedCellProgresses.allObjects) {
        UITableViewCell *cell = objc_getAssociatedObject(progress, @"cell");
        if (cell && objc_getAssociatedObject(cell, @"progress") == progress) {
            objc_setAssociatedObject(cell, @"progress", nil, OBJC_ASSOCIATION_ASSIGN);
        }
        [self removeObserverForFileProgress:progress];
    }
    [self.observedCellProgresses removeAllObjects];
}

- (void)actionCancel {
    if (!self.task || self.task.progress.finished || self.task.progress.cancelled) return;
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Cancel downloads?"
                                                                   message:@"This stops the remaining files and removes their temporary downloads. Files already installed stay in place, so this installation may need to be run again."
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"Keep downloading" style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:@"Stop downloads" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action) {
        [self.task cancelDownloads];
        [self.navigationController dismissViewControllerAnimated:YES completion:nil];
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)actionClose {
    [self.navigationController dismissViewControllerAnimated:YES completion:nil];
}

- (void)observeValueForKeyPath:(NSString *)keyPath ofObject:(id)object change:(NSDictionary *)change context:(void *)context {
    NSProgress *progress = object;
    if (context == CellProgressObserverContext) {
        UITableViewCell *cell = objc_getAssociatedObject(progress, @"cell");
        if (!cell) return;
        dispatch_async(dispatch_get_main_queue(), ^{
            if (objc_getAssociatedObject(cell, @"progress") != progress) return;
            cell.detailTextLabel.text = progress.localizedAdditionalDescription ?: @"";
            ZLDownloadProgressRingView *progressView = (ZLDownloadProgressRingView *)cell.accessoryView;
            [progressView setFractionCompleted:progress.fractionCompleted finished:progress.finished];
        });
    } else if (context == TotalProgressObserverContext) {
        dispatch_async(dispatch_get_main_queue(), ^{
            self.title = progress.localizedDescription.length > 0 ? progress.localizedDescription : @"Installing";
            self.totalHeadlineLabel.text = progress.localizedDescription.length > 0 ? progress.localizedDescription : @"Installing";
            self.totalSubtitleLabel.text = progress.localizedAdditionalDescription ?: @"Preparing files…";
            double fraction = MIN(1.0, MAX(0.0, progress.fractionCompleted));
            [self.totalProgressView setProgress:(float)fraction animated:YES];
            self.percentLabel.text = [NSString stringWithFormat:@"%.0f%%", fraction * 100.0];
            if (self.fileListCount != self.task.fileList.count) {
                [self.tableView reloadData];
                self.fileListCount = self.task.fileList.count;
            }
        });
    } else {
        [super observeValueForKeyPath:keyPath ofObject:object change:change context:context];
    }
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return self.task.fileList.count;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    static NSString *identifier = @"ZLDownloadProgressCell";
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:identifier];
    if (cell == nil) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:identifier];
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        cell.textLabel.font = [UIFont systemFontOfSize:13.5 weight:UIFontWeightSemibold];
        cell.textLabel.textColor = ZLThemeTextColor();
        cell.detailTextLabel.font = [UIFont systemFontOfSize:11.5 weight:UIFontWeightRegular];
        cell.detailTextLabel.textColor = ZLThemeSecondaryTextColor();
        cell.detailTextLabel.numberOfLines = 2;
        cell.backgroundColor = ZLThemeSurfaceColor();
        cell.contentView.backgroundColor = ZLThemeSurfaceColor();
        cell.layer.cornerRadius = 15.0;
        cell.layer.cornerCurve = kCACornerCurveContinuous;
        cell.clipsToBounds = YES;
        cell.layoutMargins = UIEdgeInsetsMake(7.0, 13.0, 7.0, 13.0);
        cell.accessoryView = [[ZLDownloadProgressRingView alloc] initWithFrame:CGRectMake(0.0, 0.0, 34.0, 34.0)];
    }

    NSProgress *lastProgress = objc_getAssociatedObject(cell, @"progress");
    if (lastProgress) {
        [self removeObserverForFileProgress:lastProgress];
        objc_setAssociatedObject(cell, @"progress", nil, OBJC_ASSOCIATION_ASSIGN);
    }

    if (indexPath.row >= self.task.progressList.count) return cell;
    NSProgress *progress = self.task.progressList[indexPath.row];
    objc_setAssociatedObject(cell, @"progress", progress, OBJC_ASSOCIATION_ASSIGN);
    objc_setAssociatedObject(progress, @"cell", cell, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (![self.observedCellProgresses containsObject:progress]) {
        [progress addObserver:self
                   forKeyPath:@"fractionCompleted"
                      options:NSKeyValueObservingOptionInitial
                      context:CellProgressObserverContext];
        [self.observedCellProgresses addObject:progress];
    }

    ZLDownloadProgressRingView *progressView = (ZLDownloadProgressRingView *)cell.accessoryView;
    [progressView setFractionCompleted:progress.fractionCompleted finished:progress.finished];
    cell.textLabel.text = self.task.fileList[indexPath.row];
    cell.detailTextLabel.text = progress.localizedAdditionalDescription ?: @"Queued";
    return cell;
}

@end
