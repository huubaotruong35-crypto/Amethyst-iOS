#import "LauncherServerManagerViewController.h"
#import "ZLauncherServerStatusPinger.h"
#import "ZLauncherNBTReader.h"
#import "ZLauncherGameDataUtils.h"
#import "utils.h"
#import "PLProfiles.h"
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import <CoreFoundation/CoreFoundation.h>
#include <sys/stat.h>

static NSString * const ZLServerArchiveFormat = @"org.zlauncher.server-list";
static const NSUInteger ZLServerArchiveMaximumBytes = 2 * 1024 * 1024;
static const NSUInteger ZLServerArchiveMaximumEntries = 500;

@interface LauncherServerManagerViewController () <UIDocumentPickerDelegate, UISearchResultsUpdating>
@property(nonatomic, strong) NSMutableArray<NSMutableDictionary *> *servers;
@property(nonatomic, copy) NSArray<NSDictionary *> *displayedServers;
@property(nonatomic, strong) NSMutableDictionary<NSString *, id> *statuses;
@property(nonatomic, strong) NSMutableDictionary<NSString *, NSNumber *> *pingRequestTokens;
@property(nonatomic, strong) UISearchController *serverSearchController;
@property(nonatomic) NSUInteger pingGeneration;
@property(nonatomic) NSUInteger pingRequestSequence;
@end

@implementation LauncherServerManagerViewController

- (instancetype)init {
    self = [super initWithStyle:UITableViewStyleInsetGrouped];
    if (self) self.title = @"Servers";
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.servers = [NSMutableArray array];
    self.displayedServers = @[];
    self.statuses = [NSMutableDictionary dictionary];
    self.pingRequestTokens = [NSMutableDictionary dictionary];
    self.tableView.rowHeight = UITableViewAutomaticDimension;
    self.tableView.estimatedRowHeight = 78.0;

    id saved = [[NSUserDefaults standardUserDefaults] objectForKey:@"ZLauncherFavoriteServers"];
    if ([saved isKindOfClass:NSArray.class]) {
        for (id entry in saved) {
            if (![entry isKindOfClass:NSDictionary.class]) continue;
            NSDictionary *server = entry;
            if (![server[@"id"] isKindOfClass:NSString.class] || [server[@"id"] length] == 0 ||
                ![server[@"name"] isKindOfClass:NSString.class] ||
                ![server[@"address"] isKindOfClass:NSString.class]) continue;
            [self.servers addObject:server.mutableCopy];
        }
    }

    UIBarButtonItem *add = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemAdd target:self action:@selector(addServer)];
    UIBarButtonItem *refresh = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemRefresh target:self action:@selector(refreshAll)];
    UIAction *importArchiveAction = [UIAction actionWithTitle:@"Import Z Launcher JSON backup" image:[UIImage systemImageNamed:@"square.and.arrow.down"] identifier:nil handler:^(UIAction *action) {
        [self importServerArchive];
    }];
    UIAction *exportArchiveAction = [UIAction actionWithTitle:@"Share Z Launcher JSON backup" image:[UIImage systemImageNamed:@"square.and.arrow.up"] identifier:nil handler:^(UIAction *action) {
        [self exportServerArchive];
    }];
    UIMenu *portableBackupMenu = [UIMenu menuWithTitle:@"Portable JSON backup" children:@[importArchiveAction, exportArchiveAction]];
    UIAction *importAction = [UIAction actionWithTitle:@"Import from current installation" image:[UIImage systemImageNamed:@"tray.and.arrow.down"] identifier:nil handler:^(UIAction *action) {
        [self importMinecraftServers];
    }];
    UIAction *syncAction = [UIAction actionWithTitle:@"Merge saved servers into current installation" image:[UIImage systemImageNamed:@"arrow.triangle.merge"] identifier:nil handler:^(UIAction *action) {
        [self confirmSyncServersToCurrentInstallation];
    }];
    UIAction *exportAction = [UIAction actionWithTitle:@"Export as servers.dat" image:[UIImage systemImageNamed:@"square.and.arrow.up"] identifier:nil handler:^(UIAction *action) {
        [self exportMinecraftServers];
    }];
    UIBarButtonItem *more = [[UIBarButtonItem alloc] initWithTitle:@"More" style:UIBarButtonItemStylePlain target:nil action:nil];
    more.menu = [UIMenu menuWithTitle:@"" children:@[portableBackupMenu, importAction, syncAction, exportAction]];
    self.navigationItem.rightBarButtonItems = @[refresh, add, more];
    self.navigationItem.leftBarButtonItem = self.splitViewController.displayModeButtonItem;
    self.navigationItem.leftItemsSupplementBackButton = YES;
    self.serverSearchController = [[UISearchController alloc] initWithSearchResultsController:nil];
    self.serverSearchController.searchResultsUpdater = self;
    self.serverSearchController.obscuresBackgroundDuringPresentation = NO;
    self.serverSearchController.searchBar.placeholder = @"Search servers by name or address";
    self.serverSearchController.searchBar.scopeButtonTitles = @[@"All", @"Online", @"Offline"];
    self.serverSearchController.searchBar.showsScopeBar = YES;
    self.navigationItem.searchController = self.serverSearchController;
    self.navigationItem.hidesSearchBarWhenScrolling = NO;
    self.definesPresentationContext = YES;
    [self updateDisplayedServers];
    [self refreshAll];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self updateDisplayedServers];
}

- (void)saveServers {
    [[NSUserDefaults standardUserDefaults] setObject:self.servers forKey:@"ZLauncherFavoriteServers"];
}

- (void)updateEmptyState {
    if (self.displayedServers.count > 0) {
        self.tableView.backgroundView = nil;
        return;
    }
    UILabel *label = [[UILabel alloc] initWithFrame:self.tableView.bounds];
    label.text = self.servers.count == 0
        ? @"No saved servers yet. Tap + to add a Java Edition server."
        : @"No servers match this search or status filter.";
    label.textColor = UIColor.secondaryLabelColor;
    label.textAlignment = NSTextAlignmentCenter;
    label.numberOfLines = 0;
    label.font = [UIFont systemFontOfSize:15.0];
    self.tableView.backgroundView = label;
}

- (void)updateSearchResultsForSearchController:(UISearchController *)searchController {
    [self updateDisplayedServers];
}

- (void)updateDisplayedServers {
    NSString *query = [self.serverSearchController.searchBar.text
        stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] ?: @"";
    NSInteger scope = self.serverSearchController.searchBar.selectedScopeButtonIndex;
    NSMutableArray<NSDictionary *> *filtered = [NSMutableArray array];

    for (NSDictionary *server in self.servers) {
        NSString *name = [server[@"name"] isKindOfClass:NSString.class] ? server[@"name"] : @"";
        NSString *address = [server[@"address"] isKindOfClass:NSString.class] ? server[@"address"] : @"";
        NSString *searchableText = [NSString stringWithFormat:@"%@ %@", name, address];
        if (query.length > 0 &&
            [searchableText rangeOfString:query
                                  options:(NSCaseInsensitiveSearch | NSDiacriticInsensitiveSearch)].location == NSNotFound) {
            continue;
        }

        id status = self.statuses[server[@"id"]];
        BOOL isOnline = [status isKindOfClass:NSDictionary.class];
        BOOL isOffline = [status isKindOfClass:NSString.class] &&
            ![(NSString *)status isEqualToString:@"Checking…"];
        if (scope == 1 && !isOnline) continue;
        if (scope == 2 && !isOffline) continue;
        [filtered addObject:server];
    }

    self.displayedServers = filtered.copy;
    [self.tableView reloadData];
    [self updateEmptyState];
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return self.displayedServers.count;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    static NSString *identifier = @"ZLauncherSavedServer";
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:identifier];
    if (!cell) cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:identifier];

    NSDictionary *server = self.displayedServers[indexPath.row];
    cell.textLabel.text = server[@"name"];
    cell.textLabel.font = [UIFont systemFontOfSize:16.0 weight:UIFontWeightSemibold];
    NSString *serverID = server[@"id"];
    id status = self.statuses[serverID];
    if ([status isKindOfClass:NSDictionary.class]) {
        NSDictionary *result = status;
        NSString *latencySource = [result[@"latencyMethod"] isEqualToString:@"ping-pong"] ? @"ping" : @"status";
        cell.detailTextLabel.text = [NSString stringWithFormat:@"%@\n%@  •  %@/%@ players  •  %@ ms (%@)",
            result[@"description"] ?: @"Online",
            result[@"version"] ?: @"Unknown version",
            result[@"online"] ?: @0, result[@"max"] ?: @0, result[@"latency"] ?: @0, latencySource];
        cell.imageView.image = [UIImage systemImageNamed:@"network"];
        cell.imageView.tintColor = UIColor.systemGreenColor;
    } else if ([status isKindOfClass:NSString.class]) {
        cell.detailTextLabel.text = [NSString stringWithFormat:@"%@\n%@", server[@"address"], status];
        cell.imageView.image = [UIImage systemImageNamed:@"network.slash"];
        cell.imageView.tintColor = UIColor.systemOrangeColor;
    } else {
        cell.detailTextLabel.text = [NSString stringWithFormat:@"%@\nTap to copy. Use refresh to check status.", server[@"address"]];
        cell.imageView.image = [UIImage systemImageNamed:@"network"];
        cell.imageView.tintColor = UIColor.secondaryLabelColor;
    }
    cell.detailTextLabel.numberOfLines = 2;
    cell.detailTextLabel.textColor = UIColor.secondaryLabelColor;
    cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (indexPath.row >= self.displayedServers.count) return;
    NSDictionary *server = self.displayedServers[indexPath.row];
    UIPasteboard.generalPasteboard.string = server[@"address"];
    [self showMessage:@"Server address copied" message:server[@"address"]];
}

- (UIContextMenuConfiguration *)tableView:(UITableView *)tableView contextMenuConfigurationForRowAtIndexPath:(NSIndexPath *)indexPath point:(CGPoint)point API_AVAILABLE(ios(13.0)) {
    if (indexPath.row >= self.displayedServers.count) return nil;
    NSDictionary *server = self.displayedServers[indexPath.row];
    NSString *serverID = server[@"id"];
    return [UIContextMenuConfiguration configurationWithIdentifier:serverID previewProvider:nil actionProvider:^UIMenu *(NSArray<UIMenuElement *> *suggestedActions) {
        UIAction *ping = [UIAction actionWithTitle:@"Refresh status" image:[UIImage systemImageNamed:@"arrow.clockwise"] identifier:nil handler:^(UIAction *action) {
            [self pingServer:server];
        }];
        UIAction *copy = [UIAction actionWithTitle:@"Copy address" image:[UIImage systemImageNamed:@"doc.on.doc"] identifier:nil handler:^(UIAction *action) {
            UIPasteboard.generalPasteboard.string = server[@"address"];
        }];
        UIAction *edit = [UIAction actionWithTitle:@"Edit" image:[UIImage systemImageNamed:@"pencil"] identifier:nil handler:^(UIAction *action) {
            [self showServerEditor:server];
        }];
        UIAction *remove = [UIAction actionWithTitle:@"Remove" image:[UIImage systemImageNamed:@"trash"] identifier:nil handler:^(UIAction *action) {
            [self confirmRemoveServer:server];
        }];
        return [UIMenu menuWithTitle:server[@"name"] children:@[ping, copy, edit, remove]];
    }];
}

- (void)importMinecraftServers {
    NSError *pathError = nil;
    NSDictionary *profile = [PLProfiles.current selectedProfile] ?: @{};
    NSString *versionID = [profile[@"lastVersionId"] isKindOfClass:NSString.class]
        ? profile[@"lastVersionId"] : @"latest-release";
    NSString *gameDirectory = [ZLauncherGameDataUtils gameDataDirectoryForProfile:profile
                                                                  versionIdentifier:versionID
                                                                              error:&pathError];
    if (gameDirectory.length == 0) {
        [self showMessage:@"Cannot import servers" message:pathError.localizedDescription ?: @"The selected installation folder is unavailable."];
        return;
    }

    NSString *serversDatPath = [gameDirectory stringByAppendingPathComponent:@"servers.dat"];
    NSError *readError = nil;
    NSArray<NSDictionary *> *imported = [ZLauncherNBTReader readServerListAtPath:serversDatPath error:&readError];
    if (imported == nil) {
        [self showMessage:@"Cannot import servers" message:readError.localizedDescription ?: @"No readable servers.dat was found in this installation."];
        return;
    }

    NSUInteger added = 0;
    for (NSDictionary *entry in imported) {
        NSError *addressError = nil;
        NSString *address = [ZLauncherServerStatusPinger normalizedAddress:entry[@"address"] error:&addressError];
        if (address.length == 0) continue;

        BOOL alreadySaved = NO;
        for (NSDictionary *saved in self.servers) {
            NSError *existingError = nil;
            NSString *existing = [ZLauncherServerStatusPinger normalizedAddress:saved[@"address"] error:&existingError];
            if (existing.length > 0 && [existing caseInsensitiveCompare:address] == NSOrderedSame) {
                alreadySaved = YES;
                break;
            }
        }
        if (alreadySaved) continue;

        [self.servers addObject:[@{
            @"id":NSUUID.UUID.UUIDString,
            @"name":entry[@"name"] ?: address,
            @"address":address
        } mutableCopy]];
        added += 1;
    }

    [self saveServers];
    [self updateDisplayedServers];
    [self refreshAll];
    [self showMessage:@"Server import complete"
              message:[NSString stringWithFormat:@"Added %lu new server(s) from the selected installation's servers.dat. The original file was not changed.", (unsigned long)added]];
}

- (void)confirmSyncServersToCurrentInstallation {
    if (self.servers.count == 0) {
        [self showMessage:@"Nothing to sync" message:@"Add or import at least one saved server first."];
        return;
    }
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Merge servers into this installation?"
                                                                   message:@"Existing servers in this Minecraft installation will be kept. Saved servers with duplicate addresses will be skipped."
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:localize(@"Cancel", nil) style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:@"Merge servers" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        [self syncSavedServersToCurrentInstallation];
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)syncSavedServersToCurrentInstallation {
    NSError *pathError = nil;
    NSDictionary *profile = [PLProfiles.current selectedProfile] ?: @{};
    NSString *versionID = [profile[@"lastVersionId"] isKindOfClass:NSString.class]
        ? profile[@"lastVersionId"] : @"latest-release";
    NSString *gameDirectory = [ZLauncherGameDataUtils gameDataDirectoryForProfile:profile
                                                                  versionIdentifier:versionID
                                                                              error:&pathError];
    if (gameDirectory.length == 0) {
        [self showMessage:@"Server sync failed" message:pathError.localizedDescription ?: @"The selected installation folder is unavailable."];
        return;
    }

    NSString *serversDatPath = [gameDirectory stringByAppendingPathComponent:@"servers.dat"];
    if (![ZLauncherGameDataUtils isPath:serversDatPath insideDirectory:gameDirectory]) {
        [self showMessage:@"Server sync failed" message:@"The servers.dat destination failed path validation."];
        return;
    }

    NSFileManager *manager = NSFileManager.defaultManager;
    BOOL existingIsDirectory = NO;
    BOOL existingExists = [manager fileExistsAtPath:serversDatPath isDirectory:&existingIsDirectory];
    NSDictionary *existingAttributes = existingExists ? [manager attributesOfItemAtPath:serversDatPath error:nil] : nil;
    if (existingIsDirectory || [existingAttributes[NSFileType] isEqualToString:NSFileTypeSymbolicLink]) {
        [self showMessage:@"Server sync failed" message:@"The current servers.dat path is not a regular file. Nothing was changed."];
        return;
    }

    NSMutableArray<NSDictionary *> *merged = [NSMutableArray array];
    if (existingExists) {
        NSError *readError = nil;
        NSArray<NSDictionary *> *existingServers = [ZLauncherNBTReader readServerListAtPath:serversDatPath error:&readError];
        if (existingServers == nil) {
            [self showMessage:@"Server sync failed" message:readError.localizedDescription ?: @"The existing servers.dat could not be read. It was preserved."];
            return;
        }
        [merged addObjectsFromArray:existingServers];
    }

    NSMutableSet<NSString *> *addresses = [NSMutableSet set];
    for (NSDictionary *server in merged) {
        NSError *addressError = nil;
        NSString *address = [ZLauncherServerStatusPinger normalizedAddress:server[@"address"] error:&addressError];
        if (address.length > 0) [addresses addObject:address.lowercaseString];
    }

    NSUInteger added = 0;
    for (NSDictionary *server in self.servers.copy) {
        NSError *addressError = nil;
        NSString *address = [ZLauncherServerStatusPinger normalizedAddress:server[@"address"] error:&addressError];
        if (address.length == 0 || [addresses containsObject:address.lowercaseString]) continue;
        [addresses addObject:address.lowercaseString];
        [merged addObject:@{
            @"name": [server[@"name"] isKindOfClass:NSString.class] ? server[@"name"] : address,
            @"address": address
        }];
        added += 1;
    }

    NSString *temporaryPath = [gameDirectory stringByAppendingPathComponent:
        [NSString stringWithFormat:@".zlauncher-servers-%@.dat", NSUUID.UUID.UUIDString]];
    NSString *backupPath = [gameDirectory stringByAppendingPathComponent:
        [NSString stringWithFormat:@".servers.dat-backup-%@", NSUUID.UUID.UUIDString]];
    if (![ZLauncherGameDataUtils isPath:temporaryPath insideDirectory:gameDirectory] ||
        ![ZLauncherGameDataUtils isPath:backupPath insideDirectory:gameDirectory]) {
        [self showMessage:@"Server sync failed" message:@"The temporary server-list paths failed validation."];
        return;
    }

    NSError *writeError = nil;
    if (![ZLauncherNBTReader writeServerList:merged toPath:temporaryPath error:&writeError]) {
        [manager removeItemAtPath:temporaryPath error:nil];
        [self showMessage:@"Server sync failed" message:writeError.localizedDescription ?: @"Unable to create the merged Minecraft server list."];
        return;
    }

    if (existingExists && ![manager moveItemAtPath:serversDatPath toPath:backupPath error:&writeError]) {
        [manager removeItemAtPath:temporaryPath error:nil];
        [self showMessage:@"Server sync failed" message:writeError.localizedDescription ?: @"Unable to preserve the existing servers.dat file."];
        return;
    }

    NSError *installError = nil;
    if (![manager moveItemAtPath:temporaryPath toPath:serversDatPath error:&installError]) {
        NSError *restoreError = nil;
        if (existingExists) [manager moveItemAtPath:backupPath toPath:serversDatPath error:&restoreError];
        [manager removeItemAtPath:temporaryPath error:nil];
        NSString *message = installError.localizedDescription ?: @"Unable to install the merged server list.";
        if (restoreError) message = [message stringByAppendingFormat:@" The backup could not be restored automatically: %@", restoreError.localizedDescription];
        [self showMessage:@"Server sync failed" message:message];
        return;
    }

    if (existingExists) [manager removeItemAtPath:backupPath error:nil];
    [self showMessage:@"Servers synced" message:[NSString stringWithFormat:@"Added %lu saved server(s). Existing entries and duplicate addresses were preserved without duplication.", (unsigned long)added]];
}

- (void)exportMinecraftServers {
    if (self.servers.count == 0) {
        [self showMessage:@"Nothing to export" message:@"Add or import at least one server before exporting servers.dat."];
        return;
    }

    NSString *directory = [NSTemporaryDirectory() stringByAppendingPathComponent:[NSString stringWithFormat:@"ZLauncherExport-%@", NSUUID.UUID.UUIDString]];
    NSError *error = nil;
    if (![NSFileManager.defaultManager createDirectoryAtPath:directory withIntermediateDirectories:YES attributes:nil error:&error]) {
        [self showMessage:@"Export failed" message:error.localizedDescription ?: @"Unable to create a temporary export folder."];
        return;
    }

    NSString *outputPath = [directory stringByAppendingPathComponent:@"servers.dat"];
    if (![ZLauncherNBTReader writeServerList:self.servers toPath:outputPath error:&error]) {
        [NSFileManager.defaultManager removeItemAtPath:directory error:nil];
        [self showMessage:@"Export failed" message:error.localizedDescription ?: @"Unable to generate the Minecraft server list."];
        return;
    }

    UIDocumentPickerViewController *picker = [[UIDocumentPickerViewController alloc]
        initForExportingURLs:@[[NSURL fileURLWithPath:outputPath]]
                      asCopy:YES];
    [self presentViewController:picker animated:YES completion:nil];
}


- (void)exportServerArchive {
    if (self.servers.count == 0) {
        [self showMessage:@"Nothing to share" message:@"Add or import at least one server before creating a portable backup."];
        return;
    }
    if (self.servers.count > ZLServerArchiveMaximumEntries) {
        [self showMessage:@"Backup limit reached" message:[NSString stringWithFormat:@"A portable backup supports up to %lu servers. Remove some entries and try again.", (unsigned long)ZLServerArchiveMaximumEntries]];
        return;
    }

    NSMutableArray<NSDictionary *> *exportedServers = [NSMutableArray array];
    NSMutableSet<NSString *> *seenAddresses = [NSMutableSet set];
    for (NSDictionary *server in self.servers) {
        if (![server isKindOfClass:NSDictionary.class]) continue;
        NSString *name = [server[@"name"] isKindOfClass:NSString.class]
            ? [server[@"name"] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] : @"";
        NSString *rawAddress = [server[@"address"] isKindOfClass:NSString.class] ? server[@"address"] : @"";
        NSError *addressError = nil;
        NSString *address = [ZLauncherServerStatusPinger normalizedAddress:rawAddress error:&addressError];
        if (name.length == 0 || name.length > 64 ||
            [name rangeOfCharacterFromSet:NSCharacterSet.controlCharacterSet].location != NSNotFound ||
            address.length == 0) {
            [self showMessage:@"Backup failed"
                      message:@"One or more saved servers have an invalid name or address. Edit or remove the invalid entry before exporting."];
            return;
        }
        NSString *key = address.lowercaseString;
        if ([seenAddresses containsObject:key]) continue;
        [seenAddresses addObject:key];
        [exportedServers addObject:@{@"name":name, @"address":address}];
    }
    if (exportedServers.count == 0) {
        [self showMessage:@"Backup failed" message:@"No valid saved server entries were available to export."];
        return;
    }

    NSDictionary *archive = @{
        @"format": ZLServerArchiveFormat,
        @"formatVersion": @1,
        @"servers": exportedServers
    };
    NSError *error = nil;
    NSData *archiveData = [NSJSONSerialization dataWithJSONObject:archive
                                                           options:NSJSONWritingPrettyPrinted | NSJSONWritingSortedKeys
                                                             error:&error];
    if (archiveData.length == 0) {
        [self showMessage:@"Backup failed" message:error.localizedDescription ?: @"Unable to encode the portable server backup."];
        return;
    }

    NSString *directory = [NSTemporaryDirectory() stringByAppendingPathComponent:
        [NSString stringWithFormat:@"ZLauncher-ServerBackup-%@", NSUUID.UUID.UUIDString]];
    if (![NSFileManager.defaultManager createDirectoryAtPath:directory
                                 withIntermediateDirectories:YES
                                                  attributes:nil
                                                       error:&error]) {
        [self showMessage:@"Backup failed" message:error.localizedDescription ?: @"Unable to create a temporary backup folder."];
        return;
    }
    NSString *filePath = [directory stringByAppendingPathComponent:@"ZLauncher-Servers.json"];
    if (![archiveData writeToFile:filePath options:NSDataWritingAtomic error:&error]) {
        [NSFileManager.defaultManager removeItemAtPath:directory error:nil];
        [self showMessage:@"Backup failed" message:error.localizedDescription ?: @"Unable to write the JSON backup."];
        return;
    }

    NSURL *fileURL = [NSURL fileURLWithPath:filePath];
    UIActivityViewController *activity = [[UIActivityViewController alloc] initWithActivityItems:@[fileURL]
                                                                          applicationActivities:nil];
    activity.completionWithItemsHandler = ^(UIActivityType activityType, BOOL completed, NSArray *returnedItems, NSError *activityError) {
        [NSFileManager.defaultManager removeItemAtPath:directory error:nil];
    };
    UIPopoverPresentationController *popover = activity.popoverPresentationController;
    if (popover) {
        popover.sourceView = self.view;
        popover.sourceRect = CGRectMake(CGRectGetMidX(self.view.bounds), CGRectGetMaxY(self.view.bounds) - 1.0, 1.0, 1.0);
    }
    [self presentViewController:activity animated:YES completion:nil];
}

- (void)importServerArchive {
    UTType *jsonType = [UTType typeWithMIMEType:@"application/json"];
    if (jsonType == nil) {
        [self showMessage:@"Import unavailable" message:@"This iOS version could not resolve the JSON document type."];
        return;
    }
    UIDocumentPickerViewController *picker = [[UIDocumentPickerViewController alloc]
        initForOpeningContentTypes:@[jsonType]
                            asCopy:YES];
    picker.allowsMultipleSelection = NO;
    picker.delegate = self;
    [self presentViewController:picker animated:YES completion:nil];
}

- (void)documentPicker:(UIDocumentPickerViewController *)controller didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
    NSURL *url = urls.firstObject;
    if (!url.isFileURL || url.path.length == 0) {
        [self showMessage:@"Import failed" message:@"Choose a local JSON backup file."];
        return;
    }

    BOOL accessedSecurityScope = [url startAccessingSecurityScopedResource];
    @try {
        struct stat fileInfo;
        if (lstat(url.fileSystemRepresentation, &fileInfo) != 0 ||
            !S_ISREG(fileInfo.st_mode) || S_ISLNK(fileInfo.st_mode)) {
            [self showMessage:@"Import failed" message:@"The selected backup is not a regular file."];
            return;
        }
        if (fileInfo.st_size <= 0 || (uint64_t)fileInfo.st_size > (uint64_t)ZLServerArchiveMaximumBytes) {
            [self showMessage:@"Import failed" message:@"The JSON backup is empty or exceeds the 2 MB limit."];
            return;
        }

        NSError *readError = nil;
        NSData *archiveData = [NSData dataWithContentsOfURL:url options:NSDataReadingMappedIfSafe error:&readError];
        if (archiveData.length == 0 || archiveData.length > ZLServerArchiveMaximumBytes) {
            [self showMessage:@"Import failed" message:readError.localizedDescription ?: @"The JSON backup is empty or exceeds the 2 MB limit."];
            return;
        }

        NSError *jsonError = nil;
        id payload = [NSJSONSerialization JSONObjectWithData:archiveData options:0 error:&jsonError];
        if (![payload isKindOfClass:NSDictionary.class]) {
            [self showMessage:@"Import failed" message:jsonError.localizedDescription ?: @"The backup must contain a JSON object."];
            return;
        }
        NSDictionary *archive = payload;
        NSNumber *formatVersion = [archive[@"formatVersion"] isKindOfClass:NSNumber.class] ? archive[@"formatVersion"] : nil;
        BOOL validFormatVersion = formatVersion != nil &&
            CFGetTypeID((__bridge CFTypeRef)formatVersion) != CFBooleanGetTypeID() &&
            formatVersion.integerValue == 1 && formatVersion.doubleValue == 1.0;
        NSArray *records = [archive[@"servers"] isKindOfClass:NSArray.class] ? archive[@"servers"] : nil;
        if (![archive[@"format"] isKindOfClass:NSString.class] ||
            ![archive[@"format"] isEqualToString:ZLServerArchiveFormat] ||
            !validFormatVersion || records.count == 0 || records.count > ZLServerArchiveMaximumEntries) {
            [self showMessage:@"Unsupported backup" message:@"This file is not a supported Z Launcher server backup, or it contains too many entries."];
            return;
        }

        NSMutableSet<NSString *> *seenAddresses = [NSMutableSet set];
        for (NSDictionary *saved in self.servers) {
            if (![saved isKindOfClass:NSDictionary.class]) continue;
            NSString *savedAddress = [saved[@"address"] isKindOfClass:NSString.class] ? saved[@"address"] : @"";
            NSError *savedAddressError = nil;
            NSString *normalized = [ZLauncherServerStatusPinger normalizedAddress:savedAddress error:&savedAddressError];
            if (normalized.length > 0) [seenAddresses addObject:normalized.lowercaseString];
        }

        NSMutableArray<NSMutableDictionary *> *stagedServers = [NSMutableArray array];
        NSUInteger duplicateCount = 0;
        NSError *validationError = nil;
        for (id record in records) {
            if (![record isKindOfClass:NSDictionary.class]) {
                validationError = [NSError errorWithDomain:@"ZLauncherServerArchive" code:1
                    userInfo:@{NSLocalizedDescriptionKey:@"A server entry is not a JSON object."}];
                break;
            }
            NSDictionary *entry = record;
            NSString *name = [entry[@"name"] isKindOfClass:NSString.class]
                ? [entry[@"name"] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] : @"";
            NSString *rawAddress = [entry[@"address"] isKindOfClass:NSString.class] ? entry[@"address"] : @"";
            NSError *addressError = nil;
            NSString *address = [ZLauncherServerStatusPinger normalizedAddress:rawAddress error:&addressError];
            if (name.length == 0 || name.length > 64 ||
                [name rangeOfCharacterFromSet:NSCharacterSet.controlCharacterSet].location != NSNotFound ||
                address.length == 0) {
                validationError = [NSError errorWithDomain:@"ZLauncherServerArchive" code:2
                    userInfo:@{NSLocalizedDescriptionKey:addressError.localizedDescription ?: @"A server entry has an invalid name or address."}];
                break;
            }

            NSString *key = address.lowercaseString;
            if ([seenAddresses containsObject:key]) {
                duplicateCount += 1;
                continue;
            }
            [seenAddresses addObject:key];
            [stagedServers addObject:[@{
                @"id":NSUUID.UUID.UUIDString,
                @"name":name,
                @"address":address
            } mutableCopy]];
        }

        if (validationError) {
            [self showMessage:@"Import failed" message:validationError.localizedDescription];
            return;
        }

        [self.servers addObjectsFromArray:stagedServers];
        [self saveServers];
        [self updateDisplayedServers];
        [self refreshAll];
        [self showMessage:@"Server backup imported"
                  message:[NSString stringWithFormat:@"Added %lu server(s). Skipped %lu duplicate address(es). Existing servers were kept.",
                           (unsigned long)stagedServers.count, (unsigned long)duplicateCount]];
    } @finally {
        if (accessedSecurityScope) [url stopAccessingSecurityScopedResource];
    }
}

- (void)addServer {
    [self showServerEditor:nil];
}

- (void)showServerEditor:(NSDictionary *)existing {
    BOOL editing = existing != nil;
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:editing ? @"Edit server" : @"Add server"
                                                                   message:@"Enter a Minecraft Java Edition server name and address. The default port is 25565."
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addTextFieldWithConfigurationHandler:^(UITextField *field) {
        field.placeholder = @"Server name";
        field.text = existing[@"name"];
    }];
    [alert addTextFieldWithConfigurationHandler:^(UITextField *field) {
        field.placeholder = @"play.example.net or host:port";
        field.text = existing[@"address"];
        field.autocapitalizationType = UITextAutocapitalizationTypeNone;
        field.autocorrectionType = UITextAutocorrectionTypeNo;
        field.keyboardType = UIKeyboardTypeURL;
    }];
    [alert addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:editing ? @"Save" : @"Add" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        NSString *name = [alert.textFields[0].text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        NSString *rawAddress = [alert.textFields[1].text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        NSError *error = nil;
        NSString *address = [ZLauncherServerStatusPinger normalizedAddress:rawAddress error:&error];
        if (name.length == 0 || name.length > 64 ||
            [name rangeOfCharacterFromSet:NSCharacterSet.controlCharacterSet].location != NSNotFound ||
            address.length == 0) {
            [self showMessage:@"Invalid server" message:error.localizedDescription ?: @"Enter a server name from 1-64 characters without control characters and a valid address."];
            return;
        }

        for (NSDictionary *server in self.servers) {
            if ([server[@"id"] isEqualToString:existing[@"id"]]) continue;
            NSString *savedRawAddress = [server[@"address"] isKindOfClass:NSString.class] ? server[@"address"] : @"";
            NSError *savedAddressError = nil;
            NSString *savedAddress = [ZLauncherServerStatusPinger normalizedAddress:savedRawAddress error:&savedAddressError];
            if (savedAddress.length > 0 &&
                [savedAddress caseInsensitiveCompare:address] == NSOrderedSame) {
                [self showMessage:@"Server already saved" message:@"This address is already in your server list."];
                return;
            }
        }

        NSMutableDictionary *updated = existing ? [existing mutableCopy] : [NSMutableDictionary dictionary];
        updated[@"id"] = existing[@"id"] ?: NSUUID.UUID.UUIDString;
        updated[@"name"] = name;
        updated[@"address"] = address;
        if (editing) {
            NSUInteger index = [self.servers indexOfObjectPassingTest:^BOOL(NSDictionary *item, NSUInteger idx, BOOL *stop) {
                return [item[@"id"] isEqualToString:existing[@"id"]];
            }];
            if (index != NSNotFound) [self.servers replaceObjectAtIndex:index withObject:updated];
        } else {
            [self.servers addObject:updated];
        }
        [self saveServers];
        [self.statuses removeObjectForKey:updated[@"id"]];
        [self updateDisplayedServers];
        [self pingServer:updated];
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)confirmRemoveServer:(NSDictionary *)server {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Remove server?"
                                                                   message:[NSString stringWithFormat:@"Remove %@ from your saved list?", server[@"name"]]
                                                            preferredStyle:UIAlertControllerStyleActionSheet];
    [alert addAction:[UIAlertAction actionWithTitle:@"Remove" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action) {
        NSIndexSet *indexes = [self.servers indexesOfObjectsPassingTest:^BOOL(NSDictionary *item, NSUInteger idx, BOOL *stop) {
            return [item[@"id"] isEqualToString:server[@"id"]];
        }];
        [self.servers removeObjectsAtIndexes:indexes];
        [self.statuses removeObjectForKey:server[@"id"]];
        [self.pingRequestTokens removeObjectForKey:server[@"id"]];
        [self saveServers];
        [self updateDisplayedServers];
    }]];
    [alert addAction:[UIAlertAction actionWithTitle:localize(@"Cancel", nil) style:UIAlertActionStyleCancel handler:nil]];
    alert.popoverPresentationController.sourceView = self.view;
    alert.popoverPresentationController.sourceRect = self.view.bounds;
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)refreshAll {
    self.pingGeneration += 1;
    NSUInteger generation = self.pingGeneration;
    [self.pingRequestTokens removeAllObjects];
    [self.statuses removeAllObjects];
    for (NSDictionary *server in self.servers) self.statuses[server[@"id"]] = @"Checking…";
    [self updateDisplayedServers];

    dispatch_semaphore_t limit = dispatch_semaphore_create(3);
    for (NSDictionary *server in self.servers.copy) {
        NSString *serverID = server[@"id"];
        self.pingRequestSequence += 1;
        NSNumber *requestToken = @(self.pingRequestSequence);
        self.pingRequestTokens[serverID] = requestToken;
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
            dispatch_semaphore_wait(limit, DISPATCH_TIME_FOREVER);
            NSError *error = nil;
            NSDictionary *result = [ZLauncherServerStatusPinger pingAddress:server[@"address"] error:&error];
            dispatch_semaphore_signal(limit);
            dispatch_async(dispatch_get_main_queue(), ^{
                if (generation != self.pingGeneration ||
                    ![self.pingRequestTokens[serverID] isEqualToNumber:requestToken]) return;
                [self.pingRequestTokens removeObjectForKey:serverID];
                self.statuses[serverID] = result ?: (error.localizedDescription ?: @"Offline or timed out");
                [self updateDisplayedServers];
            });
        });
    }
}

- (void)pingServer:(NSDictionary *)server {
    NSString *serverID = [server[@"id"] isKindOfClass:NSString.class] ? server[@"id"] : @"";
    if (serverID.length == 0) return;
    NSUInteger generation = self.pingGeneration;
    self.pingRequestSequence += 1;
    NSNumber *requestToken = @(self.pingRequestSequence);
    self.pingRequestTokens[serverID] = requestToken;
    self.statuses[serverID] = @"Checking…";
    [self updateDisplayedServers];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        NSError *error = nil;
        NSDictionary *result = [ZLauncherServerStatusPinger pingAddress:server[@"address"] error:&error];
        dispatch_async(dispatch_get_main_queue(), ^{
            if (generation != self.pingGeneration ||
                ![self.pingRequestTokens[serverID] isEqualToNumber:requestToken]) return;
            [self.pingRequestTokens removeObjectForKey:serverID];
            self.statuses[serverID] = result ?: (error.localizedDescription ?: @"Offline or timed out");
            [self updateDisplayedServers];
        });
    });
}

- (void)showMessage:(NSString *)title message:(NSString *)message {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:title message:message preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:localize(@"OK", nil) style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

@end
