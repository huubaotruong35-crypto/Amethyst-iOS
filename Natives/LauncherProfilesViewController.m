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
#import "ZLauncherTheme.h"

typedef NS_ENUM(NSUInteger, LauncherProfilesTableSection) {
    kInstances,
    kProfiles
};

@interface LauncherProfilesViewController () <UISearchResultsUpdating>

@property(nonatomic) UIBarButtonItem *createButtonItem;
@property(nonatomic, strong) UISearchController *profileSearchController;
@property(nonatomic, copy) NSArray<NSString *> *displayedProfileNames;

- (BOOL)validateProfileCopyTreeAtPath:(NSString *)path error:(NSError **)error;
- (NSString *)profileBackupDirectoryForName:(NSString *)profileName create:(BOOL)create error:(NSError **)error;
- (NSString *)uniqueProfileBackupNameWithPrefix:(NSString *)prefix;
- (void)createBackupForProfileNamed:(NSString *)profileName;
- (void)showBackupsForProfileNamed:(NSString *)profileName;
- (void)confirmRestoreProfileBackup:(NSDictionary *)backup profileName:(NSString *)profileName backupRoot:(NSString *)backupRoot;
- (void)restoreProfileBackup:(NSDictionary *)backup profileName:(NSString *)profileName backupRoot:(NSString *)backupRoot;
- (BOOL)isUniqueIsolatedProfileNamed:(NSString *)profileName directory:(NSString *)directory error:(NSError **)error;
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
    ZLApplyThemeToViewController(self);
    self.tableView.backgroundColor = ZLThemeBackgroundColor();
    self.tableView.separatorColor = ZLThemeOutlineColor();
    self.tableView.rowHeight = UITableViewAutomaticDimension;
    self.tableView.estimatedRowHeight = 74.0;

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
    // sharesBackground is not declared by the iOS 18 SDK used by the CI build.
    // Keep the menu compatible with the deployment SDK instead of calling a future UIKit API.

    self.tableView = [[UITableView alloc] initWithFrame:CGRectZero style:UITableViewStyleInsetGrouped];
    self.tableView.keyboardDismissMode = UIScrollViewKeyboardDismissModeInteractive;
    self.profileSearchController = [[UISearchController alloc] initWithSearchResultsController:nil];
    self.profileSearchController.searchResultsUpdater = self;
    self.profileSearchController.obscuresBackgroundDuringPresentation = NO;
    self.profileSearchController.searchBar.placeholder = @"Search installations by name, version, Java or renderer";
    self.profileSearchController.searchBar.scopeButtonTitles = @[@"All", @"Active", @"Isolated", @"Shared"];
    self.profileSearchController.searchBar.showsScopeBar = YES;
    self.navigationItem.searchController = self.profileSearchController;
    self.navigationItem.hidesSearchBarWhenScrolling = NO;
    self.definesPresentationContext = YES;
    [self updateDisplayedProfileNames];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    ZLApplyThemeToViewController(self);

    // Put navigation buttons back in place
    self.navigationItem.rightBarButtonItems = @[[sidebarViewController drawAccountButton], self.createButtonItem];

    // Pickup changes made in the profile editor and switching instance
    [PLProfiles updateCurrent];
    [self updateDisplayedProfileNames];
    [self.navigationController performSelector:@selector(reloadProfileList)];
}


- (void)updateDisplayedProfileNames {
    NSArray<NSString *> *allNames = [[PLProfiles.current.profiles allKeys]
        sortedArrayUsingSelector:@selector(localizedCaseInsensitiveCompare:)];
    NSString *query = self.profileSearchController.searchBar.text ?: @"";
    NSInteger scope = self.profileSearchController.searchBar.selectedScopeButtonIndex;
    NSString *activeName = PLProfiles.current.selectedProfileName ?: @"";
    NSMutableArray<NSString *> *matches = [NSMutableArray new];

    for (NSString *name in allNames) {
        NSDictionary *profile = PLProfiles.current.profiles[name];
        if (![profile isKindOfClass:NSDictionary.class]) continue;
        NSString *gameDir = [profile[@"gameDir"] isKindOfClass:NSString.class] ? profile[@"gameDir"] : @".";
        BOOL isolated = ![gameDir isEqualToString:@"."];
        if (scope == 1 && ![name isEqualToString:activeName]) continue;
        if (scope == 2 && !isolated) continue;
        if (scope == 3 && isolated) continue;
        NSString *searchableText = [NSString stringWithFormat:@"%@ %@ %@ %@ %@",
            name, profile[@"name"] ?: @"", profile[@"lastVersionId"] ?: @"",
            profile[@"javaVersion"] ?: @"", profile[@"renderer"] ?: @""];
        if (query.length > 0 &&
            [searchableText rangeOfString:query options:NSCaseInsensitiveSearch].location == NSNotFound) continue;
        [matches addObject:name];
    }
    self.displayedProfileNames = matches.copy;
    [self.tableView reloadData];
}

- (void)updateSearchResultsForSearchController:(UISearchController *)searchController {
    [self updateDisplayedProfileNames];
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

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    if (section != kProfiles) return nil;
    if (self.displayedProfileNames.count == 0) {
        NSString *query = self.profileSearchController.searchBar.text ?: @"";
        return query.length > 0
            ? @"No installations match this search and filter."
            : @"No installations yet. Tap + to create one.";
    }
    return @"Long-press an installation for backup, duplicate, export and more actions.";
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    switch (section) {
        case 0: return 2;
        case 1: return self.displayedProfileNames.count;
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
    if (row >= self.displayedProfileNames.count) return;
    NSString *profileName = self.displayedProfileNames[row];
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

    cell.backgroundColor = ZLThemeSurfaceColor();
    cell.contentView.backgroundColor = ZLThemeSurfaceColor();
    cell.textLabel.textColor = ZLThemeTextColor();
    cell.textLabel.font = [UIFont systemFontOfSize:15.0 weight:UIFontWeightSemibold];
    cell.detailTextLabel.textColor = ZLThemeSecondaryTextColor();
    cell.layer.cornerRadius = 15.0;
    cell.layer.cornerCurve = kCACornerCurveContinuous;
    cell.clipsToBounds = YES;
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

    if (indexPath.row >= self.displayedProfileNames.count) return;
    NSString *profileName = self.displayedProfileNames[indexPath.row];
    [self actionEditProfile:PLProfiles.current.profiles[profileName]];
}

- (UIContextMenuConfiguration *)tableView:(UITableView *)tableView
contextMenuConfigurationForRowAtIndexPath:(NSIndexPath *)indexPath
                                    point:(CGPoint)point API_AVAILABLE(ios(13.0)) {
    if (indexPath.section != kProfiles) return nil;
    if (indexPath.row >= self.displayedProfileNames.count) return nil;
    NSString *profileName = self.displayedProfileNames[indexPath.row];

    return [UIContextMenuConfiguration configurationWithIdentifier:profileName
        previewProvider:nil
        actionProvider:^UIMenu *(NSArray<UIMenuElement *> *suggestedActions) {
            UIAction *selectAction = [UIAction actionWithTitle:@"Set as active installation"
                                                          image:[UIImage systemImageNamed:@"checkmark.circle"]
                                                     identifier:nil
                                                        handler:^(UIAction *action) {
                PLProfiles.current.selectedProfileName = profileName;
                [self updateDisplayedProfileNames];
                [(LauncherNavigationController *)self.navigationController performSelector:@selector(reloadProfileList)];
            }];
            UIAction *duplicateAction = [UIAction actionWithTitle:@"Duplicate with isolated data"
                                                            image:[UIImage systemImageNamed:@"plus.square.on.square"]
                                                       identifier:nil
                                                          handler:^(UIAction *action) {
                [self promptToDuplicateProfile:profileName];
            }];
            UIAction *backupAction = [UIAction actionWithTitle:@"Create installation backup"
                                                          image:[UIImage systemImageNamed:@"externaldrive.badge.plus"]
                                                     identifier:nil
                                                        handler:^(UIAction *action) {
                [self createBackupForProfileNamed:profileName];
            }];
            UIAction *restoreAction = [UIAction actionWithTitle:@"Restore installation backup"
                                                           image:[UIImage systemImageNamed:@"arrow.uturn.backward.circle"]
                                                      identifier:nil
                                                         handler:^(UIAction *action) {
                [self showBackupsForProfileNamed:profileName];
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
            return [UIMenu menuWithTitle:profileName children:@[selectAction, duplicateAction, backupAction, restoreAction, editAction, exportAction, removeAction]];
        }];
}

- (NSString *)profileBackupDirectoryForName:(NSString *)profileName
                                             create:(BOOL)create
                                              error:(NSError **)error {
    if (![self isValidInstallationName:profileName]) {
        if (error) *error = [NSError errorWithDomain:@"ZLauncherProfileBackup" code:1
            userInfo:@{NSLocalizedDescriptionKey:@"The installation name is invalid for a backup folder."}];
        return nil;
    }

    const char *homeCString = getenv("AME_HOME");
    NSString *homeRoot = homeCString ? [[NSString stringWithUTF8String:homeCString] stringByStandardizingPath] : nil;
    if (homeRoot.length == 0 || [homeRoot isEqualToString:@"/"]) {
        if (error) *error = [NSError errorWithDomain:@"ZLauncherProfileBackup" code:2
            userInfo:@{NSLocalizedDescriptionKey:@"The launcher data directory is unavailable."}];
        return nil;
    }

    NSString *backupRoot = [homeRoot stringByAppendingPathComponent:@".zlauncher-backups/installations"];
    NSString *profileRoot = [backupRoot stringByAppendingPathComponent:profileName];
    if (![ZLauncherGameDataUtils isPath:backupRoot insideDirectory:homeRoot] ||
        ![ZLauncherGameDataUtils isPath:profileRoot insideDirectory:backupRoot]) {
        if (error) *error = [NSError errorWithDomain:@"ZLauncherProfileBackup" code:3
            userInfo:@{NSLocalizedDescriptionKey:@"The backup path failed launcher-directory validation."}];
        return nil;
    }

    NSFileManager *manager = NSFileManager.defaultManager;
    if (create && ![manager createDirectoryAtPath:profileRoot
                       withIntermediateDirectories:YES
                                        attributes:nil
                                             error:error]) {
        return nil;
    }

    BOOL isDirectory = NO;
    if (![manager fileExistsAtPath:profileRoot isDirectory:&isDirectory] || !isDirectory) {
        if (error) *error = [NSError errorWithDomain:@"ZLauncherProfileBackup" code:4
            userInfo:@{NSLocalizedDescriptionKey:@"No backup folder exists for this installation yet."}];
        return nil;
    }
    NSDictionary *values = [[NSURL fileURLWithPath:profileRoot isDirectory:YES]
        resourceValuesForKeys:@[NSURLIsDirectoryKey, NSURLIsSymbolicLinkKey] error:error];
    if (!values || ![values[NSURLIsDirectoryKey] boolValue] || [values[NSURLIsSymbolicLinkKey] boolValue]) {
        if (error && !*error) *error = [NSError errorWithDomain:@"ZLauncherProfileBackup" code:5
            userInfo:@{NSLocalizedDescriptionKey:@"The installation backup folder is not a safe regular directory."}];
        return nil;
    }
    return profileRoot;
}

- (NSString *)uniqueProfileBackupNameWithPrefix:(NSString *)prefix {
    NSDateFormatter *formatter = [NSDateFormatter new];
    formatter.locale = [[NSLocale alloc] initWithLocaleIdentifier:@"en_US_POSIX"];
    formatter.timeZone = [NSTimeZone timeZoneForSecondsFromGMT:0];
    formatter.dateFormat = @"yyyyMMdd-HHmmss-SSS";
    return [NSString stringWithFormat:@"%@-%@-%@",
        prefix, [formatter stringFromDate:NSDate.date],
        [[NSUUID UUID].UUIDString substringToIndex:8].lowercaseString];
}

- (void)createBackupForProfileNamed:(NSString *)profileName {
    NSDictionary *profile = PLProfiles.current.profiles[profileName];
    if (![profile isKindOfClass:NSDictionary.class]) return;
    NSError *pathError = nil;
    NSString *source = [ZLauncherGameDataUtils gameDataDirectoryForProfile:profile error:&pathError];
    BOOL isDirectory = NO;
    if (source.length == 0 ||
        ![NSFileManager.defaultManager fileExistsAtPath:source isDirectory:&isDirectory] || !isDirectory ||
        ![ZLauncherGameDataUtils isPath:source insideDirectory:[ZLauncherGameDataUtils instancesBaseDirectory]]) {
        [self showProfileOperationError:pathError.localizedDescription ?: @"This installation has no valid game-data folder to back up."];
        return;
    }

    NSString *backupRoot = [self profileBackupDirectoryForName:profileName create:YES error:&pathError];
    if (backupRoot.length == 0) {
        [self showProfileOperationError:pathError.localizedDescription ?: @"Unable to prepare the backup folder."];
        return;
    }
    NSString *backupName = [self uniqueProfileBackupNameWithPrefix:@"backup"];
    NSString *destination = [backupRoot stringByAppendingPathComponent:backupName];
    NSString *staging = [backupRoot stringByAppendingPathComponent:
        [NSString stringWithFormat:@".staging-%@", NSUUID.UUID.UUIDString]];
    if (![ZLauncherGameDataUtils isPath:destination insideDirectory:backupRoot] ||
        ![ZLauncherGameDataUtils isPath:staging insideDirectory:backupRoot]) {
        [self showProfileOperationError:@"The installation backup destination failed path validation."];
        return;
    }

    UIAlertController *progress = [UIAlertController alertControllerWithTitle:@"Backing up installation"
        message:@"Validating the complete game-data folder and copying a separate snapshot. Large installations may need substantial free storage."
        preferredStyle:UIAlertControllerStyleAlert];
    [self presentViewController:progress animated:YES completion:nil];

    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        NSFileManager *manager = NSFileManager.defaultManager;
        NSError *workError = nil;
        BOOL success = [self validateProfileCopyTreeAtPath:source error:&workError];
        if (success && ([manager fileExistsAtPath:destination] || [manager fileExistsAtPath:staging])) {
            workError = [NSError errorWithDomain:@"ZLauncherProfileBackup" code:6
                userInfo:@{NSLocalizedDescriptionKey:@"A backup destination already exists. No existing data was replaced."}];
            success = NO;
        }
        if (success && ![manager copyItemAtPath:source toPath:staging error:&workError]) success = NO;
        if (success && ![self validateProfileCopyTreeAtPath:staging error:&workError]) success = NO;
        if (success && [manager fileExistsAtPath:destination]) {
            workError = [NSError errorWithDomain:@"ZLauncherProfileBackup" code:7
                userInfo:@{NSLocalizedDescriptionKey:@"A backup with that name appeared during the copy. The existing backup was preserved."}];
            success = NO;
        }
        if (success && ![manager moveItemAtPath:staging toPath:destination error:&workError]) success = NO;
        if (!success) [manager removeItemAtPath:staging error:nil];

        dispatch_async(dispatch_get_main_queue(), ^{
            [progress dismissViewControllerAnimated:YES completion:^{
                if (success) {
                    [self showProfileOperationError:[NSString stringWithFormat:@"Backup created for %@. The live installation was not changed.", profileName]];
                } else {
                    [self showProfileOperationError:workError.localizedDescription ?: @"Unable to create the installation backup."];
                }
                [self.tableView reloadData];
            }];
        });
    });
}

- (BOOL)isUniqueIsolatedProfileNamed:(NSString *)profileName
                           directory:(NSString *)directory
                               error:(NSError **)error {
    NSString *instancesBase = [ZLauncherGameDataUtils instancesBaseDirectory];
    NSString *canonical = [directory stringByResolvingSymlinksInPath].stringByStandardizingPath;
    NSString *canonicalBase = [instancesBase stringByResolvingSymlinksInPath].stringByStandardizingPath;
    if (instancesBase.length == 0 || canonical.length == 0 || [canonical isEqualToString:canonicalBase] ||
        ![ZLauncherGameDataUtils isPath:directory insideDirectory:instancesBase]) {
        if (error) *error = [NSError errorWithDomain:@"ZLauncherProfileBackup" code:8
            userInfo:@{NSLocalizedDescriptionKey:@"Restore is disabled for the shared root installation. Use export/import so shared game data is not replaced."}];
        return NO;
    }

    for (NSString *otherName in PLProfiles.current.profiles) {
        if ([otherName isEqualToString:profileName]) continue;
        NSDictionary *other = PLProfiles.current.profiles[otherName];
        NSError *otherError = nil;
        NSString *otherDirectory = [ZLauncherGameDataUtils gameDataDirectoryForProfile:other error:&otherError];
        if (otherDirectory.length == 0) continue;
        NSString *otherCanonical = [otherDirectory stringByResolvingSymlinksInPath].stringByStandardizingPath;
        if ([canonical isEqualToString:otherCanonical]) {
            if (error) *error = [NSError errorWithDomain:@"ZLauncherProfileBackup" code:9
                userInfo:@{NSLocalizedDescriptionKey:@"Another installation shares this exact game-data folder. Restore is blocked to protect its saves and settings."}];
            return NO;
        }
    }
    return YES;
}

- (void)showBackupsForProfileNamed:(NSString *)profileName {
    NSError *pathError = nil;
    NSString *backupRoot = [self profileBackupDirectoryForName:profileName create:NO error:&pathError];
    if (backupRoot.length == 0) {
        [self showProfileOperationError:pathError.localizedDescription ?: @"No backups were found for this installation."];
        return;
    }
    NSArray<NSString *> *names = [NSFileManager.defaultManager contentsOfDirectoryAtPath:backupRoot error:&pathError];
    if (!names) {
        [self showProfileOperationError:pathError.localizedDescription ?: @"Unable to list installation backups."];
        return;
    }

    NSMutableArray<NSDictionary *> *backups = [NSMutableArray array];
    for (NSString *name in names) {
        if (![name hasPrefix:@"backup-"] && ![name hasPrefix:@"pre-restore-"]) continue;
        NSString *path = [backupRoot stringByAppendingPathComponent:name];
        BOOL isDirectory = NO;
        if (![NSFileManager.defaultManager fileExistsAtPath:path isDirectory:&isDirectory] || !isDirectory ||
            ![ZLauncherGameDataUtils isPath:path insideDirectory:backupRoot]) continue;
        NSDictionary *attributes = [NSFileManager.defaultManager attributesOfItemAtPath:path error:nil];
        [backups addObject:@{@"name":name, @"path":path, @"modified":attributes[NSFileModificationDate] ?: NSDate.distantPast}];
    }
    [backups sortUsingComparator:^NSComparisonResult(NSDictionary *left, NSDictionary *right) {
        return [right[@"modified"] compare:left[@"modified"]];
    }];
    if (backups.count == 0) {
        [self showProfileOperationError:@"No valid backup snapshots were found for this installation."];
        return;
    }

    UIAlertController *picker = [UIAlertController alertControllerWithTitle:@"Installation backups"
        message:@"Choose a snapshot. The current isolated installation will be preserved as a pre-restore backup before replacement."
        preferredStyle:UIAlertControllerStyleActionSheet];
    NSDateFormatter *formatter = [NSDateFormatter new];
    formatter.dateStyle = NSDateFormatterMediumStyle;
    formatter.timeStyle = NSDateFormatterShortStyle;
    NSUInteger count = MIN((NSUInteger)10, backups.count);
    for (NSUInteger index = 0; index < count; index++) {
        NSDictionary *backup = backups[index];
        NSString *title = [NSString stringWithFormat:@"%@  •  %@",
            backup[@"name"], [formatter stringFromDate:backup[@"modified"]]];
        [picker addAction:[UIAlertAction actionWithTitle:title style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
            [self confirmRestoreProfileBackup:backup profileName:profileName backupRoot:backupRoot];
        }]];
    }
    [picker addAction:[UIAlertAction actionWithTitle:localize(@"Cancel", nil) style:UIAlertActionStyleCancel handler:nil]];
    UIView *source = self.view;
    picker.popoverPresentationController.sourceView = source;
    picker.popoverPresentationController.sourceRect = CGRectMake(CGRectGetMidX(source.bounds), CGRectGetMidY(source.bounds), 1, 1);
    [self presentViewController:picker animated:YES completion:nil];
}

- (void)confirmRestoreProfileBackup:(NSDictionary *)backup
                        profileName:(NSString *)profileName
                         backupRoot:(NSString *)backupRoot {
    UIAlertController *confirm = [UIAlertController alertControllerWithTitle:@"Restore installation?"
        message:@"This replaces the selected isolated game-data folder. The previous live folder will be kept as a separate pre-restore backup. Do not restore while Minecraft is running."
        preferredStyle:UIAlertControllerStyleAlert];
    [confirm addAction:[UIAlertAction actionWithTitle:localize(@"Cancel", nil) style:UIAlertActionStyleCancel handler:nil]];
    [confirm addAction:[UIAlertAction actionWithTitle:@"Restore snapshot" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action) {
        [self restoreProfileBackup:backup profileName:profileName backupRoot:backupRoot];
    }]];
    [self presentViewController:confirm animated:YES completion:nil];
}

- (void)restoreProfileBackup:(NSDictionary *)backup
                 profileName:(NSString *)profileName
                  backupRoot:(NSString *)backupRoot {
    NSDictionary *profile = PLProfiles.current.profiles[profileName];
    if (![profile isKindOfClass:NSDictionary.class]) return;
    NSError *pathError = nil;
    NSString *target = [ZLauncherGameDataUtils gameDataDirectoryForProfile:profile error:&pathError];
    NSString *instancesBase = [ZLauncherGameDataUtils instancesBaseDirectory];
    NSString *backupPath = [backup[@"path"] isKindOfClass:NSString.class] ? backup[@"path"] : nil;
    if (target.length == 0 || instancesBase.length == 0 ||
        ![self isUniqueIsolatedProfileNamed:profileName directory:target error:&pathError] ||
        backupPath.length == 0 || ![ZLauncherGameDataUtils isPath:backupPath insideDirectory:backupRoot]) {
        [self showProfileOperationError:pathError.localizedDescription ?: @"The selected installation or backup path failed validation."];
        return;
    }

    NSString *parent = target.stringByDeletingLastPathComponent;
    NSString *staging = [parent stringByAppendingPathComponent:[NSString stringWithFormat:@".zlauncher-restore-%@", NSUUID.UUID.UUIDString]];
    NSString *rollback = [backupRoot stringByAppendingPathComponent:[self uniqueProfileBackupNameWithPrefix:@"pre-restore"]];
    if (![ZLauncherGameDataUtils isPath:parent insideDirectory:instancesBase] ||
        ![ZLauncherGameDataUtils isPath:staging insideDirectory:parent] ||
        ![ZLauncherGameDataUtils isPath:rollback insideDirectory:backupRoot]) {
        [self showProfileOperationError:@"The restore staging path failed installation boundary checks."];
        return;
    }

    UIAlertController *progress = [UIAlertController alertControllerWithTitle:@"Restoring installation"
        message:@"Checking the backup and preparing a staged replacement. The current isolated folder will be kept if the restore cannot finish."
        preferredStyle:UIAlertControllerStyleAlert];
    [self presentViewController:progress animated:YES completion:nil];

    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        NSFileManager *manager = NSFileManager.defaultManager;
        NSError *workError = nil;
        BOOL success = [self validateProfileCopyTreeAtPath:backupPath error:&workError];
        BOOL targetExists = [manager fileExistsAtPath:target];
        BOOL targetIsDirectory = NO;
        if (targetExists && (![manager fileExistsAtPath:target isDirectory:&targetIsDirectory] || !targetIsDirectory)) {
            workError = [NSError errorWithDomain:@"ZLauncherProfileBackup" code:10
                userInfo:@{NSLocalizedDescriptionKey:@"The current installation path is not a regular folder."}];
            success = NO;
        }
        if (success && targetExists && ![self validateProfileCopyTreeAtPath:target error:&workError]) success = NO;
        if (success && ([manager fileExistsAtPath:staging] || [manager fileExistsAtPath:rollback])) {
            workError = [NSError errorWithDomain:@"ZLauncherProfileBackup" code:11
                userInfo:@{NSLocalizedDescriptionKey:@"A staging or rollback folder already exists. No data was changed."}];
            success = NO;
        }
        if (success && ![manager createDirectoryAtPath:parent withIntermediateDirectories:YES attributes:nil error:&workError]) success = NO;
        if (success && ![manager copyItemAtPath:backupPath toPath:staging error:&workError]) success = NO;
        if (success && ![self validateProfileCopyTreeAtPath:staging error:&workError]) success = NO;

        BOOL originalMoved = NO;
        if (success && targetExists) {
            if (![manager moveItemAtPath:target toPath:rollback error:&workError]) success = NO;
            else originalMoved = YES;
        }
        if (success && ![manager moveItemAtPath:staging toPath:target error:&workError]) {
            success = NO;
            if (originalMoved) {
                NSError *rollbackError = nil;
                if (![manager moveItemAtPath:rollback toPath:target error:&rollbackError]) {
                    NSString *detail = [NSString stringWithFormat:@"%@ The original installation data remains preserved as %@, but automatic rollback failed: %@",
                        workError.localizedDescription ?: @"Restore failed.", rollback.lastPathComponent, rollbackError.localizedDescription ?: @"Unknown error."];
                    workError = [NSError errorWithDomain:@"ZLauncherProfileBackup" code:12
                        userInfo:@{NSLocalizedDescriptionKey:detail}];
                }
            }
        }
        if (!success) [manager removeItemAtPath:staging error:nil];

        dispatch_async(dispatch_get_main_queue(), ^{
            [progress dismissViewControllerAnimated:YES completion:^{
                if (success) {
                    [self showProfileOperationError:[NSString stringWithFormat:@"%@ restored. The previous data remains in a pre-restore backup.", profileName]];
                } else {
                    [self showProfileOperationError:workError.localizedDescription ?: @"Unable to restore this installation backup."];
                }
                [self.tableView reloadData];
                [(LauncherNavigationController *)self.navigationController performSelector:@selector(reloadProfileList)];
            }];
        });
    });
}

- (void)promptToCreateIsolatedProfile {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"New isolated installation"
                                                                   message:@"This creates a fresh game-data folder for saves, mods, configs, resource packs, shaders, version metadata, libraries, and assets. Downloads are stored separately for this installation."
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
                                   @"server-resource-packs", @"options.txt", @"servers.dat", @"servers.dat_old", @"optionsof.txt",
                                   @"version-data", @".zlauncher"];

    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        NSFileManager *manager = NSFileManager.defaultManager;
        NSError *error = nil;
        BOOL success = [manager createDirectoryAtPath:stagingDirectory
                          withIntermediateDirectories:NO
                                           attributes:nil
                                                error:&error];

        // Copy mutable player data only. Version metadata, libraries, and assets are downloaded into this isolated profile when it is launched.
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
    if (indexPath.row >= self.displayedProfileNames.count) return;
    [self confirmRemoveProfileNamed:self.displayedProfileNames[indexPath.row]];
}

- (UITableViewCellEditingStyle)tableView:(UITableView *)tableView editingStyleForRowAtIndexPath:(NSIndexPath *)indexPath
{
    if (indexPath.section == kInstances || PLProfiles.current.profiles.count==1) {
        return UITableViewCellEditingStyleNone;
    }
    return UITableViewCellEditingStyleDelete;
}

@end
