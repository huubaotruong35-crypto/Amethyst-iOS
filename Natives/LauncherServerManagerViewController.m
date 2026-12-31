#import "LauncherServerManagerViewController.h"
#import "ZLauncherServerStatusPinger.h"
#import "ZLauncherNBTReader.h"
#import "ZLauncherGameDataUtils.h"
#import "utils.h"
#import "PLProfiles.h"

@interface LauncherServerManagerViewController ()
@property(nonatomic, strong) NSMutableArray<NSMutableDictionary *> *servers;
@property(nonatomic, strong) NSMutableDictionary<NSString *, id> *statuses;
@property(nonatomic) NSUInteger pingGeneration;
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
    self.statuses = [NSMutableDictionary dictionary];
    self.tableView.rowHeight = UITableViewAutomaticDimension;
    self.tableView.estimatedRowHeight = 78.0;

    id saved = [[NSUserDefaults standardUserDefaults] objectForKey:@"ZLauncherFavoriteServers"];
    if ([saved isKindOfClass:NSArray.class]) {
        for (id entry in saved) {
            if (![entry isKindOfClass:NSDictionary.class]) continue;
            NSDictionary *server = entry;
            if (![server[@"id"] isKindOfClass:NSString.class] ||
                ![server[@"name"] isKindOfClass:NSString.class] ||
                ![server[@"address"] isKindOfClass:NSString.class]) continue;
            [self.servers addObject:server.mutableCopy];
        }
    }

    UIBarButtonItem *add = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemAdd target:self action:@selector(addServer)];
    UIBarButtonItem *refresh = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemRefresh target:self action:@selector(refreshAll)];
    UIAction *importAction = [UIAction actionWithTitle:@"Import from current installation" image:[UIImage systemImageNamed:@"tray.and.arrow.down"] identifier:nil handler:^(UIAction *action) {
        [self importMinecraftServers];
    }];
    UIAction *exportAction = [UIAction actionWithTitle:@"Export as servers.dat" image:[UIImage systemImageNamed:@"square.and.arrow.up"] identifier:nil handler:^(UIAction *action) {
        [self exportMinecraftServers];
    }];
    UIBarButtonItem *more = [[UIBarButtonItem alloc] initWithTitle:@"More" style:UIBarButtonItemStylePlain target:nil action:nil];
    more.menu = [UIMenu menuWithTitle:@"" children:@[importAction, exportAction]];
    self.navigationItem.rightBarButtonItems = @[refresh, add, more];
    self.navigationItem.leftBarButtonItem = self.splitViewController.displayModeButtonItem;
    self.navigationItem.leftItemsSupplementBackButton = YES;
    [self updateEmptyState];
    [self refreshAll];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self.tableView reloadData];
}

- (void)saveServers {
    [[NSUserDefaults standardUserDefaults] setObject:self.servers forKey:@"ZLauncherFavoriteServers"];
}

- (void)updateEmptyState {
    if (self.servers.count > 0) {
        self.tableView.backgroundView = nil;
        return;
    }
    UILabel *label = [[UILabel alloc] initWithFrame:self.tableView.bounds];
    label.text = @"No saved servers yet. Tap + to add a Java Edition server.";
    label.textColor = UIColor.secondaryLabelColor;
    label.textAlignment = NSTextAlignmentCenter;
    label.numberOfLines = 0;
    label.font = [UIFont systemFontOfSize:15.0];
    self.tableView.backgroundView = label;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return self.servers.count;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    static NSString *identifier = @"ZLauncherSavedServer";
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:identifier];
    if (!cell) cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:identifier];

    NSDictionary *server = self.servers[indexPath.row];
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
    NSDictionary *server = self.servers[indexPath.row];
    UIPasteboard.generalPasteboard.string = server[@"address"];
    [self showMessage:@"Server address copied" message:server[@"address"]];
}

- (UIContextMenuConfiguration *)tableView:(UITableView *)tableView contextMenuConfigurationForRowAtIndexPath:(NSIndexPath *)indexPath point:(CGPoint)point API_AVAILABLE(ios(13.0)) {
    if (indexPath.row >= self.servers.count) return nil;
    NSDictionary *server = self.servers[indexPath.row];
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
    NSString *gameDirectory = [ZLauncherGameDataUtils gameDataDirectoryForProfile:profile error:&pathError];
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

        [self.servers addObject:@{
            @"id":NSUUID.UUID.UUIDString,
            @"name":entry[@"name"] ?: address,
            @"address":address
        }];
        added += 1;
    }

    [self saveServers];
    [self updateEmptyState];
    [self.tableView reloadData];
    [self refreshAll];
    [self showMessage:@"Server import complete"
              message:[NSString stringWithFormat:@"Added %lu new server(s) from the selected installation's servers.dat. The original file was not changed.", (unsigned long)added]];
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
        if (name.length == 0 || name.length > 64 || address.length == 0) {
            [self showMessage:@"Invalid server" message:error.localizedDescription ?: @"Enter a server name from 1-64 characters and a valid address."];
            return;
        }

        for (NSDictionary *server in self.servers) {
            if (![server[@"id"] isEqualToString:existing[@"id"]] &&
                [server[@"address"] caseInsensitiveCompare:address] == NSOrderedSame) {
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
        [self.tableView reloadData];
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
        [self saveServers];
        [self updateEmptyState];
        [self.tableView reloadData];
    }]];
    [alert addAction:[UIAlertAction actionWithTitle:localize(@"Cancel", nil) style:UIAlertActionStyleCancel handler:nil]];
    alert.popoverPresentationController.sourceView = self.view;
    alert.popoverPresentationController.sourceRect = self.view.bounds;
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)refreshAll {
    self.pingGeneration += 1;
    NSUInteger generation = self.pingGeneration;
    [self.statuses removeAllObjects];
    for (NSDictionary *server in self.servers) self.statuses[server[@"id"]] = @"Checking…";
    [self.tableView reloadData];

    dispatch_semaphore_t limit = dispatch_semaphore_create(3);
    for (NSDictionary *server in self.servers.copy) {
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
            dispatch_semaphore_wait(limit, DISPATCH_TIME_FOREVER);
            NSError *error = nil;
            NSDictionary *result = [ZLauncherServerStatusPinger pingAddress:server[@"address"] error:&error];
            dispatch_semaphore_signal(limit);
            dispatch_async(dispatch_get_main_queue(), ^{
                if (generation != self.pingGeneration) return;
                self.statuses[server[@"id"]] = result ?: (error.localizedDescription ?: @"Offline or timed out");
                [self.tableView reloadData];
            });
        });
    }
}

- (void)pingServer:(NSDictionary *)server {
    NSUInteger generation = self.pingGeneration;
    self.statuses[server[@"id"]] = @"Checking…";
    [self.tableView reloadData];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        NSError *error = nil;
        NSDictionary *result = [ZLauncherServerStatusPinger pingAddress:server[@"address"] error:&error];
        dispatch_async(dispatch_get_main_queue(), ^{
            if (generation != self.pingGeneration) return;
            self.statuses[server[@"id"]] = result ?: (error.localizedDescription ?: @"Offline or timed out");
            [self.tableView reloadData];
        });
    });
}

- (void)showMessage:(NSString *)title message:(NSString *)message {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:title message:message preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:localize(@"OK", nil) style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

@end
