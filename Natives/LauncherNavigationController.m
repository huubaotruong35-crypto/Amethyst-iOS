#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import "authenticator/BaseAuthenticator.h"
#import "AFNetworking.h"
#import "ALTServerConnection.h"
#import "CustomControlsViewController.h"
#import "DownloadProgressViewController.h"
#import "JavaGUIViewController.h"
#import "LauncherMenuViewController.h"
#import "LauncherNavigationController.h"
#import "LauncherFileManagerViewController.h"
#import "LauncherPreferences.h"
#import "MinecraftResourceDownloadTask.h"
#import "MinecraftResourceUtils.h"
#import "PickTextField.h"
#import "PLPickerView.h"
#import "PLProfiles.h"
#import "UIKit+AFNetworking.h"
#import "UIKit+hook.h"
#import "ios_uikit_bridge.h"
#import "utils.h"
#import "ZLauncherTheme.h"
#import "ZLauncherGameDataUtils.h"

#import <objc/runtime.h>
#include <sys/time.h>

#define AUTORESIZE_MASKS UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleRightMargin

static void *ProgressObserverContext = &ProgressObserverContext;

static BOOL IsTransientOfflineNetworkError(NSError *error) {
    if (![error.domain isEqualToString:NSURLErrorDomain]) return NO;

    switch (error.code) {
        case NSURLErrorNotConnectedToInternet:
        case NSURLErrorTimedOut:
        case NSURLErrorCannotFindHost:
        case NSURLErrorCannotConnectToHost:
        case NSURLErrorNetworkConnectionLost:
        case NSURLErrorDNSLookupFailed:
        case NSURLErrorDataNotAllowed:
        case NSURLErrorInternationalRoamingOff:
            return YES;
        default:
            return NO;
    }
}

@interface LauncherNavigationController () <UIDocumentPickerDelegate, UIPickerViewDataSource, PLPickerViewDelegate, UIPopoverPresentationControllerDelegate> {
}

@property(nonatomic) MinecraftResourceDownloadTask* task;
@property(nonatomic) UINavigationController* progressVC;
@property(nonatomic) NSArray* globalToolbarItems;
@property(nonatomic) PLPickerView* versionPickerView;
@property(nonatomic) PickTextField* versionTextField;
@property(nonatomic) UIButton* buttonInstall;
@property(nonatomic) UIBarButtonItem* buttonInstallItem;
@property(nonatomic) int profileSelectedAt;

@end

@implementation LauncherNavigationController

- (UIInterfaceOrientationMask)supportedInterfaceOrientations {
    return UIInterfaceOrientationMaskLandscape;
}

- (BOOL)shouldAutorotate {
    return YES;
}

- (void)viewDidLoad
{
    [super viewDidLoad];

    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(applyZLauncherAppearance) name:ZLauncherThemeDidChangeNotification object:nil];
    [self applyZLauncherAppearance];

    if ([self respondsToSelector:@selector(setNeedsUpdateOfScreenEdgesDeferringSystemGestures)]) {
        [self setNeedsUpdateOfScreenEdgesDeferringSystemGestures];
    }
    UIToolbar *targetToolbar = self.toolbar;
    BOOL hasLiquidGlass = ZLIsLiquidGlassEnabled();
    
    if(hasLiquidGlass) {
        self.versionTextField = [[PickTextField alloc] initWithFrame:CGRectMake(0, 0, MIN(self.view.frame.size.width,self.view.frame.size.height)*0.8 - 40, 36)];
        self.progressViewMain = [[UIProgressView alloc] initWithFrame:CGRectMake(20, -5, self.versionTextField.frame.size.width-40, 0)];
    } else {
        self.versionTextField = [[PickTextField alloc] initWithFrame:CGRectMake(4, 4, self.toolbar.frame.size.width * 0.8 - 8, self.toolbar.frame.size.height - 8)];
        self.progressViewMain = [[UIProgressView alloc] initWithFrame:CGRectMake(0, 0, targetToolbar.frame.size.width, 0)];
    }
    [self.versionTextField addTarget:self.versionTextField action:@selector(resignFirstResponder) forControlEvents:UIControlEventEditingDidEndOnExit];
    self.versionTextField.autoresizingMask = AUTORESIZE_MASKS;
    self.versionTextField.placeholder = @"Choose installation";
    self.versionTextField.backgroundColor = ZLThemeSurfaceColor();
    self.versionTextField.textColor = ZLThemeTextColor();
    self.versionTextField.tintColor = ZLThemePrimaryColor();
    self.versionTextField.font = [UIFont systemFontOfSize:14.0 weight:UIFontWeightMedium];
    self.versionTextField.layer.cornerRadius = 15.0;
    self.versionTextField.layer.cornerCurve = kCACornerCurveContinuous;
    self.versionTextField.layer.borderWidth = 1.0;
    self.versionTextField.layer.borderColor = ZLThemeOutlineColor().CGColor;
    self.versionTextField.clipsToBounds = YES;
    self.versionTextField.leftView = [[UIImageView alloc] initWithFrame:CGRectMake(0, 0, 40, 40)];
    self.versionTextField.rightView = [[UIImageView alloc] initWithImage:[[UIImage imageNamed:@"SpinnerArrow"] _imageWithSize:CGSizeMake(30, 30)]];
    self.versionTextField.rightView.frame = CGRectMake(0, 0, self.versionTextField.frame.size.height * 0.9, self.versionTextField.frame.size.height * 0.9);
    self.versionTextField.leftViewMode = UITextFieldViewModeAlways;
    self.versionTextField.rightViewMode = UITextFieldViewModeAlways;
    self.versionTextField.textAlignment = NSTextAlignmentCenter;

    self.versionPickerView = [[PLPickerView alloc] init];
    self.versionPickerView.delegate = self;
    self.versionPickerView.dataSource = self;

    [self reloadProfileList];

    self.versionTextField.inputView = self.versionPickerView;
    [self.versionTextField setupDoneButtonWithTarget:self action:@selector(versionClosePicker)];

    UIView *textFieldContainer = nil;
    if(hasLiquidGlass) {
        textFieldContainer = [[UIView alloc] initWithFrame:self.versionTextField.frame];
        [textFieldContainer addSubview:self.progressViewMain];
        self.buttonInstallItem = [[UIBarButtonItem alloc] initWithTitle:localize(@"Play", nil)
                                                                  style:UIBarButtonItemStylePlain
                                                                 target:self
                                                                 action:@selector(performInstallOrShowDetails:)];
        self.buttonInstallItem.enabled = NO;
        dispatch_async(dispatch_get_main_queue(), ^{
            self.buttonInstallItem.buttonGlassView.backgroundColor = [ZLThemePrimaryColor() colorWithAlphaComponent:0.24];
        });
        [textFieldContainer addSubview:self.versionTextField];
        UIBarButtonItem *textFieldItem = [[UIBarButtonItem alloc] initWithCustomView:textFieldContainer];
        self.globalToolbarItems = @[
            textFieldItem,
            self.buttonInstallItem,
        ];
    } else {
        self.buttonInstall = [UIButton buttonWithType:UIButtonTypeSystem];
        setButtonPointerInteraction(self.buttonInstall);
        [self.buttonInstall setTitle:localize(@"Play", nil) forState:UIControlStateNormal];
        self.buttonInstall.autoresizingMask = AUTORESIZE_MASKS;
        self.buttonInstall.backgroundColor = ZLThemePrimaryColor();
        self.buttonInstall.layer.cornerRadius = 16.0;
        self.buttonInstall.layer.cornerCurve = kCACornerCurveContinuous;
        self.buttonInstall.titleLabel.font = [UIFont systemFontOfSize:15.0 weight:UIFontWeightBold];
        self.buttonInstall.contentEdgeInsets = UIEdgeInsetsMake(0.0, 18.0, 0.0, 18.0);
        self.buttonInstall.frame = CGRectMake(self.toolbar.frame.size.width * 0.8, 4, self.toolbar.frame.size.width * 0.2, self.toolbar.frame.size.height - 8);
        self.buttonInstall.tintColor = UIColor.whiteColor;
        self.buttonInstall.enabled = NO;
        [self.buttonInstall addTarget:self action:@selector(performInstallOrShowDetails:) forControlEvents:UIControlEventPrimaryActionTriggered];
        [targetToolbar addSubview:self.progressViewMain];
        [targetToolbar addSubview:self.versionTextField];
        [targetToolbar addSubview:self.buttonInstall];
    }
    
    self.progressViewMain.autoresizingMask = AUTORESIZE_MASKS;
    self.progressViewMain.hidden = YES;
    self.progressText = [[UILabel alloc] initWithFrame:self.versionTextField.frame];
    self.progressText.adjustsFontSizeToFitWidth = YES;
    self.progressText.autoresizingMask = AUTORESIZE_MASKS;
    self.progressText.font = [self.progressText.font fontWithSize:16];
    self.progressText.textAlignment = NSTextAlignmentCenter;
    self.progressText.userInteractionEnabled = NO;
    
    if(hasLiquidGlass) {
        [textFieldContainer addSubview:self.progressText];
    } else {
        [targetToolbar addSubview:self.progressText];
    }

    [self fetchRemoteVersionList];
    [NSNotificationCenter.defaultCenter addObserver:self
        selector:@selector(receiveNotification:) 
        name:@"InstallModpack"
        object:nil];
    [NSNotificationCenter.defaultCenter addObserver:self
        selector:@selector(receiveNotification:)
        name:@"ImportLocalModpackArchive"
        object:nil];

    if ([BaseAuthenticator.current isKindOfClass:MicrosoftAuthenticator.class]) {
        // Perform token refreshment on startup
        [self setInteractionEnabled:NO forDownloading:NO];
        id callback = ^(id status, BOOL success) {
            NSError *networkError = [status isKindOfClass:NSError.class] ? (NSError *)status : nil;
            BOOL canContinueOffline = !success && IsTransientOfflineNetworkError(networkError);

            dispatch_async(dispatch_get_main_queue(), ^{
                if (status == nil && success) {
                    [self setInteractionEnabled:YES forDownloading:NO];
                    return;
                }

                if (!success) {
                    // A failed refresh must never leave the whole launcher permanently disabled.
                    [self setInteractionEnabled:YES forDownloading:NO];

                    if (canContinueOffline) {
                        self.progressText.text = @"Offline mode - saved account";
                        showDialog(@"Offline mode",
                                   @"The saved account could not refresh because the network is unavailable. Z Launcher can still start already-installed game files. Online servers that require Microsoft authentication need an internet connection.");
                    } else {
                        self.progressText.text = @"Account needs attention";
                        showDialog(localize(@"Error", nil), [status description] ?: @"The saved account could not be refreshed.");
                    }
                    return;
                }

                self.progressText.text = [status description];
            });
        };
        [BaseAuthenticator.current refreshTokenWithCallback:callback];
    }
}

- (void)setViewControllers:(NSArray<UIViewController *> *)viewControllers animated:(BOOL)animated {
    [super setViewControllers:viewControllers animated:animated];
    if (!viewControllers.firstObject.toolbarItems && self.globalToolbarItems) {
        viewControllers.firstObject.toolbarItems = self.globalToolbarItems;
    }
}

- (NSString *)selectedProfileGameDirectoryWithError:(NSError **)error {
    NSDictionary *profile = PLProfiles.current.selectedProfile ?: @{};
    return [ZLauncherGameDataUtils gameDataDirectoryForProfile:profile error:error];
}

- (BOOL)isVersionInstalled:(NSString *)versionId inGameDirectory:(NSString *)gameDirectory {
    NSCharacterSet *validCharacters = [NSCharacterSet characterSetWithCharactersInString:@"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._-"];
    if (versionId.length == 0 || gameDirectory.length == 0 ||
        [versionId rangeOfCharacterFromSet:validCharacters.invertedSet].location != NSNotFound ||
        [versionId isEqualToString:@"."] || [versionId isEqualToString:@".."]) return NO;
    NSString *versionDirectory = [[gameDirectory stringByAppendingPathComponent:[NSString stringWithFormat:@"versions/%@", versionId]] stringByStandardizingPath];
    if (![ZLauncherGameDataUtils isPath:versionDirectory insideDirectory:gameDirectory]) return NO;
    BOOL isDirectory = NO;
    return [NSFileManager.defaultManager fileExistsAtPath:versionDirectory isDirectory:&isDirectory] && isDirectory;
}

- (void)fetchLocalVersionList {
    if (!localVersionList) {
        localVersionList = [NSMutableArray new];
    }
    [localVersionList removeAllObjects];

    NSError *pathError = nil;
    NSString *gameDirectory = [self selectedProfileGameDirectoryWithError:&pathError];
    if (gameDirectory.length == 0) {
        NSDebugLog(@"[VersionList] Cannot read versions for the selected profile: %@", pathError.localizedDescription ?: @"invalid installation path");
        return;
    }

    NSFileManager *fileManager = [NSFileManager defaultManager];
    NSString *versionPath = [[gameDirectory stringByAppendingPathComponent:@"versions"] stringByStandardizingPath];
    if (![ZLauncherGameDataUtils isPath:versionPath insideDirectory:gameDirectory]) return;
    NSArray *list = [fileManager contentsOfDirectoryAtPath:versionPath error:nil];
    for (NSString *versionId in list) {
        if (![self isVersionInstalled:versionId inGameDirectory:gameDirectory]) continue;
        [localVersionList addObject:@{
            @"id": versionId,
            @"type": @"custom"
        }];
    }
}

- (void)fetchRemoteVersionList {
    [(id)(self.buttonInstall ?: self.buttonInstallItem) setEnabled:NO];
    remoteVersionList = @[
        @{@"id": @"latest-release", @"type": @"release"},
        @{@"id": @"latest-snapshot", @"type": @"snapshot"}
    ].mutableCopy;

    AFHTTPSessionManager *manager = [AFHTTPSessionManager manager];
    [manager GET:@"https://piston-meta.mojang.com/mc/game/version_manifest_v2.json" parameters:nil headers:nil progress:^(NSProgress * _Nonnull progress) {
        self.progressViewMain.progress = progress.fractionCompleted;
    } success:^(NSURLSessionTask *task, NSDictionary *responseObject) {
        [remoteVersionList addObjectsFromArray:responseObject[@"versions"]];
        NSDebugLog(@"[VersionList] Got %d versions", remoteVersionList.count);
        setPrefObject(@"internal.latest_version", responseObject[@"latest"]);
        [(id)(self.buttonInstall ?: self.buttonInstallItem) setEnabled:YES];
    } failure:^(NSURLSessionTask *operation, NSError *error) {
        NSDebugLog(@"[VersionList] Warning: Unable to fetch version list: %@", error.localizedDescription);
        [(id)(self.buttonInstall ?: self.buttonInstallItem) setEnabled:YES];
    }];
}

// Invoked by: startup, instance change event
- (void)reloadProfileList {
    // Reload launcher_profiles.json before resolving the selected profile's own game directory.
    [PLProfiles updateCurrent];
    // Reload local versions from this installation, not the shared GAME_DIR root.
    [self fetchLocalVersionList];
    [self.versionPickerView reloadAllComponents];
    // Reload selected profile info
    self.profileSelectedAt = [PLProfiles.current.profiles.allKeys indexOfObject:PLProfiles.current.selectedProfileName];
    if (self.profileSelectedAt == -1) {
        // This instance has no profiles?
        return;
    }
    [self.versionPickerView selectRow:self.profileSelectedAt inComponent:0 animated:NO];
    [self pickerView:self.versionPickerView didSelectRow:self.profileSelectedAt inComponent:0];
}

#pragma mark - Options
- (void)enterFileManager {
    NSError *error = nil;
    NSString *gameDirectory = [self selectedProfileGameDirectoryWithError:&error];
    if (gameDirectory.length == 0) {
        showDialog(@"Files unavailable",
                   error.localizedDescription ?: @"Select a valid Minecraft installation before opening its files.");
        return;
    }

    LauncherFileManagerViewController *fileManager =
        [[LauncherFileManagerViewController alloc] initWithRootDirectory:gameDirectory
                                                       currentDirectory:gameDirectory];
    fileManager.hidesBottomBarWhenPushed = YES;
    [self pushViewController:fileManager animated:YES];
}

- (void)enterCustomControls {
    CustomControlsViewController *vc = [[CustomControlsViewController alloc] init];
    vc.modalPresentationStyle = UIModalPresentationOverFullScreen;
    vc.setDefaultCtrl = ^(NSString *name){
        setPrefObject(@"control.default_ctrl", name);
    };
    vc.getDefaultCtrl = ^{
        return getPrefObject(@"control.default_ctrl");
    };
    [self presentViewController:vc animated:YES completion:nil];
}

- (void)enterModInstaller {
    UIDocumentPickerViewController *documentPicker = [[UIDocumentPickerViewController alloc]
        initForOpeningContentTypes:@[[UTType typeWithMIMEType:@"application/java-archive"]]
        asCopy:YES];
    documentPicker.delegate = self;
    documentPicker.modalPresentationStyle = UIModalPresentationFormSheet;
    [self presentViewController:documentPicker animated:YES completion:nil];
}

- (void)enterModInstallerWithPath:(NSString *)path hitEnterAfterWindowShown:(BOOL)hitEnter {
    JavaGUIViewController *vc = [[JavaGUIViewController alloc] init];
    vc.filepath = path;
    vc.hitEnterAfterWindowShown = hitEnter;
    if (!vc.requiredJavaVersion) {
        return;
    }
    [self invokeAfterJITEnabled:^{
        vc.modalPresentationStyle = UIModalPresentationFullScreen;
        NSLog(@"[ModInstaller] launching %@", vc.filepath);
        [self presentViewController:vc animated:YES completion:nil];
    }];
}

- (void)documentPicker:(UIDocumentPickerViewController *)controller didPickDocumentAtURL:(NSURL *)url {
    [self enterModInstallerWithPath:url.path hitEnterAfterWindowShown:NO];
}

- (void)setInteractionEnabled:(BOOL)enabled forDownloading:(BOOL)downloading {
    self.versionTextField.alpha = enabled ? 1 : 0.2;
    self.versionTextField.enabled = enabled;
    self.progressViewMain.hidden = enabled;
    self.progressText.text = nil;
    if (downloading) {
        if(self.buttonInstall) {
            [self.buttonInstall setTitle:localize(enabled ? @"Play" : @"Details", nil) forState:UIControlStateNormal];
            self.buttonInstall.enabled = YES;
        } else {
            self.buttonInstallItem.title = localize(enabled ? @"Play" : @"Details", nil);
            self.buttonInstallItem.enabled = YES;
        }
    } else {
        self.buttonInstall.enabled = enabled;
        self.buttonInstallItem.enabled = enabled;
    }
    UIApplication.sharedApplication.idleTimerDisabled = !enabled;
}


- (BOOL)validateRequiredModpackLoaderForProfile:(NSDictionary *)profile errorMessage:(NSString **)errorMessage {
    NSString *requiredVersionID = [profile[@"zlauncher.requiredLoaderVersionID"] isKindOfClass:NSString.class]
        ? profile[@"zlauncher.requiredLoaderVersionID"] : @"";
    if (requiredVersionID.length == 0) return YES;

    NSString *loaderType = [profile[@"zlauncher.requiredLoaderType"] isKindOfClass:NSString.class]
        ? profile[@"zlauncher.requiredLoaderType"] : @"mod loader";
    NSString *loaderVersion = [profile[@"zlauncher.requiredLoaderVersion"] isKindOfClass:NSString.class]
        ? profile[@"zlauncher.requiredLoaderVersion"] : @"";
    NSString *selectedVersionID = [profile[@"lastVersionId"] isKindOfClass:NSString.class]
        ? profile[@"lastVersionId"] : @"";

    NSCharacterSet *validCharacters = [NSCharacterSet characterSetWithCharactersInString:
        @"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._+-"];
    BOOL safeVersionID = requiredVersionID.length > 0 &&
        [requiredVersionID rangeOfCharacterFromSet:validCharacters.invertedSet].location == NSNotFound &&
        ![requiredVersionID isEqualToString:@"."] && ![requiredVersionID isEqualToString:@".."];
    if (!safeVersionID || ![selectedVersionID isEqualToString:requiredVersionID]) {
        if (errorMessage) {
            *errorMessage = [NSString stringWithFormat:
                @"This CurseForge modpack requires %@ %@ (%@). Its profile must keep the exact loader version %@ selected. Z Launcher will not silently start the pack with vanilla Minecraft.",
                loaderType, loaderVersion, requiredVersionID, requiredVersionID];
        }
        return NO;
    }

    NSError *directoryError = nil;
    NSString *gameDirectory = [ZLauncherGameDataUtils gameDataDirectoryForProfile:profile error:&directoryError];
    if (gameDirectory.length == 0) {
        if (errorMessage) *errorMessage = directoryError.localizedDescription ?: @"The modpack installation directory is invalid.";
        return NO;
    }

    NSString *versionsDirectory = [[gameDirectory stringByAppendingPathComponent:@"versions"] stringByStandardizingPath];
    NSString *versionDirectory = [[versionsDirectory stringByAppendingPathComponent:requiredVersionID] stringByStandardizingPath];
    NSString *versionJSONPath = [versionDirectory stringByAppendingPathComponent:
        [requiredVersionID stringByAppendingString:@".json"]];
    if (![ZLauncherGameDataUtils isPath:versionsDirectory insideDirectory:gameDirectory] ||
        ![ZLauncherGameDataUtils isPath:versionDirectory insideDirectory:gameDirectory] ||
        ![ZLauncherGameDataUtils isPath:versionJSONPath insideDirectory:gameDirectory]) {
        if (errorMessage) *errorMessage = @"The required mod-loader metadata path is outside this modpack installation.";
        return NO;
    }

    NSDictionary *versionsAttributes = [NSFileManager.defaultManager attributesOfItemAtPath:versionsDirectory error:nil];
    NSDictionary *directoryAttributes = [NSFileManager.defaultManager attributesOfItemAtPath:versionDirectory error:nil];
    NSDictionary *fileAttributes = [NSFileManager.defaultManager attributesOfItemAtPath:versionJSONPath error:nil];
    NSString *resolvedGameDirectory = gameDirectory.stringByResolvingSymlinksInPath.stringByStandardizingPath;
    NSString *resolvedVersionDirectory = versionDirectory.stringByResolvingSymlinksInPath.stringByStandardizingPath;
    if (![ZLauncherGameDataUtils isPath:resolvedVersionDirectory insideDirectory:resolvedGameDirectory] ||
        [versionsAttributes[NSFileType] isEqualToString:NSFileTypeSymbolicLink] ||
        [directoryAttributes[NSFileType] isEqualToString:NSFileTypeSymbolicLink] ||
        ![directoryAttributes[NSFileType] isEqualToString:NSFileTypeDirectory] ||
        [fileAttributes[NSFileType] isEqualToString:NSFileTypeSymbolicLink] ||
        ![fileAttributes[NSFileType] isEqualToString:NSFileTypeRegular]) {
        if (errorMessage) {
            *errorMessage = [NSString stringWithFormat:
                @"This pack needs %@ %@. Install that exact loader into the selected modpack installation first, then press Play again. Its version metadata is not installed yet.",
                loaderType, loaderVersion];
        }
        return NO;
    }

    NSData *jsonData = [NSData dataWithContentsOfFile:versionJSONPath];
    NSError *jsonError = nil;
    id parsedJSON = jsonData ? [NSJSONSerialization JSONObjectWithData:jsonData options:kNilOptions error:&jsonError] : nil;
    NSString *metadataID = [parsedJSON isKindOfClass:NSDictionary.class] && [parsedJSON[@"id"] isKindOfClass:NSString.class]
        ? parsedJSON[@"id"] : @"";
    if (![parsedJSON isKindOfClass:NSDictionary.class] || ![metadataID isEqualToString:requiredVersionID]) {
        if (errorMessage) {
            *errorMessage = [NSString stringWithFormat:
                @"The %@ %@ metadata in this profile is missing or invalid. Open the built-in %@ installer, install this exact version into the selected profile, and try again.",
                loaderType, loaderVersion, loaderType];
        }
        return NO;
    }
    return YES;
}


- (void)launchMinecraft:(UIButton *)sender {
    if (!self.versionTextField.hasText) {
        [self.versionTextField becomeFirstResponder];
        return;
    }

    if (BaseAuthenticator.current == nil) {
        // Present the account selector if none selected
        UIViewController *view = [(UINavigationController *)self.splitViewController.viewControllers[0]
        viewControllers][0];
        [view performSelector:@selector(selectAccount:) withObject:sender];
        return;
    }

    NSDictionary *selectedProfile = PLProfiles.current.profiles[self.versionTextField.text];
    if (![selectedProfile isKindOfClass:NSDictionary.class]) {
        showDialog(localize(@"Error", nil), @"The selected installation profile could not be found.");
        return;
    }
    NSString *loaderError = nil;
    if (![self validateRequiredModpackLoaderForProfile:selectedProfile errorMessage:&loaderError]) {
        showDialog(@"Modpack loader required", loaderError ?: @"Install the required mod loader before launching this modpack.");
        return;
    }

    [self setInteractionEnabled:NO forDownloading:YES];

    NSString *versionId = [selectedProfile[@"lastVersionId"] isKindOfClass:NSString.class]
        ? selectedProfile[@"lastVersionId"] : nil;
    NSDictionary *object = [remoteVersionList filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"(id == %@)", versionId]].firstObject;
    if (!object) {
        object = @{
            @"id": versionId,
            @"type": @"custom"
        };
    }

    NSError *installationPathError = nil;
    NSString *installationGameDirectory = [self selectedProfileGameDirectoryWithError:&installationPathError];
    if (installationGameDirectory.length == 0) {
        [self setInteractionEnabled:YES forDownloading:YES];
        showDialog(localize(@"Error", nil), installationPathError.localizedDescription ?: @"The selected installation folder is invalid.");
        return;
    }

    self.task = [MinecraftResourceDownloadTask new];
    self.task.gameDirectory = installationGameDirectory;
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        __weak LauncherNavigationController *weakSelf = self;
        self.task.handleError = ^{
            dispatch_async(dispatch_get_main_queue(), ^{
                [weakSelf setInteractionEnabled:YES forDownloading:YES];
                weakSelf.task = nil;
                weakSelf.progressVC = nil;
            });
        };
        [self.task downloadVersion:object];
        dispatch_async(dispatch_get_main_queue(), ^{
            self.progressViewMain.observedProgress = self.task.progress;
            [self.task.progress addObserver:self
                forKeyPath:@"fractionCompleted"
                options:NSKeyValueObservingOptionInitial
                context:ProgressObserverContext];
        });
    });
}

- (void)performInstallOrShowDetails:(id)sender {
    BOOL usesBarButtonItem = [sender isKindOfClass:UIBarButtonItem.class];
    if (self.task) {
        if (!self.progressVC) {
            UIViewController *vc = [[DownloadProgressViewController alloc] initWithTask:self.task];
            self.progressVC = [[UINavigationController alloc] initWithRootViewController:vc];
            self.progressVC.modalPresentationStyle = UIModalPresentationPopover;
        } else if (self.progressVC.popoverPresentationController._isDismissing) {
            // FIXME: stock bug? it crashes when users dismisses and presents this vc too fast
            // "UIPopoverPresentationController () should have a non-nil sourceView or barButtonItem set before the presentation occurs."
            return;
        }
        
        if (usesBarButtonItem) {
            self.progressVC.popoverPresentationController.barButtonItem = sender;
        } else {
            self.progressVC.popoverPresentationController.sourceView = sender;
        }
        [self presentViewController:self.progressVC animated:YES completion:nil];
    } else {
        if (usesBarButtonItem) {
            sender = ((UIBarButtonItem *)sender).buttonGlassView;
        }
        [self launchMinecraft:sender];
    }
}

- (void)observeValueForKeyPath:(NSString *)keyPath ofObject:(id)object change:(NSDictionary *)change context:(void *)context {
    if (context != ProgressObserverContext) {
        [super observeValueForKeyPath:keyPath ofObject:object change:change context:context];
        return;
    }

    // Calculate download speed and ETA
    static CGFloat lastMsTime;
    static NSUInteger lastSecTime, lastCompletedUnitCount;
    NSProgress *progress = self.task.textProgress;
    struct timeval tv;
    gettimeofday(&tv, NULL); 
    NSInteger completedUnitCount = self.task.progress.totalUnitCount * self.task.progress.fractionCompleted;
    progress.completedUnitCount = completedUnitCount;
    if (lastSecTime < tv.tv_sec) {
        CGFloat currentTime = tv.tv_sec + tv.tv_usec / 1000000.0;
        NSInteger throughput = (completedUnitCount - lastCompletedUnitCount) / (currentTime - lastMsTime);
        progress.throughput = @(throughput);
        progress.estimatedTimeRemaining = @((progress.totalUnitCount - completedUnitCount) / throughput);
        lastCompletedUnitCount = completedUnitCount;
        lastSecTime = tv.tv_sec;
        lastMsTime = currentTime;
    }

    dispatch_async(dispatch_get_main_queue(), ^{
        self.progressText.text = progress.localizedAdditionalDescription;

        if (!progress.finished) return;
        [self.progressVC dismissViewControllerAnimated:NO completion:nil];

        self.progressViewMain.observedProgress = nil;
        if (self.task.metadata) {
            __block NSDictionary *metadata = self.task.metadata;
            [self invokeAfterJITEnabled:^{
                UIKit_launchMinecraftSurfaceVC(self.view.window, metadata);
            }];
        } else {
            [self reloadProfileList];
        }
        self.task = nil;
        [self setInteractionEnabled:YES forDownloading:YES];
    });
}

- (void)receiveNotification:(NSNotification *)notification {
    BOOL isLocalImport = [notification.name isEqualToString:@"ImportLocalModpackArchive"];
    BOOL isRemoteInstall = [notification.name isEqualToString:@"InstallModpack"];
    if (!isLocalImport && !isRemoteInstall) return;
    NSDictionary *userInfo = [notification.userInfo isKindOfClass:NSDictionary.class] ? notification.userInfo : @{};
    NSString *archivePath = [userInfo[@"archivePath"] isKindOfClass:NSString.class] ? userInfo[@"archivePath"] : nil;
    if (isLocalImport && archivePath.length == 0) {
        showDialog(localize(@"Error", nil), @"The local modpack archive path is missing.");
        return;
    }
    [self setInteractionEnabled:NO forDownloading:YES];
    self.task = [MinecraftResourceDownloadTask new];
    NSString *instancesBase = [ZLauncherGameDataUtils instancesBaseDirectory];
    if (instancesBase.length == 0) {
        self.task = nil;
        [self setInteractionEnabled:YES forDownloading:YES];
        showDialog(localize(@"Error", nil), @"The installations directory is unavailable.");
        if (isLocalImport) [NSFileManager.defaultManager removeItemAtPath:archivePath error:nil];
        return;
    }
    MinecraftResourceDownloadTask *task = self.task;
    __weak LauncherNavigationController *weakSelf = self;
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        task.handleError = ^{
            if (isLocalImport) [NSFileManager.defaultManager removeItemAtPath:archivePath error:nil];
            dispatch_async(dispatch_get_main_queue(), ^{
                [weakSelf setInteractionEnabled:YES forDownloading:YES];
                if (weakSelf.task == task) weakSelf.task = nil;
                weakSelf.progressVC = nil;
                weakSelf.progressViewMain.observedProgress = nil;
            });
        };
        if (isLocalImport) {
            [task importModpackArchiveAtPath:archivePath];
        } else {
            [task downloadModpackFromAPI:notification.object
                                  detail:userInfo[@"detail"]
                                 atIndex:[userInfo[@"index"] unsignedLongValue]];
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            if (weakSelf.task != task || task.progress == nil) return;
            weakSelf.progressViewMain.observedProgress = task.progress;
            [task.progress addObserver:weakSelf
                            forKeyPath:@"fractionCompleted"
                               options:NSKeyValueObservingOptionInitial
                               context:ProgressObserverContext];
        });
    });
}

- (void)invokeAfterJITEnabled:(void(^)(void))handler {
    localVersionList = remoteVersionList = nil;
    BOOL hasTrollStoreJIT = getEntitlementValue(@"jb.pmap_cs.custom_trust");

    if (isJITEnabled(false)) {
        [ALTServerManager.sharedManager stopDiscovering];
        if (handler) handler();
        return;
    } else if (hasTrollStoreJIT) {
        NSURL *jitURL = [NSURL URLWithString:[NSString stringWithFormat:@"apple-magnifier://enable-jit?bundle-id=%@", NSBundle.mainBundle.bundleIdentifier]];
        [UIApplication.sharedApplication openURL:jitURL options:@{} completionHandler:nil];
    } else if (getPrefBool(@"debug.debug_skip_wait_jit")) {
        NSLog(@"[JIT] Developer option skipped waiting for JIT. Java may fail to start.");
        if (handler) handler();
        return;
    } else if (@available(iOS 17.4, *)) {
        NSMutableArray<NSURLQueryItem *> *queryItems = [NSMutableArray new];
        [queryItems addObject:[NSURLQueryItem queryItemWithName:@"bundle-id" value:NSBundle.mainBundle.bundleIdentifier]];
        [queryItems addObject:[NSURLQueryItem queryItemWithName:@"pid" value:[NSString stringWithFormat:@"%d", getpid()]]];

        if (DeviceHasJITFlags(JIT_FLAG_HAS_TXM)) {
            NSData *scriptData = [NSData dataWithContentsOfFile:[NSBundle.mainBundle.bundlePath stringByAppendingPathComponent:@"UniversalJIT26.js"]];
            if (scriptData.length > 0) {
                NSString *base64Script = [scriptData base64EncodedStringWithOptions:0];
                [queryItems addObject:[NSURLQueryItem queryItemWithName:@"script-data" value:base64Script]];
            } else {
                NSLog(@"[JIT] Universal JIT script is missing from the app bundle.");
            }
        }

        NSURLComponents *jitComponents = [NSURLComponents new];
        jitComponents.scheme = @"stikdebug";
        jitComponents.host = @"enable-jit";
        jitComponents.queryItems = queryItems;
        NSURL *jitURL = jitComponents.URL;
        if (jitURL) {
            [UIApplication.sharedApplication openURL:jitURL options:@{} completionHandler:^(BOOL success) {
                if (!success) NSLog(@"[JIT] StikDebug did not accept the launch request.");
            }];
        } else {
            NSLog(@"[JIT] Could not construct the StikDebug URL.");
        }
    } else {
        NSURL *jitURL = [NSURL URLWithString:[NSString stringWithFormat:@"sidestore://sidejit-enable?pid=%d", getpid()]];
        [UIApplication.sharedApplication openURL:jitURL options:@{} completionHandler:nil];
    }

    self.progressText.text = localize(@"launcher.wait_jit.title", nil);
    UIAlertController *alert = [UIAlertController
        alertControllerWithTitle:localize(@"launcher.wait_jit.title", nil)
        message:hasTrollStoreJIT
            ? localize(@"launcher.wait_jit_trollstore.message", nil)
            : localize(@"launcher.wait_jit.message", nil)
        preferredStyle:UIAlertControllerStyleAlert];

    __block BOOL finished = NO;
    __block dispatch_source_t jitTimer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_main_queue());
    NSTimeInterval deadline = [NSDate date].timeIntervalSince1970 + 180.0;

    UIAlertAction *cancel = [UIAlertAction actionWithTitle:localize(@"Cancel", nil)
                                                     style:UIAlertActionStyleCancel
                                                   handler:^(UIAlertAction *action) {
        if (!finished) {
            finished = YES;
            if (jitTimer) {
                dispatch_source_cancel(jitTimer);
                jitTimer = nil;
            }
            self.progressText.text = @"";
        }
    }];
    [alert addAction:cancel];
    [self presentViewController:alert animated:YES completion:nil];

    dispatch_source_set_timer(jitTimer, dispatch_time(DISPATCH_TIME_NOW, 250 * NSEC_PER_MSEC),
                              250 * NSEC_PER_MSEC, 40 * NSEC_PER_MSEC);
    dispatch_source_set_event_handler(jitTimer, ^{
        if (finished) return;
        if (isJITEnabled(false)) {
            finished = YES;
            dispatch_source_cancel(jitTimer);
            jitTimer = nil;
            self.progressText.text = @"";
            [ALTServerManager.sharedManager stopDiscovering];
            [alert dismissViewControllerAnimated:YES completion:^{
                if (handler) handler();
            }];
        } else if ([NSDate date].timeIntervalSince1970 >= deadline) {
            finished = YES;
            dispatch_source_cancel(jitTimer);
            jitTimer = nil;
            self.progressText.text = @"";
            alert.message = @"Z Launcher still cannot detect JIT. Enable it in your supported JIT helper, return to this app, then try again. JIT cannot be enabled by an ordinary iOS app on its own.";
        }
    });
    dispatch_resume(jitTimer);
}

- (void)requestJITFromHome {
    __weak typeof(self) weakSelf = self;
    [self invokeAfterJITEnabled:^{
        typeof(self) strongSelf = weakSelf;
        if (!strongSelf) return;

        if (!isJITEnabled(false)) {
            UIAlertController *notReady = [UIAlertController
                alertControllerWithTitle:@"JIT is not enabled"
                message:@"The developer debug option skipped the wait, but iOS has not granted JIT to Z Launcher. Minecraft may fail to start."
                preferredStyle:UIAlertControllerStyleAlert];
            [notReady addAction:[UIAlertAction actionWithTitle:localize(@"OK", nil) style:UIAlertActionStyleDefault handler:nil]];
            [strongSelf presentViewController:notReady animated:YES completion:nil];
            return;
        }

        [strongSelf fetchRemoteVersionList];
        [strongSelf reloadProfileList];

        UIAlertController *success = [UIAlertController
            alertControllerWithTitle:@"JIT is ready"
            message:@"JIT is active for this session. Z Launcher can now start the Minecraft runtime."
            preferredStyle:UIAlertControllerStyleAlert];
        [success addAction:[UIAlertAction actionWithTitle:localize(@"OK", nil) style:UIAlertActionStyleDefault handler:nil]];
        [strongSelf presentViewController:success animated:YES completion:nil];
    }];
}

- (void)applyZLauncherAppearance {
    ZLApplyThemeToViewController(self);
    self.view.tintColor = ZLThemePrimaryColor();
    self.versionTextField.backgroundColor = ZLThemeSurfaceColor();
    self.versionTextField.textColor = ZLThemeTextColor();
    self.versionTextField.tintColor = ZLThemePrimaryColor();
    self.versionTextField.layer.borderColor = ZLThemeOutlineColor().CGColor;
    if (self.buttonInstall) {
        self.buttonInstall.backgroundColor = ZLThemePrimaryColor();
        self.buttonInstall.tintColor = UIColor.whiteColor;
    }
    if (self.buttonInstallItem.buttonGlassView) {
        self.buttonInstallItem.buttonGlassView.backgroundColor = [ZLThemePrimaryColor() colorWithAlphaComponent:0.24];
    }
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self name:ZLauncherThemeDidChangeNotification object:nil];
}

- (void)launchFromHome {
    // The Home screen does not display the legacy profile picker, so sync its
    // selected profile/version state before handing off to the original launch flow.
    [self reloadProfileList];

    id sender = self.buttonInstall ?: self.buttonInstallItem;
    if (sender == nil) {
        showDialog(localize(@"Error", nil), @"The Play control is not available yet.");
        return;
    }

    BOOL isEnabled = [sender isKindOfClass:UIButton.class]
        ? [(UIButton *)sender isEnabled]
        : [(UIBarButtonItem *)sender isEnabled];
    if (!isEnabled) {
        showDialog(localize(@"Please wait", nil), @"Z Launcher is still loading Minecraft's version list. Try Play again after the version list finishes loading.");
        return;
    }

    if (self.versionTextField.text.length == 0 || PLProfiles.current.selectedProfileName.length == 0) {
        showDialog(localize(@"Error", nil), @"No Minecraft profile is selected. Open Installations and create or select a profile first.");
        return;
    }

    [self performInstallOrShowDetails:sender];
}

#pragma mark - UIPopoverPresentationControllerDelegate
- (UIModalPresentationStyle)adaptivePresentationStyleForPresentationController:(UIPresentationController *)controller traitCollection:(UITraitCollection *)traitCollection {
    return UIModalPresentationNone;
}

#pragma mark - UIPickerView stuff
- (void)pickerView:(PLPickerView *)pickerView didSelectRow:(NSInteger)row inComponent:(NSInteger)component {
    self.profileSelectedAt = row;
    //((UIImageView *)self.versionTextField.leftView).image = [pickerView imageAtRow:row column:component];
    ((UIImageView *)self.versionTextField.leftView).image = [pickerView imageAtRow:row column:component];
    self.versionTextField.text = [self pickerView:pickerView titleForRow:row forComponent:component];
    PLProfiles.current.selectedProfileName = self.versionTextField.text;
}

- (NSInteger)numberOfComponentsInPickerView:(UIPickerView *)pickerView {
    return 1;
}

- (NSInteger)pickerView:(UIPickerView *)pickerView numberOfRowsInComponent:(NSInteger)component {
    return PLProfiles.current.profiles.count;
}

- (NSString *)pickerView:(UIPickerView *)pickerView titleForRow:(NSInteger)row forComponent:(NSInteger)component {
    return PLProfiles.current.profiles.allValues[row][@"name"];
}

- (void)pickerView:(UIPickerView *)pickerView enumerateImageView:(UIImageView *)imageView forRow:(NSInteger)row forComponent:(NSInteger)component {
    UIImage *fallbackImage = [[UIImage imageNamed:@"DefaultProfile"] _imageWithSize:CGSizeMake(40, 40)];
    NSString *urlString = PLProfiles.current.profiles.allValues[row][@"icon"];
    [imageView setImageWithURL:[NSURL URLWithString:urlString] placeholderImage:fallbackImage];
}

- (void)versionClosePicker {
    [self.versionTextField endEditing:YES];
    [self pickerView:self.versionPickerView didSelectRow:[self.versionPickerView selectedRowInComponent:0] inComponent:0];
}

#pragma mark - View controller UI mode

- (BOOL)prefersHomeIndicatorAutoHidden {
    return YES;
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    [sidebarViewController updateAccountInfo];
    if (self.globalToolbarItems) {
        if (!self.viewControllers.firstObject.toolbarItems) {
            self.viewControllers.firstObject.toolbarItems = self.globalToolbarItems;
        }
        // resize textFieldContainer to fit, need dispatch queue or it freezes for some reason...
        dispatch_async(dispatch_get_main_queue(), ^{
            self.versionTextField.superview.frame = CGRectMake(0, 0, MIN(self.view.frame.size.width,self.view.frame.size.height)*0.8 - 40, 36);
        });
    }
}

@end
