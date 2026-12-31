#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import "LauncherWorldManagerViewController.h"
#import "PLProfiles.h"
#import "ZLauncherGameDataUtils.h"
#import "utils.h"

@interface LauncherWorldManagerViewController ()
@property(nonatomic, strong) NSMutableArray<NSDictionary *> *worlds;
@property(nonatomic, copy) NSString *savesDirectory;

- (BOOL)isSafeWorldFolderName:(NSString *)name;
- (BOOL)validateImportedWorldAtURL:(NSURL *)source error:(NSError **)error;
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
    NSString *gameDirectory = [ZLauncherGameDataUtils gameDataDirectoryForProfile:profile error:&pathError];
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

    NSString *stagingName = [NSString stringWithFormat:@".zlauncher-world-copy-%@", NSUUID.UUID.UUIDString];
    NSString *stagingPath = [savesDirectory stringByAppendingPathComponent:stagingName];
    if (suffix >= 1000 || ![self isSafeWorldFolderName:folderName] ||
        ![ZLauncherGameDataUtils isPath:destination insideDirectory:savesDirectory] ||
        ![ZLauncherGameDataUtils isPath:stagingPath insideDirectory:savesDirectory]) {
        [self showMessage:@"Cannot duplicate world" message:@"A safe destination folder could not be created."];
        return;
    }

    UIAlertController *progress = [UIAlertController alertControllerWithTitle:@"Duplicating world"
                                                                       message:@"Checking the save folder and copying it into this installation…"
                                                                preferredStyle:UIAlertControllerStyleAlert];
    [self presentViewController:progress animated:YES completion:nil];
    NSURL *sourceURL = [NSURL fileURLWithPath:sourcePath isDirectory:YES];
    NSURL *stagingURL = [NSURL fileURLWithPath:stagingPath isDirectory:YES];
    __weak typeof(self) weakSelf = self;

    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        NSError *operationError = nil;
        BOOL success = weakSelf != nil && [weakSelf validateImportedWorldAtURL:sourceURL error:&operationError];
        if (success && ([NSFileManager.defaultManager fileExistsAtPath:destination] ||
                        [NSFileManager.defaultManager fileExistsAtPath:stagingPath])) {
            operationError = [NSError errorWithDomain:@"ZLauncherWorldDuplicate" code:1
                userInfo:@{NSLocalizedDescriptionKey:@"The destination already exists. Nothing was replaced."}];
            success = NO;
        }
        if (success && ![ZLauncherGameDataUtils isPath:stagingPath insideDirectory:savesDirectory]) {
            operationError = [NSError errorWithDomain:@"ZLauncherWorldDuplicate" code:2
                userInfo:@{NSLocalizedDescriptionKey:@"The temporary folder failed path validation."}];
            success = NO;
        }
        if (success && ![NSFileManager.defaultManager copyItemAtURL:sourceURL toURL:stagingURL error:&operationError]) {
            success = NO;
        }
        if (success && [ZLauncherNBTReader readWorldMetadataAtPath:[stagingPath stringByAppendingPathComponent:@"level.dat"] error:&operationError] == nil) {
            success = NO;
            if (!operationError) operationError = [NSError errorWithDomain:@"ZLauncherWorldDuplicate" code:3
                userInfo:@{NSLocalizedDescriptionKey:@"The copied world failed its metadata check."}];
        }
        if (success && [NSFileManager.defaultManager fileExistsAtPath:destination]) {
            operationError = [NSError errorWithDomain:@"ZLauncherWorldDuplicate" code:4
                userInfo:@{NSLocalizedDescriptionKey:@"A world folder with that name appeared during the copy. The existing folder was preserved."}];
            success = NO;
        }
        if (success && ![NSFileManager.defaultManager moveItemAtPath:stagingPath toPath:destination error:&operationError]) {
            success = NO;
        }
        if (!success) [NSFileManager.defaultManager removeItemAtPath:stagingPath error:nil];

        dispatch_async(dispatch_get_main_queue(), ^{
            LauncherWorldManagerViewController *strongSelf = weakSelf;
            if (!strongSelf) return;
            [progress dismissViewControllerAnimated:YES completion:^{
                if (success) {
                    [strongSelf showMessage:@"World duplicated" message:[NSString stringWithFormat:@"Created %@ in the selected installation.", folderName]];
                } else {
                    [strongSelf showMessage:@"Duplicate failed" message:operationError.localizedDescription ?: @"Unable to duplicate this world."];
                }
                [strongSelf reloadWorlds];
            }];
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

- (BOOL)validateImportedWorldAtURL:(NSURL *)source error:(NSError **)error {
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
    return YES;
}

- (void)documentPicker:(UIDocumentPickerViewController *)controller didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
    NSURL *source = urls.firstObject;
    if (!source) return;

    NSError *pathError = nil;
    NSDictionary *profile = [PLProfiles.current selectedProfile] ?: @{};
    NSString *gameDirectory = [ZLauncherGameDataUtils gameDataDirectoryForProfile:profile error:&pathError];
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
        NSString *candidate = nil;
        do {
            candidate = [NSString stringWithFormat:@"%@ (%lu)", name, (unsigned long)suffix++];
            destination = [savesDirectory stringByAppendingPathComponent:candidate];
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

    UIAlertController *progress = [UIAlertController alertControllerWithTitle:@"Importing world"
                                                                       message:@"Checking world files and copying the save folder…"
                                                                preferredStyle:UIAlertControllerStyleAlert];
    [self presentViewController:progress animated:YES completion:nil];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        NSError *workError = nil;
        NSFileManager *manager = NSFileManager.defaultManager;
        if (![self validateImportedWorldAtURL:source error:&workError]) {
            // Validation failed. No files have been copied.
        } else if (![manager createDirectoryAtPath:savesDirectory
                            withIntermediateDirectories:YES
                                             attributes:nil
                                                  error:&workError]) {
            // Preserve the directory creation error.
        } else if ([manager fileExistsAtPath:destination] || [manager fileExistsAtPath:stagingPath]) {
            workError = [NSError errorWithDomain:@"ZLauncherWorldImport" code:20
                userInfo:@{NSLocalizedDescriptionKey:@"The destination already exists. No existing world was replaced."}];
        } else {
            NSFileCoordinator *coordinator = [[NSFileCoordinator alloc] initWithFilePresenter:nil];
            __block NSError *copyError = nil;
            NSError *coordinationError = nil;
            NSURL *stagingURL = [NSURL fileURLWithPath:stagingPath isDirectory:YES];
            [coordinator coordinateReadingItemAtURL:source
                                               options:NSFileCoordinatorReadingWithoutChanges
                                                 error:&coordinationError
                                            byAccessor:^(NSURL *coordinatedURL) {
                [manager copyItemAtURL:coordinatedURL toURL:stagingURL error:&copyError];
            }];
            workError = copyError ?: coordinationError;

            if (!workError && [ZLauncherNBTReader readWorldMetadataAtPath:[stagingPath stringByAppendingPathComponent:@"level.dat"] error:&workError] == nil && !workError) {
                workError = [NSError errorWithDomain:@"ZLauncherWorldImport" code:19
                    userInfo:@{NSLocalizedDescriptionKey:@"The copied world failed its final metadata check."}];
            }
            if (!workError && [manager fileExistsAtPath:destination]) {
                workError = [NSError errorWithDomain:@"ZLauncherWorldImport" code:21
                    userInfo:@{NSLocalizedDescriptionKey:@"A world folder with that name appeared during import. The existing folder was preserved."}];
            }
            if (!workError && ![manager moveItemAtPath:stagingPath toPath:destination error:&workError]) {
                // Leave the existing destination untouched.
            }
            if (workError) [manager removeItemAtPath:stagingPath error:nil];
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            if (accessed) [source stopAccessingSecurityScopedResource];
            [progress dismissViewControllerAnimated:YES completion:^{
                if (workError) [self showMessage:@"Import failed" message:workError.localizedDescription ?: @"Unable to import this world."];
                else [self showMessage:@"World imported" message:@"The world was copied into the selected installation's saves folder."];
                [self reloadWorlds];
            }];
        });
    });
}

- (void)showMessage:(NSString *)title message:(NSString *)message {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:title message:message preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:localize(@"OK", nil) style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

@end
