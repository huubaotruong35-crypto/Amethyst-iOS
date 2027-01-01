#import <QuickLook/QuickLook.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import "UnzipKit.h"
#include <sys/stat.h>
#import "LauncherFileManagerViewController.h"
#import "LauncherTextEditorViewController.h"
#import "ZLauncherGameDataUtils.h"
#import "utils.h"

@interface LauncherFileManagerViewController () <UISearchResultsUpdating>
@property(nonatomic, copy) NSString *rootDirectory;
@property(nonatomic, copy) NSString *currentDirectory;
@property(nonatomic, strong) NSMutableArray<NSDictionary *> *entries;
@property(nonatomic) BOOL showHiddenFiles;
@property(nonatomic, strong) NSURL *previewURL;
@property(nonatomic, strong) UISearchController *fileSearchController;
- (NSArray<NSDictionary *> *)displayedEntries;
- (BOOL)isEditableTextFilePath:(NSString *)path;
- (void)openTextEditorAtPath:(NSString *)path;
- (void)promptForNewTextFile;
- (void)extractZipEntry:(NSDictionary *)entry;
- (void)compressEntry:(NSDictionary *)entry;
- (BOOL)isSafeArchiveEntryPath:(NSString *)path;
@end

@implementation LauncherFileManagerViewController

- (instancetype)initWithRootDirectory:(NSString *)rootDirectory currentDirectory:(NSString *)currentDirectory {
    self = [super initWithStyle:UITableViewStyleInsetGrouped];
    if (self) {
        _rootDirectory = rootDirectory.stringByStandardizingPath;
        _currentDirectory = (currentDirectory.length > 0 ? currentDirectory : rootDirectory).stringByStandardizingPath;
        _entries = [NSMutableArray array];
        self.title = @"Files";
    }
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = UIColor.systemGroupedBackgroundColor;
    self.tableView.rowHeight = UITableViewAutomaticDimension;
    self.tableView.estimatedRowHeight = 66.0;
    self.tableView.tableFooterView = [UIView new];
    self.tableView.keyboardDismissMode = UIScrollViewKeyboardDismissModeInteractive;

    self.fileSearchController = [[UISearchController alloc] initWithSearchResultsController:nil];
    self.fileSearchController.searchResultsUpdater = self;
    self.fileSearchController.obscuresBackgroundDuringPresentation = NO;
    self.fileSearchController.searchBar.placeholder = @"Search files and folders";
    self.navigationItem.searchController = self.fileSearchController;
    self.navigationItem.hidesSearchBarWhenScrolling = NO;
    self.definesPresentationContext = YES;

    UIBarButtonItem *addButton = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemAdd target:self action:@selector(showAddMenu:)];
    UIAction *hiddenAction = [UIAction actionWithTitle:@"Show hidden files" image:[UIImage systemImageNamed:@"eye"] identifier:nil handler:^(UIAction *action) {
        self.showHiddenFiles = !self.showHiddenFiles;
        [self reloadDirectory];
    }];
    UIBarButtonItem *moreButton = [[UIBarButtonItem alloc] initWithTitle:@"More" style:UIBarButtonItemStylePlain target:nil action:nil];
    moreButton.menu = [UIMenu menuWithTitle:@"" children:@[hiddenAction]];
    self.navigationItem.rightBarButtonItems = @[addButton, moreButton];
    self.navigationItem.leftBarButtonItem = self.splitViewController.displayModeButtonItem;
    self.navigationItem.leftItemsSupplementBackButton = YES;
    [self reloadDirectory];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self reloadDirectory];
}

- (BOOL)isSafeManagedPath:(NSString *)path {
    return [ZLauncherGameDataUtils isPath:path insideDirectory:self.rootDirectory];
}

- (BOOL)isSymbolicLinkAtPath:(NSString *)path {
    NSError *error = nil;
    [NSFileManager.defaultManager destinationOfSymbolicLinkAtPath:path error:&error];
    return error == nil;
}

- (NSString *)relativePathForCurrentDirectory {
    NSString *root = self.rootDirectory.stringByStandardizingPath;
    NSString *current = self.currentDirectory.stringByStandardizingPath;
    if ([current isEqualToString:root] || ![self isSafeManagedPath:current]) return @"";
    NSString *prefix = [root stringByAppendingString:@"/"];
    return [current hasPrefix:prefix] ? [current substringFromIndex:prefix.length] : @"";
}

- (void)reloadDirectory {
    if (![self isSafeManagedPath:self.currentDirectory]) {
        self.currentDirectory = self.rootDirectory;
        [self showMessage:@"Folder blocked" message:@"This location is outside the selected installation's data directory."];
    }

    NSError *createError = nil;
    [NSFileManager.defaultManager createDirectoryAtPath:self.rootDirectory withIntermediateDirectories:YES attributes:nil error:&createError];
    if (createError) {
        [self updateEmptyState:createError.localizedDescription];
        [self.tableView reloadData];
        return;
    }

    NSError *error = nil;
    NSArray<NSString *> *names = [NSFileManager.defaultManager contentsOfDirectoryAtPath:self.currentDirectory error:&error];
    [self.entries removeAllObjects];
    if (error) {
        [self updateEmptyState:error.localizedDescription];
        [self.tableView reloadData];
        return;
    }

    for (NSString *name in names) {
        if ([name isEqualToString:@"."] || [name isEqualToString:@".."] ||
            [name isEqualToString:@".DS_Store"] || (!self.showHiddenFiles && [name hasPrefix:@"."])) continue;
        NSString *path = [self.currentDirectory stringByAppendingPathComponent:name];
        if (![self isSafeManagedPath:path]) continue;

        BOOL isDirectory = NO;
        if (![NSFileManager.defaultManager fileExistsAtPath:path isDirectory:&isDirectory]) continue;
        NSDictionary *attributes = [NSFileManager.defaultManager attributesOfItemAtPath:path error:nil] ?: @{};
        BOOL isLink = [self isSymbolicLinkAtPath:path];
        [self.entries addObject:@{
            @"name": name,
            @"path": path,
            @"directory": @(isDirectory),
            @"symlink": @(isLink),
            @"size": attributes[NSFileSize] ?: @0,
            @"modified": attributes[NSFileModificationDate] ?: [NSDate distantPast]
        }];
    }

    [self.entries sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
        BOOL aDirectory = [a[@"directory"] boolValue] && ![a[@"symlink"] boolValue];
        BOOL bDirectory = [b[@"directory"] boolValue] && ![b[@"symlink"] boolValue];
        if (aDirectory != bDirectory) return aDirectory ? NSOrderedAscending : NSOrderedDescending;
        return [a[@"name"] localizedCaseInsensitiveCompare:b[@"name"]];
    }];

    self.title = [self.currentDirectory isEqualToString:self.rootDirectory] ? @"Files" : self.currentDirectory.lastPathComponent;
    NSString *relative = [self relativePathForCurrentDirectory];
    self.navigationItem.prompt = relative.length > 0 ? relative : @"Selected installation";
    [self updateEmptyState:nil];
    [self.tableView reloadData];
}

- (void)updateEmptyState:(NSString *)message {
    NSArray<NSDictionary *> *visibleEntries = [self displayedEntries];
    if (message.length == 0 && visibleEntries.count > 0) {
        self.tableView.backgroundView = nil;
        return;
    }
    UILabel *label = [[UILabel alloc] initWithFrame:self.tableView.bounds];
    NSString *query = self.fileSearchController.searchBar.text ?: @"";
    NSString *emptyMessage = query.length > 0
        ? @"No matching files or folders were found."
        : @"This folder is empty. Use + to create a text file or folder, or import items from Files.";
    label.text = message ?: emptyMessage;
    label.textColor = UIColor.secondaryLabelColor;
    label.font = [UIFont systemFontOfSize:15.0];
    label.textAlignment = NSTextAlignmentCenter;
    label.numberOfLines = 0;
    self.tableView.backgroundView = label;
}

- (NSArray<NSDictionary *> *)displayedEntries {
    NSString *query = self.fileSearchController.searchBar.text ?: @"";
    NSString *needle = query.lowercaseString;
    if (needle.length == 0) return self.entries;
    return [self.entries filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(NSDictionary *entry, NSDictionary *bindings) {
        NSString *name = [entry[@"name"] description] ?: @"";
        return [name.lowercaseString rangeOfString:needle].location != NSNotFound;
    }]];
}

- (void)updateSearchResultsForSearchController:(UISearchController *)searchController {
    [self.tableView reloadData];
    [self updateEmptyState:nil];
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return [self displayedEntries].count;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    static NSString *identifier = @"ZLauncherFileEntry";
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:identifier];
    if (!cell) cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:identifier];

    NSDictionary *entry = [self displayedEntries][indexPath.row];
    BOOL directory = [entry[@"directory"] boolValue];
    BOOL symlink = [entry[@"symlink"] boolValue];
    cell.textLabel.text = entry[@"name"];
    cell.textLabel.font = [UIFont systemFontOfSize:15.0 weight:directory ? UIFontWeightSemibold : UIFontWeightRegular];

    NSDateFormatter *formatter = [NSDateFormatter new];
    formatter.dateStyle = NSDateFormatterMediumStyle;
    formatter.timeStyle = NSDateFormatterShortStyle;
    NSString *detail = directory ? @"Folder" :
        [NSByteCountFormatter stringFromByteCount:[entry[@"size"] longLongValue] countStyle:NSByteCountFormatterCountStyleFile];
    cell.detailTextLabel.text = [NSString stringWithFormat:@"%@  •  %@", detail, [formatter stringFromDate:entry[@"modified"]]];
    cell.detailTextLabel.textColor = UIColor.secondaryLabelColor;

    NSString *symbol = symlink ? @"link" : directory ? @"folder.fill" : @"doc";
    cell.imageView.image = [UIImage systemImageNamed:symbol];
    cell.imageView.tintColor = symlink ? UIColor.systemOrangeColor :
        directory ? [UIColor colorWithRed:0.88 green:0.65 blue:0.22 alpha:1.0] : UIColor.secondaryLabelColor;
    cell.accessoryType = directory && !symlink ? UITableViewCellAccessoryDisclosureIndicator : UITableViewCellAccessoryNone;
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    NSDictionary *entry = self.entries[indexPath.row];
    NSString *path = entry[@"path"];
    if ([entry[@"symlink"] boolValue]) {
        [self showMessage:@"Symbolic link not opened" message:@"For safety, Z Launcher does not follow symbolic links."];
        return;
    }

    if ([entry[@"directory"] boolValue]) {
        if (![self isSafeManagedPath:path]) {
            [self showMessage:@"Folder blocked" message:@"This folder resolves outside the selected installation."];
            return;
        }
        LauncherFileManagerViewController *next = [[LauncherFileManagerViewController alloc] initWithRootDirectory:self.rootDirectory currentDirectory:path];
        [self.navigationController pushViewController:next animated:YES];
    } else if ([self isEditableTextFilePath:path]) {
        [self openTextEditorAtPath:path];
    } else {
        self.previewURL = [NSURL fileURLWithPath:path];
        QLPreviewController *preview = [QLPreviewController new];
        preview.dataSource = self;
        [self presentViewController:preview animated:YES completion:nil];
    }
}

- (NSInteger)numberOfPreviewItemsInPreviewController:(QLPreviewController *)controller {
    return self.previewURL != nil ? 1 : 0;
}

- (id<QLPreviewItem>)previewController:(QLPreviewController *)controller previewItemAtIndex:(NSInteger)index {
    return self.previewURL;
}

- (void)showAddMenu:(id)sender {
    UIAlertController *menu = [UIAlertController alertControllerWithTitle:@"Manage files" message:nil preferredStyle:UIAlertControllerStyleActionSheet];
    [menu addAction:[UIAlertAction actionWithTitle:@"New text file" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        [self promptForNewTextFile];
    }]];
    [menu addAction:[UIAlertAction actionWithTitle:@"New folder" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        [self promptForNewFolder];
    }]];
    [menu addAction:[UIAlertAction actionWithTitle:@"Import from Files" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        [self importItems];
    }]];
    [menu addAction:[UIAlertAction actionWithTitle:@"Refresh" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        [self reloadDirectory];
    }]];
    [menu addAction:[UIAlertAction actionWithTitle:localize(@"Cancel", nil) style:UIAlertActionStyleCancel handler:nil]];
    menu.popoverPresentationController.barButtonItem = self.navigationItem.rightBarButtonItems.firstObject;
    [self presentViewController:menu animated:YES completion:nil];
}

- (BOOL)isValidEntryName:(NSString *)name {
    if (![name isKindOfClass:NSString.class] || name.length == 0 || name.length > 120) return NO;
    if ([name isEqualToString:@"."] || [name isEqualToString:@".."]) return NO;
    NSCharacterSet *invalid = [NSCharacterSet characterSetWithCharactersInString:@"/\\:"];
    return [name rangeOfCharacterFromSet:invalid].location == NSNotFound;
}

- (void)promptForNewTextFile {
    UIAlertController *alert = [UIAlertController
        alertControllerWithTitle:@"New text file"
        message:@"Create a blank text file in this installation. It will open in the built-in editor."
        preferredStyle:UIAlertControllerStyleAlert];
    [alert addTextFieldWithConfigurationHandler:^(UITextField *field) {
        field.placeholder = @"Example: options.txt or config.json";
        field.text = @"New Text File.txt";
        field.autocorrectionType = UITextAutocorrectionTypeNo;
        field.autocapitalizationType = UITextAutocapitalizationTypeNone;
        field.spellCheckingType = UITextSpellCheckingTypeNo;
    }];
    [alert addAction:[UIAlertAction actionWithTitle:localize(@"Cancel", nil)
                                              style:UIAlertActionStyleCancel
                                            handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:@"Create and edit"
                                              style:UIAlertActionStyleDefault
                                            handler:^(UIAlertAction *action) {
        NSString *name = [alert.textFields.firstObject.text
            stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        if (name.pathExtension.length == 0) {
            name = [name stringByAppendingPathExtension:@"txt"];
        }
        if (![self isValidEntryName:name]) {
            [self showMessage:@"Invalid file name"
                      message:@"File names must be 1-120 characters and cannot contain path separators."];
            return;
        }

        NSString *path = [self.currentDirectory stringByAppendingPathComponent:name];
        if (![self isEditableTextFilePath:path]) {
            [self showMessage:@"Unsupported text extension"
                      message:@"Use a text extension such as .txt, .json, .properties, .cfg, .toml, .ini, .xml, .yml, .md, or .log."];
            return;
        }
        if (![self isSafeManagedPath:path] ||
            [NSFileManager.defaultManager fileExistsAtPath:path] ||
            [self isSymbolicLinkAtPath:path]) {
            [self showMessage:@"Cannot create file"
                      message:@"The path is outside this installation, is a symbolic link, or a file with that name already exists."];
            return;
        }

        if (![NSFileManager.defaultManager createFileAtPath:path contents:[NSData data] attributes:nil]) {
            [self showMessage:@"Create failed" message:@"iOS could not create the new text file in this folder."];
            return;
        }

        [self reloadDirectory];
        [self openTextEditorAtPath:path];
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)promptForNewFolder {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"New folder" message:@"Choose a folder name." preferredStyle:UIAlertControllerStyleAlert];
    [alert addTextFieldWithConfigurationHandler:^(UITextField *field) {
        field.placeholder = @"Folder name";
        field.autocorrectionType = UITextAutocorrectionTypeNo;
    }];
    [alert addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:@"Create" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        NSString *name = [alert.textFields.firstObject.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        if (![self isValidEntryName:name]) {
            [self showMessage:@"Invalid name" message:@"Folder names must be 1-120 characters and cannot contain path separators."];
            return;
        }
        NSString *path = [self.currentDirectory stringByAppendingPathComponent:name];
        if (![self isSafeManagedPath:path] || [NSFileManager.defaultManager fileExistsAtPath:path]) {
            [self showMessage:@"Cannot create folder" message:@"The path is outside this installation or already exists."];
            return;
        }
        NSError *error = nil;
        if (![NSFileManager.defaultManager createDirectoryAtPath:path withIntermediateDirectories:NO attributes:nil error:&error]) {
            [self showMessage:@"Create failed" message:error.localizedDescription ?: @"Unable to create the folder."];
        }
        [self reloadDirectory];
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)importItems {
    UIDocumentPickerViewController *picker = [[UIDocumentPickerViewController alloc] initForOpeningContentTypes:@[UTTypeItem] asCopy:YES];
    picker.delegate = self;
    picker.allowsMultipleSelection = YES;
    [self presentViewController:picker animated:YES completion:nil];
}

- (NSString *)availableDestinationForName:(NSString *)name {
    NSString *extension = name.pathExtension;
    NSString *base = extension.length > 0 ? name.stringByDeletingPathExtension : name;
    NSString *candidate = name;
    NSUInteger suffix = 2;
    while ([NSFileManager.defaultManager fileExistsAtPath:[self.currentDirectory stringByAppendingPathComponent:candidate]] && suffix < 1000) {
        candidate = extension.length > 0
            ? [NSString stringWithFormat:@"%@ (%lu).%@", base, (unsigned long)suffix++, extension]
            : [NSString stringWithFormat:@"%@ (%lu)", base, (unsigned long)suffix++];
    }
    return suffix >= 1000 ? nil : candidate;
}

- (void)documentPicker:(UIDocumentPickerViewController *)controller didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
    NSMutableArray<NSString *> *failures = [NSMutableArray array];
    for (NSURL *source in urls) {
        BOOL accessed = [source startAccessingSecurityScopedResource];
        NSString *name = source.lastPathComponent;
        if (![self isValidEntryName:name]) {
            [failures addObject:[NSString stringWithFormat:@"%@: invalid name", name ?: @"Unknown item"]];
            if (accessed) [source stopAccessingSecurityScopedResource];
            continue;
        }

        NSString *uniqueName = [self availableDestinationForName:name];
        NSString *destination = uniqueName ? [self.currentDirectory stringByAppendingPathComponent:uniqueName] : nil;
        NSError *error = nil;
        if (destination == nil || ![self isSafeManagedPath:destination]) {
            error = [NSError errorWithDomain:@"ZLauncherFileManager" code:1 userInfo:@{NSLocalizedDescriptionKey:@"No safe destination name is available."}];
        } else if (![NSFileManager.defaultManager copyItemAtURL:source toURL:[NSURL fileURLWithPath:destination] error:&error]) {
            [NSFileManager.defaultManager removeItemAtPath:destination error:nil];
        }
        if (accessed) [source stopAccessingSecurityScopedResource];
        if (error) [failures addObject:[NSString stringWithFormat:@"%@: %@", name, error.localizedDescription]];
    }

    [self reloadDirectory];
    if (failures.count > 0) {
        [self showMessage:@"Some items were not imported" message:[failures componentsJoinedByString:@"\n"]];
    }
}

- (UIContextMenuConfiguration *)tableView:(UITableView *)tableView contextMenuConfigurationForRowAtIndexPath:(NSIndexPath *)indexPath point:(CGPoint)point API_AVAILABLE(ios(13.0)) {
    if (indexPath.row >= self.entries.count) return nil;
    NSDictionary *entry = self.entries[indexPath.row];
    return [UIContextMenuConfiguration configurationWithIdentifier:entry[@"path"] previewProvider:nil actionProvider:^UIMenu *(NSArray<UIMenuElement *> *suggestedActions) {
        NSMutableArray<UIMenuElement *> *actions = [NSMutableArray array];
        BOOL directory = [entry[@"directory"] boolValue];
        BOOL symlink = [entry[@"symlink"] boolValue];
        if (!symlink && directory) {
            [actions addObject:[UIAction actionWithTitle:@"Open folder" image:[UIImage systemImageNamed:@"folder"] identifier:nil handler:^(UIAction *action) {
                LauncherFileManagerViewController *next = [[LauncherFileManagerViewController alloc] initWithRootDirectory:self.rootDirectory currentDirectory:entry[@"path"]];
                [self.navigationController pushViewController:next animated:YES];
            }]];
        }
        if (!symlink) {
            if (!directory && [self isEditableTextFilePath:entry[@"path"]]) {
                [actions addObject:[UIAction actionWithTitle:@"Edit text"
                                                       image:[UIImage systemImageNamed:@"pencil.line"]
                                                  identifier:nil
                                                     handler:^(UIAction *action) {
                    [self openTextEditorAtPath:entry[@"path"]];
                }]];
            }
            if (!directory && [[entry[@"name"] pathExtension].lowercaseString isEqualToString:@"zip"]) {
                [actions addObject:[UIAction actionWithTitle:@"Extract here"
                                                       image:[UIImage systemImageNamed:@"archivebox"]
                                                  identifier:nil
                                                     handler:^(UIAction *action) {
                    [self extractZipEntry:entry];
                }]];
            }
            [actions addObject:[UIAction actionWithTitle:@"Compress to ZIP"
                                                   image:[UIImage systemImageNamed:@"doc.zipper"]
                                              identifier:nil
                                                 handler:^(UIAction *action) {
                [self compressEntry:entry];
            }]];
            [actions addObject:[UIAction actionWithTitle:@"Export" image:[UIImage systemImageNamed:@"square.and.arrow.up"] identifier:nil handler:^(UIAction *action) {
                UIDocumentPickerViewController *picker = [[UIDocumentPickerViewController alloc] initForExportingURLs:@[[NSURL fileURLWithPath:entry[@"path"] isDirectory:directory]] asCopy:YES];
                [self presentViewController:picker animated:YES completion:nil];
            }]];
            if (!directory) {
                [actions addObject:[UIAction actionWithTitle:@"Share" image:[UIImage systemImageNamed:@"square.and.arrow.up.on.square"] identifier:nil handler:^(UIAction *action) {
                    UITableViewCell *cell = [tableView cellForRowAtIndexPath:indexPath];
                    UIActivityViewController *share = [[UIActivityViewController alloc] initWithActivityItems:@[[NSURL fileURLWithPath:entry[@"path"]]] applicationActivities:nil];
                    share.popoverPresentationController.sourceView = cell;
                    share.popoverPresentationController.sourceRect = cell.bounds;
                    [self presentViewController:share animated:YES completion:nil];
                }]];
            }
        }
        [actions addObject:[UIAction actionWithTitle:@"Rename" image:[UIImage systemImageNamed:@"pencil"] identifier:nil handler:^(UIAction *action) {
            [self renameEntry:entry];
        }]];
        [actions addObject:[UIAction actionWithTitle:@"Delete" image:[UIImage systemImageNamed:@"trash"] identifier:nil handler:^(UIAction *action) {
            [self confirmDeleteEntry:entry sourceView:[tableView cellForRowAtIndexPath:indexPath]];
        }]];
        return [UIMenu menuWithTitle:entry[@"name"] children:actions];
    }];
}

- (BOOL)isSafeArchiveEntryPath:(NSString *)path {
    if (![path isKindOfClass:NSString.class] || path.length == 0 || path.length > 1024) return NO;
    if ([path hasPrefix:@"/"] || [path containsString:@"\\"] || [path containsString:@":"] ||
        [path rangeOfString:@"\0"].location != NSNotFound) return NO;

    NSString *trimmed = path;
    while ([trimmed hasSuffix:@"/"]) trimmed = [trimmed substringToIndex:trimmed.length - 1];
    if (trimmed.length == 0) return NO;

    for (NSString *component in [trimmed componentsSeparatedByString:@"/"]) {
        if (component.length == 0 || [component isEqualToString:@"."] || [component isEqualToString:@".."]) return NO;
    }
    return YES;
}

- (void)extractZipEntry:(NSDictionary *)entry {
    NSString *archivePath = entry[@"path"];
    if (![self isSafeManagedPath:archivePath] || ![NSFileManager.defaultManager fileExistsAtPath:archivePath]) {
        [self showMessage:@"Archive unavailable" message:@"The selected ZIP file is no longer available inside this installation."];
        return;
    }

    NSString *archiveName = archivePath.lastPathComponent.stringByDeletingPathExtension;
    if (archiveName.length == 0) archiveName = @"Extracted";
    NSString *finalName = [self availableDestinationForName:archiveName];
    if (finalName.length == 0) {
        [self showMessage:@"Cannot extract" message:@"No free destination folder name is available."];
        return;
    }

    NSString *stagingName = [NSString stringWithFormat:@".zlauncher-extract-%@", NSUUID.UUID.UUIDString];
    NSString *stagingPath = [self.currentDirectory stringByAppendingPathComponent:stagingName];
    NSString *finalPath = [self.currentDirectory stringByAppendingPathComponent:finalName];
    if (![self isSafeManagedPath:stagingPath] || ![self isSafeManagedPath:finalPath]) {
        [self showMessage:@"Cannot extract" message:@"The destination failed path validation."];
        return;
    }

    UIAlertController *working = [UIAlertController alertControllerWithTitle:@"Extracting ZIP"
                                                                      message:@"Checking archive entries and writing to a temporary folder…"
                                                               preferredStyle:UIAlertControllerStyleAlert];
    [self presentViewController:working animated:YES completion:nil];
    __weak typeof(self) weakSelf = self;

    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        NSError *operationError = nil;
        NSFileManager *manager = NSFileManager.defaultManager;
        UZKArchive *archive = [[UZKArchive alloc] initWithPath:archivePath error:&operationError];
        BOOL success = archive != nil;

        NSArray<UZKFileInfo *> *fileInfo = success ? [archive listFileInfo:&operationError] : nil;
        if (success && (![fileInfo isKindOfClass:NSArray.class] || fileInfo.count == 0)) {
            operationError = [NSError errorWithDomain:@"ZLauncherArchive" code:1 userInfo:@{NSLocalizedDescriptionKey:@"The ZIP archive is empty or could not be read."}];
            success = NO;
        }
        if (success && fileInfo.count > 10000) {
            operationError = [NSError errorWithDomain:@"ZLauncherArchive" code:2 userInfo:@{NSLocalizedDescriptionKey:@"This archive contains too many entries (limit: 10,000)."}];
            success = NO;
        }

        unsigned long long totalBytes = 0;
        NSMutableSet<NSString *> *seenPaths = [NSMutableSet set];
        for (UZKFileInfo *info in fileInfo) {
            if (!success) break;
            NSString *relative = info.filename;
            if (![weakSelf isSafeArchiveEntryPath:relative]) {
                operationError = [NSError errorWithDomain:@"ZLauncherArchive" code:3 userInfo:@{NSLocalizedDescriptionKey:[NSString stringWithFormat:@"Unsafe path in ZIP archive: %@", relative ?: @"(empty)"]}];
                success = NO;
                break;
            }
            NSString *normalized = relative;
            while ([normalized hasSuffix:@"/"]) normalized = [normalized substringToIndex:normalized.length - 1];
            if ([seenPaths containsObject:normalized]) {
                operationError = [NSError errorWithDomain:@"ZLauncherArchive" code:4 userInfo:@{NSLocalizedDescriptionKey:[NSString stringWithFormat:@"Duplicate path in ZIP archive: %@", normalized]}];
                success = NO;
                break;
            }
            [seenPaths addObject:normalized];

            if ((info.posixPermissions & S_IFMT) == S_IFLNK) {
                operationError = [NSError errorWithDomain:@"ZLauncherArchive" code:5 userInfo:@{NSLocalizedDescriptionKey:[NSString stringWithFormat:@"Symbolic links are not allowed in ZIP archives: %@", relative]}];
                success = NO;
                break;
            }
            if (info.uncompressedSize > (256ULL * 1024ULL * 1024ULL) ||
                totalBytes > (1024ULL * 1024ULL * 1024ULL) - info.uncompressedSize) {
                operationError = [NSError errorWithDomain:@"ZLauncherArchive" code:6 userInfo:@{NSLocalizedDescriptionKey:@"This archive exceeds the safe extraction limits (256 MB per file, 1 GB total)."}];
                success = NO;
                break;
            }
            totalBytes += info.uncompressedSize;
        }

        if (success && ![manager createDirectoryAtPath:stagingPath withIntermediateDirectories:NO attributes:nil error:&operationError]) {
            success = NO;
        }

        for (UZKFileInfo *info in fileInfo) {
            if (!success) break;
            NSString *relative = info.filename;
            NSString *trimmed = relative;
            while ([trimmed hasSuffix:@"/"]) trimmed = [trimmed substringToIndex:trimmed.length - 1];
            NSString *target = [stagingPath stringByAppendingPathComponent:trimmed];
            if (![ZLauncherGameDataUtils isPath:target insideDirectory:stagingPath]) {
                operationError = [NSError errorWithDomain:@"ZLauncherArchive" code:7 userInfo:@{NSLocalizedDescriptionKey:@"An archive entry escaped the staging folder."}];
                success = NO;
                break;
            }

            if (info.isDirectory || [relative hasSuffix:@"/"]) {
                if (![manager createDirectoryAtPath:target withIntermediateDirectories:YES attributes:nil error:&operationError]) success = NO;
                continue;
            }

            NSString *parent = target.stringByDeletingLastPathComponent;
            if (![manager createDirectoryAtPath:parent withIntermediateDirectories:YES attributes:nil error:&operationError]) {
                success = NO;
                break;
            }
            NSData *data = [archive extractData:info error:&operationError];
            if (data == nil || data.length != info.uncompressedSize) {
                if (operationError == nil) {
                    operationError = [NSError errorWithDomain:@"ZLauncherArchive" code:8 userInfo:@{NSLocalizedDescriptionKey:[NSString stringWithFormat:@"The extracted data size did not match the archive metadata: %@", relative]}];
                }
                success = NO;
                break;
            }
            if (![data writeToFile:target options:NSDataWritingAtomic error:&operationError]) {
                success = NO;
                break;
            }
        }

        if (success && ![manager moveItemAtPath:stagingPath toPath:finalPath error:&operationError]) success = NO;
        if (!success) [manager removeItemAtPath:stagingPath error:nil];

        dispatch_async(dispatch_get_main_queue(), ^{
            LauncherFileManagerViewController *strongSelf = weakSelf;
            if (!strongSelf) return;
            [working dismissViewControllerAnimated:YES completion:^{
                if (success) {
                    [strongSelf reloadDirectory];
                    [strongSelf showMessage:@"Extraction complete" message:[NSString stringWithFormat:@"Files were extracted into %@.", finalName]];
                } else {
                    [strongSelf showMessage:@"Extraction failed" message:operationError.localizedDescription ?: @"The archive could not be extracted."];
                }
            }];
        });
    });
}

- (void)compressEntry:(NSDictionary *)entry {
    NSString *sourcePath = entry[@"path"];
    if ([entry[@"symlink"] boolValue] || ![self isSafeManagedPath:sourcePath]) {
        [self showMessage:@"Cannot compress" message:@"Symbolic links and paths outside the selected installation are not supported."];
        return;
    }

    NSString *zipName = [NSString stringWithFormat:@"%@.zip", entry[@"name"]];
    NSString *destinationName = [self availableDestinationForName:zipName];
    if (destinationName.length == 0) {
        [self showMessage:@"Cannot compress" message:@"No free ZIP filename is available."];
        return;
    }
    NSString *temporaryPath = [self.currentDirectory stringByAppendingPathComponent:[NSString stringWithFormat:@".zlauncher-archive-%@.zip", NSUUID.UUID.UUIDString]];
    NSString *destinationPath = [self.currentDirectory stringByAppendingPathComponent:destinationName];
    if (![self isSafeManagedPath:temporaryPath] || ![self isSafeManagedPath:destinationPath]) {
        [self showMessage:@"Cannot compress" message:@"The output path failed validation."];
        return;
    }

    UIAlertController *working = [UIAlertController alertControllerWithTitle:@"Creating ZIP"
                                                                      message:@"Reading files and compressing into a temporary archive…"
                                                               preferredStyle:UIAlertControllerStyleAlert];
    [self presentViewController:working animated:YES completion:nil];
    __weak typeof(self) weakSelf = self;

    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        NSError *operationError = nil;
        NSFileManager *manager = NSFileManager.defaultManager;
        UZKArchive *archive = [[UZKArchive alloc] initWithPath:temporaryPath error:&operationError];
        BOOL success = archive != nil;

        BOOL sourceIsDirectory = [entry[@"directory"] boolValue];
        NSString *archiveRoot = sourceIsDirectory ? [entry[@"name"] stringByAppendingString:@"/"] : entry[@"name"];
        NSMutableArray<NSDictionary *> *items = [NSMutableArray array];

        if (success && sourceIsDirectory) {
            NSDirectoryEnumerator *enumerator = [manager enumeratorAtPath:sourcePath];
            for (NSString *relative in enumerator) {
                NSString *fullPath = [sourcePath stringByAppendingPathComponent:relative];
                NSDictionary *attributes = [manager attributesOfItemAtPath:fullPath error:nil] ?: @{};
                if ([attributes[NSFileType] isEqualToString:NSFileTypeSymbolicLink]) {
                    [enumerator skipDescendants];
                    continue;
                }
                NSString *entryPath = [archiveRoot stringByAppendingString:relative];
                if ([attributes[NSFileType] isEqualToString:NSFileTypeDirectory]) {
                    [items addObject:@{@"path": [entryPath stringByAppendingString:@"/"], @"directory": @YES, @"source": fullPath, @"attributes": attributes}];
                } else if ([attributes[NSFileType] isEqualToString:NSFileTypeRegular]) {
                    [items addObject:@{@"path":entryPath, @"directory":@NO, @"source":fullPath, @"attributes":attributes}];
                }
                if (items.count > 10000) {
                    operationError = [NSError errorWithDomain:@"ZLauncherArchive" code:9 userInfo:@{NSLocalizedDescriptionKey:@"This folder contains too many items to archive (limit: 10,000)."}];
                    success = NO;
                    break;
                }
            }
        } else if (success) {
            NSDictionary *attributes = [manager attributesOfItemAtPath:sourcePath error:&operationError] ?: @{};
            [items addObject:@{@"path":archiveRoot, @"directory":@NO, @"source":sourcePath, @"attributes":attributes}];
        }

        for (NSDictionary *item in items) {
            if (!success) break;
            NSString *archiveEntryPath = item[@"path"];
            if (![weakSelf isSafeArchiveEntryPath:archiveEntryPath]) {
                operationError = [NSError errorWithDomain:@"ZLauncherArchive" code:10 userInfo:@{NSLocalizedDescriptionKey:@"The source entry has an invalid relative path."}];
                success = NO;
                break;
            }

            if ([item[@"directory"] boolValue]) {
                if (![archive writeData:[NSData data] filePath:archiveEntryPath error:&operationError]) success = NO;
                continue;
            }

            NSString *source = item[@"source"];
            NSInputStream *stream = [NSInputStream inputStreamWithFileAtPath:source];
            [stream open];
            NSDate *fileDate = item[@"attributes"][NSFileModificationDate];
            BOOL written = [archive writeIntoBuffer:archiveEntryPath
                                            fileDate:fileDate
                                   compressionMethod:UZKCompressionMethodDefault
                                               error:&operationError
                                               block:^BOOL(BOOL (^writeData)(const void *bytes, unsigned int length), NSError **actionError) {
                uint8_t buffer[64 * 1024];
                while (YES) {
                    NSInteger count = [stream read:buffer maxLength:sizeof(buffer)];
                    if (count < 0) {
                        if (actionError) *actionError = stream.streamError ?: [NSError errorWithDomain:@"ZLauncherArchive" code:11 userInfo:@{NSLocalizedDescriptionKey:@"Unable to read a source file while compressing."}];
                        return NO;
                    }
                    if (count == 0) return YES;
                    if (!writeData(buffer, (unsigned int)count)) {
                        if (actionError && *actionError == nil) *actionError = [NSError errorWithDomain:@"ZLauncherArchive" code:12 userInfo:@{NSLocalizedDescriptionKey:@"The ZIP archive could not accept file data."}];
                        return NO;
                    }
                }
            }];
            [stream close];
            if (!written) success = NO;
        }

        if (success && ![manager moveItemAtPath:temporaryPath toPath:destinationPath error:&operationError]) success = NO;
        if (!success) [manager removeItemAtPath:temporaryPath error:nil];

        dispatch_async(dispatch_get_main_queue(), ^{
            LauncherFileManagerViewController *strongSelf = weakSelf;
            if (!strongSelf) return;
            [working dismissViewControllerAnimated:YES completion:^{
                if (success) {
                    [strongSelf reloadDirectory];
                    [strongSelf showMessage:@"Archive created" message:[NSString stringWithFormat:@"Saved %@", destinationName]];
                } else {
                    [strongSelf showMessage:@"Compression failed" message:operationError.localizedDescription ?: @"The archive could not be created."];
                }
            }];
        });
    });
}

- (BOOL)isEditableTextFilePath:(NSString *)path {
    static NSSet<NSString *> *extensions;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        extensions = [NSSet setWithArray:@[@"txt", @"json", @"properties", @"cfg", @"conf", @"toml", @"ini", @"log", @"md", @"xml", @"yml", @"yaml", @"mcmeta", @"lang", @"csv", @"sh"]];
    });
    return [extensions containsObject:path.pathExtension.lowercaseString];
}

- (void)openTextEditorAtPath:(NSString *)path {
    if (![self isSafeManagedPath:path]) {
        [self showMessage:@"Cannot edit file" message:@"This file is outside the selected installation's data directory."];
        return;
    }
    LauncherTextEditorViewController *editor = [[LauncherTextEditorViewController alloc] initWithFilePath:path rootDirectory:self.rootDirectory];
    [self.navigationController pushViewController:editor animated:YES];
}

- (void)renameEntry:(NSDictionary *)entry {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Rename" message:@"Choose a new name for this file or folder." preferredStyle:UIAlertControllerStyleAlert];
    [alert addTextFieldWithConfigurationHandler:^(UITextField *field) {
        field.text = entry[@"name"];
        field.autocorrectionType = UITextAutocorrectionTypeNo;
    }];
    [alert addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:@"Rename" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        NSString *newName = [alert.textFields.firstObject.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        if (![self isValidEntryName:newName]) {
            [self showMessage:@"Invalid name" message:@"Names must be 1-120 characters and cannot contain path separators."];
            return;
        }
        if ([newName isEqualToString:entry[@"name"]]) return;
        NSString *target = [self.currentDirectory stringByAppendingPathComponent:newName];
        if (![self isSafeManagedPath:target] || [NSFileManager.defaultManager fileExistsAtPath:target]) {
            [self showMessage:@"Cannot rename" message:@"The target name already exists or resolves outside this installation."];
            return;
        }
        NSError *error = nil;
        if (![NSFileManager.defaultManager moveItemAtPath:entry[@"path"] toPath:target error:&error]) {
            [self showMessage:@"Rename failed" message:error.localizedDescription ?: @"Unable to rename this item."];
        }
        [self reloadDirectory];
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)confirmDeleteEntry:(NSDictionary *)entry sourceView:(UIView *)sourceView {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Delete item?" message:[NSString stringWithFormat:@"Delete %@? This action cannot be undone.", entry[@"name"]] preferredStyle:UIAlertControllerStyleActionSheet];
    [alert addAction:[UIAlertAction actionWithTitle:@"Delete" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action) {
        NSError *error = nil;
        if (![NSFileManager.defaultManager removeItemAtPath:entry[@"path"] error:&error]) {
            [self showMessage:@"Delete failed" message:error.localizedDescription ?: @"Unable to delete this item."];
        }
        [self reloadDirectory];
    }]];
    [alert addAction:[UIAlertAction actionWithTitle:localize(@"Cancel", nil) style:UIAlertActionStyleCancel handler:nil]];
    alert.popoverPresentationController.sourceView = sourceView ?: self.view;
    alert.popoverPresentationController.sourceRect = sourceView ? sourceView.bounds : self.view.bounds;
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)showMessage:(NSString *)title message:(NSString *)message {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:title message:message preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:localize(@"OK", nil) style:UIAlertActionStyleDefault handler:nil]];
    if (self.viewIfLoaded.window != nil) [self presentViewController:alert animated:YES completion:nil];
}

@end
