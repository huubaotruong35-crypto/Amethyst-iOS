#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import <math.h>
#import "LauncherWorldManagerViewController.h"
#import "PLProfiles.h"
#import "ZLauncherGameDataUtils.h"
#import "ZLauncherNBTReader.h"
#import "utils.h"

@interface LauncherWorldManagerViewController ()
@property(nonatomic, strong) NSMutableArray<NSDictionary *> *worlds;
@property(nonatomic, copy) NSString *savesDirectory;

- (BOOL)isSafeWorldFolderName:(NSString *)name;
- (BOOL)validateImportedWorldAtURL:(NSURL *)source error:(NSError **)error totalBytes:(unsigned long long *)totalBytesOut progress:(NSProgress *)progress;
- (BOOL)copyWorldAtPath:(NSString *)sourcePath toPath:(NSString *)destinationPath progress:(NSProgress *)progress updateHandler:(void (^)(unsigned long long copiedBytes, unsigned long long totalBytes))updateHandler error:(NSError **)error;
- (NSString *)backupRootForWorld:(NSDictionary *)world;
- (void)createBackupForWorld:(NSDictionary *)world;
- (void)showBackupsForWorld:(NSDictionary *)world sourceView:(UIView *)sourceView;
- (void)confirmRestoreBackup:(NSDictionary *)backup forWorld:(NSDictionary *)world backupRoot:(NSString *)backupRoot;
- (void)performRestoreBackup:(NSDictionary *)backup forWorld:(NSDictionary *)world backupRoot:(NSString *)backupRoot;
@end

@implementation LauncherWorldManagerViewController

- (instancetype)init {
    self = [super initWithStyle:UITableViewStyleInsetGrouped];
    if (self) self.title = @"Worlds & Saves";
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.worlds = [NSMutableArray array];
    self.tableView.rowHeight = UITableViewAutomaticDimension;
    self.tableView.estimatedRowHeight = 72.0;
    self.tableView.tableFooterView = [UIView new];

    UIBarButtonItem *importButton = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemAdd target:self action:@selector(importWorld)];
    UIBarButtonItem *refreshButton = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemRefresh target:self action:@selector(reloadWorlds)];
    self.navigationItem.rightBarButtonItems = @[refreshButton, importButton];
    self.navigationItem.leftBarButtonItem = self.splitViewController.displayModeButtonItem;
    self.navigationItem.leftItemsSupplementBackButton = YES;
    [self reloadWorlds];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self reloadWorlds];
}

- (void)reloadWorlds {
    [self.worlds removeAllObjects];
    NSError *pathError = nil;
    NSDictionary *profile = [PLProfiles.current selectedProfile] ?: @{};
    NSString *versionID = [profile[@"lastVersionId"] isKindOfClass:NSString.class]
        ? profile[@"lastVersionId"] : @"latest-release";
    NSString *gameDirectory = [ZLauncherGameDataUtils gameDataDirectoryForProfile:profile
                                                                 versionIdentifier:versionID
                                                                             error:&pathError];
    if (gameDirectory.length == 0) {
        self.savesDirectory = nil;
        [self updateEmptyState:pathError.localizedDescription ?: @"The selected installation has no valid game-data directory."];
        [self.tableView reloadData];
        return;
    }

    self.savesDirectory = [gameDirectory stringByAppendingPathComponent:@"saves"];
    NSFileManager *manager = NSFileManager.defaultManager;
    BOOL isDirectory = NO;
    if (![manager fileExistsAtPath:self.savesDirectory isDirectory:&isDirectory] || !isDirectory) {
        [self updateEmptyState:@"No worlds found for this installation yet. Worlds created in Minecraft will appear here."];
        [self.tableView reloadData];
        return;
    }

    NSError *listingError = nil;
    NSArray<NSString *> *items = [manager contentsOfDirectoryAtPath:self.savesDirectory error:&listingError];
    if (listingError) {
        [self updateEmptyState:listingError.localizedDescription];
        [self.tableView reloadData];
        return;
    }

    for (NSString *folder in [items sortedArrayUsingSelector:@selector(localizedCaseInsensitiveCompare:)]) {
        if (folder.length == 0 || [folder hasPrefix:@"."] || [folder containsString:@"/"] || [folder containsString:@"\\"]) continue;
        NSString *path = [self.savesDirectory stringByAppendingPathComponent:folder];
        BOOL childIsDirectory = NO;
        if (![manager fileExistsAtPath:path isDirectory:&childIsDirectory] || !childIsDirectory) continue;
        if (![manager fileExistsAtPath:[path stringByAppendingPathComponent:@"level.dat"]]) continue;

        NSString *levelDatPath = [path stringByAppendingPathComponent:@"level.dat"];
        NSDictionary *metadata = [ZLauncherNBTReader readWorldMetadataAtPath:levelDatPath error:nil];
        NSString *levelName = metadata[@"levelName"];
        if (levelName.length == 0) {
            NSString *legacyNamePath = [path stringByAppendingPathComponent:@"levelname.txt"];
            levelName = [[NSString stringWithContentsOfFile:legacyNamePath encoding:NSUTF8StringEncoding error:nil]
                stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        }
        if (levelName.length == 0) levelName = folder;

        NSDictionary *attributes = [manager attributesOfItemAtPath:path error:nil];
        NSDate *modified = attributes[NSFileModificationDate] ?: [NSDate distantPast];
        NSDate *lastPlayed = [metadata[@"lastPlayed"] respondsToSelector:@selector(doubleValue)]
            ? [NSDate dateWithTimeIntervalSince1970:[metadata[@"lastPlayed"] doubleValue]]
            : modified;
        [self.worlds addObject:@{
            @"folder":folder,
            @"name":levelName,
            @"path":path,
            @"modified":modified,
            @"lastPlayed":lastPlayed
        }];

    }

    [self.worlds sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
        return [b[@"lastPlayed"] compare:a[@"lastPlayed"]];
    }];
    [self updateEmptyState:nil];
    [self.tableView reloadData];
}

- (void)updateEmptyState:(NSString *)message {
    if (message.length == 0 && self.worlds.count > 0) {
        self.tableView.backgroundView = nil;
        return;
    }
    UILabel *empty = [[UILabel alloc] initWithFrame:self.tableView.bounds];
    empty.text = message ?: @"No worlds yet.";
    empty.textColor = UIColor.secondaryLabelColor;
    empty.textAlignment = NSTextAlignmentCenter;
    empty.numberOfLines = 0;
    empty.font = [UIFont systemFontOfSize:15.0];
    empty.layoutMargins = UIEdgeInsetsMake(24, 24, 24, 24);
    self.tableView.backgroundView = empty;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return self.worlds.count;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    static NSString *cellID = @"ZLauncherWorldCell";
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:cellID];
    if (!cell) cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:cellID];

    NSDictionary *world = self.worlds[indexPath.row];
    cell.imageView.image = [UIImage systemImageNamed:@"globe.americas.fill"];
    cell.imageView.tintColor = [UIColor colorWithRed:0.25 green:0.58 blue:0.52 alpha:1.0];
    cell.textLabel.text = world[@"name"];
    NSDateFormatter *formatter = [NSDateFormatter new];
    formatter.dateStyle = NSDateFormatterMediumStyle;
    formatter.timeStyle = NSDateFormatterShortStyle;
    NSDate *lastPlayed = world[@"lastPlayed"] ?: world[@"modified"];
    cell.detailTextLabel.text = [NSString stringWithFormat:@"%@  •  Last played %@", world[@"folder"], [formatter stringFromDate:lastPlayed]];
    cell.detailTextLabel.textColor = UIColor.secondaryLabelColor;
    cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    [self showActionsForWorld:self.worlds[indexPath.row] sourceView:[tableView cellForRowAtIndexPath:indexPath]];
}

- (void)showActionsForWorld:(NSDictionary *)world sourceView:(UIView *)sourceView {
    UIAlertController *menu = [UIAlertController alertControllerWithTitle:world[@"name"] message:world[@"folder"] preferredStyle:UIAlertControllerStyleActionSheet];
    [menu addAction:[UIAlertAction actionWithTitle:@"Export world folder" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        NSURL *url = [NSURL fileURLWithPath:world[@"path"] isDirectory:YES];
        UIDocumentPickerViewController *picker = [[UIDocumentPickerViewController alloc] initForExportingURLs:@[url] asCopy:YES];
        [self presentViewController:picker animated:YES completion:nil];
    }]];
    [menu addAction:[UIAlertAction actionWithTitle:@"Back up now" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        [self createBackupForWorld:world];
    }]];
    [menu addAction:[UIAlertAction actionWithTitle:@"View backups" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        [self showBackupsForWorld:world sourceView:sourceView];
    }]];
    [menu addAction:[UIAlertAction actionWithTitle:@"Duplicate world" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        [self duplicateWorld:world];
    }]];
    [menu addAction:[UIAlertAction actionWithTitle:@"Rename save folder" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        [self renameWorld:world];
    }]];
    [menu addAction:[UIAlertAction actionWithTitle:@"Delete" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action) {
        [self confirmDeleteWorld:world sourceView:sourceView];
    }]];
    [menu addAction:[UIAlertAction actionWithTitle:localize(@"Cancel", nil) style:UIAlertActionStyleCancel handler:nil]];
    menu.popoverPresentationController.sourceView = sourceView;
    menu.popoverPresentationController.sourceRect = sourceView.bounds;
    [self presentViewController:menu animated:YES completion:nil];
}

- (void)duplicateWorld:(NSDictionary *)world {
    NSString *sourcePath = [world[@"path"] isKindOfClass:NSString.class] ? world[@"path"] : nil;
    NSString *savesDirectory = [self.savesDirectory copy];
    if (sourcePath.length == 0 || savesDirectory.length == 0 ||
        ![ZLauncherGameDataUtils isPath:sourcePath insideDirectory:savesDirectory]) {
        [self showMessage:@"Cannot duplicate world" message:@"The selected world is no longer inside the active installation's saves folder."];
        return;
    }

    NSString *baseName = [NSString stringWithFormat:@"%@ Copy", world[@"folder"] ?: @"World"];
    if (baseName.length > 50) {
        NSRange safeRange = [baseName rangeOfComposedCharacterSequencesForRange:NSMakeRange(0, 50)];
        baseName = [baseName substringToIndex:NSMaxRange(safeRange)];
    }
    NSString *folderName = baseName;
    NSUInteger suffix = 2;
    NSString *destination = [savesDirectory stringByAppendingPathComponent:folderName];
    while ([NSFileManager.defaultManager fileExistsAtPath:destination] && suffix < 1000) {
        folderName = [NSString stringWithFormat:@"%@ (%lu)", baseName, (unsigned long)suffix++];
        destination = [savesDirectory stringByAppendingPathComponent:folderName];
    }

    NSString *duplicateStagingPath = [savesDirectory stringByAppendingPathComponent:
        [NSString stringWithFormat:@".zlauncher-world-copy-%@", NSUUID.UUID.UUIDString]];
    if (suffix >= 1000 || ![self isSafeWorldFolderName:folderName] ||
        ![ZLauncherGameDataUtils isPath:destination insideDirectory:savesDirectory] ||
        ![ZLauncherGameDataUtils isPath:duplicateStagingPath insideDirectory:savesDirectory]) {
        [self showMessage:@"Cannot duplicate world" message:@"A safe destination folder could not be created."];
        return;
    }

    NSProgress *copyProgress = [NSProgress progressWithTotalUnitCount:1];
    UIAlertController *progress = [UIAlertController alertControllerWithTitle:@"Duplicating world"
        message:@"Checking the save folder and preparing a cancellable copy…"
        preferredStyle:UIAlertControllerStyleAlert];
    UIAlertAction *cancelDuplicateAction = [UIAlertAction actionWithTitle:@"Cancel duplicate"
        style:UIAlertActionStyleCancel handler:^(UIAlertAction *action) { [copyProgress cancel]; }];
    [progress addAction:cancelDuplicateAction];
    [self presentViewController:progress animated:YES completion:nil];

    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        NSError *operationError = nil;
        NSFileManager *manager = NSFileManager.defaultManager;
        unsigned long long totalBytes = 0;
        BOOL success = [self validateImportedWorldAtURL:[NSURL fileURLWithPath:sourcePath isDirectory:YES]
                                                   error:&operationError
                                              totalBytes:&totalBytes
                                                progress:copyProgress];
        if (success) {
            copyProgress.totalUnitCount = (int64_t)MAX(totalBytes, 1ULL);
            copyProgress.completedUnitCount = 0;
        }
        if (success && copyProgress.cancelled) {
            operationError = [NSError errorWithDomain:@"ZLauncherWorldDuplicate" code:5
                userInfo:@{NSLocalizedDescriptionKey:@"World duplication was cancelled before copying began."}];
            success = NO;
        }
        if (success && ([manager fileExistsAtPath:destination] || [manager fileExistsAtPath:duplicateStagingPath])) {
            operationError = [NSError errorWithDomain:@"ZLauncherWorldDuplicate" code:1
                userInfo:@{NSLocalizedDescriptionKey:@"The destination already exists. Nothing was replaced."}];
            success = NO;
        }

        if (success) {
            success = [self copyWorldAtPath:sourcePath toPath:duplicateStagingPath progress:copyProgress
                updateHandler:^(unsigned long long copiedBytes, unsigned long long total) {
                    NSString *copied = [NSByteCountFormatter stringFromByteCount:(long long)copiedBytes countStyle:NSByteCountFormatterCountStyleFile];
                    NSString *expected = [NSByteCountFormatter stringFromByteCount:(long long)total countStyle:NSByteCountFormatterCountStyleFile];
                    NSUInteger percent = total > 0 ? (NSUInteger)MIN(100ULL, copiedBytes * 100ULL / total) : 100;
                    dispatch_async(dispatch_get_main_queue(), ^{
                        if (progress.presentingViewController && !progress.isBeingDismissed) {
                            progress.message = [NSString stringWithFormat:@"Duplicated %@ of %@ (%lu%%). The original world stays untouched.", copied, expected, (unsigned long)percent];
                        }
                    });
                } error:&operationError];
        }

        if (success && copyProgress.cancelled) {
            operationError = [NSError errorWithDomain:@"ZLauncherWorldDuplicate" code:5
                userInfo:@{NSLocalizedDescriptionKey:@"World duplication was cancelled. The partial copy will be removed."}];
            success = NO;
        }
        if (success && [ZLauncherNBTReader readWorldMetadataAtPath:[duplicateStagingPath stringByAppendingPathComponent:@"level.dat"] error:&operationError] == nil) {
            success = NO;
            if (!operationError) operationError = [NSError errorWithDomain:@"ZLauncherWorldDuplicate" code:3
                userInfo:@{NSLocalizedDescriptionKey:@"The copied world failed its metadata check."}];
        }
        if (success && [manager fileExistsAtPath:destination]) {
            operationError = [NSError errorWithDomain:@"ZLauncherWorldDuplicate" code:4
                userInfo:@{NSLocalizedDescriptionKey:@"A world folder with that name appeared during the copy. The existing folder was preserved."}];
            success = NO;
        }

        if (success) {
            dispatch_sync(dispatch_get_main_queue(), ^{
                cancelDuplicateAction.enabled = NO;
                progress.message = @"Finalizing the verified world duplicate…";
            });
            if (copyProgress.cancelled) {
                operationError = [NSError errorWithDomain:@"ZLauncherWorldDuplicate" code:5
                    userInfo:@{NSLocalizedDescriptionKey:@"World duplication was cancelled before the duplicate could be activated."}];
                success = NO;
            }
        }
        if (success && ![manager moveItemAtPath:duplicateStagingPath toPath:destination error:&operationError]) success = NO;
        if (!success) [manager removeItemAtPath:duplicateStagingPath error:nil];

        dispatch_async(dispatch_get_main_queue(), ^{
            void (^showResult)(void) = ^{
                if (copyProgress.cancelled) {
                    [self showMessage:@"Duplicate cancelled" message:@"The partial copy was removed. The original world was not changed."];
                } else if (success) {
                    [self showMessage:@"World duplicated" message:[NSString stringWithFormat:@"Created %@ in the selected installation.", folderName]];
                } else {
                    [self showMessage:@"Duplicate failed" message:operationError.localizedDescription ?: @"Unable to duplicate this world."];
                }
                [self reloadWorlds];
            };
            if (progress.presentingViewController && !progress.isBeingDismissed) {
                [progress dismissViewControllerAnimated:YES completion:showResult];
            } else {
                showResult();
            }
        });
    });
}

- (void)renameWorld:(NSDictionary *)world {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Rename save folder" message:@"This changes the folder name only. The in-game world title remains stored in level.dat." preferredStyle:UIAlertControllerStyleAlert];
    [alert addTextFieldWithConfigurationHandler:^(UITextField *field) {
        field.text = world[@"folder"];
        field.autocorrectionType = UITextAutocorrectionTypeNo;
    }];
    [alert addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:@"Rename folder" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        NSString *newName = [alert.textFields.firstObject.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        if (![self isSafeWorldFolderName:newName]) {
            [self showMessage:@"Invalid world name" message:@"Use 1-64 characters without path separators or special path components."];
            return;
        }
        if ([newName isEqualToString:world[@"folder"]]) return;
        NSString *target = [self.savesDirectory stringByAppendingPathComponent:newName];
        if ([NSFileManager.defaultManager fileExistsAtPath:target]) {
            [self showMessage:@"Name already exists" message:@"Another world already uses that folder name."];
            return;
        }
        NSError *error = nil;
        if (![NSFileManager.defaultManager moveItemAtPath:world[@"path"] toPath:target error:&error]) {
            [self showMessage:@"Rename failed" message:error.localizedDescription ?: @"Unable to rename this world."];
            return;
        }
        [self reloadWorlds];
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (BOOL)isSafeWorldFolderName:(NSString *)name {
    if (![name isKindOfClass:NSString.class] || name.length == 0 || name.length > 64) return NO;
    if ([name isEqualToString:@"."] || [name isEqualToString:@".."]) return NO;
    NSCharacterSet *invalid = [NSCharacterSet characterSetWithCharactersInString:@"/\\:"];
    return [name rangeOfCharacterFromSet:invalid].location == NSNotFound;
}

- (void)confirmDeleteWorld:(NSDictionary *)world sourceView:(UIView *)sourceView {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Delete world?"
                                                                   message:[NSString stringWithFormat:@"This permanently removes “%@”. Export it first if you want a backup.", world[@"name"]]
                                                            preferredStyle:UIAlertControllerStyleActionSheet];
    [alert addAction:[UIAlertAction actionWithTitle:@"Delete" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action) {
        NSError *error = nil;
        if (![NSFileManager.defaultManager removeItemAtPath:world[@"path"] error:&error]) {
            [self showMessage:@"Delete failed" message:error.localizedDescription ?: @"Unable to delete this world."];
        }
        [self reloadWorlds];
    }]];
    [alert addAction:[UIAlertAction actionWithTitle:localize(@"Cancel", nil) style:UIAlertActionStyleCancel handler:nil]];
    alert.popoverPresentationController.sourceView = sourceView ?: self.view;
    alert.popoverPresentationController.sourceRect = sourceView ? sourceView.bounds : self.view.bounds;
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)importWorld {
    if (self.savesDirectory.length == 0) {
        [self reloadWorlds];
        if (self.savesDirectory.length == 0) return;
    }
    UIDocumentPickerViewController *picker = [[UIDocumentPickerViewController alloc] initForOpeningContentTypes:@[UTTypeFolder] asCopy:YES];
    picker.delegate = self;
    [self presentViewController:picker animated:YES completion:nil];
}

- (BOOL)validateImportedWorldAtURL:(NSURL *)source error:(NSError **)error totalBytes:(unsigned long long *)totalBytesOut progress:(NSProgress *)progress {
    NSFileManager *manager = NSFileManager.defaultManager;
    NSArray<NSURLResourceKey> *keys = @[NSURLIsSymbolicLinkKey, NSURLIsDirectoryKey, NSURLIsRegularFileKey, NSURLFileSizeKey];

    NSDictionary *rootValues = [source resourceValuesForKeys:keys error:error];
    if (!rootValues || ![rootValues[NSURLIsDirectoryKey] boolValue] || [rootValues[NSURLIsSymbolicLinkKey] boolValue]) {
        if (error && !*error) *error = [NSError errorWithDomain:@"ZLauncherWorldImport" code:10
            userInfo:@{NSLocalizedDescriptionKey:@"The selected world must be a regular folder, not a symbolic link."}];
        return NO;
    }

    NSURL *levelURL = [source URLByAppendingPathComponent:@"level.dat" isDirectory:NO];
    NSDictionary *levelValues = [levelURL resourceValuesForKeys:keys error:error];
    if (!levelValues || ![levelValues[NSURLIsRegularFileKey] boolValue] || [levelValues[NSURLIsSymbolicLinkKey] boolValue]) {
        if (error && !*error) *error = [NSError errorWithDomain:@"ZLauncherWorldImport" code:11
            userInfo:@{NSLocalizedDescriptionKey:@"The selected folder must contain a regular level.dat file."}];
        return NO;
    }
    if ([ZLauncherNBTReader readWorldMetadataAtPath:levelURL.path error:error] == nil) {
        if (error && !*error) *error = [NSError errorWithDomain:@"ZLauncherWorldImport" code:12
            userInfo:@{NSLocalizedDescriptionKey:@"The selected level.dat is not a supported Minecraft world save."}];
        return NO;
    }

    NSString *rootPath = source.URLByStandardizingPath.path;
    __block NSError *enumerationError = nil;
    NSDirectoryEnumerator<NSURL *> *enumerator = [manager enumeratorAtURL:source
        includingPropertiesForKeys:keys
                           options:0
                      errorHandler:^BOOL(NSURL *url, NSError *enumerationFailure) {
        enumerationError = enumerationFailure;
        return NO;
    }];
    if (!enumerator) {
        if (error) *error = enumerationError ?: [NSError errorWithDomain:@"ZLauncherWorldImport" code:13
            userInfo:@{NSLocalizedDescriptionKey:@"Unable to inspect the selected world folder."}];
        return NO;
    }

    const NSUInteger maximumEntries = 150000;
    const unsigned long long maximumBytes = 20ULL * 1024ULL * 1024ULL * 1024ULL;
    NSUInteger entryCount = 0;
    unsigned long long totalBytes = 0;
    for (NSURL *itemURL in enumerator) {
        if (progress.cancelled) {
            if (error) *error = [NSError errorWithDomain:@"ZLauncherWorldImport" code:22
                userInfo:@{NSLocalizedDescriptionKey:@"World validation was cancelled."}];
            return NO;
        }
        entryCount += 1;
        if (entryCount > maximumEntries) {
            if (error) *error = [NSError errorWithDomain:@"ZLauncherWorldImport" code:14
                userInfo:@{NSLocalizedDescriptionKey:@"This world contains too many files to import safely."}];
            return NO;
        }
        NSString *itemPath = itemURL.URLByStandardizingPath.path;
        if (![itemPath hasPrefix:[rootPath stringByAppendingString:@"/"]]) {
            if (error) *error = [NSError errorWithDomain:@"ZLauncherWorldImport" code:15
                userInfo:@{NSLocalizedDescriptionKey:@"A world item resolves outside the selected folder."}];
            return NO;
        }

        NSError *valueError = nil;
        NSDictionary *values = [itemURL resourceValuesForKeys:keys error:&valueError];
        if (!values) {
            if (error) *error = valueError ?: [NSError errorWithDomain:@"ZLauncherWorldImport" code:16
                userInfo:@{NSLocalizedDescriptionKey:@"Unable to inspect a file inside the selected world."}];
            return NO;
        }
        if ([values[NSURLIsSymbolicLinkKey] boolValue]) {
            if (error) *error = [NSError errorWithDomain:@"ZLauncherWorldImport" code:17
                userInfo:@{NSLocalizedDescriptionKey:@"This world contains a symbolic link. Import was blocked to prevent files escaping the save folder."}];
            return NO;
        }
        if ([values[NSURLIsRegularFileKey] boolValue]) {
            unsigned long long size = [values[NSURLFileSizeKey] unsignedLongLongValue];
            if (size > maximumBytes - totalBytes) {
                if (error) *error = [NSError errorWithDomain:@"ZLauncherWorldImport" code:18
                    userInfo:@{NSLocalizedDescriptionKey:@"This world is larger than the 20 GB import safety limit."}];
                return NO;
            }
            totalBytes += size;
        }
    }
    if (enumerationError) {
        if (error) *error = enumerationError;
        return NO;
    }
    if (progress.cancelled) {
        if (error) *error = [NSError errorWithDomain:@"ZLauncherWorldImport" code:22
            userInfo:@{NSLocalizedDescriptionKey:@"World validation was cancelled."}];
        return NO;
    }
    if (totalBytesOut) *totalBytesOut = totalBytes;
    return YES;
}

- (BOOL)validateImportedWorldAtURL:(NSURL *)source error:(NSError **)error {
    return [self validateImportedWorldAtURL:source error:error totalBytes:NULL progress:nil];
}

- (BOOL)copyWorldAtPath:(NSString *)sourcePath
                 toPath:(NSString *)destinationPath
               progress:(NSProgress *)progress
          updateHandler:(void (^)(unsigned long long copiedBytes, unsigned long long totalBytes))updateHandler
                  error:(NSError **)error {
    NSFileManager *manager = NSFileManager.defaultManager;
    NSString *sourceRoot = sourcePath.stringByStandardizingPath;
    NSString *destinationRoot = destinationPath.stringByStandardizingPath;
    NSDictionary *sourceRootAttributes = [manager attributesOfItemAtPath:sourceRoot error:error];
    if (![sourceRootAttributes[NSFileType] isEqualToString:NSFileTypeDirectory] ||
        [sourceRootAttributes[NSFileType] isEqualToString:NSFileTypeSymbolicLink] ||
        !destinationRoot.isAbsolutePath) {
        if (error && !*error) *error = [NSError errorWithDomain:@"ZLauncherWorldCopy" code:1
            userInfo:@{NSLocalizedDescriptionKey:@"The source world or staging directory is invalid."}];
        return NO;
    }
    if ([manager fileExistsAtPath:destinationRoot]) {
        if (error) *error = [NSError errorWithDomain:@"ZLauncherWorldCopy" code:2
            userInfo:@{NSLocalizedDescriptionKey:@"The temporary world destination already exists."}];
        return NO;
    }
    if (![manager createDirectoryAtPath:destinationRoot withIntermediateDirectories:NO attributes:nil error:error]) {
        return NO;
    }

    NSArray<NSURLResourceKey> *keys = @[NSURLIsSymbolicLinkKey, NSURLIsDirectoryKey, NSURLIsRegularFileKey, NSURLFileSizeKey];
    NSURL *sourceURL = [NSURL fileURLWithPath:sourceRoot isDirectory:YES];
    __block NSError *enumerationError = nil;
    NSDirectoryEnumerator<NSURL *> *enumerator = [manager enumeratorAtURL:sourceURL
        includingPropertiesForKeys:keys
                           options:0
                      errorHandler:^BOOL(NSURL *url, NSError *enumerationFailure) {
        enumerationError = enumerationFailure;
        return NO;
    }];
    if (!enumerator) {
        if (error) *error = enumerationError ?: [NSError errorWithDomain:@"ZLauncherWorldCopy" code:3
            userInfo:@{NSLocalizedDescriptionKey:@"Unable to enumerate the source world."}];
        return NO;
    }

    const NSUInteger chunkSize = 1024 * 1024;
    unsigned long long copiedBytes = 0;
    NSUInteger lastReportedPercent = NSNotFound;
    BOOL success = YES;
    for (NSURL *itemURL in enumerator) {
        if (progress.cancelled) {
            if (error) *error = [NSError errorWithDomain:@"ZLauncherWorldCopy" code:4
                userInfo:@{NSLocalizedDescriptionKey:@"World copy was cancelled."}];
            success = NO;
            break;
        }

        NSString *itemPath = itemURL.URLByStandardizingPath.path;
        if (![itemPath hasPrefix:[sourceRoot stringByAppendingString:@"/"]] ||
            ![ZLauncherGameDataUtils isPath:itemPath insideDirectory:sourceRoot]) {
            if (error) *error = [NSError errorWithDomain:@"ZLauncherWorldCopy" code:5
                userInfo:@{NSLocalizedDescriptionKey:@"A source item resolved outside the selected world."}];
            success = NO;
            break;
        }

        NSError *valueError = nil;
        NSDictionary *values = [itemURL resourceValuesForKeys:keys error:&valueError];
        if (!values) {
            if (error) *error = valueError ?: [NSError errorWithDomain:@"ZLauncherWorldCopy" code:6
                userInfo:@{NSLocalizedDescriptionKey:@"Unable to inspect a source world item."}];
            success = NO;
            break;
        }
        if ([values[NSURLIsSymbolicLinkKey] boolValue]) {
            if (error) *error = [NSError errorWithDomain:@"ZLauncherWorldCopy" code:7
                userInfo:@{NSLocalizedDescriptionKey:@"A symbolic link appeared during copying. The operation was stopped."}];
            success = NO;
            break;
        }

        NSString *relativePath = [itemPath substringFromIndex:sourceRoot.length + 1];
        if (relativePath.length == 0 || [relativePath containsString:@"../"] || [relativePath isEqualToString:@".."]) {
            if (error) *error = [NSError errorWithDomain:@"ZLauncherWorldCopy" code:8
                userInfo:@{NSLocalizedDescriptionKey:@"A world item has an unsafe relative path."}];
            success = NO;
            break;
        }
        NSString *targetPath = [[destinationRoot stringByAppendingPathComponent:relativePath] stringByStandardizingPath];
        if (![ZLauncherGameDataUtils isPath:targetPath insideDirectory:destinationRoot]) {
            if (error) *error = [NSError errorWithDomain:@"ZLauncherWorldCopy" code:9
                userInfo:@{NSLocalizedDescriptionKey:@"A destination item escaped the staging world folder."}];
            success = NO;
            break;
        }

        if ([values[NSURLIsDirectoryKey] boolValue]) {
            if (![manager createDirectoryAtPath:targetPath withIntermediateDirectories:YES attributes:nil error:error]) {
                success = NO;
                break;
            }
            continue;
        }
        if (![values[NSURLIsRegularFileKey] boolValue]) {
            if (error) *error = [NSError errorWithDomain:@"ZLauncherWorldCopy" code:10
                userInfo:@{NSLocalizedDescriptionKey:@"The world contains an unsupported file type."}];
            success = NO;
            break;
        }

        NSDictionary *fileAttributes = [manager attributesOfItemAtPath:itemPath error:error];
        if (![fileAttributes[NSFileType] isEqualToString:NSFileTypeRegular] ||
            [fileAttributes[NSFileType] isEqualToString:NSFileTypeSymbolicLink]) {
            if (error && !*error) *error = [NSError errorWithDomain:@"ZLauncherWorldCopy" code:11
                userInfo:@{NSLocalizedDescriptionKey:@"A source file changed into an unsupported file type during copying."}];
            success = NO;
            break;
        }
        unsigned long long expectedSize = [fileAttributes[NSFileSize] unsignedLongLongValue];
        if (![manager createDirectoryAtPath:targetPath.stringByDeletingLastPathComponent
                 withIntermediateDirectories:YES attributes:nil error:error]) {
            success = NO;
            break;
        }
        NSMutableDictionary *destinationAttributes = [NSMutableDictionary new];
        if (fileAttributes[NSFilePosixPermissions]) destinationAttributes[NSFilePosixPermissions] = fileAttributes[NSFilePosixPermissions];
        if (![manager createFileAtPath:targetPath contents:nil attributes:destinationAttributes]) {
            if (error) *error = [NSError errorWithDomain:@"ZLauncherWorldCopy" code:12
                userInfo:@{NSLocalizedDescriptionKey:@"Could not create a staged world file."}];
            success = NO;
            break;
        }

        NSFileHandle *input = [NSFileHandle fileHandleForReadingAtPath:itemPath];
        NSFileHandle *output = [NSFileHandle fileHandleForWritingAtPath:targetPath];
        if (!input || !output) {
            @try { [input closeFile]; } @catch (__unused NSException *exception) {}
            @try { [output closeFile]; } @catch (__unused NSException *exception) {}
            if (error) *error = [NSError errorWithDomain:@"ZLauncherWorldCopy" code:13
                userInfo:@{NSLocalizedDescriptionKey:@"Could not open a staged world file for copying."}];
            success = NO;
            break;
        }

        unsigned long long fileBytesCopied = 0;
        @try {
            while (YES) {
                if (progress.cancelled) {
                    if (error) *error = [NSError errorWithDomain:@"ZLauncherWorldCopy" code:4
                        userInfo:@{NSLocalizedDescriptionKey:@"World copy was cancelled."}];
                    success = NO;
                    break;
                }
                NSData *chunk = [input readDataOfLength:chunkSize];
                if (chunk.length == 0) break;
                [output writeData:chunk];
                fileBytesCopied += chunk.length;
                copiedBytes += chunk.length;
                progress.completedUnitCount = (int64_t)MIN(copiedBytes, (unsigned long long)progress.totalUnitCount);
                NSUInteger percent = progress.totalUnitCount > 0
                    ? (NSUInteger)MIN(100ULL, (copiedBytes * 100ULL) / (unsigned long long)progress.totalUnitCount) : 100;
                if (updateHandler && percent != lastReportedPercent) {
                    lastReportedPercent = percent;
                    updateHandler(copiedBytes, (unsigned long long)progress.totalUnitCount);
                }
            }
            [input closeFile];
            [output closeFile];
        } @catch (NSException *exception) {
            @try { [input closeFile]; } @catch (__unused NSException *ignored) {}
            @try { [output closeFile]; } @catch (__unused NSException *ignored) {}
            if (error) *error = [NSError errorWithDomain:@"ZLauncherWorldCopy" code:14
                userInfo:@{NSLocalizedDescriptionKey:exception.reason ?: @"A world file could not be copied."}];
            success = NO;
        }

        if (!success) {
            [manager removeItemAtPath:targetPath error:nil];
            break;
        }
        if (fileBytesCopied != expectedSize) {
            [manager removeItemAtPath:targetPath error:nil];
            if (error) *error = [NSError errorWithDomain:@"ZLauncherWorldCopy" code:15
                userInfo:@{NSLocalizedDescriptionKey:@"A world file changed size while it was being copied."}];
            success = NO;
            break;
        }
        NSDate *modificationDate = fileAttributes[NSFileModificationDate];
        if (modificationDate && ![manager setAttributes:@{NSFileModificationDate:modificationDate} ofItemAtPath:targetPath error:error]) {
            success = NO;
            break;
        }
    }

    if (success && enumerationError) {
        if (error) *error = enumerationError;
        success = NO;
    }
    if (success && progress.cancelled) {
        if (error) *error = [NSError errorWithDomain:@"ZLauncherWorldCopy" code:4
            userInfo:@{NSLocalizedDescriptionKey:@"World copy was cancelled."}];
        success = NO;
    }
    if (success && copiedBytes != (unsigned long long)progress.totalUnitCount) {
        if (error) *error = [NSError errorWithDomain:@"ZLauncherWorldCopy" code:16
            userInfo:@{NSLocalizedDescriptionKey:@"The source world changed size during copying. Please retry."}];
        success = NO;
    }
    if (success) {
        progress.completedUnitCount = progress.totalUnitCount;
        if (updateHandler) updateHandler(copiedBytes, (unsigned long long)progress.totalUnitCount);
    }
    return success;
}

- (void)documentPicker:(UIDocumentPickerViewController *)controller didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
    NSURL *source = urls.firstObject;
    if (!source) return;
    NSError *pathError = nil;
    NSDictionary *profile = [PLProfiles.current selectedProfile] ?: @{};
    NSString *versionID = [profile[@"lastVersionId"] isKindOfClass:NSString.class]
        ? profile[@"lastVersionId"] : @"latest-release";
    NSString *gameDirectory = [ZLauncherGameDataUtils gameDataDirectoryForProfile:profile
                                                                 versionIdentifier:versionID
                                                                             error:&pathError];
    if (gameDirectory.length == 0) {
        [self showMessage:@"Import failed" message:pathError.localizedDescription ?: @"The selected installation folder is unavailable."];
        return;
    }
    self.savesDirectory = [gameDirectory stringByAppendingPathComponent:@"saves"];
    NSString *savesDirectory = [self.savesDirectory copy];
    if (![ZLauncherGameDataUtils isPath:savesDirectory insideDirectory:gameDirectory]) {
        [self showMessage:@"Import failed" message:@"The selected installation's saves folder failed path validation."];
        return;
    }

    BOOL accessed = [source startAccessingSecurityScopedResource];
    NSString *name = source.lastPathComponent;
    if (![self isSafeWorldFolderName:name]) {
        if (accessed) [source stopAccessingSecurityScopedResource];
        [self showMessage:@"Import failed" message:@"The selected folder has an invalid name."];
        return;
    }
    NSString *destination = [savesDirectory stringByAppendingPathComponent:name];
    if ([NSFileManager.defaultManager fileExistsAtPath:destination]) {
        NSUInteger suffix = 2;
        do {
            destination = [savesDirectory stringByAppendingPathComponent:
                [NSString stringWithFormat:@"%@ (%lu)", name, (unsigned long)suffix++]];
        } while ([NSFileManager.defaultManager fileExistsAtPath:destination] && suffix < 1000);
        if (suffix >= 1000) {
            if (accessed) [source stopAccessingSecurityScopedResource];
            [self showMessage:@"Import failed" message:@"Too many worlds already use this name."];
            return;
        }
    }
    NSString *stagingPath = [savesDirectory stringByAppendingPathComponent:
        [NSString stringWithFormat:@".zlauncher-world-import-%@", NSUUID.UUID.UUIDString]];
    if (![ZLauncherGameDataUtils isPath:destination insideDirectory:savesDirectory] ||
        ![ZLauncherGameDataUtils isPath:stagingPath insideDirectory:savesDirectory]) {
        if (accessed) [source stopAccessingSecurityScopedResource];
        [self showMessage:@"Import failed" message:@"The destination path failed validation."];
        return;
    }

    NSProgress *copyProgress = [NSProgress progressWithTotalUnitCount:1];
    UIAlertController *progress = [UIAlertController alertControllerWithTitle:@"Importing world"
        message:@"Checking world files and preparing a cancellable copy…"
        preferredStyle:UIAlertControllerStyleAlert];
    UIAlertAction *cancelAction = [UIAlertAction actionWithTitle:@"Cancel import" style:UIAlertActionStyleCancel
        handler:^(UIAlertAction *action) { [copyProgress cancel]; }];
    [progress addAction:cancelAction];
    [self presentViewController:progress animated:YES completion:nil];

    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        NSError *workError = nil;
        NSFileManager *manager = NSFileManager.defaultManager;
        unsigned long long totalBytes = 0;
        BOOL success = [self validateImportedWorldAtURL:source error:&workError totalBytes:&totalBytes progress:copyProgress];
        if (success) {
            copyProgress.totalUnitCount = (int64_t)MAX(totalBytes, 1ULL);
            copyProgress.completedUnitCount = 0;
        }
        if (success && copyProgress.cancelled) {
            workError = [NSError errorWithDomain:@"ZLauncherWorldImport" code:22
                userInfo:@{NSLocalizedDescriptionKey:@"World import was cancelled before copying began."}];
            success = NO;
        }
        if (success && ![manager createDirectoryAtPath:savesDirectory withIntermediateDirectories:YES attributes:nil error:&workError]) success = NO;
        if (success && ([manager fileExistsAtPath:destination] || [manager fileExistsAtPath:stagingPath])) {
            workError = [NSError errorWithDomain:@"ZLauncherWorldImport" code:20
                userInfo:@{NSLocalizedDescriptionKey:@"The destination already exists. No existing world was replaced."}];
            success = NO;
        }

        if (success) {
            NSFileCoordinator *coordinator = [[NSFileCoordinator alloc] initWithFilePresenter:nil];
            __block NSError *copyError = nil;
            __block BOOL copySucceeded = NO;
            NSError *coordinationError = nil;
            [coordinator coordinateReadingItemAtURL:source options:NSFileCoordinatorReadingWithoutChanges error:&coordinationError
                byAccessor:^(NSURL *coordinatedURL) {
                    copySucceeded = [self copyWorldAtPath:coordinatedURL.path toPath:stagingPath progress:copyProgress
                        updateHandler:^(unsigned long long copiedBytes, unsigned long long total) {
                            NSString *copied = [NSByteCountFormatter stringFromByteCount:(long long)copiedBytes countStyle:NSByteCountFormatterCountStyleFile];
                            NSString *expected = [NSByteCountFormatter stringFromByteCount:(long long)total countStyle:NSByteCountFormatterCountStyleFile];
                            NSUInteger percent = total > 0 ? (NSUInteger)MIN(100ULL, copiedBytes * 100ULL / total) : 100;
                            dispatch_async(dispatch_get_main_queue(), ^{
                                if (progress.presentingViewController && !progress.isBeingDismissed) {
                                    progress.message = [NSString stringWithFormat:@"Copied %@ of %@ (%lu%%). The active world is untouched until verification finishes.", copied, expected, (unsigned long)percent];
                                }
                            });
                        } error:&copyError];
                }];
            workError = copyError ?: coordinationError;
            success = copySucceeded && workError == nil;
        }

        if (success && copyProgress.cancelled) {
            workError = [NSError errorWithDomain:@"ZLauncherWorldImport" code:22
                userInfo:@{NSLocalizedDescriptionKey:@"World import was cancelled. The partial copy will be removed."}];
            success = NO;
        }
        if (success && [ZLauncherNBTReader readWorldMetadataAtPath:[stagingPath stringByAppendingPathComponent:@"level.dat"] error:&workError] == nil && !workError) {
            workError = [NSError errorWithDomain:@"ZLauncherWorldImport" code:19
                userInfo:@{NSLocalizedDescriptionKey:@"The copied world failed its final metadata check."}];
            success = NO;
        }
        if (success && [manager fileExistsAtPath:destination]) {
            workError = [NSError errorWithDomain:@"ZLauncherWorldImport" code:21
                userInfo:@{NSLocalizedDescriptionKey:@"A world folder with that name appeared during import. The existing folder was preserved."}];
            success = NO;
        }
        if (success) {
            dispatch_sync(dispatch_get_main_queue(), ^{
                cancelAction.enabled = NO;
                progress.message = @"Finalizing the verified world import…";
            });
            if (copyProgress.cancelled) {
                workError = [NSError errorWithDomain:@"ZLauncherWorldImport" code:22
                    userInfo:@{NSLocalizedDescriptionKey:@"World import was cancelled before the save could be activated."}];
                success = NO;
            }
        }
        if (success && ![manager moveItemAtPath:stagingPath toPath:destination error:&workError]) success = NO;
        if (!success) [manager removeItemAtPath:stagingPath error:nil];

        dispatch_async(dispatch_get_main_queue(), ^{
            if (accessed) [source stopAccessingSecurityScopedResource];
            void (^showResult)(void) = ^{
                if (copyProgress.cancelled) [self showMessage:@"Import cancelled" message:@"The temporary copy was removed. Your existing worlds were not changed."];
                else if (workError) [self showMessage:@"Import failed" message:workError.localizedDescription ?: @"Unable to import this world."];
                else [self showMessage:@"World imported" message:@"The verified world was copied into the selected installation's saves folder."];
                [self reloadWorlds];
            };
            if (progress.presentingViewController && !progress.isBeingDismissed) {
                [progress dismissViewControllerAnimated:YES completion:showResult];
            } else showResult();
        });
    });
}

- (NSString *)backupRootForWorld:(NSDictionary *)world {
    NSString *folderName = [world[@"folder"] isKindOfClass:NSString.class] ? world[@"folder"] : nil;
    NSString *gameDirectory = [self.savesDirectory stringByDeletingLastPathComponent];
    if (![self isSafeWorldFolderName:folderName] || gameDirectory.length == 0) return nil;

    NSString *backupBase = [[gameDirectory stringByAppendingPathComponent:@".zlauncher/backups/worlds"]
        stringByStandardizingPath];
    NSString *backupRoot = [[backupBase stringByAppendingPathComponent:folderName] stringByStandardizingPath];
    if (![ZLauncherGameDataUtils isPath:backupBase insideDirectory:gameDirectory] ||
        ![ZLauncherGameDataUtils isPath:backupRoot insideDirectory:gameDirectory] ||
        [backupRoot isEqualToString:gameDirectory]) {
        return nil;
    }
    return backupRoot;
}
- (void)createBackupForWorld:(NSDictionary *)world {
    NSString *sourcePath = [world[@"path"] isKindOfClass:NSString.class] ? world[@"path"] : nil;
    NSString *savesDirectory = [self.savesDirectory copy];
    NSString *backupRoot = [self backupRootForWorld:world];
    if (sourcePath.length == 0 || savesDirectory.length == 0 || backupRoot.length == 0 ||
        ![ZLauncherGameDataUtils isPath:sourcePath insideDirectory:savesDirectory]) {
        [self showMessage:@"Backup failed" message:@"The world or backup path is no longer inside the selected installation."];
        return;
    }
    NSString *identifier = [NSString stringWithFormat:@"%lld-%@",
        (long long)llround(NSDate.date.timeIntervalSince1970 * 1000.0), NSUUID.UUID.UUIDString.lowercaseString];
    NSString *staging = [backupRoot stringByAppendingPathComponent:[@".staging-" stringByAppendingString:identifier]];
    NSString *destination = [backupRoot stringByAppendingPathComponent:identifier];
    NSString *stagingWorld = [staging stringByAppendingPathComponent:@"world"];
    if (![ZLauncherGameDataUtils isPath:staging insideDirectory:backupRoot] ||
        ![ZLauncherGameDataUtils isPath:destination insideDirectory:backupRoot]) {
        [self showMessage:@"Backup failed" message:@"The backup destination failed path validation."];
        return;
    }

    NSProgress *copyProgress = [NSProgress progressWithTotalUnitCount:1];
    UIAlertController *progress = [UIAlertController alertControllerWithTitle:@"Backing up world"
        message:@"Validating the save and preparing a cancellable backup…"
        preferredStyle:UIAlertControllerStyleAlert];
    UIAlertAction *cancelAction = [UIAlertAction actionWithTitle:@"Cancel backup" style:UIAlertActionStyleCancel
        handler:^(UIAlertAction *action) { [copyProgress cancel]; }];
    [progress addAction:cancelAction];
    [self presentViewController:progress animated:YES completion:nil];
    __weak typeof(self) weakSelf = self;

    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        NSError *workError = nil;
        NSFileManager *manager = NSFileManager.defaultManager;
        LauncherWorldManagerViewController *strongSelf = weakSelf;
        unsigned long long totalBytes = 0;
        BOOL success = strongSelf != nil &&
            [strongSelf validateImportedWorldAtURL:[NSURL fileURLWithPath:sourcePath isDirectory:YES]
                                              error:&workError totalBytes:&totalBytes progress:copyProgress];
        if (!success && workError == nil) {
            workError = [NSError errorWithDomain:@"ZLauncherWorldBackup" code:3
                userInfo:@{NSLocalizedDescriptionKey:@"The world manager is no longer available."}];
        }
        if (success) {
            copyProgress.totalUnitCount = (int64_t)MAX(totalBytes, 1ULL);
            copyProgress.completedUnitCount = 0;
        }
        if (success && copyProgress.cancelled) {
            workError = [NSError errorWithDomain:@"ZLauncherWorldBackup" code:4
                userInfo:@{NSLocalizedDescriptionKey:@"World backup was cancelled before copying began."}];
            success = NO;
        }
        if (success && ![manager createDirectoryAtPath:backupRoot withIntermediateDirectories:YES attributes:nil error:&workError]) success = NO;
        if (success && ([manager fileExistsAtPath:staging] || [manager fileExistsAtPath:destination])) {
            workError = [NSError errorWithDomain:@"ZLauncherWorldBackup" code:1
                userInfo:@{NSLocalizedDescriptionKey:@"A backup with this identifier already exists."}];
            success = NO;
        }
        if (success && (![ZLauncherGameDataUtils isPath:backupRoot insideDirectory:savesDirectory.stringByDeletingLastPathComponent] ||
                        ![ZLauncherGameDataUtils isPath:staging insideDirectory:backupRoot])) {
            workError = [NSError errorWithDomain:@"ZLauncherWorldBackup" code:2
                userInfo:@{NSLocalizedDescriptionKey:@"The backup folder failed path validation."}];
            success = NO;
        }
        if (success && ![manager createDirectoryAtPath:staging withIntermediateDirectories:NO attributes:nil error:&workError]) success = NO;
        if (success) {
            success = [strongSelf copyWorldAtPath:sourcePath toPath:stagingWorld progress:copyProgress
                updateHandler:^(unsigned long long copiedBytes, unsigned long long total) {
                    NSString *copied = [NSByteCountFormatter stringFromByteCount:(long long)copiedBytes countStyle:NSByteCountFormatterCountStyleFile];
                    NSString *expected = [NSByteCountFormatter stringFromByteCount:(long long)total countStyle:NSByteCountFormatterCountStyleFile];
                    NSUInteger percent = total > 0 ? (NSUInteger)MIN(100ULL, copiedBytes * 100ULL / total) : 100;
                    dispatch_async(dispatch_get_main_queue(), ^{
                        if (progress.presentingViewController && !progress.isBeingDismissed) {
                            progress.message = [NSString stringWithFormat:@"Backed up %@ of %@ (%lu%%). The original world stays playable.", copied, expected, (unsigned long)percent];
                        }
                    });
                } error:&workError];
        }
        if (success && copyProgress.cancelled) {
            workError = [NSError errorWithDomain:@"ZLauncherWorldBackup" code:4
                userInfo:@{NSLocalizedDescriptionKey:@"World backup was cancelled. The staging copy will be removed."}];
            success = NO;
        }
        if (success && ![strongSelf validateImportedWorldAtURL:[NSURL fileURLWithPath:stagingWorld isDirectory:YES] error:&workError totalBytes:NULL progress:copyProgress]) success = NO;
        if (success) {
            NSDictionary *manifest = @{
                @"formatVersion": @1, @"worldFolder": world[@"folder"] ?: @"World",
                @"worldName": world[@"name"] ?: world[@"folder"] ?: @"World",
                @"createdAt": @([NSDate.date timeIntervalSince1970]), @"backupIdentifier": identifier
            };
            NSData *manifestData = [NSJSONSerialization dataWithJSONObject:manifest options:NSJSONWritingPrettyPrinted error:&workError];
            if (manifestData == nil || ![manifestData writeToFile:[staging stringByAppendingPathComponent:@"manifest.json"] options:NSDataWritingAtomic error:&workError]) success = NO;
        }
        if (success) {
            dispatch_sync(dispatch_get_main_queue(), ^{
                cancelAction.enabled = NO;
                progress.message = @"Finalizing the verified world backup…";
            });
            if (copyProgress.cancelled) {
                workError = [NSError errorWithDomain:@"ZLauncherWorldBackup" code:4
                    userInfo:@{NSLocalizedDescriptionKey:@"World backup was cancelled before it could be committed."}];
                success = NO;
            }
        }
        if (success && ![manager moveItemAtPath:staging toPath:destination error:&workError]) success = NO;
        if (!success) [manager removeItemAtPath:staging error:nil];

        dispatch_async(dispatch_get_main_queue(), ^{
            LauncherWorldManagerViewController *controller = weakSelf;
            if (!controller) return;
            void (^showResult)(void) = ^{
                if (copyProgress.cancelled) [controller showMessage:@"Backup cancelled" message:@"The incomplete staging copy was removed. Existing backups and the active world were left untouched."];
                else if (success) [controller showMessage:@"Backup created" message:[NSString stringWithFormat:@"A verified backup of %@ was saved inside this installation.", world[@"name"] ?: world[@"folder"]]];
                else [controller showMessage:@"Backup failed" message:workError.localizedDescription ?: @"The world could not be backed up."];
            };
            if (progress.presentingViewController && !progress.isBeingDismissed) [progress dismissViewControllerAnimated:YES completion:showResult];
            else showResult();
        });
    });
}

- (void)showBackupsForWorld:(NSDictionary *)world sourceView:(UIView *)sourceView {
    NSString *backupRoot = [self backupRootForWorld:world];
    if (backupRoot.length == 0) {
        [self showMessage:@"Backups unavailable" message:@"The backup path failed validation."];
        return;
    }

    NSError *directoryError = nil;
    NSArray<NSString *> *entries = [NSFileManager.defaultManager contentsOfDirectoryAtPath:backupRoot error:&directoryError];
    if (directoryError && directoryError.code != NSFileReadNoSuchFileError) {
        [self showMessage:@"Cannot read backups" message:directoryError.localizedDescription];
        return;
    }

    NSMutableArray<NSDictionary *> *backups = [NSMutableArray array];
    for (NSString *entry in entries ?: @[]) {
        if ([entry hasPrefix:@"."] || entry.length == 0) continue;
        NSString *backupPath = [backupRoot stringByAppendingPathComponent:entry];
        if (![ZLauncherGameDataUtils isPath:backupPath insideDirectory:backupRoot]) continue;

        BOOL isDirectory = NO;
        if (![NSFileManager.defaultManager fileExistsAtPath:backupPath isDirectory:&isDirectory] || !isDirectory) continue;
        NSDictionary *manifest = [NSDictionary dictionaryWithContentsOfFile:[backupPath stringByAppendingPathComponent:@"manifest.plist"]];
        if (![manifest isKindOfClass:NSDictionary.class]) {
            NSData *data = [NSData dataWithContentsOfFile:[backupPath stringByAppendingPathComponent:@"manifest.json"]];
            id parsed = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
            manifest = [parsed isKindOfClass:NSDictionary.class] ? parsed : @{};
        }
        NSString *worldPath = [backupPath stringByAppendingPathComponent:@"world"];
        if (![ZLauncherGameDataUtils isPath:worldPath insideDirectory:backupPath] ||
            ![NSFileManager.defaultManager fileExistsAtPath:[worldPath stringByAppendingPathComponent:@"level.dat"]]) continue;

        NSDate *createdAt = [manifest[@"createdAt"] respondsToSelector:@selector(doubleValue)]
            ? [NSDate dateWithTimeIntervalSince1970:[manifest[@"createdAt"] doubleValue]]
            : ([NSFileManager.defaultManager attributesOfItemAtPath:backupPath error:nil][NSFileCreationDate] ?: [NSDate distantPast]);
        [backups addObject:@{
            @"path": backupPath,
            @"worldPath": worldPath,
            @"folder": world[@"folder"] ?: @"World",
            @"name": manifest[@"worldName"] ?: world[@"name"] ?: world[@"folder"] ?: @"World",
            @"createdAt": createdAt
        }];
    }

    [backups sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
        return [b[@"createdAt"] compare:a[@"createdAt"]];
    }];

    if (backups.count == 0) {
        [self showMessage:@"No backups yet" message:@"Create a backup from this world's actions before restoring it."];
        return;
    }

    UIAlertController *menu = [UIAlertController alertControllerWithTitle:@"World backups"
                                                                  message:[NSString stringWithFormat:@"%@ backup(s)", @(backups.count)]
                                                           preferredStyle:UIAlertControllerStyleActionSheet];
    NSDateFormatter *formatter = [NSDateFormatter new];
    formatter.dateStyle = NSDateFormatterMediumStyle;
    formatter.timeStyle = NSDateFormatterShortStyle;
    for (NSDictionary *backup in backups) {
        NSString *title = [formatter stringFromDate:backup[@"createdAt"]];
        [menu addAction:[UIAlertAction actionWithTitle:title
                                                 style:UIAlertActionStyleDefault
                                               handler:^(UIAlertAction *action) {
            [self confirmRestoreBackup:backup forWorld:world backupRoot:backupRoot];
        }]];
    }
    [menu addAction:[UIAlertAction actionWithTitle:localize(@"Cancel", nil)
                                              style:UIAlertActionStyleCancel handler:nil]];
    menu.popoverPresentationController.sourceView = sourceView ?: self.view;
    menu.popoverPresentationController.sourceRect = sourceView ? sourceView.bounds : self.view.bounds;
    [self presentViewController:menu animated:YES completion:nil];
}

- (void)confirmRestoreBackup:(NSDictionary *)backup
                    forWorld:(NSDictionary *)world
                  backupRoot:(NSString *)backupRoot {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Restore this backup?"
                                                                   message:@"The current world will first be moved into a separate pre-restore backup. The selected backup will then replace the active save."
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:localize(@"Cancel", nil)
                                              style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:@"Restore" style:UIAlertActionStyleDestructive
                                             handler:^(UIAlertAction *action) {
        [self performRestoreBackup:backup forWorld:world backupRoot:backupRoot];
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}
- (void)performRestoreBackup:(NSDictionary *)backup
                    forWorld:(NSDictionary *)world
                  backupRoot:(NSString *)backupRoot {
    NSString *savesDirectory = [self.savesDirectory copy];
    NSString *folderName = [world[@"folder"] isKindOfClass:NSString.class] ? world[@"folder"] : nil;
    NSString *backupPath = [backup[@"path"] isKindOfClass:NSString.class] ? backup[@"path"] : nil;
    NSString *sourcePath = [backup[@"worldPath"] isKindOfClass:NSString.class]
        ? backup[@"worldPath"] : [backupPath stringByAppendingPathComponent:@"world"];
    if (![self isSafeWorldFolderName:folderName] || savesDirectory.length == 0 ||
        backupRoot.length == 0 || ![ZLauncherGameDataUtils isPath:backupPath insideDirectory:backupRoot] ||
        ![ZLauncherGameDataUtils isPath:sourcePath insideDirectory:backupPath]) {
        [self showMessage:@"Restore failed" message:@"The selected backup path failed validation."];
        return;
    }

    NSString *destination = [savesDirectory stringByAppendingPathComponent:folderName];
    NSString *stagingPath = [savesDirectory stringByAppendingPathComponent:
        [NSString stringWithFormat:@".zlauncher-world-restore-%@", NSUUID.UUID.UUIDString]];
    NSString *preRestoreBackup = [backupRoot stringByAppendingPathComponent:
        [NSString stringWithFormat:@"pre-restore-%@-%@", @((long long)llround(NSDate.date.timeIntervalSince1970 * 1000.0)), NSUUID.UUID.UUIDString]];
    NSString *preRestoreWorld = [preRestoreBackup stringByAppendingPathComponent:@"world"];
    if (![ZLauncherGameDataUtils isPath:destination insideDirectory:savesDirectory] ||
        ![ZLauncherGameDataUtils isPath:stagingPath insideDirectory:savesDirectory] ||
        ![ZLauncherGameDataUtils isPath:preRestoreBackup insideDirectory:backupRoot]) {
        [self showMessage:@"Restore failed" message:@"The restore destination failed path validation."];
        return;
    }

    NSProgress *copyProgress = [NSProgress progressWithTotalUnitCount:1];
    UIAlertController *progress = [UIAlertController alertControllerWithTitle:@"Restoring world"
        message:@"Verifying the backup and preparing a cancellable restore…"
        preferredStyle:UIAlertControllerStyleAlert];
    UIAlertAction *cancelAction = [UIAlertAction actionWithTitle:@"Cancel restore" style:UIAlertActionStyleCancel
        handler:^(UIAlertAction *action) { [copyProgress cancel]; }];
    [progress addAction:cancelAction];
    [self presentViewController:progress animated:YES completion:nil];
    __weak typeof(self) weakSelf = self;

    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        NSError *workError = nil;
        NSFileManager *manager = NSFileManager.defaultManager;
        LauncherWorldManagerViewController *strongSelf = weakSelf;
        unsigned long long totalBytes = 0;
        BOOL success = strongSelf != nil &&
            [strongSelf validateImportedWorldAtURL:[NSURL fileURLWithPath:sourcePath isDirectory:YES]
                                              error:&workError totalBytes:&totalBytes progress:copyProgress];
        if (!success && workError == nil) {
            workError = [NSError errorWithDomain:@"ZLauncherWorldRestore" code:4
                userInfo:@{NSLocalizedDescriptionKey:@"The world manager is no longer available."}];
        }
        if (success) {
            copyProgress.totalUnitCount = (int64_t)MAX(totalBytes, 1ULL);
            copyProgress.completedUnitCount = 0;
        }
        if (success && copyProgress.cancelled) {
            workError = [NSError errorWithDomain:@"ZLauncherWorldRestore" code:5
                userInfo:@{NSLocalizedDescriptionKey:@"World restore was cancelled before copying began."}];
            success = NO;
        }
        if (success && [manager fileExistsAtPath:stagingPath]) {
            workError = [NSError errorWithDomain:@"ZLauncherWorldRestore" code:1
                userInfo:@{NSLocalizedDescriptionKey:@"The temporary restore folder already exists."}];
            success = NO;
        }
        if (success) {
            success = [strongSelf copyWorldAtPath:sourcePath toPath:stagingPath progress:copyProgress
                updateHandler:^(unsigned long long copiedBytes, unsigned long long total) {
                    NSString *copied = [NSByteCountFormatter stringFromByteCount:(long long)copiedBytes countStyle:NSByteCountFormatterCountStyleFile];
                    NSString *expected = [NSByteCountFormatter stringFromByteCount:(long long)total countStyle:NSByteCountFormatterCountStyleFile];
                    NSUInteger percent = total > 0 ? (NSUInteger)MIN(100ULL, copiedBytes * 100ULL / total) : 100;
                    dispatch_async(dispatch_get_main_queue(), ^{
                        if (progress.presentingViewController && !progress.isBeingDismissed) {
                            progress.message = [NSString stringWithFormat:@"Restored %@ of %@ into a temporary folder (%lu%%). Your current world is not replaced yet.", copied, expected, (unsigned long)percent];
                        }
                    });
                } error:&workError];
        }
        if (success && copyProgress.cancelled) {
            workError = [NSError errorWithDomain:@"ZLauncherWorldRestore" code:5
                userInfo:@{NSLocalizedDescriptionKey:@"World restore was cancelled. The active save has not been touched."}];
            success = NO;
        }
        if (success && ![strongSelf validateImportedWorldAtURL:[NSURL fileURLWithPath:stagingPath isDirectory:YES] error:&workError totalBytes:NULL progress:copyProgress]) success = NO;

        BOOL movedCurrent = NO;
        if (success && copyProgress.cancelled) {
            workError = [NSError errorWithDomain:@"ZLauncherWorldRestore" code:5
                userInfo:@{NSLocalizedDescriptionKey:@"World restore was cancelled before the active save could be moved."}];
            success = NO;
        }
        if (success && [manager fileExistsAtPath:destination]) {
            if (![ZLauncherGameDataUtils isPath:destination insideDirectory:savesDirectory] ||
                [manager fileExistsAtPath:preRestoreBackup]) {
                workError = [NSError errorWithDomain:@"ZLauncherWorldRestore" code:2
                    userInfo:@{NSLocalizedDescriptionKey:@"The current save or pre-restore path failed validation."}];
                success = NO;
            } else if (![manager createDirectoryAtPath:preRestoreBackup withIntermediateDirectories:NO attributes:nil error:&workError]) {
                success = NO;
            } else if (![manager moveItemAtPath:destination toPath:preRestoreWorld error:&workError]) {
                success = NO;
                [manager removeItemAtPath:preRestoreBackup error:nil];
            } else {
                movedCurrent = YES;
                NSDictionary *manifest = @{
                    @"formatVersion": @1, @"worldFolder": folderName,
                    @"worldName": world[@"name"] ?: folderName,
                    @"createdAt": @([NSDate.date timeIntervalSince1970]),
                    @"backupIdentifier": preRestoreBackup.lastPathComponent, @"reason": @"pre-restore"
                };
                NSData *manifestData = [NSJSONSerialization dataWithJSONObject:manifest options:NSJSONWritingPrettyPrinted error:&workError];
                if (manifestData) [manifestData writeToFile:[preRestoreBackup stringByAppendingPathComponent:@"manifest.json"] options:NSDataWritingAtomic error:&workError];
                else success = NO;
                if (workError) success = NO;
            }
        }

        if (success) {
            dispatch_sync(dispatch_get_main_queue(), ^{
                cancelAction.enabled = NO;
                progress.message = @"Finalizing the verified world restore…";
            });
            if (copyProgress.cancelled) {
                workError = [NSError errorWithDomain:@"ZLauncherWorldRestore" code:5
                    userInfo:@{NSLocalizedDescriptionKey:@"World restore was cancelled before the new save could be activated."}];
                success = NO;
            }
        }
        if (success && ![manager moveItemAtPath:stagingPath toPath:destination error:&workError]) success = NO;
        if (!success) {
            [manager removeItemAtPath:stagingPath error:nil];
            if (movedCurrent && ![manager fileExistsAtPath:destination]) {
                NSError *rollbackError = nil;
                if (![manager moveItemAtPath:preRestoreWorld toPath:destination error:&rollbackError]) {
                    workError = [NSError errorWithDomain:@"ZLauncherWorldRestore" code:3
                        userInfo:@{NSLocalizedDescriptionKey:[NSString stringWithFormat:@"%@ Rollback also failed: %@. The previous world remains at %@.",
                            workError.localizedDescription ?: @"Restore failed.", rollbackError.localizedDescription ?: @"unknown error", preRestoreWorld]}];
                } else {
                    [manager removeItemAtPath:preRestoreBackup error:nil];
                }
            }
        }

        dispatch_async(dispatch_get_main_queue(), ^{
            LauncherWorldManagerViewController *controller = weakSelf;
            if (!controller) return;
            void (^showResult)(void) = ^{
                if (copyProgress.cancelled) [controller showMessage:@"Restore cancelled" message:@"The temporary copy was removed and the active world was kept or rolled back safely."];
                else if (success) [controller showMessage:@"World restored" message:@"The selected backup is now active. The previous world was kept in a pre-restore backup."];
                else [controller showMessage:@"Restore failed" message:workError.localizedDescription ?: @"The backup could not be restored."];
                [controller reloadWorlds];
            };
            if (progress.presentingViewController && !progress.isBeingDismissed) [progress dismissViewControllerAnimated:YES completion:showResult];
            else showResult();
        });
    });
}

- (void)showMessage:(NSString *)title message:(NSString *)message {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:title message:message preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:localize(@"OK", nil) style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

@end
