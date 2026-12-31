#import "LauncherMenuViewController.h"
#import "LauncherNavigationController.h"
#import "LauncherPreferences.h"
#import "LauncherPrefGameDirViewController.h"
#import "LauncherPrefManageJREViewController.h"
#import "LauncherProfileEditorViewController.h"
#import "LauncherProfilesViewController.h"
//#import "NSFileManager+NRFileManager.h"
#import "PLProfiles.h"
#import "ZLauncherGameDataUtils.h"
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wunguarded-availability-new"
#import "UIKit+AFNetworking.h"
#pragma clang diagnostic pop
#import "UIKit+hook.h"
#import "installer/FabricInstallViewController.h"
#import "installer/ForgeInstallViewController.h"
#import "installer/ModpackInstallViewController.h"
#import "ios_uikit_bridge.h"
#import "utils.h"

typedef NS_ENUM(NSUInteger, LauncherProfilesTableSection) {
    kInstances,
    kProfiles
};

@interface LauncherProfilesViewController () //<UIContextMenuInteractionDelegate>

@property(nonatomic) UIBarButtonItem *createButtonItem;
@end

@implementation LauncherProfilesViewController

- (id)init {
    self = [super init];
    self.title = localize(@"Profiles", nil);
    return self;
}

- (NSString *)imageName {
    return @"MenuProfiles";
}

- (void)viewDidLoad
{
    [super viewDidLoad];

    UIMenu *createMenu = [UIMenu menuWithTitle:localize(@"profile.title.create", nil) image:nil identifier:nil
    options:UIMenuOptionsDisplayInline
    children:@[
        [UIAction
            actionWithTitle:@"Vanilla" image:nil
            identifier:@"vanilla" handler:^(UIAction *action) {
                [self actionEditProfile:@{
                    @"name": @"",
                    @"lastVersionId": @"latest-release"}];
            }],
        [UIAction
            actionWithTitle:@"Isolated vanilla" image:[UIImage systemImageNamed:@"folder.badge.plus"]
            identifier:@"isolated_vanilla" handler:^(UIAction *action) {
                [self promptToCreateIsolatedProfile];
            }],
#if 0 // TODO
        [UIAction
            actionWithTitle:@"OptiFine" image:nil
            identifier:@"optifine" handler:createHandler],
#endif
        [UIAction
            actionWithTitle:@"Fabric/Quilt" image:nil
            identifier:@"fabric_or_quilt" handler:^(UIAction *action) {
                [self actionCreateFabricProfile];
            }],
        [UIAction
            actionWithTitle:@"Forge" image:nil
            identifier:@"forge" handler:^(UIAction *action) {
                [self actionCreateForgeProfile];
            }],
        [UIAction
            actionWithTitle:@"Modpack" image:nil
            identifier:@"modpack" handler:^(UIAction *action) {
                [self actionCreateModpackProfile];
            }]
    ]];
    self.createButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemAdd menu:createMenu];
    if(@available(iOS 19.0, *)) {
        self.createButtonItem.sharesBackground = NO;
    }

    self.tableView = [[UITableView alloc] initWithFrame:CGRectZero style:UITableViewStyleInsetGrouped];
    self.tableView.keyboardDismissMode = UIScrollViewKeyboardDismissModeInteractive;
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];

    // Put navigation buttons back in place
    self.navigationItem.rightBarButtonItems = @[[sidebarViewController drawAccountButton], self.createButtonItem];

    // Pickup changes made in the profile editor and switching instance
    [PLProfiles updateCurrent];
    [self.tableView reloadData];
    [self.navigationController performSelector:@selector(reloadProfileList)];
}

- (void)actionTogglePrefIsolation:(UISwitch *)sender {
    if (!sender.isOn) {
        setPrefBool(@"internal.isolated", NO);
    }
    toggleIsolatedPref(sender.isOn);
}

- (void)actionCreateFabricProfile {
    FabricInstallViewController *vc = [FabricInstallViewController new];
    [self presentNavigatedViewController:vc];
}

- (void)actionCreateForgeProfile {
    ForgeInstallViewController *vc = [ForgeInstallViewController new];
    [self presentNavigatedViewController:vc];
}

- (void)actionCreateModpackProfile {
    ModpackInstallViewController *vc = [ModpackInstallViewController new];
    [self presentNavigatedViewController:vc];
}

- (void)actionEditProfile:(NSDictionary *)profile {
    LauncherProfileEditorViewController *vc = [LauncherProfileEditorViewController new];
    vc.profile = profile.mutableCopy;
    [self presentNavigatedViewController:vc];
}

- (void)presentNavigatedViewController:(UIViewController *)vc {
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:vc];
    //nav.navigationBar.prefersLargeTitles = YES;
    [self presentViewController:nav animated:YES completion:nil];
}

#pragma mark Table view

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    return 2;
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    switch (section) {
        case 0: return localize(@"profile.section.instance", nil);
        case 1: return localize(@"profile.section.profiles", nil);
    }
    return nil;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    switch (section) {
        case 0: return 2;
        case 1: return [PLProfiles.current.profiles count];
    }
    return 0;
}

- (void)setupInstanceCell:(UITableViewCell *) cell atRow:(NSInteger)row {
    cell.userInteractionEnabled = !getenv("DEMO_LOCK");
    if (row == 0) {
        cell.imageView.image = [UIImage systemImageNamed:@"folder"];
        cell.textLabel.text = localize(@"preference.title.game_directory", nil);
        cell.detailTextLabel.text = getenv("DEMO_LOCK") ? @".demo" : getPrefObject(@"general.game_directory");
    } else {
        NSString *imageName;
        if (@available(iOS 15.0, *)) {
            imageName = @"folder.badge.gearshape";
        } else {
            imageName = @"folder.badge.gear";
        }
        cell.imageView.image = [UIImage systemImageNamed:imageName];
        cell.textLabel.text = localize(@"profile.title.separate_preference", nil);
        cell.detailTextLabel.text = localize(@"profile.detail.separate_preference", nil);
        UISwitch *view = [UISwitch new];
        [view setOn:getPrefBool(@"internal.isolated") animated:NO];
        [view addTarget:self action:@selector(actionTogglePrefIsolation:) forControlEvents:UIControlEventValueChanged];
        cell.accessoryView = view;
    }
}

- (void)setupProfileCell:(UITableViewCell *) cell atRow:(NSInteger)row {
    NSArray<NSString *> *names = [[PLProfiles.current.profiles allKeys] sortedArrayUsingSelector:@selector(localizedCaseInsensitiveCompare:)];
    NSString *profileName = names[row];
    NSMutableDictionary *profile = PLProfiles.current.profiles[profileName];

    cell.textLabel.text = profile[@"name"] ?: profileName;
    BOOL isActive = [PLProfiles.current.selectedProfileName isEqualToString:profileName];
    NSString *version = profile[@"lastVersionId"] ?: @"Unknown version";
    NSString *gameDir = profile[@"gameDir"] ?: @".";
    NSString *javaVersion = profile[@"javaVersion"];
    if (![javaVersion isKindOfClass:NSString.class] || javaVersion.length == 0 || [javaVersion isEqualToString:@"0"]) javaVersion = @"Auto";
    NSString *renderer = profile[@"renderer"];
    if (![renderer isKindOfClass:NSString.class] || renderer.length == 0) renderer = @"Default";
    cell.detailTextLabel.text = [NSString stringWithFormat:@"%@  •  %@\nJava %@  •  Renderer %@",
        version, [gameDir isEqualToString:@"."] ? @"Shared game data" : @"Isolated game data", javaVersion, renderer];
    cell.accessoryType = isActive ? UITableViewCellAccessoryCheckmark : UITableViewCellAccessoryDisclosureIndicator;
    cell.imageView.layer.magnificationFilter = kCAFilterNearest;

    UIImage *fallbackImage = [[UIImage imageNamed:@"DefaultProfile"] _imageWithSize:CGSizeMake(40, 40)];
    [cell.imageView setImageWithURL:[NSURL URLWithString:profile[@"icon"]] placeholderImage:fallbackImage];
}

- (UITableViewCell *)tableView:(nonnull UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath
{
    NSString *cellID = indexPath.section == kInstances ? @"InstanceCell" : @"ProfileCell";
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:cellID];
    if (cell == nil) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:cellID];
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        cell.detailTextLabel.numberOfLines = 0;
        cell.detailTextLabel.lineBreakMode = NSLineBreakByWordWrapping;
        if (indexPath.section == kProfiles) {
            cell.imageView.frame = CGRectMake(0, 0, 40, 40);
            cell.imageView.isSizeFixed = YES;
        }
    } else {
        cell.imageView.image = nil;
        cell.userInteractionEnabled = YES;
        cell.accessoryView = nil;
    }

    if (indexPath.section == kInstances) {
        [self setupInstanceCell:cell atRow:indexPath.row];
    } else {
        [self setupProfileCell:cell atRow:indexPath.row];
    }

    cell.textLabel.enabled = cell.detailTextLabel.enabled = cell.userInteractionEnabled;
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:NO];

    if (indexPath.section == kInstances) {
        if (indexPath.row == 0) {
            [self.navigationController pushViewController:[LauncherPrefGameDirViewController new] animated:YES];
        }
        return;
    }

    NSArray<NSString *> *names = [[PLProfiles.current.profiles allKeys] sortedArrayUsingSelector:@selector(localizedCaseInsensitiveCompare:)];
    NSString *profileName = names[indexPath.row];
    [self actionEditProfile:PLProfiles.current.profiles[profileName]];
}

- (UIContextMenuConfiguration *)tableView:(UITableView *)tableView
contextMenuConfigurationForRowAtIndexPath:(NSIndexPath *)indexPath
                                    point:(CGPoint)point API_AVAILABLE(ios(13.0)) {
    if (indexPath.section != kProfiles) return nil;
    NSArray<NSString *> *names = [[PLProfiles.current.profiles allKeys] sortedArrayUsingSelector:@selector(localizedCaseInsensitiveCompare:)];
    if (indexPath.row >= names.count) return nil;
    NSString *profileName = names[indexPath.row];

    return [UIContextMenuConfiguration configurationWithIdentifier:profileName
        previewProvider:nil
        actionProvider:^UIMenu *(NSArray<UIMenuElement *> *suggestedActions) {
            UIAction *selectAction = [UIAction actionWithTitle:@"Set as active installation"
                                                          image:[UIImage systemImageNamed:@"checkmark.circle"]
                                                     identifier:nil
                                                        handler:^(UIAction *action) {
                PLProfiles.current.selectedProfileName = profileName;
                [self.tableView reloadData];
                [(LauncherNavigationController *)self.navigationController performSelector:@selector(reloadProfileList)];
            }];
            UIAction *duplicateAction = [UIAction actionWithTitle:@"Duplicate with isolated data"
                                                            image:[UIImage systemImageNamed:@"plus.square.on.square"]
                                                       identifier:nil
                                                          handler:^(UIAction *action) {
                [self promptToDuplicateProfile:profileName];
            }];
            UIAction *editAction = [UIAction actionWithTitle:@"Edit installation"
                                                        image:[UIImage systemImageNamed:@"slider.horizontal.3"]
                                                   identifier:nil
                                                      handler:^(UIAction *action) {
                [self actionEditProfile:PLProfiles.current.profiles[profileName]];
            }];
            UIAction *exportAction = [UIAction actionWithTitle:@"Export game data"
                                                         image:[UIImage systemImageNamed:@"square.and.arrow.up"]
                                                    identifier:nil
                                                       handler:^(UIAction *action) {
                [self exportProfileDataNamed:profileName];
            }];
            UIAction *removeAction = [UIAction actionWithTitle:@"Remove installation"
                                                         image:[UIImage systemImageNamed:@"trash"]
                                                    identifier:nil
                                                       handler:^(UIAction *action) {
                [self confirmRemoveProfileNamed:profileName];
            }];
            return [UIMenu menuWithTitle:profileName children:@[selectAction, duplicateAction, editAction, exportAction, removeAction]];
        }];
}

- (void)promptToCreateIsolatedProfile {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"New isolated installation"
                                                                   message:@"This creates a fresh game-data folder for saves, mods, configs, resource packs and shaders. Game libraries remain shared to save storage."
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addTextFieldWithConfigurationHandler:^(UITextField *field) {
        field.text = @"New Installation";
        field.autocapitalizationType = UITextAutocapitalizationTypeWords;
        field.clearButtonMode = UITextFieldViewModeWhileEditing;
    }];
    [alert addAction:[UIAlertAction actionWithTitle:localize(@"Cancel", nil) style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:@"Create installation" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        NSString *name = [alert.textFields.firstObject.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        [self createIsolatedProfileNamed:name];
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (BOOL)isValidInstallationName:(NSString *)name {
    if (![name isKindOfClass:NSString.class] || name.length == 0 || name.length > 48 ||
        [name isEqualToString:@"."] || [name isEqualToString:@".."]) return NO;
    NSCharacterSet *invalid = [NSCharacterSet characterSetWithCharactersInString:@"/\\:"];
    return [name rangeOfCharacterFromSet:invalid].location == NSNotFound;
}

- (void)createIsolatedProfileNamed:(NSString *)name {
    if (![self isValidInstallationName:name]) {
        [self showProfileOperationError:@"Choose a name of 1-48 characters without path separators."];
        return;
    }
    if (PLProfiles.current.profiles[name] != nil) {
        [self showProfileOperationError:@"An installation with that name already exists."];
        return;
    }

    NSString *instancesBase = [ZLauncherGameDataUtils instancesBaseDirectory];
    if (instancesBase.length == 0) {
        [self showProfileOperationError:@"The configured instances directory is unavailable or invalid."];
        return;
    }
    NSString *relativeDirectory = [NSString stringWithFormat:@"profiles/%@", NSUUID.UUID.UUIDString];
    NSString *destinationDirectory = [[instancesBase stringByAppendingPathComponent:relativeDirectory] stringByStandardizingPath];
    if (![ZLauncherGameDataUtils isPath:destinationDirectory insideDirectory:instancesBase] ||
        [destinationDirectory isEqualToString:instancesBase]) {
        [self showProfileOperationError:@"The new installation folder failed path validation."];
        return;
    }

    NSError *error = nil;
    if (![NSFileManager.defaultManager createDirectoryAtPath:destinationDirectory
                                 withIntermediateDirectories:YES
                                                  attributes:nil
                                                       error:&error]) {
        [self showProfileOperationError:error.localizedDescription ?: @"Unable to create the isolated game-data folder."];
        return;
    }

    PLProfiles.current.profiles[name] = [@{
        @"name": name,
        @"lastVersionId": @"latest-release",
        @"gameDir": relativeDirectory
    } mutableCopy];
    PLProfiles.current.selectedProfileName = name;
    [PLProfiles.current save];
    [self.tableView reloadData];
    [(LauncherNavigationController *)self.navigationController performSelector:@selector(reloadProfileList)];
}

- (void)exportProfileDataNamed:(NSString *)profileName {
    NSDictionary *profile = PLProfiles.current.profiles[profileName];
    if (![profile isKindOfClass:NSDictionary.class]) return;
    NSError *error = nil;
    NSString *directory = [ZLauncherGameDataUtils gameDataDirectoryForProfile:profile error:&error];
    BOOL isDirectory = NO;
    if (directory.length == 0 || ![NSFileManager.defaultManager fileExistsAtPath:directory isDirectory:&isDirectory] || !isDirectory) {
        [self showProfileOperationError:error.localizedDescription ?: @"The installation game-data folder does not exist yet."];
        return;
    }
    NSURL *url = [NSURL fileURLWithPath:directory isDirectory:YES];
    UIDocumentPickerViewController *picker = [[UIDocumentPickerViewController alloc] initForExportingURLs:@[url] asCopy:YES];
    picker.modalPresentationStyle = UIModalPresentationFormSheet;
    [self presentViewController:picker animated:YES completion:nil];
}

- (void)confirmRemoveProfileNamed:(NSString *)profileName {
    if (PLProfiles.current.profiles.count <= 1) {
        [self showProfileOperationError:@"Keep at least one installation in the launcher."];
        return;
    }
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Remove installation"
                                                                   message:@"Choose whether to keep its game data or permanently delete its isolated data folder. Shared game data is never deleted."
                                                            preferredStyle:UIAlertControllerStyleActionSheet];
    [alert addAction:[UIAlertAction actionWithTitle:@"Remove, keep game data" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        [self removeProfileNamed:profileName deleteIsolatedData:NO];
    }]];
    [alert addAction:[UIAlertAction actionWithTitle:@"Delete installation and isolated data" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action) {
        [self removeProfileNamed:profileName deleteIsolatedData:YES];
    }]];
    [alert addAction:[UIAlertAction actionWithTitle:localize(@"Cancel", nil) style:UIAlertActionStyleCancel handler:nil]];
    UIView *source = self.view;
    alert.popoverPresentationController.sourceView = source;
    alert.popoverPresentationController.sourceRect = CGRectMake(CGRectGetMidX(source.bounds), CGRectGetMidY(source.bounds), 1, 1);
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)removeProfileNamed:(NSString *)profileName deleteIsolatedData:(BOOL)deleteData {
    if (PLProfiles.current.profiles.count <= 1) {
        [self showProfileOperationError:@"Keep at least one installation in the launcher."];
        return;
    }
    NSDictionary *profile = PLProfiles.current.profiles[profileName];
    if (![profile isKindOfClass:NSDictionary.class]) return;

    NSString *relative = profile[@"gameDir"];
    if (![relative isKindOfClass:NSString.class] || relative.length == 0) relative = @".";
    NSString *normalizedRelative = relative.stringByStandardizingPath;
    if (deleteData && ![normalizedRelative isEqualToString:@"."]) {
        NSError *pathError = nil;
        NSString *directory = [ZLauncherGameDataUtils gameDataDirectoryForProfile:profile error:&pathError];
        NSString *instancesBase = [ZLauncherGameDataUtils instancesBaseDirectory];
        if (directory.length == 0 || instancesBase.length == 0 ||
            [directory isEqualToString:instancesBase] ||
            ![ZLauncherGameDataUtils isPath:directory insideDirectory:instancesBase]) {
            [self showProfileOperationError:pathError.localizedDescription ?: @"The isolated game-data folder failed path validation and was not deleted."];
            return;
        }

        NSString *canonicalDirectory = [directory stringByResolvingSymlinksInPath].stringByStandardizingPath;
        for (NSString *otherName in PLProfiles.current.profiles) {
            if ([otherName isEqualToString:profileName]) continue;
            NSDictionary *other = PLProfiles.current.profiles[otherName];
            NSError *otherPathError = nil;
            NSString *otherDirectory = [ZLauncherGameDataUtils gameDataDirectoryForProfile:other error:&otherPathError];
            if (otherDirectory.length == 0) continue;
            NSString *canonicalOtherDirectory = [otherDirectory stringByResolvingSymlinksInPath].stringByStandardizingPath;
            if ([canonicalDirectory isEqualToString:canonicalOtherDirectory]) {
                [self showProfileOperationError:@"Another installation resolves to this same game-data folder. Remove the profile but keep its data instead."];
                return;
            }
        }

        BOOL isDirectory = NO;
        if ([NSFileManager.defaultManager fileExistsAtPath:directory isDirectory:&isDirectory]) {
            if (!isDirectory) {
                [self showProfileOperationError:@"The installation data path is not a folder. Nothing was deleted."];
                return;
            }
            NSError *deleteError = nil;
            if (![NSFileManager.defaultManager removeItemAtPath:directory error:&deleteError]) {
                [self showProfileOperationError:deleteError.localizedDescription ?: @"Unable to delete the isolated game-data folder."];
                return;
            }
        }
    }

    [PLProfiles.current.profiles removeObjectForKey:profileName];
    if ([PLProfiles.current.selectedProfileName isEqualToString:profileName]) {
        NSArray<NSString *> *remaining = [[PLProfiles.current.profiles allKeys] sortedArrayUsingSelector:@selector(localizedCaseInsensitiveCompare:)];
        PLProfiles.current.profileDict[@"selectedProfile"] = remaining.firstObject;
    }
    [PLProfiles.current save];
    [self.tableView reloadData];
    [(LauncherNavigationController *)self.navigationController performSelector:@selector(reloadProfileList)];
}

- (void)promptToDuplicateProfile:(NSString *)sourceName {
    NSDictionary *source = PLProfiles.current.profiles[sourceName];
    if (![source isKindOfClass:NSDictionary.class]) return;
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Duplicate installation"
                                                                   message:@"Create a separate game-data folder for saves, mods, configs and resource packs."
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addTextFieldWithConfigurationHandler:^(UITextField *field) {
        field.text = [NSString stringWithFormat:@"%@ Copy", sourceName];
        field.autocapitalizationType = UITextAutocapitalizationTypeWords;
    }];
    [alert addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:@"Duplicate" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        NSString *newName = [alert.textFields.firstObject.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        [self duplicateProfileNamed:newName fromProfile:source];
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (BOOL)validateProfileCopyTreeAtPath:(NSString *)path error:(NSError **)error {
    NSFileManager *manager = NSFileManager.defaultManager;
    NSArray<NSURLResourceKey> *keys = @[NSURLIsSymbolicLinkKey, NSURLIsRegularFileKey, NSURLFileSizeKey];
    NSDictionary *rootValues = [[NSURL fileURLWithPath:path] resourceValuesForKeys:keys error:error];
    if (!rootValues || [rootValues[NSURLIsSymbolicLinkKey] boolValue]) {
        if (error && !*error) *error = [NSError errorWithDomain:@"ZLauncherProfiles" code:2
            userInfo:@{NSLocalizedDescriptionKey:@"A symbolic link cannot be copied into another installation."}];
        return NO;
    }

    BOOL isDirectory = NO;
    if (![manager fileExistsAtPath:path isDirectory:&isDirectory]) return YES;
    if (!isDirectory) return YES;

    __block NSError *enumerationError = nil;
    NSDirectoryEnumerator<NSURL *> *enumerator = [manager enumeratorAtURL:[NSURL fileURLWithPath:path isDirectory:YES]
        includingPropertiesForKeys:keys
                           options:0
                      errorHandler:^BOOL(NSURL *url, NSError *failure) {
        enumerationError = failure;
        return NO;
    }];
    if (!enumerator) {
        if (error) *error = enumerationError ?: [NSError errorWithDomain:@"ZLauncherProfiles" code:3
            userInfo:@{NSLocalizedDescriptionKey:@"Unable to inspect a folder before copying it."}];
        return NO;
    }

    const NSUInteger maximumEntries = 150000;
    const unsigned long long maximumBytes = 20ULL * 1024ULL * 1024ULL * 1024ULL;
    NSUInteger entryCount = 0;
    unsigned long long totalBytes = 0;
    NSString *rootPath = path.stringByStandardizingPath;
    for (NSURL *itemURL in enumerator) {
        entryCount += 1;
        if (entryCount > maximumEntries) {
            if (error) *error = [NSError errorWithDomain:@"ZLauncherProfiles" code:4
                userInfo:@{NSLocalizedDescriptionKey:@"This installation contains too many files to duplicate safely."}];
            return NO;
        }
        if (![ZLauncherGameDataUtils isPath:itemURL.path insideDirectory:rootPath]) {
            if (error) *error = [NSError errorWithDomain:@"ZLauncherProfiles" code:5
                userInfo:@{NSLocalizedDescriptionKey:@"A file resolves outside the source installation folder."}];
            return NO;
        }
        NSError *valueError = nil;
        NSDictionary *values = [itemURL resourceValuesForKeys:keys error:&valueError];
        if (!values) {
            if (error) *error = valueError ?: [NSError errorWithDomain:@"ZLauncherProfiles" code:6
                userInfo:@{NSLocalizedDescriptionKey:@"Unable to inspect a file in the source installation."}];
            return NO;
        }
        if ([values[NSURLIsSymbolicLinkKey] boolValue]) {
            if (error) *error = [NSError errorWithDomain:@"ZLauncherProfiles" code:7
                userInfo:@{NSLocalizedDescriptionKey:@"This installation contains a symbolic link. Duplicate was blocked to keep data isolated."}];
            return NO;
        }
        if ([values[NSURLIsRegularFileKey] boolValue]) {
            unsigned long long size = [values[NSURLFileSizeKey] unsignedLongLongValue];
            if (size > maximumBytes - totalBytes) {
                if (error) *error = [NSError errorWithDomain:@"ZLauncherProfiles" code:8
                    userInfo:@{NSLocalizedDescriptionKey:@"This installation exceeds the 20 GB safe duplication limit."}];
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

- (void)duplicateProfileNamed:(NSString *)newName fromProfile:(NSDictionary *)source {
    NSCharacterSet *invalid = [NSCharacterSet characterSetWithCharactersInString:@"/\\:"];
    if (newName.length == 0 || newName.length > 48 || [newName isEqualToString:@"."] || [newName isEqualToString:@".."] ||
        [newName rangeOfCharacterFromSet:invalid].location != NSNotFound) {
        [self showProfileOperationError:@"Choose a name of 1-48 characters without path separators."];
        return;
    }
    if (PLProfiles.current.profiles[newName] != nil) {
        [self showProfileOperationError:@"An installation with that name already exists."];
        return;
    }

    NSError *pathError = nil;
    NSString *sourceDirectory = [ZLauncherGameDataUtils gameDataDirectoryForProfile:source error:&pathError];
    NSString *instancesBase = [ZLauncherGameDataUtils instancesBaseDirectory];
    if (sourceDirectory.length == 0 || instancesBase.length == 0) {
        [self showProfileOperationError:pathError.localizedDescription ?: @"The installation game-data directory is unavailable."];
        return;
    }

    NSString *relativeDirectory = [NSString stringWithFormat:@"profiles/%@", NSUUID.UUID.UUIDString];
    NSString *destinationDirectory = [[instancesBase stringByAppendingPathComponent:relativeDirectory] stringByStandardizingPath];
    NSString *stagingDirectory = [instancesBase stringByAppendingPathComponent:
        [NSString stringWithFormat:@".zlauncher-profile-copy-%@", NSUUID.UUID.UUIDString]];
    if (![ZLauncherGameDataUtils isPath:destinationDirectory insideDirectory:instancesBase] ||
        ![ZLauncherGameDataUtils isPath:stagingDirectory insideDirectory:instancesBase] ||
        [NSFileManager.defaultManager fileExistsAtPath:destinationDirectory] ||
        [NSFileManager.defaultManager fileExistsAtPath:stagingDirectory]) {
        [self showProfileOperationError:@"The new installation paths failed validation."];
        return;
    }

    UIAlertController *progress = [UIAlertController alertControllerWithTitle:@"Duplicating installation"
                                                                       message:@"Checking saves, mods, configs and other player data, then copying them into a new isolated folder…"
                                                                preferredStyle:UIAlertControllerStyleAlert];
    [self presentViewController:progress animated:YES completion:nil];
    NSArray<NSString *> *items = @[@"saves", @"mods", @"config", @"resourcepacks", @"shaderpacks", @"screenshots",
                                   @"server-resource-packs", @"options.txt", @"servers.dat", @"servers.dat_old", @"optionsof.txt"];

    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        NSFileManager *manager = NSFileManager.defaultManager;
        NSError *error = nil;
        BOOL success = [manager createDirectoryAtPath:stagingDirectory
                          withIntermediateDirectories:NO
                                           attributes:nil
                                                error:&error];

        // Copy mutable player data only. Version manifests, libraries, and assets stay shared.
        for (NSString *item in items) {
            if (!success || error) break;
            NSString *sourcePath = [sourceDirectory stringByAppendingPathComponent:item];
            if (![manager fileExistsAtPath:sourcePath]) continue;
            if (![ZLauncherGameDataUtils isPath:sourcePath insideDirectory:sourceDirectory] ||
                ![self validateProfileCopyTreeAtPath:sourcePath error:&error]) {
                if (!error) error = [NSError errorWithDomain:@"ZLauncherProfiles" code:9
                    userInfo:@{NSLocalizedDescriptionKey:@"A game-data item failed isolation checks."}];
                success = NO;
                break;
            }

            NSString *targetPath = [stagingDirectory stringByAppendingPathComponent:item];
            if (![ZLauncherGameDataUtils isPath:targetPath insideDirectory:stagingDirectory] ||
                ![manager copyItemAtPath:sourcePath toPath:targetPath error:&error]) {
                success = NO;
                break;
            }
        }

        if (success && [manager fileExistsAtPath:destinationDirectory]) {
            error = [NSError errorWithDomain:@"ZLauncherProfiles" code:10
                userInfo:@{NSLocalizedDescriptionKey:@"The destination installation folder appeared during the copy. It was preserved."}];
            success = NO;
        }
        if (success && ![manager moveItemAtPath:stagingDirectory toPath:destinationDirectory error:&error]) {
            success = NO;
        }
        if (!success) [manager removeItemAtPath:stagingDirectory error:nil];

        dispatch_async(dispatch_get_main_queue(), ^{
            [progress dismissViewControllerAnimated:YES completion:^{
                if (!success || error) {
                    [self showProfileOperationError:error.localizedDescription ?: @"Unable to copy the installation data."];
                    return;
                }
                NSMutableDictionary *copy = [source mutableCopy];
                copy[@"name"] = newName;
                copy[@"gameDir"] = relativeDirectory;
                PLProfiles.current.profiles[newName] = copy;
                PLProfiles.current.selectedProfileName = newName;
                [PLProfiles.current save];
                [self.tableView reloadData];
                [(LauncherNavigationController *)self.navigationController performSelector:@selector(reloadProfileList)];
            }];
        });
    });
}

- (void)showProfileOperationError:(NSString *)message {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Installation operation failed"
                                                                   message:message
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:localize(@"OK", nil) style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

#pragma mark Context Menu configuration

- (void)tableView:(UITableView *)tableView commitEditingStyle:(UITableViewCellEditingStyle)editingStyle forRowAtIndexPath:(NSIndexPath *)indexPath
{
    if (editingStyle != UITableViewCellEditingStyleDelete || indexPath.section != kProfiles) return;
    NSArray<NSString *> *names = [[PLProfiles.current.profiles allKeys] sortedArrayUsingSelector:@selector(localizedCaseInsensitiveCompare:)];
    if (indexPath.row >= names.count) return;
    [self confirmRemoveProfileNamed:names[indexPath.row]];
}

- (UITableViewCellEditingStyle)tableView:(UITableView *)tableView editingStyleForRowAtIndexPath:(NSIndexPath *)indexPath
{
    if (indexPath.section == kInstances || PLProfiles.current.profiles.count==1) {
        return UITableViewCellEditingStyleNone;
    }
    return UITableViewCellEditingStyleDelete;
}

@end
