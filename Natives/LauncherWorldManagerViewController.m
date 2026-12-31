#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import "LauncherWorldManagerViewController.h"
#import "PLProfiles.h"
#import "ZLauncherGameDataUtils.h"
#import "utils.h"

@interface LauncherWorldManagerViewController ()
@property(nonatomic, strong) NSMutableArray<NSDictionary *> *worlds;
@property(nonatomic, copy) NSString *savesDirectory;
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
    [menu addAction:[UIAlertAction actionWithTitle:@"Rename" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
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

- (void)renameWorld:(NSDictionary *)world {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Rename world" message:@"Choose a folder name without path separators." preferredStyle:UIAlertControllerStyleAlert];
    [alert addTextFieldWithConfigurationHandler:^(UITextField *field) {
        field.text = world[@"folder"];
        field.autocorrectionType = UITextAutocorrectionTypeNo;
    }];
    [alert addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:@"Rename" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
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
        NSError *writeError = nil;
        if (![newName writeToFile:[target stringByAppendingPathComponent:@"levelname.txt"] atomically:YES encoding:NSUTF8StringEncoding error:&writeError]) {
            [NSFileManager.defaultManager moveItemAtPath:target toPath:world[@"path"] error:nil];
            [self showMessage:@"Rename failed" message:writeError.localizedDescription ?: @"Unable to update the world display name."];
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

- (void)documentPicker:(UIDocumentPickerViewController *)controller didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
    NSURL *source = urls.firstObject;
    if (!source) return;

    BOOL accessed = [source startAccessingSecurityScopedResource];
    NSError *error = nil;
    BOOL isDirectory = NO;
    if (![NSFileManager.defaultManager fileExistsAtPath:source.path isDirectory:&isDirectory] || !isDirectory) {
        error = [NSError errorWithDomain:@"ZLauncherWorldImport" code:1 userInfo:@{NSLocalizedDescriptionKey:@"The selected item is not a folder."}];
    } else if (![NSFileManager.defaultManager fileExistsAtPath:[source.path stringByAppendingPathComponent:@"level.dat"]]) {
        error = [NSError errorWithDomain:@"ZLauncherWorldImport" code:2 userInfo:@{NSLocalizedDescriptionKey:@"The selected folder does not contain a Minecraft world (level.dat)."}];
    }

    NSString *name = source.lastPathComponent;
    if (!error && ![self isSafeWorldFolderName:name]) {
        error = [NSError errorWithDomain:@"ZLauncherWorldImport" code:3 userInfo:@{NSLocalizedDescriptionKey:@"The selected folder has an invalid name."}];
    }

    NSString *destination = [self.savesDirectory stringByAppendingPathComponent:name ?: @""];
    if (!error && [NSFileManager.defaultManager fileExistsAtPath:destination]) {
        NSUInteger suffix = 2;
        NSString *candidate = nil;
        do {
            candidate = [NSString stringWithFormat:@"%@ (%lu)", name, (unsigned long)suffix++];
            destination = [self.savesDirectory stringByAppendingPathComponent:candidate];
        } while ([NSFileManager.defaultManager fileExistsAtPath:destination] && suffix < 1000);
        if (suffix >= 1000) error = [NSError errorWithDomain:@"ZLauncherWorldImport" code:4 userInfo:@{NSLocalizedDescriptionKey:@"Too many worlds already use this name."}];
    }

    if (!error) [NSFileManager.defaultManager createDirectoryAtPath:self.savesDirectory withIntermediateDirectories:YES attributes:nil error:&error];
    if (!error && ![NSFileManager.defaultManager copyItemAtURL:source toURL:[NSURL fileURLWithPath:destination isDirectory:YES] error:&error]) {
        [NSFileManager.defaultManager removeItemAtPath:destination error:nil];
    }
    if (accessed) [source stopAccessingSecurityScopedResource];
    if (error) [self showMessage:@"Import failed" message:error.localizedDescription];
    [self reloadWorlds];
}

- (void)showMessage:(NSString *)title message:(NSString *)message {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:title message:message preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:localize(@"OK", nil) style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

@end
