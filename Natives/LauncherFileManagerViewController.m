#import <QuickLook/QuickLook.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import "LauncherFileManagerViewController.h"
#import "ZLauncherGameDataUtils.h"
#import "utils.h"

@interface LauncherFileManagerViewController ()
@property(nonatomic, copy) NSString *rootDirectory;
@property(nonatomic, copy) NSString *currentDirectory;
@property(nonatomic, strong) NSMutableArray<NSDictionary *> *entries;
@property(nonatomic) BOOL showHiddenFiles;
@property(nonatomic, strong) NSURL *previewURL;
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
    if (message.length == 0 && self.entries.count > 0) {
        self.tableView.backgroundView = nil;
        return;
    }
    UILabel *label = [[UILabel alloc] initWithFrame:self.tableView.bounds];
    label.text = message ?: @"This folder is empty. Use + to create a folder or import files.";
    label.textColor = UIColor.secondaryLabelColor;
    label.font = [UIFont systemFontOfSize:15.0];
    label.textAlignment = NSTextAlignmentCenter;
    label.numberOfLines = 0;
    self.tableView.backgroundView = label;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return self.entries.count;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    static NSString *identifier = @"ZLauncherFileEntry";
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:identifier];
    if (!cell) cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:identifier];

    NSDictionary *entry = self.entries[indexPath.row];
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
    [menu addAction:[UIAlertAction actionWithTitle:@"New folder" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        [self promptForNewFolder];
    }]];
    [menu addAction:[UIAlertAction actionWithTitle:@"Import files or folders" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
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
