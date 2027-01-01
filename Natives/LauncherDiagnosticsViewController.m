#import "LauncherDiagnosticsViewController.h"
#import "LauncherLogViewerViewController.h"
#import "PLProfiles.h"
#import "ZLauncherGameDataUtils.h"
#import "utils.h"

@interface LauncherDiagnosticsViewController ()
@property(nonatomic, copy) NSArray<NSDictionary *> *logEntries;
@property(nonatomic, copy) NSArray<NSDictionary *> *crashEntries;
@property(nonatomic, copy) NSString *gameDirectory;
@end

@implementation LauncherDiagnosticsViewController

- (instancetype)init {
    self = [super initWithStyle:UITableViewStyleInsetGrouped];
    if (self) self.title = @"Diagnostics";
    return self;
}

- (NSString *)imageName {
    return @"stethoscope";
}

- (void)viewDidLoad {
    [super viewDidLoad];
    UIBarButtonItem *analyzeItem = [[UIBarButtonItem alloc]
        initWithTitle:@"Analyze"
                style:UIBarButtonItemStylePlain
               target:self
               action:@selector(analyzeLatestLog)];
    analyzeItem.accessibilityLabel = @"Analyze latest Minecraft log";
    UIBarButtonItem *shareItem = [[UIBarButtonItem alloc]
        initWithTitle:@"Share report"
                style:UIBarButtonItemStyleDone
               target:self
               action:@selector(shareDiagnosticReport)];
    self.navigationItem.rightBarButtonItems = @[shareItem, analyzeItem];
    self.tableView.rowHeight = UITableViewAutomaticDimension;
    self.tableView.estimatedRowHeight = 64.0;
    self.tableView.tableFooterView = [UIView new];
    [self reloadDiagnostics];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self reloadDiagnostics];
}

- (NSArray<NSDictionary *> *)recentFilesInDirectory:(NSString *)directory
                                         gameRoot:(NSString *)gameRoot
                                      allowGzipLog:(BOOL)allowGzipLog
                                             limit:(NSUInteger)limit {
    NSFileManager *manager = NSFileManager.defaultManager;
    BOOL isDirectory = NO;
    if (directory.length == 0 ||
        ![ZLauncherGameDataUtils isPath:directory insideDirectory:gameRoot] ||
        ![manager fileExistsAtPath:directory isDirectory:&isDirectory] || !isDirectory) {
        return @[];
    }

    NSError *listingError = nil;
    NSArray<NSString *> *names = [manager contentsOfDirectoryAtPath:directory error:&listingError];
    if (![names isKindOfClass:NSArray.class]) {
        NSLog(@"[ZLauncherDiagnostics] Could not list %@: %@", directory.lastPathComponent, listingError.localizedDescription);
        return @[];
    }

    NSMutableArray<NSDictionary *> *entries = [NSMutableArray array];
    for (NSString *name in names) {
        NSString *path = [directory stringByAppendingPathComponent:name];
        if (![ZLauncherGameDataUtils isPath:path insideDirectory:gameRoot]) continue;

        NSDictionary *attributes = [manager attributesOfItemAtPath:path error:nil];
        if (![attributes[NSFileType] isEqualToString:NSFileTypeRegular]) continue;

        NSString *extension = name.pathExtension.lowercaseString;
        BOOL accepted = [extension isEqualToString:@"txt"] ||
                        [extension isEqualToString:@"log"] ||
                        (allowGzipLog && [extension isEqualToString:@"gz"]);
        if (!accepted) continue;

        unsigned long long size = [attributes[NSFileSize] unsignedLongLongValue];
        if (size > 25ULL * 1024ULL * 1024ULL) continue;

        [entries addObject:@{
            @"name": name,
            @"path": path,
            @"size": @(size),
            @"modified": attributes[NSFileModificationDate] ?: NSDate.distantPast
        }];
    }

    [entries sortUsingComparator:^NSComparisonResult(NSDictionary *left, NSDictionary *right) {
        return [right[@"modified"] compare:left[@"modified"]];
    }];
    if (entries.count > limit) {
        [entries removeObjectsInRange:NSMakeRange(limit, entries.count - limit)];
    }
    return entries.copy;
}

- (void)reloadDiagnostics {
    NSError *pathError = nil;
    NSDictionary *profile = [PLProfiles.current selectedProfile] ?: @{};
    NSString *gameDirectory = [ZLauncherGameDataUtils gameDataDirectoryForProfile:profile error:&pathError];
    self.gameDirectory = gameDirectory;

    if (gameDirectory.length == 0) {
        NSLog(@"[ZLauncherDiagnostics] Profile path unavailable: %@", pathError.localizedDescription);
        self.logEntries = @[];
        self.crashEntries = @[];
        [self.tableView reloadData];
        return;
    }

    NSMutableArray<NSDictionary *> *logs = [NSMutableArray array];
    for (NSString *name in @[@"latestlog.txt", @"latestlog.old.txt"]) {
        NSString *path = [gameDirectory stringByAppendingPathComponent:name];
        NSDictionary *attributes = [NSFileManager.defaultManager attributesOfItemAtPath:path error:nil];
        if (![attributes[NSFileType] isEqualToString:NSFileTypeRegular] ||
            ![ZLauncherGameDataUtils isPath:path insideDirectory:gameDirectory]) continue;
        unsigned long long size = [attributes[NSFileSize] unsignedLongLongValue];
        if (size > 25ULL * 1024ULL * 1024ULL) continue;
        [logs addObject:@{
            @"name": name,
            @"path": path,
            @"size": @(size),
            @"modified": attributes[NSFileModificationDate] ?: NSDate.distantPast
        }];
    }

    NSArray *directoryLogs = [self recentFilesInDirectory:[gameDirectory stringByAppendingPathComponent:@"logs"]
                                                 gameRoot:gameDirectory
                                              allowGzipLog:YES
                                                     limit:12];
    [logs addObjectsFromArray:directoryLogs];
    [logs sortUsingComparator:^NSComparisonResult(NSDictionary *left, NSDictionary *right) {
        return [right[@"modified"] compare:left[@"modified"]];
    }];
    if (logs.count > 12) [logs removeObjectsInRange:NSMakeRange(12, logs.count - 12)];
    self.logEntries = logs.copy;

    self.crashEntries = [self recentFilesInDirectory:[gameDirectory stringByAppendingPathComponent:@"crash-reports"]
                                            gameRoot:gameDirectory
                                         allowGzipLog:NO
                                                limit:12];
    [self.tableView reloadData];
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    return 2;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    NSArray *entries = section == 0 ? self.logEntries : self.crashEntries;
    return MAX((NSInteger)1, (NSInteger)entries.count);
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    return section == 0 ? @"Recent game logs" : @"Crash reports";
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    return section == 0
        ? @"Select a file to share it. Only files from the selected installation are shown."
        : @"Crash reports are read-only. Sharing a report does not upload it automatically.";
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    static NSString *identifier = @"ZLauncherDiagnosticFile";
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:identifier];
    if (!cell) cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:identifier];

    NSArray *entries = indexPath.section == 0 ? self.logEntries : self.crashEntries;
    if (indexPath.row >= entries.count) {
        cell.textLabel.text = indexPath.section == 0 ? @"No log files found" : @"No crash reports found";
        cell.detailTextLabel.text = @"Files will appear here after the game creates them.";
        cell.imageView.image = [UIImage systemImageNamed:@"doc"];
        cell.accessoryType = UITableViewCellAccessoryNone;
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        return cell;
    }

    NSDictionary *entry = entries[indexPath.row];
    NSDate *modified = entry[@"modified"];
    NSString *date = [modified isKindOfClass:NSDate.class]
        ? [NSDateFormatter localizedStringFromDate:modified dateStyle:NSDateFormatterMediumStyle timeStyle:NSDateFormatterShortStyle]
        : @"Unknown date";
    NSString *size = [NSByteCountFormatter stringFromByteCount:[entry[@"size"] longLongValue]
                                                   countStyle:NSByteCountFormatterCountStyleFile];
    cell.textLabel.text = entry[@"name"];
    cell.detailTextLabel.text = [NSString stringWithFormat:@"%@  •  %@", date, size];
    cell.detailTextLabel.textColor = UIColor.secondaryLabelColor;
    cell.imageView.image = [UIImage systemImageNamed:indexPath.section == 0 ? @"doc.text" : @"exclamationmark.triangle"];
    cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    cell.selectionStyle = UITableViewCellSelectionStyleDefault;
    return cell;
}

- (void)shareFileAtPath:(NSString *)path sourceView:(UIView *)sourceView {
    if (path.length == 0 || ![ZLauncherGameDataUtils isPath:path insideDirectory:self.gameDirectory]) {
        [self showDiagnosticsError:@"The selected file is no longer inside this installation."];
        return;
    }

    NSDictionary *attributes = [NSFileManager.defaultManager attributesOfItemAtPath:path error:nil];
    if (![attributes[NSFileType] isEqualToString:NSFileTypeRegular] ||
        [attributes[NSFileSize] unsignedLongLongValue] > 25ULL * 1024ULL * 1024ULL) {
        [self showDiagnosticsError:@"This file is unavailable or exceeds the 25 MB sharing limit."];
        return;
    }

    UIActivityViewController *activity = [[UIActivityViewController alloc]
        initWithActivityItems:@[[NSURL fileURLWithPath:path]]
        applicationActivities:nil];
    activity.popoverPresentationController.sourceView = sourceView ?: self.view;
    activity.popoverPresentationController.sourceRect = sourceView ? sourceView.bounds : self.view.bounds;
    [self presentViewController:activity animated:YES completion:nil];
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    NSArray *entries = indexPath.section == 0 ? self.logEntries : self.crashEntries;
    if (indexPath.row >= entries.count) return;

    NSDictionary *entry = entries[indexPath.row];
    NSString *path = [entry[@"path"] isKindOfClass:NSString.class] ? entry[@"path"] : nil;
    if (path.pathExtension.length > 0 && [path.pathExtension.lowercaseString isEqualToString:@"gz"]) {
        // Keep compressed logs exportable without attempting an unbounded decompression in memory.
        [self shareFileAtPath:path sourceView:[tableView cellForRowAtIndexPath:indexPath]];
        return;
    }

    LauncherLogViewerViewController *viewer = [[LauncherLogViewerViewController alloc]
        initWithFilePath:path
                gameRoot:self.gameDirectory
           isCrashReport:(indexPath.section == 1)];
    [self.navigationController pushViewController:viewer animated:YES];
}


- (void)analyzeLatestLog {
    NSDictionary *entry = nil;
    for (NSDictionary *candidate in self.logEntries) {
        NSString *path = [candidate[@"path"] isKindOfClass:NSString.class] ? candidate[@"path"] : nil;
        if (![path.pathExtension.lowercaseString isEqualToString:@"gz"]) {
            entry = candidate;
            break;
        }
    }
    if (!entry) entry = self.crashEntries.firstObject;
    NSString *path = [entry[@"path"] isKindOfClass:NSString.class] ? entry[@"path"] : nil;
    if (path.length == 0 || ![ZLauncherGameDataUtils isPath:path insideDirectory:self.gameDirectory]) {
        [self showDiagnosticsError:@"No readable game log or crash report was found for this installation."];
        return;
    }

    NSDictionary *attributes = [NSFileManager.defaultManager attributesOfItemAtPath:path error:nil];
    unsigned long long fileSize = [attributes[NSFileSize] unsignedLongLongValue];
    if (![attributes[NSFileType] isEqualToString:NSFileTypeRegular] ||
        fileSize == 0 || fileSize > 25ULL * 1024ULL * 1024ULL) {
        [self showDiagnosticsError:@"The latest log is empty, unavailable, or exceeds the 25 MB analysis limit."];
        return;
    }

    NSFileHandle *handle = [NSFileHandle fileHandleForReadingAtPath:path];
    if (!handle) {
        [self showDiagnosticsError:@"Z Launcher could not open the latest log for analysis."];
        return;
    }
    const unsigned long long maximumReadBytes = 5ULL * 1024ULL * 1024ULL;
    if (fileSize > maximumReadBytes) [handle seekToFileOffset:fileSize - maximumReadBytes];
    NSData *data = [handle readDataToEndOfFile];
    [handle closeFile];
    NSString *logText = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
    if (logText.length == 0) {
        [self showDiagnosticsError:@"The latest log is not readable UTF-8 text. Share the original file for manual review."];
        return;
    }
    NSString *lower = logText.lowercaseString;
    NSMutableArray<NSString *> *findings = [NSMutableArray array];

    if ([lower containsString:@"outofmemoryerror"] ||
        [lower containsString:@"java heap space"] ||
        [lower containsString:@"could not reserve enough space for object heap"]) {
        [findings addObject:@"Memory allocation: the log contains an out-of-memory marker. A smaller heap, fewer loaded mods, or more available device memory may help. Increasing the heap is not always safer on iOS."];
    }
    if ([lower containsString:@"unsupportedclassversionerror"] ||
        [lower containsString:@"class file version"]) {
        [findings addObject:@"Java compatibility: a class-version marker was found. Check that the selected Java runtime meets the Minecraft or mod loader requirement."];
    }
    if ([lower containsString:@"noclassdeffounderror"] ||
        [lower containsString:@"classnotfoundexception"]) {
        [findings addObject:@"Missing class or dependency: a required Java class could not be loaded. Check the mod loader, required libraries, and whether the mod matches this Minecraft version."];
    }
    if ([lower containsString:@"mixinapplyerror"] ||
        [lower containsString:@"mixin apply failed"] ||
        [lower containsString:@"modloadingexception"] ||
        [lower containsString:@"failed to load mod"]) {
        [findings addObject:@"Mod or loader initialization: the log contains a mod-loading or Mixin failure. Review the first reported mod and its required dependencies before removing anything."];
    }
    if ([lower containsString:@"glfwerror"] ||
        [lower containsString:@"failed to create window"] ||
        [lower containsString:@"sdl_init"] ||
        [lower containsString:@"vk_error"]) {
        [findings addObject:@"Graphics or window initialization: the log contains a GLFW, SDL, or Vulkan marker. Check the selected renderer/backend against this Minecraft version before changing multiple graphics settings."];
    }
    if ([lower containsString:@"exc_bad_access"] ||
        [lower containsString:@"sigsegv"] ||
        [lower containsString:@"segmentation fault"]) {
        [findings addObject:@"Native crash: the log contains a low-level process failure. The marker alone cannot identify the faulty renderer, library, or mod. Keep the full log and compare against a known-good configuration."];
    }
    if ([lower containsString:@"checksum mismatch"] ||
        [lower containsString:@"integrity verification failed"] ||
        [lower containsString:@"failed to download"]) {
        [findings addObject:@"Download or file integrity: a download/checksum failure was recorded. Retry the affected download and keep the existing installed file until the replacement verifies."];
    }

    NSMutableString *message = [NSMutableString string];
    if (findings.count == 0) {
        [message appendString:@"No common failure marker was recognized in the latest part of this log. That does not prove the log is clean. Open the log viewer and inspect the first error above the final crash summary."];
    } else {
        for (NSUInteger index = 0; index < MIN(findings.count, 4); index++) {
            [message appendFormat:@"• %@%@", findings[index], index + 1 < MIN(findings.count, 4) ? @"\n\n" : @""];
        }
        [message appendString:@"\n\nThese are possible causes inferred from log text, not a guaranteed diagnosis. Check the surrounding lines before changing your installation."];
    }

    UIAlertController *alert = [UIAlertController
        alertControllerWithTitle:@"Crash Detective"
        message:message
        preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"Open log" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        LauncherLogViewerViewController *viewer = [[LauncherLogViewerViewController alloc]
            initWithFilePath:path
                    gameRoot:self.gameDirectory
               isCrashReport:[self.crashEntries containsObject:entry]];
        [self.navigationController pushViewController:viewer animated:YES];
    }]];
    [alert addAction:[UIAlertAction actionWithTitle:localize(@"OK", nil) style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)shareDiagnosticReport {
    NSDictionary *profile = [PLProfiles.current selectedProfile] ?: @{};
    NSString *profileName = [PLProfiles.current.selectedProfileName isKindOfClass:NSString.class]
        ? PLProfiles.current.selectedProfileName : @"Unknown";
    NSString *version = [profile[@"lastVersionId"] isKindOfClass:NSString.class]
        ? profile[@"lastVersionId"] : @"Unknown";
    id rendererValue = [PLProfiles resolveKeyForCurrentProfile:@"renderer"];
    NSString *renderer = [rendererValue isKindOfClass:NSString.class] ? rendererValue : @"Default";
    id javaValue = [PLProfiles resolveKeyForCurrentProfile:@"javaVersion"];
    NSString *javaVersion = [javaValue isKindOfClass:NSString.class] ? javaValue :
        ([javaValue respondsToSelector:@selector(stringValue)] ? [javaValue stringValue] : [javaValue description]);
    if (javaVersion.length == 0 || [javaVersion isEqualToString:@"0"]) javaVersion = @"Auto";

    NSDictionary *info = NSBundle.mainBundle.infoDictionary ?: @{};
    NSString *shortVersion = info[@"CFBundleShortVersionString"] ?: @"Unknown";
    NSString *buildVersion = info[@"CFBundleVersion"] ?: @"Unknown";
    NSOperatingSystemVersion os = NSProcessInfo.processInfo.operatingSystemVersion;
    NSString *osVersion = [NSString stringWithFormat:@"%@ %ld.%ld.%ld",
        UIDevice.currentDevice.systemName, (long)os.majorVersion, (long)os.minorVersion, (long)os.patchVersion];

    NSArray<NSString *> *lines = @[
        @"Z Launcher Diagnostic Report",
        [NSString stringWithFormat:@"Created: %@", [[NSISO8601DateFormatter new] stringFromDate:NSDate.date]],
        [NSString stringWithFormat:@"Device model: %@", UIDevice.currentDevice.model ?: @"Unknown"],
        [NSString stringWithFormat:@"OS: %@", osVersion],
        [NSString stringWithFormat:@"App version: %@ (%@)", shortVersion, buildVersion],
        [NSString stringWithFormat:@"Installation: %@", profileName],
        [NSString stringWithFormat:@"Minecraft version: %@", version],
        [NSString stringWithFormat:@"Renderer: %@", renderer],
        [NSString stringWithFormat:@"Java selection: %@", javaVersion ?: @"Auto"],
        [NSString stringWithFormat:@"Game data available: %@", self.gameDirectory.length > 0 ? @"Yes" : @"No"],
        @"",
        @"Privacy: This report intentionally excludes account names, Microsoft/Xbox tokens, passwords, and full filesystem paths."
    ];
    NSString *report = [lines componentsJoinedByString:@"\n"];

    NSString *fileName = [NSString stringWithFormat:@"ZLauncher-Diagnostics-%@.txt",
        [[NSUUID UUID].UUIDString substringToIndex:8]];
    NSString *reportPath = [NSTemporaryDirectory() stringByAppendingPathComponent:fileName];
    NSError *writeError = nil;
    if (![report writeToFile:reportPath atomically:YES encoding:NSUTF8StringEncoding error:&writeError]) {
        [self showDiagnosticsError:writeError.localizedDescription ?: @"Unable to create the diagnostic report."];
        return;
    }

    UIActivityViewController *activity = [[UIActivityViewController alloc]
        initWithActivityItems:@[[NSURL fileURLWithPath:reportPath]]
        applicationActivities:nil];
    activity.popoverPresentationController.barButtonItem = self.navigationItem.rightBarButtonItem;
    [self presentViewController:activity animated:YES completion:nil];
}

- (void)showDiagnosticsError:(NSString *)message {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Diagnostics"
                                                                   message:message ?: @"The requested file is unavailable."
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:localize(@"OK", nil) style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

@end
