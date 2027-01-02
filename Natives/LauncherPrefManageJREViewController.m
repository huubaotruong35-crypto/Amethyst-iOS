#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import "UnzipKit.h"
#import "WFWorkflowProgressView.h"
#import "LauncherNavigationController.h"
#import "LauncherPreferences.h"
#import "LauncherPrefManageJREViewController.h"
#import "NSFileManager+NRFileManager.h"
#import "UIKit+hook.h"
#import "ios_uikit_bridge.h"
#import "utils.h"
#import "ZLauncherGameDataUtils.h"

#include <dlfcn.h>
#include <errno.h>
#include <lzma.h>
#include <objc/runtime.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

// 0 is reserved for default pickers
// INT_MAX is reserved for invalid runtimes
#define DEFAULT_JRE 0
#define INVALID_JRE INT_MAX

// https://www.gnu.org/software/tar/manual/html_node/Standard.html
typedef struct {
    char name[100];
    char mode[8];
    char unused1[8+8];
    char size[12];
    char unused2[12+8];
    char typeflag;
    char linkname[100];
    char unused3[6+2+32+32+8+8];
    char prefix[155];
    char padding[12];
} TarHeader;

static WFWorkflowProgressView* currentProgressView;

@interface LauncherPrefManageJREViewController ()<UIContextMenuInteractionDelegate, UIDocumentPickerDelegate>
+ (NSDictionary *)parseRuntimeInfo:(NSString *)path;
+ (NSString *)validateRuntimeInfo:(NSString *)path;
@property(nonatomic) NSMutableDictionary<NSNumber *, NSMutableArray *> *javaRuntimes;
@property(nonatomic) NSMutableArray<NSNumber *> *sortedJavaVersions;
@property(nonatomic) NSArray<NSString *> *selectedRTTags;
@property(nonatomic) NSMutableDictionary<NSString *, NSString *> *selectedRuntimes;
@property(nonatomic) UIMenu* currentMenu;
@property(nonatomic, weak) NSIndexPath* installingIndexPath;
@property(nonatomic, strong) NSURLSessionDownloadTask *runtimeDownloadTask;
@property(nonatomic, strong) UIAlertController *runtimeDownloadAlert;
@property(nonatomic, strong) NSProgress *runtimeUnpackProgress;
@property(nonatomic) NSInteger downloadingRuntimeVersion;
@property(nonatomic) BOOL runtimeDownloadInProgress;
@end

static NSNumber *ZLJavaRuntimeMajorFromRelease(NSString *version) {
    if (![version isKindOfClass:NSString.class] || version.length == 0) return nil;
    if ([version hasPrefix:@"1.8.0"]) return @8;

    NSString *majorComponent = [version componentsSeparatedByString:@"."].firstObject;
    if (majorComponent.length == 0 ||
        [majorComponent rangeOfCharacterFromSet:NSCharacterSet.decimalDigitCharacterSet.invertedSet].location != NSNotFound) {
        return nil;
    }
    NSInteger major = majorComponent.integerValue;
    return major > 0 ? @(major) : nil;
}

@implementation LauncherPrefManageJREViewController

+ (void)registerInstalledRuntimeSelectionsForProfilePicker {
    NSMutableDictionary<NSString *, id> *selections =
        [getPrefObject(@"java.java_homes") mutableCopy];
    if (![selections isKindOfClass:NSMutableDictionary.class]) {
        selections = [NSMutableDictionary new];
    }

    NSMutableArray<NSDictionary *> *roots = [NSMutableArray new];
    NSString *bundleRoot = [NSBundle.mainBundle.bundlePath stringByAppendingPathComponent:@"java_runtimes"];
    [roots addObject:@{@"path": bundleRoot, @"internal": @YES}];

    const char *home = getenv("AME_HOME");
    if (home != NULL && strlen(home) > 0) {
        NSString *externalRoot = [[NSString stringWithUTF8String:home] stringByAppendingPathComponent:@"java_runtimes"];
        [roots addObject:@{@"path": externalRoot, @"internal": @NO}];
    }

    NSFileManager *fileManager = NSFileManager.defaultManager;
    BOOL changed = NO;
    for (NSDictionary *root in roots) {
        NSString *rootPath = [root[@"path"] isKindOfClass:NSString.class] ? root[@"path"] : @"";
        NSDictionary *rootAttributes = [fileManager attributesOfItemAtPath:rootPath error:nil];
        if (![rootAttributes[NSFileType] isEqualToString:NSFileTypeDirectory] ||
            [rootAttributes[NSFileType] isEqualToString:NSFileTypeSymbolicLink]) continue;

        NSArray<NSString *> *runtimeNames = [[fileManager contentsOfDirectoryAtPath:rootPath error:nil] sortedArrayUsingComparator:^NSComparisonResult(NSString *left, NSString *right) {
            return [left compare:right options:NSNumericSearch];
        }];
        for (NSString *runtimeName in runtimeNames) {
            if (![runtimeName isKindOfClass:NSString.class] || runtimeName.length == 0 ||
                [runtimeName hasPrefix:@"."] ||
                ![runtimeName.lastPathComponent isEqualToString:runtimeName] ||
                [runtimeName isEqualToString:@"."] || [runtimeName isEqualToString:@".."]) continue;

            NSString *runtimePath = [[rootPath stringByAppendingPathComponent:runtimeName] stringByStandardizingPath];
            NSDictionary *runtimeAttributes = [fileManager attributesOfItemAtPath:runtimePath error:nil];
            if (![runtimeAttributes[NSFileType] isEqualToString:NSFileTypeDirectory] ||
                [runtimeAttributes[NSFileType] isEqualToString:NSFileTypeSymbolicLink] ||
                ![ZLauncherGameDataUtils isPath:runtimePath insideDirectory:rootPath]) continue;

            if ([self validateRuntimeInfo:runtimePath] != nil) continue;
            NSDictionary *runtimeInfo = [self parseRuntimeInfo:runtimePath];
            NSNumber *majorVersion = ZLJavaRuntimeMajorFromRelease(runtimeInfo[@"JAVA_VERSION"]);
            if (majorVersion == nil || majorVersion.integerValue == INVALID_JRE) continue;

            NSString *jvmPath = [runtimePath stringByAppendingPathComponent:@"lib/server/libjvm.dylib"];
            NSDictionary *jvmAttributes = [fileManager attributesOfItemAtPath:jvmPath error:nil];
            if (![jvmAttributes[NSFileType] isEqualToString:NSFileTypeRegular]) continue;

            NSString *majorKey = majorVersion.stringValue;
            id existingSelection = selections[majorKey];
            if (![existingSelection isKindOfClass:NSString.class] || [(NSString *)existingSelection length] == 0) {
                selections[majorKey] = [root[@"internal"] boolValue] ? @"internal" : runtimeName;
                changed = YES;
            }
        }
    }

    if (changed) setPrefObject(@"java.java_homes", selections);
}

+ (LauncherPrefManageJREViewController *)currentInstance {
    UISplitViewController *splitVC = (id)currentVC();
    LauncherNavigationController *nav = (id)splitVC.viewControllers[1];
    if (![nav.topViewController isKindOfClass:LauncherPrefManageJREViewController.class]) {
        return nil;
    }
    return (id)nav.topViewController;
}

- (void)viewDidLoad
{
    [super viewDidLoad];
    [self setTitle:localize(@"preference.title.manage_runtime", nil)];

    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithImage:[UIImage systemImageNamed:@"plus"] style:UIBarButtonItemStylePlain target:self action:@selector(actionImportRuntime)];

    self.tableView = [[UITableView alloc] initWithFrame:CGRectZero style:UITableViewStyleInsetGrouped];
    self.tableView.keyboardDismissMode = UIScrollViewKeyboardDismissModeInteractive;

    self.javaRuntimes = @{
        @(DEFAULT_JRE): @[@"preference.manage_runtime.default.1165", @"preference.manage_runtime.default.117", @"launcher.menu.execute_jar"]
    }.mutableCopy;
    self.sortedJavaVersions = @[@(DEFAULT_JRE)].mutableCopy;

    self.selectedRTTags = @[@"1_16_5_older", @"1_17_newer", @"execute_jar"];
    [LauncherPrefManageJREViewController registerInstalledRuntimeSelectionsForProfilePicker];
    self.selectedRuntimes = [getPrefObject(@"java.java_homes") mutableCopy] ?: [NSMutableDictionary new];

    NSString *internalPath = [NSString stringWithFormat:@"%@/java_runtimes", NSBundle.mainBundle.bundlePath];
    NSString *externalPath = [NSString stringWithFormat:@"%s/java_runtimes", getenv("AME_HOME")];
    [self listJREInPath:internalPath markInternal:YES];
    [self listJREInPath:externalPath markInternal:NO];

    // Load WFWorkflowProgressView
    dlopen("/System/Library/PrivateFrameworks/WorkflowUIServices.framework/WorkflowUIServices", RTLD_GLOBAL);
}

+ (void)actionCancelImportRuntime {
    UISplitViewController *splitVC = (id)currentVC();
    LauncherNavigationController *nav = (id)splitVC.viewControllers[1];
    [nav.progressViewMain.observedProgress cancel];
}

- (void)actionImportRuntime {
    UIDocumentPickerViewController *documentPicker = [[UIDocumentPickerViewController alloc]
        initForOpeningContentTypes:@[[UTType typeWithMIMEType:@"application/x-xz"]]];
    documentPicker.delegate = self;
    documentPicker.modalPresentationStyle = UIModalPresentationFormSheet;
    [self presentViewController:documentPicker animated:YES completion:nil];
}

- (void)documentPicker:(UIDocumentPickerViewController *)controller didPickDocumentAtURL:(NSURL *)url {
    const char *home = getenv("AME_HOME");
    if (home == NULL) {
        showDialog(localize(@"Error", nil), @"The launcher data directory is not available.");
        return;
    }

    LauncherNavigationController *nav = (id)self.navigationController;
    [nav setInteractionEnabled:NO forDownloading:NO];

    [url startAccessingSecurityScopedResource];
    NSDictionary *xzAttributes = [NSFileManager.defaultManager attributesOfItemAtPath:url.path error:nil];
    NSUInteger xzSize = [xzAttributes[NSFileSize] unsignedIntegerValue];
    NSProgress *totalProgress = [NSProgress progressWithTotalUnitCount:xzSize];
    NSProgress *fileProgress = [NSProgress progressWithTotalUnitCount:0];
    nav.progressViewMain.observedProgress = totalProgress;
    nav.progressViewSub.observedProgress = fileProgress;

    NSString *runtimeRoot = [[NSString stringWithUTF8String:home] stringByAppendingPathComponent:@"java_runtimes"];
    NSString *runtimeName = url.path.length > 7
        ? [[url.path substringToIndex:url.path.length - 7] lastPathComponent]
        : @"";
    if (runtimeName.length == 0 || [runtimeName isEqualToString:@"."] || [runtimeName isEqualToString:@".."]) {
        [url stopAccessingSecurityScopedResource];
        [nav setInteractionEnabled:YES forDownloading:NO];
        nav.progressViewMain.observedProgress = nil;
        nav.progressViewSub.observedProgress = nil;
        showDialog(localize(@"Error", nil), @"The selected runtime archive has an invalid filename.");
        return;
    }

    NSString *outPath = [runtimeRoot stringByAppendingPathComponent:runtimeName];
    NSString *stagingPath = [runtimeRoot stringByAppendingFormat:@"/.%@.incoming-%@", runtimeName, NSUUID.UUID.UUIDString];

    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        NSString *extractError = [LauncherPrefManageJREViewController extractTarXZ:url.path
            to:stagingPath
            progress:totalProgress
            fileProgress:fileProgress
            fileCallback:^(NSString *name) {
                NSString *completedSize = [NSByteCountFormatter stringFromByteCount:fileProgress.completedUnitCount countStyle:NSByteCountFormatterCountStyleMemory];
                NSString *totalSize = [NSByteCountFormatter stringFromByteCount:fileProgress.totalUnitCount countStyle:NSByteCountFormatterCountStyleMemory];
                dispatch_async(dispatch_get_main_queue(), ^{
                    nav.progressText.text = [NSString stringWithFormat:@"(%@ / %@) %@", completedSize, totalSize, name ?: @""];
                    currentProgressView.fractionCompleted = totalProgress.fractionCompleted;
                });
            }];

        NSError *commitError = nil;
        if (extractError.length == 0 && !totalProgress.cancelled) {
            if (![self commitRuntimeFromStagingPath:stagingPath toFinalPath:outPath error:&commitError]) {
                extractError = commitError.localizedDescription ?: @"Could not activate the imported runtime.";
            }
        } else {
            [NSFileManager.defaultManager removeItemAtPath:stagingPath error:nil];
        }
        [url stopAccessingSecurityScopedResource];

        dispatch_async(dispatch_get_main_queue(), ^{
            currentProgressView = nil;
            if (extractError.length == 0 && !totalProgress.cancelled) {
                [self addRuntimePath:outPath markInternal:NO];
            } else if (self.installingIndexPath != nil) {
                [self removeRuntimeAtIndexPath:self.installingIndexPath];
            }
            self.installingIndexPath = nil;
            [self.tableView reloadData];

            [nav setInteractionEnabled:YES forDownloading:NO];
            nav.progressViewMain.observedProgress = nil;
            nav.progressViewSub.observedProgress = nil;
            nav.progressText.text = @"";

            if (extractError.length > 0) {
                showDialog(localize(@"Error", nil), extractError);
            } else if (totalProgress.cancelled) {
                showDialog(localize(@"Cancelled", nil), @"Runtime import was cancelled.");
            }
        });
    });
}

#pragma mark Remote Java runtimes

- (UITableViewCell *)tableView:(UITableView *)tableView cellForDownloadRuntimeAtIndexPath:(NSIndexPath *)indexPath {
    static NSString *identifier = @"DownloadRuntimeCell";
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:identifier];
    if (cell == nil) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:identifier];
    }

    NSArray<NSNumber *> *versions = @[@8, @17, @21, @25];
    NSInteger majorVersion = versions[indexPath.row].integerValue;
    NSUInteger installedCount = self.javaRuntimes[@(majorVersion)].count;
    cell.textLabel.text = [NSString stringWithFormat:@"Java %ld", (long)majorVersion];
    cell.detailTextLabel.text = installedCount > 0
        ? [NSString stringWithFormat:@"Installed · %lu runtime(s)", (unsigned long)installedCount]
        : @"Download iOS ARM64 runtime";
    cell.accessoryType = installedCount > 0 ? UITableViewCellAccessoryCheckmark : UITableViewCellAccessoryDisclosureIndicator;
    cell.selectionStyle = UITableViewCellSelectionStyleDefault;
    return cell;
}

- (void)confirmDownloadRuntimeVersion:(NSInteger)majorVersion {
    if (self.runtimeDownloadInProgress) {
        showDialog(localize(@"Error", nil), @"A runtime download is already running. Finish or cancel it before starting another one.");
        return;
    }

    UIAlertController *confirmation = [UIAlertController
        alertControllerWithTitle:[NSString stringWithFormat:@"Download Java %ld?", (long)majorVersion]
        message:@"The iOS ARM64 runtime package may be large. It will be unpacked into Z Launcher’s runtime folder and checked before it is added to the list."
        preferredStyle:UIAlertControllerStyleAlert];

    [confirmation addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    [confirmation addAction:[UIAlertAction actionWithTitle:@"Download" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        [self beginDownloadRuntimeVersion:majorVersion];
    }]];
    [self presentViewController:confirmation animated:YES completion:nil];
}

- (void)beginDownloadRuntimeVersion:(NSInteger)majorVersion {
    NSDictionary<NSNumber *, NSString *> *runtimeURLs = @{
        @8: @"https://assets.angelauramc.dev/openjdk/ios-arm64/jre8-ios-aarch64.zip",
        @17: @"https://assets.angelauramc.dev/openjdk/ios-arm64/jre17-ios-aarch64.zip",
        @21: @"https://assets.angelauramc.dev/openjdk/ios-arm64/jre21-ios-aarch64.zip",
        @25: @"https://assets.angelauramc.dev/openjdk/ios-arm64/jre25-ios-aarch64.zip"
    };
    NSURL *downloadURL = [NSURL URLWithString:runtimeURLs[@(majorVersion)] ?: @""];
    if (!downloadURL || ![downloadURL.scheme.lowercaseString isEqualToString:@"https"]) {
        showDialog(localize(@"Error", nil), @"The configured runtime source is not a valid HTTPS URL.");
        return;
    }

    self.runtimeDownloadInProgress = YES;
    self.downloadingRuntimeVersion = majorVersion;
    self.runtimeUnpackProgress = nil;
    self.runtimeDownloadAlert = [UIAlertController
        alertControllerWithTitle:[NSString stringWithFormat:@"Downloading Java %ld", (long)majorVersion]
        message:@"Connecting to the runtime server…"
        preferredStyle:UIAlertControllerStyleAlert];

    __weak typeof(self) weakSelf = self;
    [self.runtimeDownloadAlert addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:^(UIAlertAction *action) {
        [weakSelf.runtimeUnpackProgress cancel];
        [weakSelf.runtimeDownloadTask cancel];
    }]];
    [self presentViewController:self.runtimeDownloadAlert animated:YES completion:nil];

    self.runtimeDownloadTask = [[NSURLSession sharedSession] downloadTaskWithURL:downloadURL
        completionHandler:^(NSURL *location, NSURLResponse *response, NSError *error) {
        typeof(self) strongSelf = weakSelf;
        if (!strongSelf) return;

        if (error != nil) {
            dispatch_async(dispatch_get_main_queue(), ^{
                BOOL cancelled = error.code == NSURLErrorCancelled;
                [strongSelf finishRuntimeDownloadWithTitle:cancelled ? nil : @"Runtime download failed"
                                                    message:cancelled ? nil : (error.localizedDescription ?: @"The download did not complete.")];
            });
            return;
        }

        if (![response isKindOfClass:NSHTTPURLResponse.class] ||
            ![response.URL.scheme.lowercaseString isEqualToString:@"https"] ||
            ((NSHTTPURLResponse *)response).statusCode < 200 ||
            ((NSHTTPURLResponse *)response).statusCode >= 300 ||
            location == nil) {
            NSInteger statusCode = [response isKindOfClass:NSHTTPURLResponse.class]
                ? ((NSHTTPURLResponse *)response).statusCode : 0;
            dispatch_async(dispatch_get_main_queue(), ^{
                [strongSelf finishRuntimeDownloadWithTitle:@"Runtime download failed"
                                                    message:[NSString stringWithFormat:@"The runtime server returned HTTP %ld.", (long)statusCode]];
            });
            return;
        }

        NSString *zipPath = [NSTemporaryDirectory() stringByAppendingPathComponent:
            [NSString stringWithFormat:@"zlauncher-java-%ld-%@.zip", (long)majorVersion, NSUUID.UUID.UUIDString]];
        NSDictionary *downloadAttributes = [NSFileManager.defaultManager attributesOfItemAtPath:location.path error:nil];
        unsigned long long downloadedSize = [downloadAttributes[NSFileSize] unsignedLongLongValue];
        long long expectedSize = response.expectedContentLength;
        if (downloadedSize == 0 || (expectedSize > 0 && downloadedSize != (unsigned long long)expectedSize)) {
            dispatch_async(dispatch_get_main_queue(), ^{
                [strongSelf finishRuntimeDownloadWithTitle:@"Runtime download failed"
                                                    message:@"The downloaded runtime archive is empty or its size does not match the HTTP response."];
            });
            return;
        }

        NSError *copyError = nil;
        if (![NSFileManager.defaultManager copyItemAtURL:location toURL:[NSURL fileURLWithPath:zipPath] error:&copyError]) {
            dispatch_async(dispatch_get_main_queue(), ^{
                [strongSelf finishRuntimeDownloadWithTitle:@"Runtime download failed"
                                                    message:copyError.localizedDescription ?: @"Could not save the downloaded runtime package."];
            });
            return;
        }

        dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
            NSString *installError = [strongSelf installRuntimeArchiveAtPath:zipPath majorVersion:majorVersion];
            [NSFileManager.defaultManager removeItemAtPath:zipPath error:nil];
            dispatch_async(dispatch_get_main_queue(), ^{
                if (installError.length > 0) {
                    [strongSelf finishRuntimeDownloadWithTitle:@"Runtime installation failed" message:installError];
                } else {
                    NSString *versionKey = [NSString stringWithFormat:@"%ld", (long)majorVersion];
                    if (strongSelf.selectedRuntimes[versionKey].length == 0) {
                        strongSelf.selectedRuntimes[versionKey] = [NSString stringWithFormat:@"java-%ld-openjdk", (long)majorVersion];
                        setPrefObject(@"java.java_homes", strongSelf.selectedRuntimes);
                    }
                    [strongSelf addRuntimePath:[NSString stringWithFormat:@"%s/java_runtimes/java-%ld-openjdk",
                        getenv("AME_HOME"), (long)majorVersion] markInternal:NO];
                    [strongSelf.tableView reloadData];
                    [strongSelf finishRuntimeDownloadWithTitle:@"Java runtime installed"
                                                        message:[NSString stringWithFormat:@"Java %ld is ready. Select it in the installed runtime section when configuring a Minecraft profile.", (long)majorVersion]];
                }
            });
        });
    }];
    [self.runtimeDownloadTask resume];
}

- (BOOL)commitRuntimeFromStagingPath:(NSString *)stagingPath
                            toFinalPath:(NSString *)finalPath
                                  error:(NSError **)error {
    NSFileManager *fileManager = NSFileManager.defaultManager;
    NSString *backupPath = [finalPath stringByAppendingFormat:@".backup-%@", NSUUID.UUID.UUIDString];
    BOOL hadPreviousRuntime = [fileManager fileExistsAtPath:finalPath];

    if (hadPreviousRuntime && ![fileManager moveItemAtPath:finalPath toPath:backupPath error:error]) {
        return NO;
    }

    if (![fileManager moveItemAtPath:stagingPath toPath:finalPath error:error]) {
        if (hadPreviousRuntime) {
            NSError *restoreError = nil;
            [fileManager moveItemAtPath:backupPath toPath:finalPath error:&restoreError];
            if (restoreError) NSLog(@"[ZLauncher] Runtime rollback failed: %@", restoreError.localizedDescription);
        }
        return NO;
    }

    if (hadPreviousRuntime) [fileManager removeItemAtPath:backupPath error:nil];
    return YES;
}

- (NSString *)installRuntimeArchiveAtPath:(NSString *)zipPath majorVersion:(NSInteger)majorVersion {
    NSFileManager *fileManager = NSFileManager.defaultManager;
    NSString *unpackDirectory = [NSTemporaryDirectory() stringByAppendingPathComponent:
        [NSString stringWithFormat:@"zlauncher-java-unpack-%@", NSUUID.UUID.UUIDString]];
    NSError *fileError = nil;
    if (![fileManager createDirectoryAtPath:unpackDirectory withIntermediateDirectories:YES attributes:nil error:&fileError]) {
        return fileError.localizedDescription ?: @"Could not create a temporary runtime folder.";
    }

    UZKArchive *archive = [[UZKArchive alloc] initWithPath:zipPath error:&fileError];
    if (!archive) {
        [fileManager removeItemAtPath:unpackDirectory error:nil];
        return fileError.localizedDescription ?: @"The runtime ZIP package could not be opened.";
    }

    NSArray<NSString *> *archiveNames = [archive listFilenames:&fileError];
    if (fileError || archiveNames.count == 0) {
        [fileManager removeItemAtPath:unpackDirectory error:nil];
        return fileError.localizedDescription ?: @"The runtime ZIP package is empty.";
    }

    BOOL hasRuntimeArchive = NO;
    for (NSString *entryName in archiveNames) {
        NSString *normalizedName = entryName.stringByStandardizingPath;
        if (normalizedName.isAbsolutePath || [normalizedName.pathComponents containsObject:@".."]) {
            [fileManager removeItemAtPath:unpackDirectory error:nil];
            return @"The runtime ZIP contains an unsafe file path and was rejected.";
        }
        if ([entryName.lowercaseString hasSuffix:@".tar.xz"]) hasRuntimeArchive = YES;
    }
    if (!hasRuntimeArchive) {
        [fileManager removeItemAtPath:unpackDirectory error:nil];
        return @"The ZIP did not contain the expected .tar.xz runtime archive.";
    }

    if (![archive extractFilesTo:unpackDirectory overwrite:NO error:&fileError]) {
        [fileManager removeItemAtPath:unpackDirectory error:nil];
        return fileError.localizedDescription ?: @"Could not unpack the runtime ZIP package.";
    }

    NSString *tarXZPath = nil;
    NSDirectoryEnumerator *enumerator = [fileManager enumeratorAtPath:unpackDirectory];
    for (NSString *relativePath in enumerator) {
        if ([relativePath.lowercaseString hasSuffix:@".tar.xz"] &&
            ([relativePath.lowercaseString containsString:[NSString stringWithFormat:@"jre%ld", (long)majorVersion]] || tarXZPath == nil)) {
            tarXZPath = [unpackDirectory stringByAppendingPathComponent:relativePath];
            if ([relativePath.lowercaseString containsString:[NSString stringWithFormat:@"jre%ld", (long)majorVersion]]) break;
        }
    }

    if (tarXZPath.length == 0) {
        [fileManager removeItemAtPath:unpackDirectory error:nil];
        return @"No compatible iOS ARM64 runtime archive was found inside the ZIP.";
    }
    NSDictionary *tarAttributes = [fileManager attributesOfItemAtPath:tarXZPath error:&fileError];
    if (fileError || ![tarAttributes[NSFileType] isEqualToString:NSFileTypeRegular] ||
        [tarAttributes[NSFileSize] unsignedLongLongValue] == 0) {
        [fileManager removeItemAtPath:unpackDirectory error:nil];
        return fileError.localizedDescription ?: @"The runtime package does not contain a valid regular TAR.XZ file.";
    }

    const char *home = getenv("AME_HOME");
    if (!home) {
        [fileManager removeItemAtPath:unpackDirectory error:nil];
        return @"The launcher data directory is not available.";
    }
    NSString *runtimeRoot = [[NSString stringWithUTF8String:home] stringByAppendingPathComponent:@"java_runtimes"];
    if (![fileManager createDirectoryAtPath:runtimeRoot withIntermediateDirectories:YES attributes:nil error:&fileError]) {
        [fileManager removeItemAtPath:unpackDirectory error:nil];
        return fileError.localizedDescription ?: @"Could not create the Java runtime folder.";
    }

    NSString *runtimeName = [NSString stringWithFormat:@"java-%ld-openjdk", (long)majorVersion];
    NSString *finalPath = [runtimeRoot stringByAppendingPathComponent:runtimeName];
    NSString *stagingPath = [runtimeRoot stringByAppendingPathComponent:
        [NSString stringWithFormat:@".%@.incoming-%@", runtimeName, NSUUID.UUID.UUIDString]];

    NSDictionary *archiveAttributes = [fileManager attributesOfItemAtPath:tarXZPath error:nil];
    unsigned long long archiveSize = [archiveAttributes[NSFileSize] unsignedLongLongValue];
    NSProgress *unpackProgress = [NSProgress progressWithTotalUnitCount:(NSInteger)MIN(archiveSize, (unsigned long long)NSIntegerMax)];
    self.runtimeUnpackProgress = unpackProgress;
    NSProgress *fileProgress = [NSProgress progressWithTotalUnitCount:0];

    NSString *extractError = [LauncherPrefManageJREViewController extractTarXZ:tarXZPath
        to:stagingPath
        progress:unpackProgress
        fileProgress:fileProgress
        fileCallback:^(NSString *name) {
            dispatch_async(dispatch_get_main_queue(), ^{
                if (self.runtimeDownloadAlert) {
                    self.runtimeDownloadAlert.message = [NSString stringWithFormat:@"Installing %@…", name ?: @"runtime files"];
                }
            });
        }];

    [fileManager removeItemAtPath:unpackDirectory error:nil];
    if (extractError.length > 0 || unpackProgress.cancelled) {
        [fileManager removeItemAtPath:stagingPath error:nil];
        return unpackProgress.cancelled ? @"Runtime installation was cancelled." : extractError;
    }

    NSDictionary *runtimeInfo = [LauncherPrefManageJREViewController parseRuntimeInfo:stagingPath];
    NSString *reportedVersion = runtimeInfo[@"JAVA_VERSION"];
    NSNumber *reportedMajor = [self majorVersionForFullVersion:reportedVersion ?: @""];
    if ([runtimeInfo[@"OS_NAME"] isEqualToString:@"Darwin"] == NO ||
        [runtimeInfo[@"OS_ARCH"] isEqualToString:@"aarch64"] == NO ||
        reportedMajor.integerValue != majorVersion) {
        [fileManager removeItemAtPath:stagingPath error:nil];
        return [NSString stringWithFormat:@"The downloaded package is not a Java %ld Darwin ARM64 runtime.", (long)majorVersion];
    }

    NSError *commitError = nil;
    if (![self commitRuntimeFromStagingPath:stagingPath toFinalPath:finalPath error:&commitError]) {
        [fileManager removeItemAtPath:stagingPath error:nil];
        return commitError.localizedDescription ?: @"Could not activate the downloaded Java runtime.";
    }
    return nil;
}

- (void)finishRuntimeDownloadWithTitle:(NSString *)title message:(NSString *)message {
    self.runtimeDownloadTask = nil;
    self.runtimeUnpackProgress = nil;
    self.runtimeDownloadInProgress = NO;
    UIAlertController *alert = self.runtimeDownloadAlert;
    self.runtimeDownloadAlert = nil;

    void (^presentResult)(void) = ^{
        [self.tableView reloadData];
        if (title.length > 0 && self.viewIfLoaded.window != nil) {
            UIAlertController *result = [UIAlertController alertControllerWithTitle:title
                                                                              message:message ?: @""
                                                                       preferredStyle:UIAlertControllerStyleAlert];
            [result addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
            [self presentViewController:result animated:YES completion:nil];
        }
    };

    if (alert.presentingViewController) {
        [alert dismissViewControllerAnimated:YES completion:presentResult];
    } else {
        presentResult();
    }
}

#pragma mark Table view

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    return self.sortedJavaVersions.count + 1;
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    if (section == self.sortedJavaVersions.count) return @"Download Java runtimes";
    NSNumber *version = self.sortedJavaVersions[section];
    switch (self.sortedJavaVersions[section].intValue) {
        case DEFAULT_JRE: return localize(@"preference.manage_runtime.header.default", nil);
        case INVALID_JRE: return localize(@"preference.manage_runtime.header.invalid", nil);
        default: return [NSString stringWithFormat:@"Java %@", self.sortedJavaVersions[section]];
    }
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    if (section == self.sortedJavaVersions.count) {
        return @"Java 8, 17, 21 and 25 packages for iOS ARM64. The launcher checks the runtime platform and Java major version after extraction.";
    }
    switch (self.sortedJavaVersions[section].intValue) {
        case DEFAULT_JRE: return localize(@"preference.manage_runtime.footer.default", nil);
        case 8: return localize(@"preference.manage_runtime.footer.java8", nil);
        case 17: return localize(@"preference.manage_runtime.footer.java17", nil);
        default: return nil;
    }
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    if (section == self.sortedJavaVersions.count) return 4;
    return self.javaRuntimes[self.sortedJavaVersions[section]].count;
}

- (UITableViewCell *)tableView:(nonnull UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath
{
    if (indexPath.section == self.sortedJavaVersions.count) {
        return [self tableView:tableView cellForDownloadRuntimeAtIndexPath:indexPath];
    }
    switch (indexPath.section) {
        case 0: return [self tableView:tableView cellForDefaultRowAtIndexPath:indexPath];
        default: return [self tableView:tableView cellForRuntimeRowAtIndexPath:indexPath];
    }
}

- (UITableViewCell *)tableView:(nonnull UITableView *)tableView cellForDefaultRowAtIndexPath:(NSIndexPath *)indexPath
{
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"DefaultCell"];
    if (cell == nil) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:@"DefaultCell"];
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    }
    cell.textLabel.text = localize(self.javaRuntimes[@DEFAULT_JRE][indexPath.row], nil);
    cell.detailTextLabel.text = [NSString stringWithFormat:@"Java %@",
        ((NSDictionary *)self.selectedRuntimes[@"0"])[self.selectedRTTags[indexPath.row]]];
    return cell;
}

- (UITableViewCell *)tableView:(nonnull UITableView *)tableView cellForRuntimeRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"RTCell"];
    if (cell == nil) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"RTCell"];
    }
    NSNumber *version = self.sortedJavaVersions[indexPath.section];
    NSString *name = self.javaRuntimes[version][indexPath.row];
    BOOL isInternal = [objc_getAssociatedObject(name, @"internalJRE") boolValue];
    BOOL isInstalling = [objc_getAssociatedObject(name, @"installing") boolValue];
    if (isInternal) {
        cell.textLabel.text = [NSString stringWithFormat:@"[Internal] %@", name];
    } else {
        cell.textLabel.text = name;
    }

    if (isInstalling) {
        self.installingIndexPath = indexPath;

        LauncherNavigationController *nav = (id)self.navigationController;
        if (!currentProgressView) {
            currentProgressView = [[NSClassFromString(@"WFWorkflowProgressView") alloc] initWithFrame:CGRectMake(0, 0, 30, 30)];
            currentProgressView.resolvedTintColor = self.view.tintColor;
            [currentProgressView addTarget:LauncherPrefManageJREViewController.class
                action:@selector(actionCancelImportRuntime) forControlEvents:UIControlEventPrimaryActionTriggered];
        }

        cell.accessoryView = currentProgressView;
    } else {
        cell.accessoryView = nil;
    }

    // Set checkmark; with internal runtime it's a bit tricky to check
    if ([self.selectedRuntimes[version.stringValue] isEqualToString:name] ||
      (isInternal && [self.selectedRuntimes[version.stringValue] isEqualToString:@"internal"])) {
        cell.accessoryType = UITableViewCellAccessoryCheckmark;
    } else {
        cell.accessoryType = UITableViewCellAccessoryNone;
    }

    // Display size
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        unsigned long long folderSize = 0;
        NSString *runtimeBaseDirectory = NSBundle.mainBundle.bundlePath;
        if (!isInternal) {
            const char *home = getenv("AME_HOME");
            runtimeBaseDirectory = home ? [NSString stringWithUTF8String:home] : @"";
        }
        NSString *directory = [[runtimeBaseDirectory stringByAppendingPathComponent:@"java_runtimes"]
            stringByAppendingPathComponent:name];
        [NSFileManager.defaultManager nr_getAllocatedSize:&folderSize ofDirectoryAtURL:[NSURL fileURLWithPath:directory] error:nil];
        dispatch_async(dispatch_get_main_queue(), ^{
            NSIndexPath *currentIndexPath = [self.tableView indexPathForCell:cell];
            if ([currentIndexPath isEqual:indexPath]) {
                cell.detailTextLabel.text = [NSString stringWithFormat:@"%@ - %@",
                    [self javaVersionForPath:directory],
                    [NSByteCountFormatter stringFromByteCount:folderSize countStyle:NSByteCountFormatterCountStyleMemory]];
            }
        });
    });

    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:NO];
    if (indexPath.section == self.sortedJavaVersions.count) {
        NSArray<NSNumber *> *downloadableVersions = @[@8, @17, @21, @25];
        NSInteger majorVersion = downloadableVersions[indexPath.row].integerValue;
        if (self.javaRuntimes[@(majorVersion)].count > 0) {
            UIAlertController *installedAlert = [UIAlertController alertControllerWithTitle:[NSString stringWithFormat:@"Java %ld is installed", (long)majorVersion]
                                                                                      message:@"Choose an installed runtime in the section above to make it active. You can keep multiple runtimes installed."
                                                                               preferredStyle:UIAlertControllerStyleAlert];
            [installedAlert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
            [self presentViewController:installedAlert animated:YES completion:nil];
        } else {
            [self confirmDownloadRuntimeVersion:majorVersion];
        }
        return;
    }
    if (indexPath.section == 0) {
        [self tableView:tableView openPickerAtIndexPath:indexPath
            minVersion:(indexPath.row==1 ? 17 : 8)];
        return;
    } else if (self.sortedJavaVersions[indexPath.section].intValue == INVALID_JRE) {
        if (indexPath.row >= self.javaRuntimes[@(INVALID_JRE)].count) return;
        NSString *invalidRuntimeName = self.javaRuntimes[@(INVALID_JRE)][indexPath.row];
        BOOL isInternalRuntime = [objc_getAssociatedObject(invalidRuntimeName, @"internalJRE") boolValue];
        UIAlertController *invalidRuntimeAlert = [UIAlertController
            alertControllerWithTitle:@"Java runtime is incomplete or incompatible"
            message:@"Z Launcher could not read a valid Java release file for this runtime. It cannot be selected for Minecraft. Import a valid iOS ARM64 runtime, or remove the broken external runtime."
            preferredStyle:UIAlertControllerStyleAlert];
        [invalidRuntimeAlert addAction:[UIAlertAction actionWithTitle:@"Import replacement"
            style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
                [self actionImportRuntime];
            }]];
        if (!isInternalRuntime) {
            [invalidRuntimeAlert addAction:[UIAlertAction actionWithTitle:@"Review removal"
                style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action) {
                    [self tableView:tableView commitEditingStyle:UITableViewCellEditingStyleDelete
                      forRowAtIndexPath:indexPath];
                }]];
        }
        [invalidRuntimeAlert addAction:[UIAlertAction actionWithTitle:localize(@"Cancel", nil)
            style:UIAlertActionStyleCancel handler:nil]];
        [self presentViewController:invalidRuntimeAlert animated:YES completion:nil];
        return;
    }

    // Update preference
    NSNumber *version = self.sortedJavaVersions[indexPath.section];
    NSString *name = self.javaRuntimes[version][indexPath.row];
    BOOL isInternal = [objc_getAssociatedObject(name, @"internalJRE") boolValue];
    if (isInternal) {
        self.selectedRuntimes[version.stringValue] = @"internal";
    } else {
        self.selectedRuntimes[version.stringValue] = name;
    }
    setPrefObject(@"java.java_homes", self.selectedRuntimes);

    // Update checkmark
    NSInteger runtimeCount = [self tableView:tableView numberOfRowsInSection:indexPath.section];
    for (int i = 0; i < runtimeCount; i++) {
        UITableViewCell *cell = [self.tableView cellForRowAtIndexPath:[NSIndexPath indexPathForRow:i inSection:indexPath.section]];
        if (i == indexPath.row) {
            cell.accessoryType = UITableViewCellAccessoryCheckmark;
        } else {
            cell.accessoryType = UITableViewCellAccessoryNone;
        }
    }
}

#pragma mark Context Menu configuration

- (void)tableView:(UITableView *)tableView openPickerAtIndexPath:(NSIndexPath *)indexPath minVersion:(NSInteger)minVer {
    UITableViewCell *cell = [tableView cellForRowAtIndexPath:indexPath];
    //NSDictionary *item = self.prefContents[indexPath.section][indexPath.row];

    NSMutableArray *menuItems = [NSMutableArray new];
    for (int i = 1; i < self.sortedJavaVersions.count; i++) {
        if (self.sortedJavaVersions[i].intValue < minVer ||
            self.sortedJavaVersions[i].intValue == INVALID_JRE) {
            continue;
        }
        NSString *version = [self tableView:tableView titleForHeaderInSection:i];
        [menuItems addObject:[UIAction
            actionWithTitle:version
            image:nil
            identifier:nil
            handler:^(UIAction *action) {
                cell.detailTextLabel.text = version;
                ((NSMutableDictionary *)self.selectedRuntimes[@"0"])[self.selectedRTTags[indexPath.row]] = self.sortedJavaVersions[i].stringValue;
                setPrefObject(@"java.java_homes", self.selectedRuntimes);
            }]];
    }

    cell.detailTextLabel.interactions = [NSArray new];

    if (menuItems.count == 0) {
        [menuItems addObject:[UIAction
            actionWithTitle:localize(@"None", nil)
            image:nil
            identifier:nil
            handler:^(UIAction *action){}]];
    }

    self.currentMenu = [UIMenu menuWithTitle:cell.textLabel.text children:menuItems];
    UIContextMenuInteraction *interaction = [[UIContextMenuInteraction alloc] initWithDelegate:self];
    [cell.detailTextLabel addInteraction:interaction];
    [interaction _presentMenuAtLocation:CGPointZero];
}

- (UIContextMenuConfiguration *)contextMenuInteraction:(UIContextMenuInteraction *)interaction configurationForMenuAtLocation:(CGPoint)location
{
    return [UIContextMenuConfiguration configurationWithIdentifier:nil previewProvider:nil actionProvider:^UIMenu * _Nullable(NSArray<UIMenuElement *> * _Nonnull suggestedActions) {
        return self.currentMenu;
    }];
}

- (_UIContextMenuStyle *)_contextMenuInteraction:(UIContextMenuInteraction *)interaction
styleForMenuWithConfiguration:(UIContextMenuConfiguration *)configuration
{
    _UIContextMenuStyle *style = [_UIContextMenuStyle defaultStyle];
    style.preferredLayout = 3; // _UIContextMenuLayoutCompactMenu
    return style;
}

- (void)tableView:(UITableView *)tableView commitEditingStyle:(UITableViewCellEditingStyle)editingStyle forRowAtIndexPath:(NSIndexPath *)indexPath
{
    if (editingStyle != UITableViewCellEditingStyleDelete || indexPath.section >= self.sortedJavaVersions.count) return;

    UITableViewCell *cell = [self.tableView cellForRowAtIndexPath:indexPath];
    NSString *title = localize(@"preference.title.confirm", nil);
    NSString *message = [NSString stringWithFormat:localize(@"preference.title.confirm.delete_runtime", nil), cell.textLabel.text];
    UIAlertController *confirmAlert = [UIAlertController alertControllerWithTitle:title message:message preferredStyle:UIAlertControllerStyleActionSheet];
    confirmAlert.popoverPresentationController.sourceView = cell;
    confirmAlert.popoverPresentationController.sourceRect = cell.bounds;
    NSNumber *runtimeMajor = self.sortedJavaVersions[indexPath.section];
    NSString *runtimeName = self.javaRuntimes[runtimeMajor][indexPath.row];
    UIAlertAction *ok = [UIAlertAction actionWithTitle:localize(@"OK", nil) style:UIAlertActionStyleDestructive handler:^(UIAlertAction * _Nonnull action) {
        NSString *selectedRuntime = self.selectedRuntimes[runtimeMajor.stringValue];
        id storedDefaultSelections = self.selectedRuntimes[@"0"];
        NSDictionary<NSString *, NSString *> *defaultRuntimeSelections =
            [storedDefaultSelections isKindOfClass:NSDictionary.class]
                ? (NSDictionary<NSString *, NSString *> *)storedDefaultSelections : @{};
        BOOL selectedForLegacyProfile = NO;
        for (NSString *selectedVersion in defaultRuntimeSelections.allValues) {
            if ([selectedVersion integerValue] == runtimeMajor.integerValue) {
                selectedForLegacyProfile = YES;
                break;
            }
        }
        if ([selectedRuntime isEqualToString:runtimeName] ||
            selectedForLegacyProfile) {
            showDialog(localize(@"Error", nil), @"This Java runtime is selected by a Minecraft profile. Change that Java selection before deleting it.");
            return;
        }
        const char *home = getenv("AME_HOME");
        if (home == NULL) {
            showDialog(localize(@"Error", nil), @"The launcher data directory is not available.");
            return;
        }
        NSError *error = nil;
        NSString *directory = [[[NSString stringWithUTF8String:home] stringByAppendingPathComponent:@"java_runtimes"] stringByAppendingPathComponent:runtimeName];
        [NSFileManager.defaultManager removeItemAtPath:directory error:&error];
        if(!error) {
            [self removeRuntimeAtIndexPath:indexPath];
            [self.tableView reloadData];
        } else {
            showDialog(localize(@"Error", nil), error.localizedDescription);
        }
    }];
    UIAlertAction *cancel = [UIAlertAction actionWithTitle:localize(@"Cancel", nil) style:UIAlertActionStyleCancel handler:nil];
    [confirmAlert addAction:cancel];
    [confirmAlert addAction:ok];
    [self presentViewController:confirmAlert animated:YES completion:nil];
}

- (UITableViewCellEditingStyle)tableView:(UITableView *)tableView editingStyleForRowAtIndexPath:(NSIndexPath *)indexPath
{
    if (indexPath.section >= self.sortedJavaVersions.count) return UITableViewCellEditingStyleNone;
    NSNumber *version = self.sortedJavaVersions[indexPath.section];
    NSString *name = self.javaRuntimes[version][indexPath.row];
    BOOL isInternal = [objc_getAssociatedObject(name, @"internalJRE") boolValue];
    BOOL isInstalling = [objc_getAssociatedObject(name, @"installing") boolValue] && currentProgressView.fractionCompleted > 0.0f;
    if (isInternal || isInstalling) {
        return UITableViewCellEditingStyleNone;
    } else {
        return UITableViewCellEditingStyleDelete;
    }
}

#pragma mark Version parser

- (NSString *)javaVersionForPath:(NSString *)path {
    NSString *releasePath = [path stringByAppendingPathComponent:@"release"];
    NSError *error = nil;
    NSString *content = [NSString stringWithContentsOfFile:releasePath encoding:NSUTF8StringEncoding error:&error];
    if (error || content.length == 0) {
        return [NSString stringWithFormat:@"Error: %@", error.localizedDescription ?: @"Invalid release file"];
    }

    for (NSString *line in [content componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet]) {
        if (![line hasPrefix:@"JAVA_VERSION="]) continue;
        NSString *version = [line substringFromIndex:@"JAVA_VERSION=".length];
        if (version.length >= 2 && [version hasPrefix:@"\""] && [version hasSuffix:@"\""]) {
            version = [version substringWithRange:NSMakeRange(1, version.length - 2)];
        }
        if (version.length > 0) return version;
    }
    return @"Error: JAVA_VERSION is missing";
}

- (NSNumber *)majorVersionForFullVersion:(NSString *)version {
    if ([version hasPrefix:@"1.8.0"]) {
        return @8;
    } else if ([version hasPrefix:@"Error: "]){
        return @(INVALID_JRE);
    } else {
        return @([version componentsSeparatedByString:@"."][0].intValue);
    }
}
- (NSNumber *)majorVersionForPath:(NSString *)path {
    return [self majorVersionForFullVersion:[self javaVersionForPath:path]];
}

- (void)addRuntimePath:(NSString *)path markInternal:(BOOL)markInternal {
    NSNumber *majorVer = [self majorVersionForPath:path];
    if (!self.javaRuntimes[majorVer]) {
        self.javaRuntimes[majorVer] = [NSMutableArray new];
        [self.sortedJavaVersions addObject:majorVer];
        [self.sortedJavaVersions sortUsingSelector:@selector(compare:)];
    }

    NSString *file = path.lastPathComponent;
    objc_setAssociatedObject(file, @"internalJRE", @(markInternal), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (!markInternal) {
        NSString *installingDir = [path stringByAppendingPathComponent:@".installing"];
        BOOL markInstalling = [NSFileManager.defaultManager fileExistsAtPath:installingDir isDirectory:nil];
        objc_setAssociatedObject(file, @"installing", @(markInstalling), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }

    if (![self.javaRuntimes[majorVer] containsObject:file]) {
        [self.javaRuntimes[majorVer] addObject:file];
    }

    // Imported runtimes must also become visible in profile Java pickers.
    // Preserve an existing selection; choose the first discovered runtime only
    // when that major version does not yet have a selected entry.
    if (majorVer.integerValue > 0 && majorVer.integerValue != INVALID_JRE &&
        self.selectedRuntimes[majorVer.stringValue].length == 0) {
        self.selectedRuntimes[majorVer.stringValue] = markInternal ? @"internal" : file;
        setPrefObject(@"java.java_homes", self.selectedRuntimes);
    }
}

- (void)removeRuntimeAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [self.tableView cellForRowAtIndexPath:indexPath];
    NSNumber *version = self.sortedJavaVersions[indexPath.section];
    NSString *name = self.javaRuntimes[version][indexPath.row];

    [self.javaRuntimes[version] removeObject:name];
    if (self.javaRuntimes[version].count == 0) {
        [self.javaRuntimes removeObjectForKey:version];
        [self.selectedRuntimes removeObjectForKey:version.stringValue];
        [self.sortedJavaVersions removeObject:version];
    } else if (cell.accessoryType == UITableViewCellAccessoryCheckmark) {
        self.selectedRuntimes[version.stringValue] = self.javaRuntimes[version][0];
    }

    setPrefObject(@"java.java_homes", self.selectedRuntimes);
}

- (void)listJREInPath:(NSString *)path markInternal:(BOOL)markInternal {
    NSFileManager *fm = NSFileManager.defaultManager;
    NSArray *files = [fm contentsOfDirectoryAtPath:path error:nil];
    BOOL isDir;
    for (NSString *file in files) {
        NSString *rtPath = [path stringByAppendingPathComponent:file];
        [fm fileExistsAtPath:rtPath isDirectory:&isDir];
        if (isDir) {
            [self addRuntimePath:rtPath markInternal:markInternal];
        }
    }
}

#pragma mark Extract tar.xz

+ (NSDictionary *)parseRuntimeInfo:(NSString *)path {
    NSError *error = nil;
    NSString *releaseFile = [path stringByAppendingPathComponent:@"release"];
    NSString *content = [NSString stringWithContentsOfFile:releaseFile encoding:NSUTF8StringEncoding error:&error];
    if (error || content.length == 0) {
        return @{@"Error": error.localizedDescription ?: @"The runtime release file is empty."};
    }

    NSMutableDictionary *dict = [NSMutableDictionary new];
    for (NSString *line in [content componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet]) {
        if (line.length == 0) continue;
        NSRange separator = [line rangeOfString:@"="];
        if (separator.location == NSNotFound || separator.location == 0 || separator.location + 1 >= line.length) continue;

        NSString *key = [line substringToIndex:separator.location];
        NSString *value = [line substringFromIndex:separator.location + 1];
        if (value.length >= 2 && [value hasPrefix:@"\""] && [value hasSuffix:@"\""]) {
            value = [value substringWithRange:NSMakeRange(1, value.length - 2)];
        }
        dict[key] = value;
    }

    if (dict.count == 0) return @{@"Error": @"The runtime release file contains no valid metadata."};
    return dict;
}

+ (NSString *)validateRuntimeInfo:(NSString *)path {
    NSDictionary *dict = [self parseRuntimeInfo:path];

    if (dict[@"Error"]) {
        return dict[@"Error"];
    } else if (![dict[@"OS_ARCH"] isEqualToString:@"aarch64"]) {
        return [NSString stringWithFormat:@"Wrong runtime architecture: %@ (need aarch64)", dict[@"OS_ARCH"]];
    } else if (![dict[@"OS_NAME"] isEqualToString:@"Darwin"]) {
        return [NSString stringWithFormat:@"Wrong runtime platform: %@ (need Darwin)", dict[@"OS_NAME"]];
    }

    // Validation is deliberately side-effect free. Callers activate the runtime only
    // after the complete archive has been extracted and the install folder is committed.
    return nil;
}

+ (NSString *)lzmaErrorDescriptionForCode:(int)code {
    switch (code) {
        case LZMA_MEM_ERROR:
            return @"Memory allocation failed";
        case LZMA_FORMAT_ERROR:
            return @"The input is not in the .xz format";
        case LZMA_OPTIONS_ERROR:
            return @"Unsupported compression options";
        case LZMA_DATA_ERROR:
            return @"Compressed file is corrupt";
        case LZMA_BUF_ERROR:
            return @"Compressed file is truncated or otherwise corrupt";
        default:
            return @"Unknown error, possibly a bug";
    }
}

// Reference: https://github.com/xz-mirror/xz/blob/master/doc/examples/02_decompress.c
+ (NSString *)extractTarXZ:(NSString *)inPath to:(NSString *)outPath progress:(NSProgress *)progress fileProgress:(NSProgress *)fileProgress fileCallback:(void(^)(NSString* name))fileCallback {
    NSString *installingDir = [outPath stringByAppendingPathComponent:@".installing"];
    [NSFileManager.defaultManager createDirectoryAtPath:installingDir withIntermediateDirectories:YES attributes:nil error:nil];

    NSInputStream *inFile = [NSInputStream inputStreamWithFileAtPath:inPath];
    [inFile open];

    NSString *msg = nil;
    lzma_stream strm = LZMA_STREAM_INIT;
    lzma_action action = LZMA_RUN;
    uint8_t inbuf[BUFSIZ], outbuf[512];

    lzma_ret ret = lzma_stream_decoder(&strm, UINT64_MAX, LZMA_CONCATENATED);
    if (ret != LZMA_OK) {
        NSString *error = [self lzmaErrorDescriptionForCode:ret];
        lzma_end(&strm);
        [inFile close];
        [NSFileManager.defaultManager removeItemAtPath:outPath error:nil];
        return error;
    }

    strm.next_in = NULL;
    strm.avail_in = 0;
    strm.next_out = outbuf;
    strm.avail_out = sizeof(outbuf);

    TarHeader currFileHeader;
    NSString *currFileName;
    NSString *currFilePath;
    NSOutputStream *currFileOut;
    NSMutableDictionary<NSString *, NSNumber *> *directoryModes = [NSMutableDictionary new];
    mode_t currFileMode = 0644;
    NSUInteger currFileOff, currFileSize;
    NSUInteger skippedMetadataBlocks = 0;

    while (!progress.cancelled) {
        if (strm.avail_in == 0 && inFile.hasBytesAvailable) {
            strm.next_in = inbuf;
            strm.avail_in = [inFile read:inbuf maxLength:sizeof(inbuf)];

            if (strm.avail_in == -1) {
                msg = inFile.streamError.localizedDescription;
                break;
            }

            if (!inFile.hasBytesAvailable) {
                action = LZMA_FINISH;
            }
        }

        ret = lzma_code(&strm, action);
        if (strm.avail_out == 0 || ret == LZMA_STREAM_END) {
            if (currFileOut) {
                size_t remaining = currFileSize - currFileOff;
                size_t write_size = MIN(sizeof(outbuf), remaining);
                currFileOff += write_size;
                // Avoid overloading the main queue
                if (currFileOff % 102400 == 0) {
                    dispatch_async(dispatch_get_main_queue(), ^{
                        fileProgress.completedUnitCount = currFileOff;
                        fileCallback(currFileName);
                    });
                }
                if ([currFileOut write:outbuf maxLength:write_size] != write_size) {
                    msg = [NSString stringWithFormat:@"%s: %@", currFileHeader.name, currFileOut.streamError];
                    break;
                } else if (currFileOff >= currFileSize) {
                    [currFileOut close];
                    currFileOut = nil;
                    if (chmod(currFilePath.fileSystemRepresentation, currFileMode) != 0) {
                        msg = [NSString stringWithFormat:@"Could not preserve runtime file permissions for %@.", currFileName];
                        goto cleanup;
                    }
                    if ([currFileName isEqualToString:@"release"]) {
                        msg = [LauncherPrefManageJREViewController validateRuntimeInfo:outPath];
                        if (msg) goto cleanup;
                    }
                }
            } else {
                if (skippedMetadataBlocks > 0) {
                    skippedMetadataBlocks--;
                    strm.next_out = outbuf;
                    strm.avail_out = sizeof(outbuf);
                    progress.completedUnitCount = strm.total_in;
                    continue;
                }

                memcpy(&currFileHeader, outbuf, sizeof(outbuf));
                if (currFileHeader.name[0] == '\0') {
                    // End of the tar archive.
                    break;
                }

                size_t nameLength = strnlen(currFileHeader.name, sizeof(currFileHeader.name));
                size_t prefixLength = strnlen(currFileHeader.prefix, sizeof(currFileHeader.prefix));
                NSString *namePart = [[NSString alloc] initWithBytes:currFileHeader.name
                                                               length:nameLength
                                                             encoding:NSUTF8StringEncoding];
                NSString *prefixPart = prefixLength > 0
                    ? [[NSString alloc] initWithBytes:currFileHeader.prefix length:prefixLength encoding:NSUTF8StringEncoding]
                    : @"";
                NSString *entryName = prefixPart.length > 0
                    ? [prefixPart stringByAppendingPathComponent:namePart ?: @""]
                    : namePart;
                if (entryName.length == 0 || namePart == nil || (prefixLength > 0 && prefixPart == nil)) {
                    msg = @"The runtime archive contains an invalid file name.";
                    goto cleanup;
                }

                NSString *relativePath = entryName.stringByStandardizingPath;
                if (relativePath.isAbsolutePath || [relativePath.pathComponents containsObject:@".."]) {
                    msg = @"The runtime archive contains a path that escapes its install directory.";
                    goto cleanup;
                }
                if ([relativePath isEqualToString:@"."] && currFileHeader.typeflag == '5') {
                    strm.next_out = outbuf;
                    strm.avail_out = sizeof(outbuf);
                    progress.completedUnitCount = strm.total_in;
                    continue;
                }

                NSString *rootPath = outPath.stringByStandardizingPath;
                NSString *absPath = [rootPath stringByAppendingPathComponent:relativePath];
                NSString *rootPrefix = [rootPath stringByAppendingString:@"/"];
                if (![absPath hasPrefix:rootPrefix]) {
                    msg = @"The runtime archive contains an invalid destination path.";
                    goto cleanup;
                }

                NSError *error = nil;
                switch (currFileHeader.typeflag) {
                    case '0':
                    case '\0': { // Regular file
                        currFileName = relativePath;
                        currFilePath = absPath;
                        currFileOff = fileProgress.completedUnitCount = 0;
                        currFileSize = fileProgress.totalUnitCount = strtol(currFileHeader.size, NULL, 8);
                        currFileMode = (mode_t)strtol(currFileHeader.mode, NULL, 8) & 0777;
                        if (currFileMode == 0) currFileMode = 0644;
                        NSLog(@"[RuntimeUnpack] Extracting %@", currFileName);
                        dispatch_async(dispatch_get_main_queue(), ^{
                            fileCallback(currFileName);
                        });

                        NSString *parentDirectory = absPath.stringByDeletingLastPathComponent;
                        if (![NSFileManager.defaultManager createDirectoryAtPath:parentDirectory
                                                      withIntermediateDirectories:YES
                                                                       attributes:nil
                                                                            error:&error]) {
                            msg = error.localizedDescription ?: @"Could not create a runtime directory.";
                            goto cleanup;
                        }
                        currFileOut = [NSOutputStream outputStreamToFileAtPath:absPath append:NO];
                        [currFileOut open];
                        if (currFileOut.streamStatus == NSStreamStatusError) {
                            msg = currFileOut.streamError.localizedDescription ?: @"Could not open a runtime file for writing.";
                            goto cleanup;
                        }
                        if (currFileSize == 0) {
                            [currFileOut close];
                            currFileOut = nil;
                            if (chmod(absPath.fileSystemRepresentation, currFileMode) != 0) {
                                msg = [NSString stringWithFormat:@"Could not preserve runtime file permissions for %@.", relativePath];
                                goto cleanup;
                            }
                        }
                    } break;
                    case '2': { // Symbolic link
                        size_t linkLength = strnlen(currFileHeader.linkname, sizeof(currFileHeader.linkname));
                        NSString *linkTarget = [[NSString alloc] initWithBytes:currFileHeader.linkname
                                                                        length:linkLength
                                                                      encoding:NSUTF8StringEncoding];
                        if (linkTarget.length == 0 || linkTarget.isAbsolutePath) {
                            msg = @"The runtime archive contains an invalid symbolic link.";
                            goto cleanup;
                        }
                        NSString *resolvedLink = [[[absPath stringByDeletingLastPathComponent]
                            stringByAppendingPathComponent:linkTarget] stringByStandardizingPath];
                        if (![resolvedLink hasPrefix:rootPrefix]) {
                            msg = @"A runtime symbolic link points outside the install directory.";
                            goto cleanup;
                        }
                        NSString *parentDirectory = absPath.stringByDeletingLastPathComponent;
                        if (![NSFileManager.defaultManager createDirectoryAtPath:parentDirectory
                                                      withIntermediateDirectories:YES
                                                                       attributes:nil
                                                                            error:&error]) {
                            msg = error.localizedDescription ?: @"Could not create a symbolic-link directory.";
                            goto cleanup;
                        }
                        if (symlink(linkTarget.UTF8String, absPath.UTF8String) != 0 && errno != EEXIST) {
                            msg = [NSString stringWithFormat:@"Could not create runtime symbolic link %@.", relativePath];
                            goto cleanup;
                        }
                    } break;
                    case '5': { // Directory
                        [NSFileManager.defaultManager createDirectoryAtPath:absPath
                                                withIntermediateDirectories:YES
                                                                 attributes:nil
                                                                      error:&error];
                        if (error) {
                            msg = [NSString stringWithFormat:@"%@: %@", relativePath, error.localizedDescription];
                            goto cleanup;
                        }
                        mode_t directoryMode = (mode_t)strtol(currFileHeader.mode, NULL, 8) & 0777;
                        if (directoryMode == 0) directoryMode = 0755;
                        directoryModes[absPath] = @(directoryMode);
                    } break;
                    case 'x':
                    case 'g': { // PAX extended metadata: skip its 512-byte padded payload.
                        unsigned long long metadataSize = strtoull(currFileHeader.size, NULL, 8);
                        if (metadataSize > (unsigned long long)NSUIntegerMax - 511ULL) {
                            msg = @"The runtime archive contains an invalid extended metadata size.";
                            goto cleanup;
                        }
                        skippedMetadataBlocks = (NSUInteger)((metadataSize + 511ULL) / 512ULL);
                    } break;
                    default:
                        msg = [NSString stringWithFormat:@"Unsupported runtime archive entry type: %c", currFileHeader.typeflag];
                        goto cleanup;
                }
            }

            strm.next_out = outbuf;
            strm.avail_out = sizeof(outbuf);

            progress.completedUnitCount = strm.total_in;
        }

        if (ret == LZMA_STREAM_END) {
            if (currFileOut != nil || skippedMetadataBlocks > 0) {
                msg = @"The runtime archive ended before a file or metadata entry was complete.";
            }
            break;
        } else if (ret != LZMA_OK) {
            msg = [self lzmaErrorDescriptionForCode:ret];
            break;
        }
    }

cleanup:
    if (!msg && !progress.cancelled) {
        NSArray<NSString *> *directories = [directoryModes.allKeys sortedArrayUsingComparator:^NSComparisonResult(NSString *left, NSString *right) {
            NSUInteger leftDepth = left.pathComponents.count;
            NSUInteger rightDepth = right.pathComponents.count;
            if (leftDepth > rightDepth) return NSOrderedAscending;
            if (leftDepth < rightDepth) return NSOrderedDescending;
            return NSOrderedSame;
        }];
        for (NSString *directoryPath in directories) {
            mode_t directoryMode = (mode_t)[directoryModes[directoryPath] unsignedIntValue];
            if (chmod(directoryPath.fileSystemRepresentation, directoryMode) != 0) {
                msg = [NSString stringWithFormat:@"Could not preserve runtime directory permissions for %@.", directoryPath.lastPathComponent];
                break;
            }
        }
    }

    if (msg || progress.cancelled) {
        [NSFileManager.defaultManager removeItemAtPath:outPath error:nil];
    } else {
        [NSFileManager.defaultManager removeItemAtPath:installingDir error:nil];
    }
    lzma_end(&strm);
    [inFile close];
    [currFileOut close];
    return msg;
}

@end
