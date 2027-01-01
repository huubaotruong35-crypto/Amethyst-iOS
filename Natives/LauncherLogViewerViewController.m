#import "LauncherLogViewerViewController.h"
#import "ZLauncherGameDataUtils.h"

static const NSUInteger ZLauncherLogPreviewLimit = 2 * 1024 * 1024;

@interface LauncherLogViewerViewController ()
@property(nonatomic, copy) NSString *filePath;
@property(nonatomic, copy) NSString *gameRoot;
@property(nonatomic, assign) BOOL crashReport;
@property(nonatomic, copy) NSString *documentText;
@property(nonatomic, strong) UILabel *summaryLabel;
@property(nonatomic, strong) UITextView *textView;
@property(nonatomic, strong) UIActivityIndicatorView *activityIndicator;
@end

@implementation LauncherLogViewerViewController

- (instancetype)initWithFilePath:(NSString *)filePath
                         gameRoot:(NSString *)gameRoot
                    isCrashReport:(BOOL)isCrashReport {
    self = [super initWithNibName:nil bundle:nil];
    if (self) {
        _filePath = [filePath copy];
        _gameRoot = [gameRoot copy];
        _crashReport = isCrashReport;
        self.title = filePath.lastPathComponent ?: @"Log";
    }
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = UIColor.systemBackgroundColor;
    self.definesPresentationContext = YES;

    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc]
        initWithBarButtonSystemItem:UIBarButtonSystemItemAction
                             target:self
                             action:@selector(shareOriginalFile)];

    self.summaryLabel = [UILabel new];
    self.summaryLabel.translatesAutoresizingMaskIntoConstraints = NO;
    self.summaryLabel.numberOfLines = 0;
    self.summaryLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleFootnote];
    self.summaryLabel.textColor = UIColor.secondaryLabelColor;
    self.summaryLabel.backgroundColor = UIColor.secondarySystemBackgroundColor;
    self.summaryLabel.layer.cornerRadius = 10.0;
    self.summaryLabel.layer.masksToBounds = YES;
    self.summaryLabel.layoutMargins = UIEdgeInsetsMake(10, 12, 10, 12);
    self.summaryLabel.hidden = !self.crashReport;

    self.textView = [UITextView new];
    self.textView.translatesAutoresizingMaskIntoConstraints = NO;
    self.textView.editable = NO;
    self.textView.selectable = YES;
    self.textView.alwaysBounceVertical = YES;
    self.textView.backgroundColor = UIColor.systemBackgroundColor;
    self.textView.textColor = UIColor.labelColor;
    self.textView.font = [UIFont monospacedSystemFontOfSize:12.0 weight:UIFontWeightRegular];
    self.textView.textContainerInset = UIEdgeInsetsMake(12, 10, 24, 10);
    self.textView.text = @"Loading diagnostic file…";

    [self.view addSubview:self.summaryLabel];
    [self.view addSubview:self.textView];

    UILayoutGuide *safe = self.view.safeAreaLayoutGuide;
    NSLayoutConstraint *textTop = [self.textView.topAnchor constraintEqualToAnchor:
        (self.crashReport ? self.summaryLabel.bottomAnchor : safe.topAnchor) constant:8.0];
    [NSLayoutConstraint activateConstraints:@[
        [self.summaryLabel.topAnchor constraintEqualToAnchor:safe.topAnchor constant:8.0],
        [self.summaryLabel.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:12.0],
        [self.summaryLabel.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-12.0],
        textTop,
        [self.textView.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor],
        [self.textView.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor],
        [self.textView.bottomAnchor constraintEqualToAnchor:safe.bottomAnchor]
    ]];

    UISearchController *search = [[UISearchController alloc] initWithSearchResultsController:nil];
    search.searchResultsUpdater = self;
    search.obscuresBackgroundDuringPresentation = NO;
    search.hidesNavigationBarDuringPresentation = NO;
    search.searchBar.placeholder = @"Find text in this file";
    self.navigationItem.searchController = search;
    self.navigationItem.hidesSearchBarWhenScrolling = NO;

    self.activityIndicator = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleLarge];
    self.activityIndicator.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:self.activityIndicator];
    [NSLayoutConstraint activateConstraints:@[
        [self.activityIndicator.centerXAnchor constraintEqualToAnchor:self.view.centerXAnchor],
        [self.activityIndicator.centerYAnchor constraintEqualToAnchor:self.view.centerYAnchor]
    ]];
    [self.activityIndicator startAnimating];
    [self loadDocument];
}

- (void)loadDocument {
    NSString *path = [self.filePath copy];
    NSString *root = [self.gameRoot copy];
    BOOL isCrashReport = self.crashReport;
    __weak typeof(self) weakSelf = self;

    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        NSError *readError = nil;
        NSString *contents = nil;
        BOOL wasTruncated = NO;

        if (path.length == 0 || root.length == 0 ||
            ![ZLauncherGameDataUtils isPath:path insideDirectory:root]) {
            readError = [NSError errorWithDomain:@"ZLauncherLogViewer" code:1
                userInfo:@{NSLocalizedDescriptionKey:@"This file is no longer inside the selected installation."}];
        } else {
            NSDictionary *attributes = [NSFileManager.defaultManager attributesOfItemAtPath:path error:&readError];
            if (![attributes[NSFileType] isEqualToString:NSFileTypeRegular]) {
                readError = [NSError errorWithDomain:@"ZLauncherLogViewer" code:2
                    userInfo:@{NSLocalizedDescriptionKey:@"Only regular text files can be previewed."}];
            } else {
                unsigned long long fileSize = [attributes[NSFileSize] unsignedLongLongValue];
                unsigned long long offset = (!isCrashReport && fileSize > ZLauncherLogPreviewLimit)
                    ? fileSize - ZLauncherLogPreviewLimit : 0;
                NSUInteger length = (NSUInteger)MIN((unsigned long long)ZLauncherLogPreviewLimit, fileSize - offset);
                wasTruncated = fileSize > ZLauncherLogPreviewLimit;

                NSFileHandle *handle = [NSFileHandle fileHandleForReadingAtPath:path];
                if (!handle) {
                    readError = [NSError errorWithDomain:@"ZLauncherLogViewer" code:3
                        userInfo:@{NSLocalizedDescriptionKey:@"Unable to open this file for reading."}];
                } else {
                    @try {
                        [handle seekToFileOffset:offset];
                        NSData *data = [handle readDataOfLength:length];
                        [handle closeFile];
                        contents = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
                        if (!contents) contents = [[NSString alloc] initWithData:data encoding:NSISOLatin1StringEncoding];
                        if (!contents) {
                            readError = [NSError errorWithDomain:@"ZLauncherLogViewer" code:4
                                userInfo:@{NSLocalizedDescriptionKey:@"This file is not readable text."}];
                        } else if (wasTruncated) {
                            NSString *notice = isCrashReport
                                ? @"[Preview limited to the first 2 MB of this crash report.]\n\n"
                                : @"[Preview shows the last 2 MB of this log file.]\n\n";
                            contents = [notice stringByAppendingString:contents];
                        }
                    } @catch (NSException *exception) {
                        [handle closeFile];
                        readError = [NSError errorWithDomain:@"ZLauncherLogViewer" code:5
                            userInfo:@{NSLocalizedDescriptionKey:exception.reason ?: @"An error occurred while reading the file."}];
                    }
                }
            }
        }

        dispatch_async(dispatch_get_main_queue(), ^{
            LauncherLogViewerViewController *strongSelf = weakSelf;
            if (!strongSelf) return;
            [strongSelf.activityIndicator stopAnimating];
            if (readError || !contents) {
                strongSelf.textView.text = readError.localizedDescription ?: @"Unable to preview this file.";
                return;
            }
            strongSelf.documentText = contents;
            strongSelf.textView.text = contents;
            if (strongSelf.crashReport) {
                strongSelf.summaryLabel.text = [strongSelf crashSummaryForText:contents];
            }
        });
    });
}

- (NSString *)crashSummaryForText:(NSString *)text {
    NSArray<NSString *> *markers = @[
        @"description:", @"exception", @"caused by:", @"problematic frame",
        @"sigsegv", @"sigabrt", @"java.lang.", @"fatal error", @"error:"
    ];
    NSMutableArray<NSString *> *matches = [NSMutableArray array];
    for (NSString *line in [text componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet]) {
        NSString *trimmed = [line stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        if (trimmed.length == 0) continue;
        NSString *lower = trimmed.lowercaseString;
        BOOL relevant = NO;
        for (NSString *marker in markers) {
            if ([lower containsString:marker]) {
                relevant = YES;
                break;
            }
        }
        if (!relevant) continue;
        if (trimmed.length > 240) trimmed = [[trimmed substringToIndex:237] stringByAppendingString:@"…"];
        if (![matches containsObject:trimmed]) [matches addObject:trimmed];
        if (matches.count == 6) break;
    }
    if (matches.count == 0) return @"Crash summary: No common exception or JVM error marker was found in the preview. Use Find to search the full visible text.";
    return [@"Crash summary\n" stringByAppendingString:[matches componentsJoinedByString:@"\n"]];
}

- (void)updateSearchResultsForSearchController:(UISearchController *)searchController {
    if (self.documentText.length == 0) return;
    NSString *query = [searchController.searchBar.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    NSMutableAttributedString *styled = [[NSMutableAttributedString alloc] initWithString:self.documentText
        attributes:@{NSFontAttributeName:self.textView.font ?: [UIFont monospacedSystemFontOfSize:12 weight:UIFontWeightRegular],
                     NSForegroundColorAttributeName:UIColor.labelColor}];

    if (query.length > 0) {
        NSString *source = self.documentText;
        NSRange searchRange = NSMakeRange(0, source.length);
        NSUInteger highlighted = 0;
        while (searchRange.location < source.length && highlighted < 3000) {
            NSRange found = [source rangeOfString:query
                                          options:(NSCaseInsensitiveSearch | NSDiacriticInsensitiveSearch)
                                            range:searchRange];
            if (found.location == NSNotFound) break;
            [styled addAttribute:NSBackgroundColorAttributeName value:UIColor.systemYellowColor range:found];
            [styled addAttribute:NSForegroundColorAttributeName value:UIColor.labelColor range:found];
            highlighted++;
            NSUInteger next = NSMaxRange(found);
            if (next >= source.length) break;
            searchRange = NSMakeRange(next, source.length - next);
        }
    }
    self.textView.attributedText = styled;
}

- (void)shareOriginalFile {
    if (self.filePath.length == 0 ||
        ![ZLauncherGameDataUtils isPath:self.filePath insideDirectory:self.gameRoot]) {
        [self showShareError:@"The selected file is no longer inside the active installation."];
        return;
    }
    NSDictionary *attributes = [NSFileManager.defaultManager attributesOfItemAtPath:self.filePath error:nil];
    if (![attributes[NSFileType] isEqualToString:NSFileTypeRegular] ||
        [attributes[NSFileSize] unsignedLongLongValue] > 25ULL * 1024ULL * 1024ULL) {
        [self showShareError:@"This file is unavailable or exceeds the 25 MB sharing limit."];
        return;
    }

    UIActivityViewController *activity = [[UIActivityViewController alloc]
        initWithActivityItems:@[[NSURL fileURLWithPath:self.filePath]]
        applicationActivities:nil];
    activity.popoverPresentationController.barButtonItem = self.navigationItem.rightBarButtonItem;
    [self presentViewController:activity animated:YES completion:nil];
}

- (void)showShareError:(NSString *)message {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Diagnostics"
        message:message ?: @"The file is unavailable."
        preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

@end
