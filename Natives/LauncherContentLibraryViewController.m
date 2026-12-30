#import <CommonCrypto/CommonDigest.h>
#import "LauncherContentLibraryViewController.h"
#import "LauncherMenuViewController.h"
#import "LauncherNavigationController.h"
#import "LauncherPreferences.h"
#import "PLProfiles.h"
#import "UIKit+AFNetworking.h"
#import "utils.h"
#import "installer/ModpackInstallViewController.h"
#import "installer/modpack/ModrinthAPI.h"

@interface LauncherContentLibraryViewController ()
@property(nonatomic, strong) UISearchController *searchController;
@property(nonatomic, strong) UISegmentedControl *typeSelector;
@property(nonatomic, strong) ModrinthAPI *modrinth;
@property(nonatomic, strong) NSMutableArray<NSMutableDictionary *> *results;
@property(nonatomic, strong) NSURLSessionDownloadTask *activeDownloadTask;
@property(nonatomic, strong) UIAlertController *downloadAlert;
@property(nonatomic, strong) UIBarButtonItem *accountButtonItem;
@property(nonatomic) NSUInteger searchGeneration;
@property(nonatomic) BOOL isLoading;
@property(nonatomic) BOOL cancelledByUser;
@property(nonatomic, copy) NSString *projectType;
@end

@implementation LauncherContentLibraryViewController

- (instancetype)init {
    self = [super initWithStyle:UITableViewStyleInsetGrouped];
    if (self) self.title = @"Content Library";
    return self;
}

- (NSString *)imageName {
    return @"square.grid.2x2";
}

- (void)viewDidLoad {
    [super viewDidLoad];

    self.view.backgroundColor = UIColor.systemGroupedBackgroundColor;
    self.tableView.rowHeight = UITableViewAutomaticDimension;
    self.tableView.estimatedRowHeight = 88.0;
    self.tableView.keyboardDismissMode = UIScrollViewKeyboardDismissModeInteractive;

    UINavigationController *masterNavigation = self.splitViewController.viewControllers.firstObject;
    LauncherMenuViewController *menu = (LauncherMenuViewController *)masterNavigation.viewControllers.firstObject;
    self.navigationItem.leftBarButtonItem = self.splitViewController.displayModeButtonItem;
    self.accountButtonItem = [menu drawAccountButton];
    self.navigationItem.rightBarButtonItem = self.accountButtonItem;
    self.navigationItem.leftItemsSupplementBackButton = YES;

    self.modrinth = [ModrinthAPI new];
    self.results = [NSMutableArray new];
    self.projectType = @"mod";

    self.searchController = [[UISearchController alloc] initWithSearchResultsController:nil];
    self.searchController.searchResultsUpdater = self;
    self.searchController.obscuresBackgroundDuringPresentation = NO;
    self.searchController.hidesNavigationBarDuringPresentation = NO;
    self.searchController.searchBar.placeholder = @"Search mods on Modrinth";
    self.navigationItem.searchController = self.searchController;
    self.definesPresentationContext = YES;

    self.typeSelector = [[UISegmentedControl alloc] initWithItems:@[@"Mods", @"Modpacks", @"Resource packs", @"Shaders"]];
    self.typeSelector.selectedSegmentIndex = 0;
    [self.typeSelector addTarget:self action:@selector(changeContentType:) forControlEvents:UIControlEventValueChanged];

    UIView *header = [[UIView alloc] initWithFrame:CGRectMake(0, 0, self.view.bounds.size.width, 54.0)];
    self.typeSelector.translatesAutoresizingMaskIntoConstraints = NO;
    [header addSubview:self.typeSelector];
    [NSLayoutConstraint activateConstraints:@[
        [self.typeSelector.leadingAnchor constraintEqualToAnchor:header.leadingAnchor constant:12.0],
        [self.typeSelector.trailingAnchor constraintEqualToAnchor:header.trailingAnchor constant:-12.0],
        [self.typeSelector.centerYAnchor constraintEqualToAnchor:header.centerYAnchor]
    ]];
    self.tableView.tableHeaderView = header;

    [self updateEmptyState];
    [self loadSearchResultsWithPreviousPage:NO];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    UINavigationController *masterNavigation = self.splitViewController.viewControllers.firstObject;
    LauncherMenuViewController *menu = (LauncherMenuViewController *)masterNavigation.viewControllers.firstObject;
    self.navigationItem.rightBarButtonItem = [menu drawAccountButton];
}

- (void)changeContentType:(UISegmentedControl *)sender {
    if (sender.selectedSegmentIndex == 1) {
        sender.selectedSegmentIndex = 0;
        [self presentModpackBrowser];
        return;
    }

    switch (sender.selectedSegmentIndex) {
        case 2: self.projectType = @"resourcepack"; break;
        case 3: self.projectType = @"shader"; break;
        default: self.projectType = @"mod"; break;
    }

    self.searchController.searchBar.placeholder = [NSString stringWithFormat:@"Search %@ on Modrinth",
        sender.selectedSegmentIndex == 2 ? @"resource packs" :
        sender.selectedSegmentIndex == 3 ? @"shaders" : @"mods"];
    [self loadSearchResultsWithPreviousPage:NO];
}

- (void)presentModpackBrowser {
    ModpackInstallViewController *browser = [ModpackInstallViewController new];
    UINavigationController *navigation = [[UINavigationController alloc] initWithRootViewController:browser];
    navigation.modalPresentationStyle = UIModalPresentationFormSheet;
    [self presentViewController:navigation animated:YES completion:nil];
}

- (void)updateSearchResultsForSearchController:(UISearchController *)searchController {
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(runDebouncedSearch) object:nil];
    [self performSelector:@selector(runDebouncedSearch) withObject:nil afterDelay:0.45];
}

- (void)runDebouncedSearch {
    [self loadSearchResultsWithPreviousPage:NO];
}

- (void)loadSearchResultsWithPreviousPage:(BOOL)previousPage {
    NSString *query = self.searchController.searchBar.text ?: @"";
    NSUInteger generation = self.searchGeneration;

    if (!previousPage) {
        self.searchGeneration += 1;
        generation = self.searchGeneration;
    } else if (self.isLoading || self.modrinth.reachedLastPage || self.results.count == 0) {
        return;
    }

    NSDictionary *filters = @{
        @"name": query.length > 0 ? query : @" ",
        @"projectType": self.projectType ?: @"mod",
        @"sort": @"relevance"
    };
    NSMutableArray *previousResults = previousPage ? self.results.mutableCopy : nil;
    self.isLoading = YES;
    [self updateEmptyState];

    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSMutableArray *loaded = [self.modrinth searchModWithFilters:filters previousPageResult:previousResults];
        NSError *requestError = self.modrinth.lastError;
        dispatch_async(dispatch_get_main_queue(), ^{
            if (generation != self.searchGeneration) return;

            self.isLoading = NO;
            if (loaded != nil) {
                self.results = loaded;
                [self.tableView reloadData];
            } else {
                [self updateEmptyState];
                [self showError:requestError.localizedDescription ?: @"Modrinth could not return search results."];
            }
            [self updateEmptyState];
        });
    });
}

- (void)updateEmptyState {
    if (self.results.count > 0) {
        self.tableView.backgroundView = nil;
        return;
    }

    UILabel *message = [[UILabel alloc] initWithFrame:self.tableView.bounds];
    message.textAlignment = NSTextAlignmentCenter;
    message.numberOfLines = 0;
    message.textColor = UIColor.secondaryLabelColor;
    message.font = [UIFont systemFontOfSize:15.0];
    message.text = self.isLoading
        ? @"Searching Modrinth…"
        : @"Search for a mod, resource pack or shader.";
    self.tableView.backgroundView = message;
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    return 1;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return self.results.count;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"ZLibraryItem"];
    if (cell == nil) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"ZLibraryItem"];
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        cell.imageView.contentMode = UIViewContentModeScaleAspectFill;
        cell.imageView.clipsToBounds = YES;
        cell.imageView.layer.cornerRadius = 9.0;
        cell.detailTextLabel.numberOfLines = 2;
        cell.textLabel.font = [UIFont systemFontOfSize:16.0 weight:UIFontWeightSemibold];
    }

    NSDictionary *item = self.results[indexPath.row];
    cell.textLabel.text = item[@"title"] ?: @"Untitled project";
    NSString *description = item[@"description"] ?: @"";
    NSNumber *downloads = item[@"downloads"] ?: @0;
    cell.detailTextLabel.text = [NSString stringWithFormat:@"%@\n%@ downloads",
        description, [NSNumberFormatter localizedStringFromNumber:downloads numberStyle:NSNumberFormatterDecimalStyle]];

    UIImage *placeholder = [UIImage systemImageNamed:@"shippingbox"];
    [cell.imageView setImageWithURL:[NSURL URLWithString:item[@"imageUrl"] ?: @""]
                   placeholderImage:placeholder];

    if (indexPath.row >= self.results.count - 3 &&
        !self.modrinth.reachedLastPage && !self.isLoading) {
        [self loadSearchResultsWithPreviousPage:YES];
    }
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    NSMutableDictionary *item = self.results[indexPath.row];
    if ([item[@"versionDetailsLoaded"] boolValue]) {
        [self showVersionChoicesForProject:item];
        return;
    }

    self.navigationItem.prompt = @"Loading project versions…";
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        [self.modrinth loadDetailsOfMod:item];
        NSError *requestError = self.modrinth.lastError;
        dispatch_async(dispatch_get_main_queue(), ^{
            self.navigationItem.prompt = nil;
            if ([item[@"versionDetailsLoaded"] boolValue]) {
                [self showVersionChoicesForProject:item];
            } else {
                [self showError:requestError.localizedDescription ?: @"No downloadable versions were found."];
            }
        });
    });
}

- (void)showVersionChoicesForProject:(NSDictionary *)project {
    NSArray<NSDictionary *> *versions = project[@"versionDetails"];
    if (versions.count == 0) {
        [self showError:@"This project does not have a downloadable version yet."];
        return;
    }

    UIAlertController *sheet = [UIAlertController
        alertControllerWithTitle:project[@"title"] ?: @"Project versions"
        message:@"Choose a version. Check the Minecraft version and loader before installing."
        preferredStyle:UIAlertControllerStyleActionSheet];

    NSUInteger count = MIN(versions.count, 8);
    for (NSUInteger index = 0; index < count; index++) {
        NSDictionary *version = versions[index];
        NSArray *gameVersions = version[@"game_versions"];
        NSArray *loaders = version[@"loaders"];
        NSString *versionName = version[@"version_number"] ?: version[@"name"] ?: @"Version";
        NSString *gameVersion = gameVersions.count > 0 ? [gameVersions componentsJoinedByString:@", "] : @"Game version not listed";
        NSString *loaderName = loaders.count > 0 ? [loaders componentsJoinedByString:@", "] : @"Loader not listed";
        NSString *title = [NSString stringWithFormat:@"%@ · %@ · %@", versionName, gameVersion, loaderName];

        [sheet addAction:[UIAlertAction actionWithTitle:title style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
            NSDictionary *file = version[@"primaryFile"];
            if (![file isKindOfClass:NSDictionary.class]) {
                [self showError:@"The selected version has no downloadable file."];
                return;
            }
            [self confirmInstallFile:file project:project version:version];
        }]];
    }

    [sheet addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    sheet.popoverPresentationController.sourceView = self.view;
    sheet.popoverPresentationController.sourceRect = CGRectMake(self.view.bounds.size.width / 2.0, self.view.bounds.size.height / 2.0, 1.0, 1.0);
    [self presentViewController:sheet animated:YES completion:nil];
}

- (NSString *)gameDirectoryForSelectedProfile {
    const char *gameDirValue = getenv("GAME_DIR");
    NSString *gameDirectory = gameDirValue ? [NSString stringWithUTF8String:gameDirValue] : NSHomeDirectory();
    NSString *profileDirectory = [PLProfiles resolveKeyForCurrentProfile:@"gameDir"];

    if (profileDirectory.length > 0 && ![profileDirectory isEqualToString:@"."]) {
        gameDirectory = profileDirectory.isAbsolutePath
            ? profileDirectory
            : [gameDirectory stringByAppendingPathComponent:profileDirectory];
    }
    return gameDirectory.stringByStandardizingPath;
}

- (NSString *)targetFolderName {
    if ([self.projectType isEqualToString:@"resourcepack"]) return @"resourcepacks";
    if ([self.projectType isEqualToString:@"shader"]) return @"shaderpacks";
    return @"mods";
}

- (void)confirmInstallFile:(NSDictionary *)file
                   project:(NSDictionary *)project
                   version:(NSDictionary *)version {
    NSString *rawFilename = [file[@"filename"] isKindOfClass:NSString.class] ? file[@"filename"] : @"";
    NSString *filename = rawFilename.lastPathComponent;
    if (filename.length == 0 || [filename isEqualToString:@"."] || [filename isEqualToString:@".."] ||
        [filename rangeOfCharacterFromSet:NSCharacterSet.controlCharacterSet].location != NSNotFound) {
        [self showError:@"The provider returned an unsafe filename. The file was not installed."];
        return;
    }
    NSString *extension = filename.pathExtension.lowercaseString;
    BOOL validFile = [self.projectType isEqualToString:@"mod"]
        ? [extension isEqualToString:@"jar"]
        : [extension isEqualToString:@"zip"];

    if (!validFile) {
        [self showError:[NSString stringWithFormat:@"The provider file is %@, but %@ projects need a %@ file.",
            extension.length ? extension : @"unknown type",
            self.projectType,
            [self.projectType isEqualToString:@"mod"] ? @"JAR" : @"ZIP"]];
        return;
    }

    NSString *baseDirectory = [self gameDirectoryForSelectedProfile];
    NSString *targetDirectory = [baseDirectory stringByAppendingPathComponent:[self targetFolderName]];
    NSString *targetPath = [targetDirectory stringByAppendingPathComponent:filename];

    BOOL fileAlreadyExists = [NSFileManager.defaultManager fileExistsAtPath:targetPath];
    NSString *confirmationTitle = fileAlreadyExists ? @"Replace existing file?" : @"Install this file?";
    NSString *confirmationMessage = [NSString stringWithFormat:@"%@\n\nDestination: %@",
        filename, targetDirectory];
    UIAlertController *confirmation = [UIAlertController
        alertControllerWithTitle:confirmationTitle
        message:confirmationMessage
        preferredStyle:UIAlertControllerStyleAlert];

    [confirmation addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    [confirmation addAction:[UIAlertAction actionWithTitle:fileAlreadyExists ? @"Replace" : @"Install" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        [self beginDownloadFile:file toPath:targetPath project:project];
    }]];
    [self presentViewController:confirmation animated:YES completion:nil];
}

- (NSString *)sha512ForFileAtPath:(NSString *)path {
    NSFileHandle *handle = [NSFileHandle fileHandleForReadingAtPath:path];
    if (!handle) return nil;

    CC_SHA512_CTX context;
    CC_SHA512_Init(&context);
    while (YES) {
        @autoreleasepool {
            NSData *chunk = [handle readDataOfLength:1024 * 1024];
            if (chunk.length == 0) break;
            CC_SHA512_Update(&context, chunk.bytes, (CC_LONG)chunk.length);
        }
    }
    [handle closeFile];

    unsigned char digest[CC_SHA512_DIGEST_LENGTH];
    CC_SHA512_Final(digest, &context);
    NSMutableString *result = [NSMutableString stringWithCapacity:CC_SHA512_DIGEST_LENGTH * 2];
    for (NSUInteger index = 0; index < CC_SHA512_DIGEST_LENGTH; index++) {
        [result appendFormat:@"%02x", digest[index]];
    }
    return result;
}

- (NSString *)sha256ForFileAtPath:(NSString *)path {
    NSFileHandle *handle = [NSFileHandle fileHandleForReadingAtPath:path];
    if (!handle) return nil;

    CC_SHA256_CTX context;
    CC_SHA256_Init(&context);
    while (YES) {
        @autoreleasepool {
            NSData *chunk = [handle readDataOfLength:1024 * 1024];
            if (chunk.length == 0) break;
            CC_SHA256_Update(&context, chunk.bytes, (CC_LONG)chunk.length);
        }
    }
    [handle closeFile];

    unsigned char digest[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256_Final(digest, &context);
    NSMutableString *result = [NSMutableString stringWithCapacity:CC_SHA256_DIGEST_LENGTH * 2];
    for (NSUInteger index = 0; index < CC_SHA256_DIGEST_LENGTH; index++) {
        [result appendFormat:@"%02x", digest[index]];
    }
    return result;
}

- (NSString *)sha1ForFileAtPath:(NSString *)path {
    NSFileHandle *handle = [NSFileHandle fileHandleForReadingAtPath:path];
    if (!handle) return nil;

    CC_SHA1_CTX context;
    CC_SHA1_Init(&context);
    while (YES) {
        @autoreleasepool {
            NSData *chunk = [handle readDataOfLength:1024 * 1024];
            if (chunk.length == 0) break;
            CC_SHA1_Update(&context, chunk.bytes, (CC_LONG)chunk.length);
        }
    }
    [handle closeFile];

    unsigned char digest[CC_SHA1_DIGEST_LENGTH];
    CC_SHA1_Final(digest, &context);
    NSMutableString *result = [NSMutableString stringWithCapacity:CC_SHA1_DIGEST_LENGTH * 2];
    for (NSUInteger index = 0; index < CC_SHA1_DIGEST_LENGTH; index++) {
        [result appendFormat:@"%02x", digest[index]];
    }
    return result;
}

// Verify every publisher-supplied digest we know how to check. Prefer modern
// digests when available, but retain SHA-1 support for Mojang/legacy metadata.
- (BOOL)verifyDownloadedFileAtPath:(NSString *)path
                            hashes:(NSDictionary *)hashes
                             error:(NSString **)errorMessage {
    NSArray<NSString *> *algorithms = @[@"sha512", @"sha256", @"sha1"];
    BOOL foundKnownDigest = NO;

    for (NSString *algorithm in algorithms) {
        id expectedValue = hashes[algorithm];
        if (![expectedValue isKindOfClass:NSString.class] || [expectedValue length] == 0) continue;
        foundKnownDigest = YES;

        NSString *actual = nil;
        if ([algorithm isEqualToString:@"sha512"]) actual = [self sha512ForFileAtPath:path];
        else if ([algorithm isEqualToString:@"sha256"]) actual = [self sha256ForFileAtPath:path];
        else actual = [self sha1ForFileAtPath:path];

        if (actual.length == 0 || ![actual.lowercaseString isEqualToString:[expectedValue lowercaseString]]) {
            if (errorMessage) *errorMessage = [NSString stringWithFormat:@"%@ checksum did not match.", algorithm.uppercaseString];
            return NO;
        }
    }

    if (!foundKnownDigest && errorMessage) {
        *errorMessage = @"The provider did not publish a supported SHA-512, SHA-256 or SHA-1 checksum.";
    }
    return foundKnownDigest;
}

- (BOOL)installDownloadedFileAtURL:(NSURL *)downloadURL
                            toPath:(NSString *)targetPath
                             error:(NSError **)error {
    NSFileManager *fileManager = NSFileManager.defaultManager;
    NSString *backupPath = [targetPath stringByAppendingFormat:@".zlauncher-backup-%@", NSUUID.UUID.UUIDString];
    BOOL hasExistingFile = [fileManager fileExistsAtPath:targetPath];

    if (hasExistingFile && ![fileManager moveItemAtPath:targetPath toPath:backupPath error:error]) {
        return NO;
    }

    if (![fileManager moveItemAtURL:downloadURL toURL:[NSURL fileURLWithPath:targetPath] error:error]) {
        if (hasExistingFile) {
            NSError *restoreError = nil;
            [fileManager moveItemAtPath:backupPath toPath:targetPath error:&restoreError];
            if (restoreError) {
                NSLog(@"[ZLauncher] Failed to restore previous content file: %@", restoreError.localizedDescription);
            }
        }
        return NO;
    }

    if (hasExistingFile) {
        [fileManager removeItemAtPath:backupPath error:nil];
    }
    return YES;
}

- (void)finishDownloadWithTitle:(NSString *)title message:(NSString *)message {
    UIAlertController *progressAlert = self.downloadAlert;
    self.downloadAlert = nil;
    self.activeDownloadTask = nil;

    void (^presentResult)(void) = ^{
        if (title.length > 0 && self.viewIfLoaded.window != nil) {
            [self showMessage:title message:message ?: @""];
        }
    };

    if (progressAlert.presentingViewController != nil) {
        [progressAlert dismissViewControllerAnimated:YES completion:presentResult];
    } else {
        presentResult();
    }
}

- (void)beginDownloadFile:(NSDictionary *)file
                   toPath:(NSString *)targetPath
                  project:(NSDictionary *)project {
    NSURL *downloadURL = [NSURL URLWithString:file[@"url"] ?: @""];
    if (downloadURL == nil || ![downloadURL.scheme.lowercaseString isEqualToString:@"https"]) {
        [self showError:@"The provider returned an invalid download URL."];
        return;
    }

    NSError *directoryError = nil;
    NSString *directory = targetPath.stringByDeletingLastPathComponent;
    if (![NSFileManager.defaultManager createDirectoryAtPath:directory
                                 withIntermediateDirectories:YES
                                                  attributes:nil
                                                       error:&directoryError]) {
        [self showError:directoryError.localizedDescription ?: @"Could not create the game content folder."];
        return;
    }

    self.cancelledByUser = NO;
    self.downloadAlert = [UIAlertController
        alertControllerWithTitle:@"Downloading"
        message:file[@"filename"] ?: @"Content file"
        preferredStyle:UIAlertControllerStyleAlert];

    __weak typeof(self) weakSelf = self;
    [self.downloadAlert addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:^(UIAlertAction *action) {
        weakSelf.cancelledByUser = YES;
        [weakSelf.activeDownloadTask cancel];
    }]];
    [self presentViewController:self.downloadAlert animated:YES completion:nil];

    self.activeDownloadTask = [[NSURLSession sharedSession] downloadTaskWithURL:downloadURL
        completionHandler:^(NSURL *location, NSURLResponse *response, NSError *error) {
        typeof(self) strongSelf = weakSelf;
        if (!strongSelf) return;

        if (error != nil) {
            dispatch_async(dispatch_get_main_queue(), ^{
                BOOL wasCancelled = strongSelf.cancelledByUser || error.code == NSURLErrorCancelled;
                [strongSelf finishDownloadWithTitle:wasCancelled ? nil : @"Download failed"
                                             message:wasCancelled ? nil : (error.localizedDescription ?: @"The download failed.")];
            });
            return;
        }

        if (![response isKindOfClass:NSHTTPURLResponse.class] ||
            ((NSHTTPURLResponse *)response).statusCode < 200 ||
            ((NSHTTPURLResponse *)response).statusCode >= 300 ||
            location == nil) {
            NSInteger statusCode = [response isKindOfClass:NSHTTPURLResponse.class]
                ? ((NSHTTPURLResponse *)response).statusCode : 0;
            dispatch_async(dispatch_get_main_queue(), ^{
                [strongSelf finishDownloadWithTitle:@"Download failed"
                                             message:[NSString stringWithFormat:@"The file server returned HTTP %ld.", (long)statusCode]];
            });
            return;
        }

        NSNumber *expectedSize = file[@"size"];
        NSDictionary *attributes = [NSFileManager.defaultManager attributesOfItemAtPath:location.path error:nil];
        NSNumber *actualSize = attributes[NSFileSize];
        if (expectedSize.unsignedLongLongValue > 0 &&
            actualSize.unsignedLongLongValue != expectedSize.unsignedLongLongValue) {
            dispatch_async(dispatch_get_main_queue(), ^{
                [strongSelf finishDownloadWithTitle:@"Verification failed"
                                             message:@"The downloaded file size did not match the provider metadata."];
            });
            return;
        }

        NSDictionary *hashes = [file[@"hashes"] isKindOfClass:NSDictionary.class] ? file[@"hashes"] : @{};
        NSString *verificationError = nil;
        if (![strongSelf verifyDownloadedFileAtPath:location.path hashes:hashes error:&verificationError]) {
            dispatch_async(dispatch_get_main_queue(), ^{
                [strongSelf finishDownloadWithTitle:@"Verification failed"
                                             message:verificationError ?: @"The downloaded file could not be verified. It was not installed."];
            });
            return;
        }

        NSError *moveError = nil;
        if (![strongSelf installDownloadedFileAtURL:location toPath:targetPath error:&moveError]) {
            dispatch_async(dispatch_get_main_queue(), ^{
                [strongSelf finishDownloadWithTitle:@"Install failed"
                                             message:moveError.localizedDescription ?: @"Could not move the downloaded file into the game folder."];
            });
            return;
        }

        dispatch_async(dispatch_get_main_queue(), ^{
            NSString *projectName = project[@"title"] ?: @"Content";
            [strongSelf finishDownloadWithTitle:@"Installed"
                                         message:[NSString stringWithFormat:@"%@ was installed into %@.",
                                                  projectName, targetPath.stringByDeletingLastPathComponent]];
        });
    }];
    [self.activeDownloadTask resume];
}

- (void)showError:(NSString *)message {
    [self showMessage:@"Content Library" message:message];
}

- (void)showMessage:(NSString *)title message:(NSString *)message {
    UIAlertController *alert = [UIAlertController
        alertControllerWithTitle:title
        message:message
        preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
    if (self.viewIfLoaded.window != nil) {
        [self presentViewController:alert animated:YES completion:nil];
    }
}

@end
