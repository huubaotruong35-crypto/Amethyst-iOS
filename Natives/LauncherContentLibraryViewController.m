#import <CommonCrypto/CommonDigest.h>
#import "LauncherContentLibraryViewController.h"
#import "AFNetworking.h"
#import "LauncherModrinthProjectViewController.h"
#import "LauncherMenuViewController.h"
#import "LauncherNavigationController.h"
#import "LauncherPreferences.h"
#import "PLProfiles.h"
#import "ZLauncherGameDataUtils.h"
#import "ZLauncherBackgroundDownloadManager.h"
#import "UIKit+AFNetworking.h"
#import "utils.h"
#import "ZLauncherTheme.h"
#import "installer/ModpackInstallViewController.h"
#import "installer/modpack/ModrinthAPI.h"
#import "installer/modpack/CurseForgeAPI.h"

static NSString * const ZLModInstallPlanDefaultsKey = @"zlauncher.pending-mod-install";
static NSString * const ZLLegacyModrinthInstallPlanDefaultsKey = @"zlauncher.pending-modrinth-install";

static BOOL ZLauncherContentPathContainsSymlink(NSString *path, NSString *root) {
    if (path.length == 0 || root.length == 0) return YES;
    NSString *rootPath = root.stringByStandardizingPath;
    NSString *cursor = path.stringByStandardizingPath;
    while ([cursor isEqualToString:rootPath] ||
           [cursor hasPrefix:[rootPath stringByAppendingString:@"/"]]) {
        NSDictionary *attributes = [NSFileManager.defaultManager attributesOfItemAtPath:cursor error:nil];
        if ([attributes[NSFileType] isEqualToString:NSFileTypeSymbolicLink]) return YES;
        if ([cursor isEqualToString:rootPath]) return NO;
        NSString *parent = cursor.stringByDeletingLastPathComponent;
        if (parent.length == 0 || [parent isEqualToString:cursor]) break;
        cursor = parent;
    }
    return YES;
}

@interface ZLModCatalogCell : UITableViewCell
- (void)configureWithItem:(NSDictionary *)item provider:(NSString *)provider placeholderSymbol:(NSString *)placeholderSymbol;
@end

@implementation ZLModCatalogCell {
    UIView *_cardView;
    UIImageView *_imageView;
    UILabel *_titleLabel;
    UILabel *_summaryLabel;
    UILabel *_metaLabel;
}
- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier {
    self = [super initWithStyle:style reuseIdentifier:reuseIdentifier];
    if (!self) return nil;
    self.backgroundColor = UIColor.clearColor;
    self.contentView.backgroundColor = UIColor.clearColor;
    _cardView = [UIView new];
    _cardView.translatesAutoresizingMaskIntoConstraints = NO;
    _cardView.backgroundColor = ZLThemeSurfaceColor();
    _cardView.layer.cornerRadius = 18.0;
    _cardView.layer.cornerCurve = kCACornerCurveContinuous;
    _cardView.layer.borderWidth = 1.0;
    _cardView.layer.borderColor = ZLThemeOutlineColor().CGColor;
    [self.contentView addSubview:_cardView];
    _imageView = [UIImageView new];
    _imageView.translatesAutoresizingMaskIntoConstraints = NO;
    _imageView.contentMode = UIViewContentModeScaleAspectFill;
    _imageView.clipsToBounds = YES;
    _imageView.layer.cornerRadius = 13.0;
    _imageView.backgroundColor = ZLThemeSurfaceVariantColor();
    _titleLabel = [UILabel new];
    _titleLabel.translatesAutoresizingMaskIntoConstraints = NO;
    _titleLabel.font = [UIFont systemFontOfSize:16.0 weight:UIFontWeightBold];
    _titleLabel.textColor = ZLThemeTextColor();
    _titleLabel.numberOfLines = 2;
    _summaryLabel = [UILabel new];
    _summaryLabel.translatesAutoresizingMaskIntoConstraints = NO;
    _summaryLabel.font = [UIFont systemFontOfSize:13.0];
    _summaryLabel.textColor = ZLThemeSecondaryTextColor();
    _summaryLabel.numberOfLines = 2;
    _metaLabel = [UILabel new];
    _metaLabel.translatesAutoresizingMaskIntoConstraints = NO;
    _metaLabel.font = [UIFont systemFontOfSize:11.0 weight:UIFontWeightSemibold];
    _metaLabel.textColor = ZLThemeAccentColor();
    _metaLabel.numberOfLines = 1;
    _metaLabel.adjustsFontSizeToFitWidth = YES;
    _metaLabel.minimumScaleFactor = 0.8;
    UIStackView *textStack = [[UIStackView alloc] initWithArrangedSubviews:@[_titleLabel, _summaryLabel, _metaLabel]];
    textStack.translatesAutoresizingMaskIntoConstraints = NO;
    textStack.axis = UILayoutConstraintAxisVertical;
    textStack.spacing = 4.0;
    [_cardView addSubview:_imageView];
    [_cardView addSubview:textStack];
    [NSLayoutConstraint activateConstraints:@[
        [_cardView.topAnchor constraintEqualToAnchor:self.contentView.topAnchor constant:5.0],
        [_cardView.leadingAnchor constraintEqualToAnchor:self.contentView.leadingAnchor constant:10.0],
        [_cardView.trailingAnchor constraintEqualToAnchor:self.contentView.trailingAnchor constant:-10.0],
        [_cardView.bottomAnchor constraintEqualToAnchor:self.contentView.bottomAnchor constant:-5.0],
        [_imageView.leadingAnchor constraintEqualToAnchor:_cardView.leadingAnchor constant:12.0],
        [_imageView.centerYAnchor constraintEqualToAnchor:_cardView.centerYAnchor],
        [_imageView.widthAnchor constraintEqualToConstant:58.0],
        [_imageView.heightAnchor constraintEqualToConstant:58.0],
        [textStack.leadingAnchor constraintEqualToAnchor:_imageView.trailingAnchor constant:12.0],
        [textStack.trailingAnchor constraintEqualToAnchor:_cardView.trailingAnchor constant:-14.0],
        [textStack.topAnchor constraintGreaterThanOrEqualToAnchor:_cardView.topAnchor constant:11.0],
        [textStack.bottomAnchor constraintLessThanOrEqualToAnchor:_cardView.bottomAnchor constant:-11.0],
        [textStack.centerYAnchor constraintEqualToAnchor:_cardView.centerYAnchor]
    ]];
    return self;
}
- (void)prepareForReuse { [super prepareForReuse]; _imageView.image = [UIImage systemImageNamed:@"shippingbox.fill"]; }
- (void)configureWithItem:(NSDictionary *)item provider:(NSString *)provider placeholderSymbol:(NSString *)placeholderSymbol {
    _titleLabel.text = [item[@"title"] isKindOfClass:NSString.class] ? item[@"title"] : @"Untitled project";
    _summaryLabel.text = [item[@"description"] isKindOfClass:NSString.class] ? item[@"description"] : @"No description provided.";
    NSString *author = [item[@"author"] isKindOfClass:NSString.class] ? item[@"author"] : @"Creator not listed";
    NSNumber *downloads = [item[@"downloads"] isKindOfClass:NSNumber.class] ? item[@"downloads"] : @0;
    NSString *downloadText = [NSNumberFormatter localizedStringFromNumber:downloads numberStyle:NSNumberFormatterDecimalStyle];
    _metaLabel.text = [NSString stringWithFormat:@"%@ · %@ downloads · %@", provider.uppercaseString, downloadText, author];
    UIImage *placeholder = [UIImage systemImageNamed:placeholderSymbol] ?: [UIImage systemImageNamed:@"shippingbox.fill"];
    _imageView.image = placeholder;
    NSString *imageString = [item[@"imageUrl"] isKindOfClass:NSString.class] ? item[@"imageUrl"] : @"";
    NSURL *imageURL = [NSURL URLWithString:imageString];
    if ([imageURL.scheme.lowercaseString isEqualToString:@"https"] && imageURL.host.length > 0) [_imageView setImageWithURL:imageURL placeholderImage:placeholder];
}
@end

@interface ZLModCategoryPickerViewController : UITableViewController <UISearchResultsUpdating>
- (instancetype)initWithCategories:(NSArray<NSDictionary *> *)categories
                     selectedValue:(NSString *)selectedValue
                           onSelect:(void (^)(NSDictionary *category))onSelect;
@end

@implementation ZLModCategoryPickerViewController {
    NSArray<NSDictionary *> *_allCategories;
    NSArray<NSDictionary *> *_filteredCategories;
    NSString *_selectedValue;
    UISearchController *_categorySearchController;
    void (^_onSelect)(NSDictionary *category);
}
- (instancetype)initWithCategories:(NSArray<NSDictionary *> *)categories
                     selectedValue:(NSString *)selectedValue
                           onSelect:(void (^)(NSDictionary *category))onSelect {
    self = [super initWithStyle:UITableViewStyleInsetGrouped];
    if (!self) return nil;
    _allCategories = [categories copy] ?: @[];
    _filteredCategories = _allCategories;
    _selectedValue = [selectedValue copy] ?: @"";
    _onSelect = [onSelect copy];
    return self;
}
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Browse categories";
    ZLApplyThemeToViewController(self);
    self.view.backgroundColor = ZLThemeBackgroundColor();
    self.tableView.backgroundColor = ZLThemeBackgroundColor();
    self.tableView.rowHeight = 52.0;
    self.tableView.keyboardDismissMode = UIScrollViewKeyboardDismissModeOnDrag;
    self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemCancel
        target:self action:@selector(cancelSelection)];
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Any"
        style:UIBarButtonItemStylePlain target:self action:@selector(clearSelection)];
    _categorySearchController = [[UISearchController alloc] initWithSearchResultsController:nil];
    _categorySearchController.searchResultsUpdater = self;
    _categorySearchController.obscuresBackgroundDuringPresentation = NO;
    _categorySearchController.searchBar.placeholder = @"Search categories";
    self.navigationItem.searchController = _categorySearchController;
    self.definesPresentationContext = YES;
}
- (void)updateSearchResultsForSearchController:(UISearchController *)searchController {
    NSString *query = searchController.searchBar.text.lowercaseString ?: @"";
    if (query.length == 0) _filteredCategories = _allCategories;
    else {
        NSMutableArray *matches = [NSMutableArray new];
        for (NSDictionary *category in _allCategories) {
            NSString *name = [category[@"name"] isKindOfClass:NSString.class] ? category[@"name"] : @"";
            if ([name.lowercaseString containsString:query]) [matches addObject:category];
        }
        _filteredCategories = matches;
    }
    [self.tableView reloadData];
}
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return _filteredCategories.count;
}
- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    static NSString *identifier = @"ZLModCategoryOption";
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:identifier];
    if (cell == nil) cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:identifier];
    NSDictionary *category = _filteredCategories[indexPath.row];
    NSString *name = [category[@"name"] isKindOfClass:NSString.class] ? category[@"name"] : @"Category";
    NSString *value = [category[@"value"] isKindOfClass:NSString.class] ? category[@"value"] : @"";
    cell.textLabel.text = name;
    cell.textLabel.textColor = ZLThemeTextColor();
    cell.backgroundColor = ZLThemeSurfaceColor();
    cell.accessoryType = [value isEqualToString:_selectedValue] ? UITableViewCellAccessoryCheckmark : UITableViewCellAccessoryNone;
    cell.tintColor = ZLThemePrimaryColor();
    return cell;
}
- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (_onSelect) _onSelect(_filteredCategories[indexPath.row]);
    [self dismissViewControllerAnimated:YES completion:nil];
}
- (void)clearSelection {
    if (_onSelect) _onSelect(nil);
    [self dismissViewControllerAnimated:YES completion:nil];
}
- (void)cancelSelection {
    [self dismissViewControllerAnimated:YES completion:nil];
}
@end

@interface LauncherContentLibraryViewController ()
@property(nonatomic, strong) UISearchController *searchController;
@property(nonatomic, strong) UISegmentedControl *typeSelector;
@property(nonatomic, strong) UISegmentedControl *providerSelector;
@property(nonatomic, strong) UIButton *gameVersionFilterButton;
@property(nonatomic, strong) UIButton *loaderFilterButton;
@property(nonatomic, strong) UIButton *sortButton;
@property(nonatomic, strong) UIButton *categoryFilterButton;
@property(nonatomic, strong) UIButton *fpsPackButton;
@property(nonatomic, copy) NSString *categoryFilterValue;
@property(nonatomic, copy) NSString *categoryFilterName;
@property(nonatomic, strong) NSMutableDictionary<NSString *, NSArray<NSDictionary *> *> *categoryCache;
@property(nonatomic, copy) NSString *sortMode;
@property(nonatomic, copy) NSString *gameVersionFilter;
@property(nonatomic, copy) NSString *loaderFilter;
@property(nonatomic, strong) ModrinthAPI *modrinth;
@property(nonatomic, strong) CurseForgeAPI *curseforge;
@property(nonatomic) BOOL showingCurseForge;
@property(nonatomic, strong) NSMutableArray<NSMutableDictionary *> *results;
@property(nonatomic, strong) NSURLSessionDownloadTask *activeDownloadTask;
@property(nonatomic, copy) NSString *activeDownloadIdentifier;
@property(nonatomic, copy) NSString *pendingInstallIdentifier;
@property(nonatomic, strong) UIAlertController *downloadAlert;
@property(nonatomic, strong) UIBarButtonItem *accountButtonItem;
@property(nonatomic, strong) UIBarButtonItem *apiKeyButtonItem;
@property(nonatomic, strong) UIBarButtonItem *installedContentButtonItem;
@property(nonatomic, strong) UIBarButtonItem *favoritesButtonItem;
@property(nonatomic, strong) UIView *catalogHeader;
@property(nonatomic, strong) NSMutableArray<NSMutableDictionary *> *favoriteProjects;
@property(nonatomic) BOOL showingFavorites;
@property(nonatomic) NSTimeInterval lastFavoriteRefreshTime;
@property(nonatomic, strong) NSMutableArray<NSDictionary *> *installedEntries;
@property(nonatomic) BOOL showingInstalledContent;
@property(nonatomic) NSUInteger searchGeneration;
@property(nonatomic) BOOL isLoading;
@property(nonatomic) BOOL isQuickPreparing;
@property(nonatomic) BOOL cancelledByUser;
@property(nonatomic, copy) NSString *projectType;
@property(nonatomic, copy) NSArray<NSDictionary *> *pendingInstallPlan;
@property(nonatomic, copy) NSString *pendingInstallDirectory;
@property(nonatomic) NSUInteger pendingInstallPlanIndex;
@property(nonatomic) BOOL installingDependencyPlan;
@property(nonatomic) BOOL isResolvingDependencyPlan;
- (NSMutableArray<NSMutableDictionary *> *)loadFavoriteProjects;
- (void)saveFavoriteProjects;
- (void)updateCatalogHeaderForCurrentMode;
- (void)openCategoryFilter:(id)sender;
- (void)showCategoryOptions:(NSArray<NSDictionary *> *)categories;
- (void)reloadFavoriteProjects;
- (void)refreshFavoriteProjectMetadataIfNeeded;
- (void)toggleFavoriteFromCell:(UIButton *)sender;
- (void)quickDownloadFromCell:(UIButton *)sender;
- (void)installIOSFPSPack:(id)sender;
- (BOOL)hasValidModrinthDigest:(NSDictionary *)file;
- (void)openSortOptions:(id)sender;
- (BOOL)isModrinthVersion:(NSDictionary *)candidate compatibleWithGameVersions:(NSArray<NSString *> *)gameVersions loaders:(NSArray<NSString *> *)loaders;
- (NSDictionary *)primaryFileForModrinthVersion:(NSDictionary *)version;
- (BOOL)appendModrinthVersionToInstallPlan:(NSDictionary *)version title:(NSString *)title gameVersions:(NSArray<NSString *> *)gameVersions loaders:(NSArray<NSString *> *)loaders targetDirectory:(NSString *)targetDirectory visited:(NSMutableSet<NSString *> *)visited plan:(NSMutableArray<NSDictionary *> *)plan errorMessage:(NSString **)errorMessage;
- (void)downloadNextInstallPlanItem;
- (BOOL)persistPendingInstallPlan;
- (void)clearPendingInstallPlan;
- (void)restorePendingInstallPlanIfNeeded;
- (BOOL)appendCurseForgeFileToInstallPlan:(NSDictionary *)file modID:(NSNumber *)modID preferredFileID:(NSNumber *)preferredFileID title:(NSString *)title gameVersion:(NSString *)gameVersion loader:(NSString *)loader resolver:(CurseForgeAPI *)resolver targetDirectory:(NSString *)targetDirectory visited:(NSMutableSet<NSString *> *)visited plan:(NSMutableArray<NSDictionary *> *)plan errorMessage:(NSString **)errorMessage;
- (BOOL)persistPendingSingleDownloadState:(NSDictionary *)state;
- (void)clearPendingSingleDownloadState;
- (void)restorePendingSingleDownloadIfNeeded;
- (void)startSingleContentDownload:(NSDictionary *)file project:(NSDictionary *)project targetPath:(NSString *)targetPath gameDirectory:(NSString *)gameDirectory identifier:(NSString *)identifier resuming:(BOOL)resuming;
- (void)updateInstalledContentEntryFromPath:(NSString *)sourcePath toPath:(NSString *)destinationPath disabled:(BOOL)disabled;
- (void)removeInstalledContentEntryAtPath:(NSString *)path;
@end

@implementation LauncherContentLibraryViewController

- (instancetype)init {
    self = [super initWithStyle:UITableViewStyleInsetGrouped];
    if (self) self.title = localize(@"zlauncher.menu.library", nil);
    return self;
}

- (NSString *)imageName {
    return @"square.grid.2x2";
}

- (void)viewDidLoad {
    [super viewDidLoad];

    ZLApplyThemeToViewController(self);
    self.view.backgroundColor = ZLThemeBackgroundColor();
    self.tableView.separatorColor = ZLThemeOutlineColor();
    self.tableView.rowHeight = UITableViewAutomaticDimension;
    self.tableView.estimatedRowHeight = 88.0;
    self.tableView.keyboardDismissMode = UIScrollViewKeyboardDismissModeInteractive;

    UINavigationController *masterNavigation = self.splitViewController.viewControllers.firstObject;
    LauncherMenuViewController *menu = (LauncherMenuViewController *)masterNavigation.viewControllers.firstObject;
    self.navigationItem.leftBarButtonItem = self.splitViewController.displayModeButtonItem;
    self.accountButtonItem = [menu drawAccountButton];
    self.installedContentButtonItem = [[UIBarButtonItem alloc] initWithImage:[UIImage systemImageNamed:@"archivebox"]
                                                                        style:UIBarButtonItemStylePlain
                                                                       target:self
                                                                       action:@selector(toggleInstalledContent:)];
    self.installedContentButtonItem.accessibilityLabel = @"Installed content";
    self.apiKeyButtonItem = [[UIBarButtonItem alloc] initWithImage:[UIImage systemImageNamed:@"key.fill"]
                                                             style:UIBarButtonItemStylePlain
                                                            target:self
                                                            action:@selector(promptForCurseForgeAPIKey)];
    self.apiKeyButtonItem.accessibilityLabel = @"Manage CurseForge API key";
    self.favoritesButtonItem = [[UIBarButtonItem alloc] initWithImage:[UIImage systemImageNamed:@"star"]
                                                                style:UIBarButtonItemStylePlain
                                                               target:self
                                                               action:@selector(toggleFavorites:)];
    self.favoritesButtonItem.accessibilityLabel = @"Favorite projects";
    self.navigationItem.rightBarButtonItems = @[self.accountButtonItem, self.apiKeyButtonItem, self.favoritesButtonItem, self.installedContentButtonItem];
    self.navigationItem.leftItemsSupplementBackButton = YES;

    self.modrinth = [ModrinthAPI new];
    self.curseforge = [CurseForgeAPI new];
    self.results = [NSMutableArray new];
    self.installedEntries = [NSMutableArray new];
    self.favoriteProjects = [self loadFavoriteProjects];
    self.projectType = @"mod";

    self.searchController = [[UISearchController alloc] initWithSearchResultsController:nil];
    self.searchController.searchResultsUpdater = self;
    self.searchController.searchBar.tintColor = ZLThemePrimaryColor();
    self.searchController.obscuresBackgroundDuringPresentation = NO;
    self.searchController.hidesNavigationBarDuringPresentation = NO;
    self.searchController.searchBar.placeholder = @"Search mods on Modrinth";
    self.navigationItem.searchController = self.searchController;
    self.definesPresentationContext = YES;

    self.gameVersionFilter = @"";
    self.loaderFilter = @"";
    self.categoryFilterValue = @"";
    self.categoryFilterName = @"Any";
    self.categoryCache = [NSMutableDictionary new];
    self.sortMode = @"relevance";

    self.providerSelector = [[UISegmentedControl alloc] initWithItems:@[@"Modrinth", @"CurseForge"]];
    self.providerSelector.selectedSegmentIndex = 0;
    self.providerSelector.selectedSegmentTintColor = ZLThemePrimaryContainerColor();
    [self.providerSelector setTitleTextAttributes:@{NSForegroundColorAttributeName: ZLThemeSecondaryTextColor(),
                                                    NSFontAttributeName: [UIFont systemFontOfSize:13.0 weight:UIFontWeightSemibold]}
                                          forState:UIControlStateNormal];
    [self.providerSelector setTitleTextAttributes:@{NSForegroundColorAttributeName: ZLThemePrimaryColor(),
                                                    NSFontAttributeName: [UIFont systemFontOfSize:13.0 weight:UIFontWeightBold]}
                                          forState:UIControlStateSelected];
    [self.providerSelector addTarget:self action:@selector(changeCatalogProvider:) forControlEvents:UIControlEventValueChanged];

    self.typeSelector = [[UISegmentedControl alloc] initWithItems:@[@"Mods", @"Modpacks", @"Resource packs", @"Shaders"]];
    self.typeSelector.selectedSegmentIndex = 0;
    self.typeSelector.selectedSegmentTintColor = ZLThemePrimaryContainerColor();
    [self.typeSelector setTitleTextAttributes:@{NSForegroundColorAttributeName: ZLThemeSecondaryTextColor(),
                                                NSFontAttributeName: [UIFont systemFontOfSize:13.0 weight:UIFontWeightSemibold]}
                                      forState:UIControlStateNormal];
    [self.typeSelector setTitleTextAttributes:@{NSForegroundColorAttributeName: ZLThemePrimaryColor(),
                                                NSFontAttributeName: [UIFont systemFontOfSize:13.0 weight:UIFontWeightBold]}
                                      forState:UIControlStateSelected];
    [self.typeSelector addTarget:self action:@selector(changeContentType:) forControlEvents:UIControlEventValueChanged];

    UIView *header = [[UIView alloc] initWithFrame:CGRectMake(0, 0, self.view.bounds.size.width, 184.0)];
    header.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    self.catalogHeader = header;
    self.providerSelector.translatesAutoresizingMaskIntoConstraints = NO;
    self.typeSelector.translatesAutoresizingMaskIntoConstraints = NO;
    [header addSubview:self.providerSelector];
    [header addSubview:self.typeSelector];

    self.gameVersionFilterButton = [UIButton buttonWithType:UIButtonTypeSystem];
    self.loaderFilterButton = [UIButton buttonWithType:UIButtonTypeSystem];
    self.sortButton = [UIButton buttonWithType:UIButtonTypeSystem];
    self.categoryFilterButton = [UIButton buttonWithType:UIButtonTypeSystem];
    self.fpsPackButton = [UIButton buttonWithType:UIButtonTypeSystem];
    self.fpsPackButton.translatesAutoresizingMaskIntoConstraints = NO;
    self.fpsPackButton.backgroundColor = ZLThemePrimaryContainerColor();
    self.fpsPackButton.layer.cornerRadius = 16.0;
    self.fpsPackButton.layer.cornerCurve = kCACornerCurveContinuous;
    self.fpsPackButton.layer.borderWidth = 1.0;
    self.fpsPackButton.layer.borderColor = ZLThemeOutlineColor().CGColor;
    self.fpsPackButton.titleLabel.font = [UIFont systemFontOfSize:13.5 weight:UIFontWeightBold];
    self.fpsPackButton.contentEdgeInsets = UIEdgeInsetsMake(8.0, 12.0, 8.0, 12.0);
    self.fpsPackButton.contentHorizontalAlignment = UIControlContentHorizontalAlignmentCenter;
    [self.fpsPackButton setTitle:@"1-Click FPS Pack" forState:UIControlStateNormal];
    [self.fpsPackButton setTitleColor:ZLThemePrimaryColor() forState:UIControlStateNormal];
    [self.fpsPackButton setImage:[UIImage systemImageNamed:@"speedometer"] forState:UIControlStateNormal];
    self.fpsPackButton.tintColor = ZLThemePrimaryColor();
    self.fpsPackButton.accessibilityLabel = @"Install the compatible Fabric or Quilt FPS optimization pack";
    [self.fpsPackButton addTarget:self action:@selector(installIOSFPSPack:) forControlEvents:UIControlEventTouchUpInside];
    [header addSubview:self.fpsPackButton];
    for (UIButton *filterButton in @[self.gameVersionFilterButton, self.loaderFilterButton, self.sortButton, self.categoryFilterButton]) {
        filterButton.translatesAutoresizingMaskIntoConstraints = NO;
        filterButton.backgroundColor = ZLThemeSurfaceColor();
        filterButton.layer.cornerRadius = 15.0;
        filterButton.layer.cornerCurve = kCACornerCurveContinuous;
        filterButton.layer.borderWidth = 1.0;
        filterButton.layer.borderColor = ZLThemeOutlineColor().CGColor;
        filterButton.titleLabel.font = [UIFont systemFontOfSize:13.0 weight:UIFontWeightSemibold];
        filterButton.contentEdgeInsets = UIEdgeInsetsMake(9.0, 8.0, 9.0, 8.0);
        [filterButton setTitleColor:ZLThemeTextColor() forState:UIControlStateNormal];
        filterButton.contentHorizontalAlignment = UIControlContentHorizontalAlignmentCenter;
        [header addSubview:filterButton];
    }
    [self.gameVersionFilterButton addTarget:self action:@selector(openGameVersionFilter:) forControlEvents:UIControlEventTouchUpInside];
    [self.loaderFilterButton addTarget:self action:@selector(openLoaderFilter:) forControlEvents:UIControlEventTouchUpInside];
    [self.sortButton addTarget:self action:@selector(openSortOptions:) forControlEvents:UIControlEventTouchUpInside];
    [self.categoryFilterButton addTarget:self action:@selector(openCategoryFilter:) forControlEvents:UIControlEventTouchUpInside];
    [NSLayoutConstraint activateConstraints:@[
        [self.providerSelector.leadingAnchor constraintEqualToAnchor:header.leadingAnchor constant:12.0],
        [self.providerSelector.trailingAnchor constraintEqualToAnchor:header.trailingAnchor constant:-12.0],
        [self.providerSelector.topAnchor constraintEqualToAnchor:header.topAnchor constant:6.0],
        [self.providerSelector.heightAnchor constraintEqualToConstant:30.0],
        [self.typeSelector.leadingAnchor constraintEqualToAnchor:header.leadingAnchor constant:12.0],
        [self.typeSelector.trailingAnchor constraintEqualToAnchor:header.trailingAnchor constant:-12.0],
        [self.typeSelector.topAnchor constraintEqualToAnchor:self.providerSelector.bottomAnchor constant:6.0],
        [self.typeSelector.heightAnchor constraintEqualToConstant:32.0],
        [self.gameVersionFilterButton.leadingAnchor constraintEqualToAnchor:header.leadingAnchor constant:12.0],
        [self.gameVersionFilterButton.trailingAnchor constraintEqualToAnchor:header.centerXAnchor constant:-5.0],
        [self.gameVersionFilterButton.topAnchor constraintEqualToAnchor:self.typeSelector.bottomAnchor constant:6.0],
        [self.loaderFilterButton.leadingAnchor constraintEqualToAnchor:header.centerXAnchor constant:5.0],
        [self.loaderFilterButton.trailingAnchor constraintEqualToAnchor:header.trailingAnchor constant:-12.0],
        [self.loaderFilterButton.topAnchor constraintEqualToAnchor:self.typeSelector.bottomAnchor constant:6.0],
        [self.gameVersionFilterButton.heightAnchor constraintEqualToConstant:40.0],
        [self.loaderFilterButton.heightAnchor constraintEqualToConstant:40.0],
        [self.sortButton.leadingAnchor constraintEqualToAnchor:header.leadingAnchor constant:12.0],
        [self.sortButton.trailingAnchor constraintEqualToAnchor:header.trailingAnchor constant:-12.0],
        [self.sortButton.topAnchor constraintEqualToAnchor:self.gameVersionFilterButton.bottomAnchor constant:6.0],
        [self.sortButton.heightAnchor constraintEqualToConstant:34.0],
        [self.categoryFilterButton.leadingAnchor constraintEqualToAnchor:header.leadingAnchor constant:12.0],
        [self.categoryFilterButton.trailingAnchor constraintEqualToAnchor:header.trailingAnchor constant:-12.0],
        [self.categoryFilterButton.topAnchor constraintEqualToAnchor:self.sortButton.bottomAnchor constant:6.0],
        [self.categoryFilterButton.heightAnchor constraintEqualToConstant:34.0],
        [self.fpsPackButton.leadingAnchor constraintEqualToAnchor:header.leadingAnchor constant:12.0],
        [self.fpsPackButton.trailingAnchor constraintEqualToAnchor:header.trailingAnchor constant:-12.0],
        [self.fpsPackButton.topAnchor constraintEqualToAnchor:self.categoryFilterButton.bottomAnchor constant:6.0],
        [self.fpsPackButton.heightAnchor constraintEqualToConstant:38.0]
    ]];
    CGRect catalogHeaderFrame = header.frame;
    catalogHeaderFrame.size.height = 270.0;
    header.frame = catalogHeaderFrame;
    [self updateFilterButtonTitles];
    [self updateSortButtonTitle];
    self.tableView.tableHeaderView = header;
    [self updateCatalogHeaderForCurrentMode];

    [self updateEmptyState];
    [self loadSearchResultsWithPreviousPage:NO];
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    [self restorePendingInstallPlanIfNeeded];
    if (!self.installingDependencyPlan) [self restorePendingSingleDownloadIfNeeded];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    UINavigationController *masterNavigation = self.splitViewController.viewControllers.firstObject;
    LauncherMenuViewController *menu = (LauncherMenuViewController *)masterNavigation.viewControllers.firstObject;
    self.accountButtonItem = [menu drawAccountButton];
    self.navigationItem.rightBarButtonItems = @[self.accountButtonItem, self.apiKeyButtonItem, self.favoritesButtonItem, self.installedContentButtonItem];
}

- (void)changeCatalogProvider:(UISegmentedControl *)sender {
    self.showingCurseForge = sender.selectedSegmentIndex == 1;
    if (self.showingCurseForge) {
        self.typeSelector.selectedSegmentIndex = 0;
        self.projectType = @"mod";
        NSSet *curseForgeLoaders = [NSSet setWithArray:@[@"", @"fabric", @"forge", @"neoforge", @"quilt"]];
        if (self.gameVersionFilter.length == 0 || ![curseForgeLoaders containsObject:self.loaderFilter ?: @""]) {
            self.loaderFilter = @"";
        }
        [self updateFilterButtonTitles];
    }
    self.showingFavorites = NO;
    self.showingInstalledContent = NO;
    self.favoritesButtonItem.enabled = YES;
    self.favoritesButtonItem.tintColor = nil;
    self.categoryFilterValue = @"";
    self.categoryFilterName = @"Any";
    self.sortMode = @"relevance";
    [self updateFilterButtonTitles];
    [self updateSortButtonTitle];
    [self updateCatalogHeaderForCurrentMode];
    self.searchGeneration += 1;
    [self.results removeAllObjects];

    self.searchController.searchBar.placeholder = self.showingCurseForge
        ? @"Search Minecraft mods on CurseForge" : @"Search mods on Modrinth";
    if (self.showingCurseForge && ![CurseForgeAPI hasAPIKey]) {
        [self promptForCurseForgeAPIKey];
        [self updateEmptyState];
        return;
    }
    [self loadSearchResultsWithPreviousPage:NO];
}

- (void)promptForCurseForgeAPIKey {
    BOOL hadSavedKey = [CurseForgeAPI hasAPIKey];
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:(hadSavedKey ? @"Manage CurseForge API key" : @"Connect CurseForge")
        message:@"CurseForge requires an approved API key. Z Launcher stores the key in the iOS Keychain and sends it only to api.curseforge.com. Use a key you are authorized to use."
        preferredStyle:UIAlertControllerStyleAlert];
    [alert addTextFieldWithConfigurationHandler:^(UITextField *field) {
        field.placeholder = @"CurseForge API key";
        field.secureTextEntry = YES;
        field.autocorrectionType = UITextAutocorrectionTypeNo;
        field.autocapitalizationType = UITextAutocapitalizationTypeNone;
        field.clearButtonMode = UITextFieldViewModeWhileEditing;
    }];
    [alert addAction:[UIAlertAction actionWithTitle:@"Not now" style:UIAlertActionStyleCancel handler:^(UIAlertAction *action) {
        if (!hadSavedKey) {
            self.providerSelector.selectedSegmentIndex = 0;
            self.showingCurseForge = NO;
            self.favoritesButtonItem.enabled = YES;
            [self updateCatalogHeaderForCurrentMode];
            self.searchController.searchBar.placeholder = @"Search mods on Modrinth";
            [self loadSearchResultsWithPreviousPage:NO];
        }
    }]];
    if (hadSavedKey) {
        [alert addAction:[UIAlertAction actionWithTitle:@"Remove saved key" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action) {
            [CurseForgeAPI removeAPIKey];
            self.providerSelector.selectedSegmentIndex = 0;
            self.showingCurseForge = NO;
            self.favoritesButtonItem.enabled = YES;
            [self updateCatalogHeaderForCurrentMode];
            self.searchController.searchBar.placeholder = @"Search mods on Modrinth";
            [self loadSearchResultsWithPreviousPage:NO];
        }]];
    }
    [alert addAction:[UIAlertAction actionWithTitle:@"Save securely" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        NSError *error = nil;
        if (![CurseForgeAPI saveAPIKey:alert.textFields.firstObject.text ?: @"" error:&error]) {
            [self showError:error.localizedDescription ?: @"The API key could not be saved."];
            return;
        }
        if (self.showingCurseForge) [self loadSearchResultsWithPreviousPage:NO];
        else [self showMessage:@"CurseForge key saved" message:@"The API key is stored in the iOS Keychain. Choose CurseForge in the catalog source selector to browse mods."];
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)changeContentType:(UISegmentedControl *)sender {
    if (self.showingCurseForge && sender.selectedSegmentIndex != 0) {
        sender.selectedSegmentIndex = 0;
        self.projectType = @"mod";
        [self showError:@"CurseForge browsing currently supports Minecraft mods. Modpacks, resource packs and shaders remain on Modrinth until their separate install paths are implemented."];
        return;
    }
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
    self.loaderFilter = @"";
    self.categoryFilterValue = @"";
    self.categoryFilterName = @"Any";
    [self updateFilterButtonTitles];

    self.searchController.searchBar.placeholder = self.showingInstalledContent
        ? [NSString stringWithFormat:@"Search installed %@", self.targetFolderName]
        : [NSString stringWithFormat:@"Search %@ on %@",
        sender.selectedSegmentIndex == 2 ? @"resource packs" :
        sender.selectedSegmentIndex == 3 ? @"shaders" : @"mods",
        self.showingCurseForge ? @"CurseForge" : @"Modrinth"];

    self.gameVersionFilterButton.hidden = self.showingInstalledContent;
    self.loaderFilterButton.hidden = self.showingInstalledContent;
    if (self.showingInstalledContent) {
        self.navigationItem.prompt = [NSString stringWithFormat:@"Installed %@", self.targetFolderName];
        [self reloadInstalledContent];
        return;
    }
    [self loadSearchResultsWithPreviousPage:NO];
}

- (void)updateFilterButtonTitles {
    NSString *versionTitle = self.gameVersionFilter.length > 0
        ? [NSString stringWithFormat:@"Version: %@", self.gameVersionFilter]
        : @"Version: Any";
    NSString *loaderTitle = self.loaderFilter.length > 0
        ? [NSString stringWithFormat:@"Loader: %@", self.loaderFilter.capitalizedString]
        : @"Loader: Any";
    NSString *categoryTitle = self.categoryFilterName.length > 0 && ![self.categoryFilterName isEqualToString:@"Any"]
        ? [NSString stringWithFormat:@"Category: %@", self.categoryFilterName] : @"Category: Any";
    [self.gameVersionFilterButton setTitle:versionTitle forState:UIControlStateNormal];
    [self.loaderFilterButton setTitle:loaderTitle forState:UIControlStateNormal];
    [self.categoryFilterButton setTitle:categoryTitle forState:UIControlStateNormal];
}

- (void)updateSortButtonTitle {
    NSDictionary *titles = @{
        @"relevance": @"Relevance",
        @"downloads": @"Most downloads",
        @"follows": @"Most follows",
        @"newest": @"Newest",
        @"updated": @"Recently updated",
        @"rating": @"Highest rated",
        @"name": @"Name"
    };
    NSString *title = titles[self.sortMode] ?: @"Relevance";
    [self.sortButton setTitle:[NSString stringWithFormat:@"Sort: %@", title] forState:UIControlStateNormal];
}

- (void)openSortOptions:(id)sender {
    NSArray<NSDictionary *> *options = self.showingCurseForge ? @[
        @{@"title": @"Popularity", @"value": @"relevance"},
        @{@"title": @"Most downloads", @"value": @"downloads"},
        @{@"title": @"Recently updated", @"value": @"updated"},
        @{@"title": @"Newest releases", @"value": @"newest"},
        @{@"title": @"Highest rated", @"value": @"rating"}
    ] : @[
        @{@"title": @"Relevance", @"value": @"relevance"},
        @{@"title": @"Most downloads", @"value": @"downloads"},
        @{@"title": @"Most follows", @"value": @"follows"},
        @{@"title": @"Newest", @"value": @"newest"},
        @{@"title": @"Recently updated", @"value": @"updated"}
    ];
    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:@"Sort projects"
        message:[NSString stringWithFormat:@"Choose how %@ results should be ordered.", self.showingCurseForge ? @"CurseForge" : @"Modrinth"]
        preferredStyle:UIAlertControllerStyleActionSheet];
    for (NSDictionary *option in options) {
        NSString *value = option[@"value"];
        NSString *title = [value isEqualToString:self.sortMode]
            ? [NSString stringWithFormat:@"✓ %@", option[@"title"]] : option[@"title"];
        [sheet addAction:[UIAlertAction actionWithTitle:title style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
            self.sortMode = value;
            [self updateSortButtonTitle];
            if (!self.showingInstalledContent && !self.showingFavorites) {
                [self loadSearchResultsWithPreviousPage:NO];
            }
        }]];
    }
    [sheet addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    sheet.popoverPresentationController.sourceView = self.sortButton;
    sheet.popoverPresentationController.sourceRect = self.sortButton.bounds;
    [self presentViewController:sheet animated:YES completion:nil];
}

- (void)openCategoryFilter:(id)sender {
    if (self.showingInstalledContent || self.showingFavorites) return;
    BOOL curseForge = self.showingCurseForge;
    NSString *projectType = self.projectType ?: @"mod";
    NSString *cacheKey = [NSString stringWithFormat:@"%@:%@", curseForge ? @"curseforge" : @"modrinth", projectType];
    NSArray<NSDictionary *> *cached = self.categoryCache[cacheKey];
    if (cached.count > 0) { [self showCategoryOptions:cached]; return; }
    self.navigationItem.prompt = [NSString stringWithFormat:@"Loading %@ categories…", curseForge ? @"CurseForge" : @"Modrinth"];
    self.categoryFilterButton.enabled = NO;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSArray<NSDictionary *> *loaded = nil;
        NSError *loadError = nil;
        if (curseForge) {
            CurseForgeAPI *api = [CurseForgeAPI new];
            loaded = [api loadCategories];
            loadError = api.lastError;
        } else {
            ModrinthAPI *api = [ModrinthAPI new];
            loaded = [api loadCategoriesForProjectType:projectType];
            loadError = api.lastError;
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            self.categoryFilterButton.enabled = YES;
            if (self.viewIfLoaded.window == nil) return;
            self.navigationItem.prompt = nil;
            if (self.showingCurseForge != curseForge || ![self.projectType isEqualToString:projectType]) return;
            if (![loaded isKindOfClass:NSArray.class] || loaded.count == 0) {
                [self showError:loadError.localizedDescription ?: @"No categories are available for this content type."];
                return;
            }
            self.categoryCache[cacheKey] = loaded;
            [self showCategoryOptions:loaded];
        });
    });
}

- (void)showCategoryOptions:(NSArray<NSDictionary *> *)categories {
    __weak typeof(self) weakSelf = self;
    ZLModCategoryPickerViewController *picker = [[ZLModCategoryPickerViewController alloc]
        initWithCategories:categories selectedValue:self.categoryFilterValue onSelect:^(NSDictionary *category) {
            LauncherContentLibraryViewController *owner = weakSelf;
            if (!owner) return;
            owner.categoryFilterValue = [category[@"value"] isKindOfClass:NSString.class] ? category[@"value"] : @"";
            owner.categoryFilterName = [category[@"name"] isKindOfClass:NSString.class] ? category[@"name"] : @"Any";
            [owner updateFilterButtonTitles];
            [owner loadSearchResultsWithPreviousPage:NO];
        }];
    UINavigationController *navigation = [[UINavigationController alloc] initWithRootViewController:picker];
    navigation.modalPresentationStyle = UIModalPresentationPageSheet;
    [self presentViewController:navigation animated:YES completion:nil];
}

- (void)openGameVersionFilter:(id)sender {
    UIAlertController *alert = [UIAlertController
        alertControllerWithTitle:@"Minecraft version"
        message:@"Enter an exact version such as 1.20.1. Leave blank to show every version."
        preferredStyle:UIAlertControllerStyleAlert];
    [alert addTextFieldWithConfigurationHandler:^(UITextField *field) {
        field.placeholder = @"1.20.1";
        field.text = self.gameVersionFilter;
        field.autocorrectionType = UITextAutocorrectionTypeNo;
        field.autocapitalizationType = UITextAutocapitalizationTypeNone;
        field.keyboardType = UIKeyboardTypeNumbersAndPunctuation;
    }];
    [alert addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:@"Clear" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action) {
        self.gameVersionFilter = @"";
        if (self.showingCurseForge) self.loaderFilter = @"";
        [self updateFilterButtonTitles];
        [self loadSearchResultsWithPreviousPage:NO];
    }]];
    [alert addAction:[UIAlertAction actionWithTitle:@"Apply" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        NSString *version = [alert.textFields.firstObject.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        self.gameVersionFilter = version ?: @"";
        if (self.showingCurseForge && self.gameVersionFilter.length == 0) self.loaderFilter = @"";
        [self updateFilterButtonTitles];
        [self loadSearchResultsWithPreviousPage:NO];
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)openLoaderFilter:(id)sender {
    if (self.showingCurseForge && self.gameVersionFilter.length == 0) {
        [self showError:@"CurseForge requires a Minecraft version together with a loader filter. Choose a game version first."];
        return;
    }
    NSArray<NSDictionary *> *options = self.showingCurseForge ? @[
        @{@"title": @"Any loader", @"value": @""},
        @{@"title": @"Fabric", @"value": @"fabric"},
        @{@"title": @"Forge", @"value": @"forge"},
        @{@"title": @"NeoForge", @"value": @"neoforge"},
        @{@"title": @"Quilt", @"value": @"quilt"}
    ] : @[
        @{@"title": @"Any loader", @"value": @""},
        @{@"title": @"Fabric", @"value": @"fabric"},
        @{@"title": @"Forge", @"value": @"forge"},
        @{@"title": @"NeoForge", @"value": @"neoforge"},
        @{@"title": @"Quilt", @"value": @"quilt"},
        @{@"title": @"LiteLoader", @"value": @"liteloader"},
        @{@"title": @"OptiFine", @"value": @"optifine"}
    ];
    UIAlertController *sheet = [UIAlertController
        alertControllerWithTitle:@"Mod loader"
        message:(self.showingCurseForge
            ? @"Filter CurseForge mods by a loader for the selected Minecraft version."
            : @"Filter projects by the loader category on Modrinth.")
        preferredStyle:UIAlertControllerStyleActionSheet];
    for (NSDictionary *option in options) {
        [sheet addAction:[UIAlertAction actionWithTitle:option[@"title"] style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
            self.loaderFilter = option[@"value"];
            [self updateFilterButtonTitles];
            [self loadSearchResultsWithPreviousPage:NO];
        }]];
    }
    [sheet addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    sheet.popoverPresentationController.sourceView = self.loaderFilterButton;
    sheet.popoverPresentationController.sourceRect = self.loaderFilterButton.bounds;
    [self presentViewController:sheet animated:YES completion:nil];
}

- (void)presentModpackBrowser {
    ModpackInstallViewController *browser = [ModpackInstallViewController new];
    [self.navigationController pushViewController:browser animated:YES];
}

- (void)updateSearchResultsForSearchController:(UISearchController *)searchController {
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(runDebouncedSearch) object:nil];
    if (self.showingInstalledContent) {
        [self performSelector:@selector(reloadInstalledContent) withObject:nil afterDelay:0.15];
    } else if (self.showingFavorites) {
        [self performSelector:@selector(reloadFavoriteProjects) withObject:nil afterDelay:0.12];
    } else {
        [self performSelector:@selector(runDebouncedSearch) withObject:nil afterDelay:0.45];
    }
}

- (void)runDebouncedSearch {
    if (!self.showingInstalledContent && !self.showingFavorites) [self loadSearchResultsWithPreviousPage:NO];
}

- (void)toggleFavorites:(id)sender {
    self.showingFavorites = !self.showingFavorites;
    self.showingInstalledContent = NO;
    self.searchGeneration += 1;
    self.favoritesButtonItem.tintColor = self.showingFavorites ? self.view.tintColor : nil;
    self.installedContentButtonItem.tintColor = nil;
    [self updateCatalogHeaderForCurrentMode];

    if (self.showingFavorites) {
        self.navigationItem.prompt = [NSString stringWithFormat:@"Favorite %@ projects", self.showingCurseForge ? @"CurseForge" : @"Modrinth"];
        self.searchController.searchBar.placeholder = [NSString stringWithFormat:@"Search saved %@ favorites", self.showingCurseForge ? @"CurseForge" : @"Modrinth"];
        [self reloadFavoriteProjects];
        [self refreshFavoriteProjectMetadataIfNeeded];
    } else {
        self.navigationItem.prompt = nil;
        self.searchController.searchBar.placeholder = [NSString stringWithFormat:@"Search %@ on Modrinth",
            [self.projectType isEqualToString:@"resourcepack"] ? @"resource packs" :
            [self.projectType isEqualToString:@"shader"] ? @"shaders" : @"mods"];
        [self loadSearchResultsWithPreviousPage:NO];
    }
}

- (void)toggleInstalledContent:(id)sender {
    self.showingInstalledContent = !self.showingInstalledContent;
    self.showingFavorites = NO;
    self.searchGeneration += 1;
    self.favoritesButtonItem.tintColor = nil;
    self.installedContentButtonItem.tintColor = self.showingInstalledContent ? self.view.tintColor : nil;
    [self updateCatalogHeaderForCurrentMode];

    if (self.showingInstalledContent) {
        self.searchController.searchBar.placeholder = [NSString stringWithFormat:@"Search installed %@", self.targetFolderName];
        self.navigationItem.prompt = [NSString stringWithFormat:@"Installed %@", self.targetFolderName];
        [self reloadInstalledContent];
    } else {
        self.gameVersionFilterButton.hidden = NO;
        self.loaderFilterButton.hidden = NO;
        self.navigationItem.prompt = nil;
        self.searchController.searchBar.placeholder = [NSString stringWithFormat:@"Search %@ on %@",
            [self.projectType isEqualToString:@"resourcepack"] ? @"resource packs" :
            [self.projectType isEqualToString:@"shader"] ? @"shaders" : @"mods",
            self.showingCurseForge ? @"CurseForge" : @"Modrinth"];
        [self.tableView reloadData];
        [self loadSearchResultsWithPreviousPage:NO];
    }
}

- (void)updateCatalogHeaderForCurrentMode {
    BOOL compact = self.showingInstalledContent || self.showingFavorites;
    BOOL showFPSPack = !compact && !self.showingCurseForge &&
        [self.projectType isEqualToString:@"mod"];
    self.providerSelector.hidden = compact;
    self.typeSelector.hidden = compact;
    self.gameVersionFilterButton.hidden = compact;
    self.loaderFilterButton.hidden = compact;
    self.sortButton.hidden = compact;
    self.categoryFilterButton.hidden = compact;
    self.fpsPackButton.hidden = !showFPSPack;
    self.fpsPackButton.enabled = showFPSPack && !self.isQuickPreparing &&
        !self.installingDependencyPlan && !self.isResolvingDependencyPlan && self.activeDownloadTask == nil;
    for (NSInteger index = 1; index < self.typeSelector.numberOfSegments; index++) {
        [self.typeSelector setEnabled:!self.showingCurseForge forSegmentAtIndex:index];
    }

    CGRect frame = self.catalogHeader.frame;
    frame.size.height = compact ? 4.0 : (showFPSPack ? 270.0 : 224.0);
    self.catalogHeader.frame = frame;
    self.tableView.tableHeaderView = self.catalogHeader;
}

- (NSMutableArray<NSMutableDictionary *> *)loadFavoriteProjects {
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    NSArray *modrinthSaved = [defaults objectForKey:@"ZLauncherFavoriteModrinthProjects"];
    NSArray *curseForgeSaved = [defaults objectForKey:@"ZLauncherFavoriteCurseForgeProjects"];
    NSMutableArray<NSMutableDictionary *> *valid = [NSMutableArray new];
    NSMutableSet<NSString *> *seen = [NSMutableSet new];
    NSArray *sources = @[
        @{@"items": [modrinthSaved isKindOfClass:NSArray.class] ? modrinthSaved : @[], @"provider": @1},
        @{@"items": [curseForgeSaved isKindOfClass:NSArray.class] ? curseForgeSaved : @[], @"provider": @2}
    ];
    for (NSDictionary *source in sources) {
        for (id entry in source[@"items"]) {
            if (![entry isKindOfClass:NSDictionary.class]) continue;
            NSMutableDictionary *item = [entry mutableCopy];
            NSString *projectID = [item[@"id"] isKindOfClass:NSString.class] ? item[@"id"] : @"";
            NSString *title = [item[@"title"] isKindOfClass:NSString.class] ? item[@"title"] : @"";
            if (projectID.length == 0 || title.length == 0) continue;
            if (![item[@"apiSource"] isKindOfClass:NSNumber.class]) item[@"apiSource"] = source[@"provider"];
            NSString *identity = [NSString stringWithFormat:@"%@:%@", item[@"apiSource"], projectID];
            if ([seen containsObject:identity]) continue;
            [seen addObject:identity];
            [valid addObject:item];
        }
    }
    return valid;
}

- (void)saveFavoriteProjects {
    NSMutableArray *modrinth = [NSMutableArray new];
    NSMutableArray *curseForge = [NSMutableArray new];
    for (NSDictionary *entry in self.favoriteProjects ?: @[]) {
        if ([entry[@"apiSource"] integerValue] == 2) [curseForge addObject:entry];
        else [modrinth addObject:entry];
    }
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    [defaults setObject:modrinth forKey:@"ZLauncherFavoriteModrinthProjects"];
    [defaults setObject:curseForge forKey:@"ZLauncherFavoriteCurseForgeProjects"];
}

- (void)refreshFavoriteProjectMetadataIfNeeded {
    NSTimeInterval now = NSDate.date.timeIntervalSince1970;
    if (self.favoriteProjects.count == 0 || now - self.lastFavoriteRefreshTime < 300.0) return;
    self.lastFavoriteRefreshTime = now;
    NSArray<NSDictionary *> *snapshot = [self.favoriteProjects copy];
    NSMutableDictionary<NSString *, NSDictionary *> *updates = [NSMutableDictionary dictionary];
    NSLock *lock = [NSLock new];
    dispatch_group_t group = dispatch_group_create();
    dispatch_semaphore_t concurrencyLimit = dispatch_semaphore_create(3);

    for (NSDictionary *savedProject in snapshot) {
        NSString *projectID = [savedProject[@"id"] isKindOfClass:NSString.class] ? savedProject[@"id"] : @"";
        if (projectID.length == 0) continue;
        dispatch_group_enter(group);
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
            dispatch_semaphore_wait(concurrencyLimit, DISPATCH_TIME_FOREVER);
            BOOL isCurseForge = [savedProject[@"apiSource"] integerValue] == 2;
            NSDictionary *remote = nil;
            NSError *requestError = nil;
            if (isCurseForge) {
                NSString *rawID = [projectID hasPrefix:@"curseforge:"]
                    ? [projectID substringFromIndex:@"curseforge:".length] : projectID;
                NSCharacterSet *digits = NSCharacterSet.decimalDigitCharacterSet;
                if (rawID.length > 0 && [rawID rangeOfCharacterFromSet:digits.invertedSet].location == NSNotFound) {
                    CurseForgeAPI *api = [CurseForgeAPI new];
                    NSDictionary *response = [api getEndpoint:[NSString stringWithFormat:@"mods/%@", rawID] params:nil];
                    remote = [response[@"data"] isKindOfClass:NSDictionary.class] ? response[@"data"] : nil;
                    requestError = api.lastError;
                }
            } else {
                ModrinthAPI *api = [ModrinthAPI new];
                remote = [api getEndpoint:[NSString stringWithFormat:@"project/%@", projectID] params:nil];
                requestError = api.lastError;
            }

            NSMutableDictionary *updated = [savedProject mutableCopy];
            BOOL changed = NO;
            if ([remote isKindOfClass:NSDictionary.class]) {
                if ([remote[@"name"] isKindOfClass:NSString.class]) updated[@"title"] = remote[@"name"];
                if ([remote[@"title"] isKindOfClass:NSString.class]) updated[@"title"] = remote[@"title"];
                if ([remote[@"summary"] isKindOfClass:NSString.class]) updated[@"description"] = remote[@"summary"];
                if ([remote[@"description"] isKindOfClass:NSString.class]) updated[@"description"] = remote[@"description"];
                if ([remote[@"downloadCount"] isKindOfClass:NSNumber.class]) updated[@"downloads"] = remote[@"downloadCount"];
                if ([remote[@"downloads"] isKindOfClass:NSNumber.class]) updated[@"downloads"] = remote[@"downloads"];
                if ([remote[@"project_type"] isKindOfClass:NSString.class]) updated[@"projectType"] = remote[@"project_type"];
                NSDictionary *logo = [remote[@"logo"] isKindOfClass:NSDictionary.class] ? remote[@"logo"] : @{};
                NSString *iconURL = [remote[@"icon_url"] isKindOfClass:NSString.class] ? remote[@"icon_url"] :
                    ([logo[@"url"] isKindOfClass:NSString.class] ? logo[@"url"] : nil);
                if (iconURL.length > 0) updated[@"imageUrl"] = iconURL;
                NSArray *authors = [remote[@"authors"] isKindOfClass:NSArray.class] ? remote[@"authors"] : @[];
                if (authors.count > 0 && [authors.firstObject isKindOfClass:NSDictionary.class] &&
                    [authors.firstObject[@"name"] isKindOfClass:NSString.class]) updated[@"author"] = authors.firstObject[@"name"];
                NSArray *rawCategories = [remote[@"categories"] isKindOfClass:NSArray.class] ? remote[@"categories"] : @[];
                if (rawCategories.count > 0) {
                    NSMutableArray *names = [NSMutableArray new];
                    for (id value in rawCategories) {
                        if ([value isKindOfClass:NSString.class]) [names addObject:value];
                        else if ([value isKindOfClass:NSDictionary.class] && [value[@"name"] isKindOfClass:NSString.class]) [names addObject:value[@"name"]];
                    }
                    updated[@"categories"] = names;
                }
                updated[@"isUnavailable"] = @NO;
                updated[@"refreshedAt"] = @((long long)NSDate.date.timeIntervalSince1970);
                changed = YES;
            } else if (requestError != nil) {
                NSHTTPURLResponse *response = requestError.userInfo[AFNetworkingOperationFailingURLResponseErrorKey];
                if ([response isKindOfClass:NSHTTPURLResponse.class] && response.statusCode == 404) {
                    updated[@"isUnavailable"] = @YES;
                    updated[@"refreshedAt"] = @((long long)NSDate.date.timeIntervalSince1970);
                    changed = YES;
                }
            }
            if (changed) {
                [lock lock];
                updates[projectID] = updated;
                [lock unlock];
            }
            dispatch_semaphore_signal(concurrencyLimit);
            dispatch_group_leave(group);
        });
    }

    __weak typeof(self) weakSelf = self;
    dispatch_group_notify(group, dispatch_get_main_queue(), ^{
        LauncherContentLibraryViewController *strongSelf = weakSelf;
        if (!strongSelf || updates.count == 0) return;
        for (NSDictionary *updated in updates.allValues) {
            NSString *projectID = updated[@"id"];
            NSUInteger index = [strongSelf.favoriteProjects indexOfObjectPassingTest:^BOOL(NSDictionary *entry, NSUInteger idx, BOOL *stop) {
                return [entry[@"id"] isEqualToString:projectID] &&
                    [entry[@"apiSource"] integerValue] == [updated[@"apiSource"] integerValue];
            }];
            if (index != NSNotFound) [strongSelf.favoriteProjects replaceObjectAtIndex:index withObject:updated.mutableCopy];
        }
        [strongSelf saveFavoriteProjects];
        if (strongSelf.showingFavorites) [strongSelf reloadFavoriteProjects];
    });
}

- (BOOL)isFavoriteProjectID:(NSString *)projectID {
    if (projectID.length == 0) return NO;
    return [self.favoriteProjects filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"id == %@", projectID]].count > 0;
}

- (void)toggleFavoriteProject:(NSDictionary *)item {
    NSString *projectID = item[@"id"];
    if (![projectID isKindOfClass:NSString.class] || projectID.length == 0) return;

    NSUInteger index = [self.favoriteProjects indexOfObjectPassingTest:^BOOL(NSDictionary *entry, NSUInteger idx, BOOL *stop) {
        return [entry[@"id"] isEqualToString:projectID];
    }];
    if (index != NSNotFound) {
        [self.favoriteProjects removeObjectAtIndex:index];
    } else {
        NSMutableDictionary *saved = [@{
            @"id": projectID,
            @"title": item[@"title"] ?: @"Untitled project",
            @"description": item[@"description"] ?: @"",
            @"projectType": item[@"projectType"] ?: @"mod",
            @"apiSource": item[@"apiSource"] ?: @1,
            @"isModpack": item[@"isModpack"] ?: @NO,
            @"savedAt": @((long long)[NSDate.date timeIntervalSince1970])
        } mutableCopy];
        for (NSString *key in @[@"imageUrl", @"author", @"downloads"]) {
            if (item[key] != nil) saved[key] = item[key];
        }
        [self.favoriteProjects addObject:saved];
    }
    [self saveFavoriteProjects];

    if (self.showingFavorites) {
        [self reloadFavoriteProjects];
    } else {
        [self.tableView reloadData];
    }
}

- (void)reloadFavoriteProjects {
    NSString *query = self.searchController.searchBar.text ?: @"";
    NSString *needle = query.lowercaseString;
    NSArray *sorted = [self.favoriteProjects sortedArrayUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
        return [b[@"savedAt"] compare:a[@"savedAt"]];
    }];
    [self.results removeAllObjects];
    for (NSDictionary *entry in sorted) {
        NSString *title = [entry[@"title"] description] ?: @"";
        NSString *description = [entry[@"description"] description] ?: @"";
        BOOL belongsToCurrentProvider = ([entry[@"apiSource"] integerValue] == 2) == self.showingCurseForge;
        if (!belongsToCurrentProvider) continue;
        if ([entry[@"isUnavailable"] boolValue]) description = [NSString stringWithFormat:@"This project is no longer available on %@.", self.showingCurseForge ? @"CurseForge" : @"Modrinth"];
        if (needle.length > 0 &&
            [title.lowercaseString rangeOfString:needle].location == NSNotFound &&
            [description.lowercaseString rangeOfString:needle].location == NSNotFound) continue;
        [self.results addObject:entry.mutableCopy];
    }
    self.isLoading = NO;
    [self.tableView reloadData];
    [self updateEmptyState];
}

- (NSString *)installedContentDirectory {
    NSString *gameDirectory = [self gameDirectoryForSelectedProfile];
    if (gameDirectory.length == 0) return nil;
    return [[gameDirectory stringByAppendingPathComponent:self.targetFolderName] stringByStandardizingPath];
}

- (void)reloadInstalledContent {
    if (!self.showingInstalledContent) return;
    NSString *activeDirectory = [self installedContentDirectory];
    NSString *disabledDirectory = [activeDirectory stringByAppendingString:@".disabled"];
    [self.installedEntries removeAllObjects];

    NSString *query = self.searchController.searchBar.text.lowercaseString ?: @"";
    NSArray<NSDictionary *> *sources = @[
        @{@"directory": activeDirectory ?: @"", @"disabled": @NO},
        @{@"directory": disabledDirectory ?: @"", @"disabled": @YES}
    ];

    for (NSDictionary *source in sources) {
        NSString *directory = source[@"directory"];
        if (directory.length == 0) continue;
        NSError *error = nil;
        NSArray<NSString *> *names = [NSFileManager.defaultManager contentsOfDirectoryAtPath:directory error:&error];
        if (names.count == 0) continue;

        for (NSString *name in names) {
            if (name.length == 0 || [name hasPrefix:@"."]) continue;
            if (query.length > 0 && [name.lowercaseString rangeOfString:query].location == NSNotFound) continue;

            NSString *path = [directory stringByAppendingPathComponent:name];
            NSDictionary *attributes = [NSFileManager.defaultManager attributesOfItemAtPath:path error:nil];
            if (attributes == nil) continue;

            BOOL isDirectory = [attributes[NSFileType] isEqualToString:NSFileTypeDirectory];
            [self.installedEntries addObject:@{
                @"name": name,
                @"path": path,
                @"isDirectory": @(isDirectory),
                @"size": attributes[NSFileSize] ?: @0,
                @"disabled": source[@"disabled"]
            }];
        }
    }

    [self.installedEntries sortUsingComparator:^NSComparisonResult(NSDictionary *left, NSDictionary *right) {
        return [left[@"name"] localizedStandardCompare:right[@"name"]];
    }];

    [self.tableView reloadData];
    [self updateEmptyState];
}

// Small installed-content actions update the affected row rather than rescanning
// both enabled and disabled content folders.
- (NSUInteger)indexOfInstalledContentEntryAtPath:(NSString *)path {
    NSString *standardPath = path.stringByStandardizingPath;
    return [self.installedEntries indexOfObjectPassingTest:^BOOL(NSDictionary *candidate, NSUInteger index, BOOL *stop) {
        NSString *candidatePath = [candidate[@"path"] isKindOfClass:NSString.class]
            ? [candidate[@"path"] stringByStandardizingPath] : @"";
        return [candidatePath isEqualToString:standardPath];
    }];
}

- (void)updateInstalledContentEntryFromPath:(NSString *)sourcePath
                                      toPath:(NSString *)destinationPath
                                    disabled:(BOOL)disabled {
    if (!self.showingInstalledContent) return;
    NSUInteger index = [self indexOfInstalledContentEntryAtPath:sourcePath];
    if (index == NSNotFound) {
        [self reloadInstalledContent];
        return;
    }

    NSDictionary *attributes = [NSFileManager.defaultManager attributesOfItemAtPath:destinationPath error:nil];
    if (attributes == nil) {
        [self reloadInstalledContent];
        return;
    }

    NSMutableDictionary *updated = [self.installedEntries[index] mutableCopy];
    updated[@"name"] = destinationPath.lastPathComponent;
    updated[@"path"] = destinationPath;
    updated[@"isDirectory"] = @([attributes[NSFileType] isEqualToString:NSFileTypeDirectory]);
    updated[@"size"] = attributes[NSFileSize] ?: @0;
    updated[@"disabled"] = @(disabled);
    self.installedEntries[index] = updated;

    NSIndexPath *indexPath = [NSIndexPath indexPathForRow:(NSInteger)index inSection:0];
    [self.tableView reloadRowsAtIndexPaths:@[indexPath] withRowAnimation:UITableViewRowAnimationNone];
    [self updateEmptyState];
}

- (void)removeInstalledContentEntryAtPath:(NSString *)path {
    if (!self.showingInstalledContent) return;
    NSUInteger index = [self indexOfInstalledContentEntryAtPath:path];
    if (index == NSNotFound) {
        [self reloadInstalledContent];
        return;
    }

    [self.installedEntries removeObjectAtIndex:index];
    NSIndexPath *indexPath = [NSIndexPath indexPathForRow:(NSInteger)index inSection:0];
    [self.tableView beginUpdates];
    [self.tableView deleteRowsAtIndexPaths:@[indexPath] withRowAnimation:UITableViewRowAnimationFade];
    [self.tableView endUpdates];
    [self updateEmptyState];
}

- (void)showInstalledContentActionsForEntry:(NSDictionary *)entry {
    NSString *name = entry[@"name"];
    NSString *path = entry[@"path"];
    NSString *activeDirectory = [self installedContentDirectory];
    NSString *disabledDirectory = [activeDirectory stringByAppendingString:@".disabled"];
    BOOL disabled = [entry[@"disabled"] boolValue];

    NSString *sourceDirectory = disabled ? disabledDirectory : activeDirectory;
    NSString *targetDirectory = disabled ? activeDirectory : disabledDirectory;
    NSString *standardSource = sourceDirectory.stringByStandardizingPath;
    NSString *standardPath = path.stringByStandardizingPath;
    NSString *prefix = [standardSource stringByAppendingString:@"/"];
    if (activeDirectory.length == 0 || ![standardPath hasPrefix:prefix]) {
        [self showError:@"The selected item is outside the current profile content folders."];
        return;
    }

    NSString *targetPath = [targetDirectory stringByAppendingPathComponent:name];
    UIAlertController *sheet = [UIAlertController
        alertControllerWithTitle:name
        message:[NSString stringWithFormat:@"%@\n%@", disabled ? @"This item is disabled." : @"This item is enabled.", sourceDirectory]
        preferredStyle:UIAlertControllerStyleActionSheet];

    if ([entry[@"isDirectory"] boolValue]) {
        [sheet addAction:[UIAlertAction actionWithTitle:@"Export folder…" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
            [self exportInstalledEntryAtPath:path];
        }]];
    }

    NSString *toggleTitle = disabled ? @"Enable" : @"Disable";
    [sheet addAction:[UIAlertAction actionWithTitle:toggleTitle style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        if ([NSFileManager.defaultManager fileExistsAtPath:targetPath]) {
            [self showError:@"An item with the same name already exists in the destination folder. Nothing was changed."];
            return;
        }
        NSError *directoryError = nil;
        if (![NSFileManager.defaultManager createDirectoryAtPath:targetDirectory
                                     withIntermediateDirectories:YES
                                                      attributes:nil
                                                           error:&directoryError]) {
            [self showError:directoryError.localizedDescription ?: @"Could not prepare the destination folder."];
            return;
        }
        NSError *moveError = nil;
        if (![NSFileManager.defaultManager moveItemAtPath:path toPath:targetPath error:&moveError]) {
            [self showError:moveError.localizedDescription ?: @"Could not change this content item's state."];
            return;
        }
        [self updateInstalledContentEntryFromPath:path toPath:targetPath disabled:!disabled];
    }]];

    [sheet addAction:[UIAlertAction actionWithTitle:@"Delete" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action) {
        UIAlertController *confirm = [UIAlertController
            alertControllerWithTitle:@"Delete installed content?"
            message:[NSString stringWithFormat:@"%@ will be removed from this profile.", name]
            preferredStyle:UIAlertControllerStyleAlert];
        [confirm addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
        [confirm addAction:[UIAlertAction actionWithTitle:@"Delete" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *confirmAction) {
            NSError *deleteError = nil;
            if (![NSFileManager.defaultManager removeItemAtPath:path error:&deleteError]) {
                [self showError:deleteError.localizedDescription ?: @"Could not delete this item."];
            } else {
                [self removeInstalledContentEntryAtPath:path];
            }
        }]];
        [self presentViewController:confirm animated:YES completion:nil];
    }]];

    [sheet addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    sheet.popoverPresentationController.sourceView = self.view;
    sheet.popoverPresentationController.sourceRect = CGRectMake(self.view.bounds.size.width / 2.0,
                                                                  self.view.bounds.size.height / 2.0, 1.0, 1.0);
    [self presentViewController:sheet animated:YES completion:nil];
}

- (void)exportInstalledEntryAtPath:(NSString *)path {
    NSURL *url = [NSURL fileURLWithPath:path];
    UIDocumentPickerViewController *picker = [[UIDocumentPickerViewController alloc] initForExportingURLs:@[url] asCopy:YES];
    [self presentViewController:picker animated:YES completion:nil];
}

- (void)loadSearchResultsWithPreviousPage:(BOOL)previousPage {
    if (self.showingInstalledContent || self.showingFavorites) return;
    // Capture provider state on the main thread. The delayed worker and its
    // completion must use the same provider even if the user switches tabs.
    BOOL useCurseForge = self.showingCurseForge;
    ModpackAPI *activeAPI = useCurseForge ? (ModpackAPI *)self.curseforge : (ModpackAPI *)self.modrinth;
    NSString *query = self.searchController.searchBar.text ?: @"";
    NSUInteger generation = self.searchGeneration;

    if (!previousPage) {
        self.searchGeneration += 1;
        generation = self.searchGeneration;
    } else if (self.isLoading || activeAPI.reachedLastPage || self.results.count == 0) {
        return;
    }

    NSMutableDictionary *filters = [@{
        @"name": query,
        @"projectType": self.projectType ?: @"mod",
        @"sort": self.sortMode ?: @"relevance"
    } mutableCopy];
    if (self.gameVersionFilter.length > 0) filters[@"mcVersion"] = self.gameVersionFilter;
    if (self.loaderFilter.length > 0) filters[@"loader"] = self.loaderFilter;
    if (self.categoryFilterValue.length > 0) filters[@"category"] = self.categoryFilterValue;
    NSMutableArray *previousResults = previousPage ? self.results.mutableCopy : nil;
    self.isLoading = YES;
    [self updateEmptyState];

    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSMutableArray *loaded = [activeAPI searchModWithFilters:filters previousPageResult:previousResults];
        NSError *requestError = activeAPI.lastError;
        dispatch_async(dispatch_get_main_queue(), ^{
            if (generation != self.searchGeneration) return;

            self.isLoading = NO;
            if (loaded != nil) {
                if (useCurseForge) {
                    for (id candidate in loaded) {
                        if ([candidate isKindOfClass:NSMutableDictionary.class]) {
                            ((NSMutableDictionary *)candidate)[@"zlauncher.searchFilters"] = [filters copy];
                        }
                    }
                }
                self.results = loaded;
                [self.tableView reloadData];
            } else {
                [self updateEmptyState];
                [self showError:requestError.localizedDescription ?: (useCurseForge
                    ? @"CurseForge could not return search results."
                    : @"Modrinth could not return search results.")];
            }
            [self updateEmptyState];
        });
    });
}

- (void)updateEmptyState {
    if ((self.showingInstalledContent && self.installedEntries.count > 0) ||
        ((self.showingFavorites || !self.showingInstalledContent) && self.results.count > 0)) {
        self.tableView.backgroundView = nil;
        return;
    }

    UILabel *message = [[UILabel alloc] initWithFrame:self.tableView.bounds];
    message.textAlignment = NSTextAlignmentCenter;
    message.numberOfLines = 0;
    message.textColor = ZLThemeSecondaryTextColor();
    message.font = [UIFont systemFontOfSize:15.0];
    message.text = self.showingInstalledContent
        ? @"No installed content was found in this profile's folder."
        : self.showingFavorites
            ? [NSString stringWithFormat:@"No saved %@ favorites yet. Tap the star on a project to save it here.", self.showingCurseForge ? @"CurseForge" : @"Modrinth"]
            : self.isLoading ? [NSString stringWithFormat:@"Searching %@…", self.showingCurseForge ? @"CurseForge" : @"Modrinth"]
            : (self.showingCurseForge
                ? ([CurseForgeAPI hasAPIKey] ? @"Search Minecraft mods on CurseForge." : @"Connect an approved CurseForge API key to browse the catalog.")
                : @"Search for a mod, resource pack or shader.");
    self.tableView.backgroundView = message;
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    return 1;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return self.showingInstalledContent ? self.installedEntries.count : self.results.count;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    if (self.showingInstalledContent) {
        static NSString *installedIdentifier = @"ZInstalledContent";
        UITableViewCell *installedCell = [tableView dequeueReusableCellWithIdentifier:installedIdentifier];
        if (installedCell == nil) {
            installedCell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:installedIdentifier];
            installedCell.textLabel.font = [UIFont systemFontOfSize:15.0 weight:UIFontWeightSemibold];
            installedCell.backgroundColor = ZLThemeSurfaceColor();
            installedCell.contentView.backgroundColor = ZLThemeSurfaceColor();
            installedCell.textLabel.textColor = ZLThemeTextColor();
            installedCell.detailTextLabel.textColor = ZLThemeSecondaryTextColor();
            installedCell.layer.cornerRadius = 14.0;
            installedCell.layer.cornerCurve = kCACornerCurveContinuous;
            installedCell.clipsToBounds = YES;
            installedCell.detailTextLabel.textColor = ZLThemeSecondaryTextColor();
            installedCell.detailTextLabel.numberOfLines = 2;
            installedCell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        }
        NSDictionary *entry = self.installedEntries[indexPath.row];
        NSString *name = entry[@"name"];
        BOOL disabled = [entry[@"disabled"] boolValue];
        BOOL isDirectory = [entry[@"isDirectory"] boolValue];
        unsigned long long size = [entry[@"size"] unsignedLongLongValue];
        installedCell.textLabel.text = name;
        installedCell.detailTextLabel.text = [NSString stringWithFormat:@"%@ · %@",
            disabled ? @"Disabled" : @"Enabled",
            isDirectory ? @"Folder" : [NSByteCountFormatter stringFromByteCount:(long long)size countStyle:NSByteCountFormatterCountStyleFile]];
        installedCell.imageView.image = [UIImage systemImageNamed:isDirectory ? @"folder" : (disabled ? @"pause.circle" : @"shippingbox")];
        return installedCell;
    }

    ZLModCatalogCell *cell = (ZLModCatalogCell *)[tableView dequeueReusableCellWithIdentifier:@"ZLModCatalogCard"];
    if (cell == nil) cell = [[ZLModCatalogCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"ZLModCatalogCard"];
    NSDictionary *item = self.results[indexPath.row];
    NSString *placeholderSymbol = [self.projectType isEqualToString:@"resourcepack"] ? @"paintpalette.fill" :
        ([self.projectType isEqualToString:@"shader"] ? @"sparkles" : @"puzzlepiece.extension.fill");
    [cell configureWithItem:item provider:(self.showingCurseForge ? @"CurseForge" : @"Modrinth") placeholderSymbol:placeholderSymbol];
    cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;

    BOOL favorited = [self isFavoriteProjectID:item[@"id"]];
    UIButton *favoriteButton = [UIButton buttonWithType:UIButtonTypeSystem];
    favoriteButton.frame = CGRectMake(0, 0, 36, 38);
    favoriteButton.tag = indexPath.row;
    [favoriteButton setImage:[UIImage systemImageNamed:favorited ? @"star.fill" : @"star"] forState:UIControlStateNormal];
    favoriteButton.tintColor = favorited ? UIColor.systemYellowColor : ZLThemeSecondaryTextColor();
    favoriteButton.accessibilityLabel = favorited ? @"Remove from favorites" : @"Add to favorites";
    [favoriteButton addTarget:self action:@selector(toggleFavoriteFromCell:) forControlEvents:UIControlEventTouchUpInside];

    BOOL isCurseForgeProject = [item[@"apiSource"] integerValue] == 2;
    BOOL canQuickDownload = !self.showingFavorites &&
        (isCurseForgeProject ? [self.projectType isEqualToString:@"mod"] : ![self.projectType isEqualToString:@"modpack"]) &&
        ![item[@"isUnavailable"] boolValue];
    if (canQuickDownload) {
        UIView *actions = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 78, 38)];
        UIButton *quickButton = [UIButton buttonWithType:UIButtonTypeSystem];
        quickButton.frame = CGRectMake(40, 0, 36, 38);
        quickButton.tag = indexPath.row;
        [quickButton setImage:[UIImage systemImageNamed:@"arrow.down.circle.fill"] forState:UIControlStateNormal];
        quickButton.tintColor = self.isQuickPreparing ? ZLThemeSecondaryTextColor() : self.view.tintColor;
        quickButton.enabled = !self.isQuickPreparing && !self.installingDependencyPlan && !self.isResolvingDependencyPlan && self.activeDownloadTask == nil;
        quickButton.accessibilityLabel = @"Quick download newest compatible version";
        [quickButton addTarget:self action:@selector(quickDownloadFromCell:) forControlEvents:UIControlEventTouchUpInside];
        [actions addSubview:favoriteButton];
        [actions addSubview:quickButton];
        cell.accessoryView = actions;
    } else {
        cell.accessoryView = favoriteButton;
    }

    BOOL hasMoreResults = self.showingCurseForge ? !self.curseforge.reachedLastPage : !self.modrinth.reachedLastPage;
    if (!self.showingFavorites && self.results.count >= 3 && indexPath.row >= self.results.count - 3 &&
        hasMoreResults && !self.isLoading) {
        [self loadSearchResultsWithPreviousPage:YES];
    }
    return cell;
}

- (void)toggleFavoriteFromCell:(UIButton *)sender {
    if (sender.tag < 0 || sender.tag >= self.results.count) return;
    NSDictionary *item = self.results[sender.tag];
    [self toggleFavoriteProject:item];
}

- (void)quickDownloadFromCell:(UIButton *)sender {
    if (sender.tag < 0 || sender.tag >= self.results.count) return;
    if (self.isQuickPreparing || self.isLoading || self.installingDependencyPlan || self.isResolvingDependencyPlan ||
        self.activeDownloadTask != nil || self.downloadAlert != nil) {
        [self showError:@"Finish the current search or download before starting another quick install."];
        return;
    }

    NSString *gameVersion = self.gameVersionFilter;
    NSString *loader = self.loaderFilter;
    NSString *projectType = self.projectType ?: @"mod";
    NSUInteger quickSearchGeneration = self.searchGeneration;
    if (gameVersion.length == 0) {
        [self showError:@"Choose a Minecraft version filter first. Quick Download only installs a version explicitly compatible with that game version."];
        return;
    }
    if ([projectType isEqualToString:@"mod"] && loader.length == 0) {
        [self showError:@"Choose a mod loader filter first so Quick Download cannot pick a mod for the wrong loader."];
        return;
    }

    NSMutableDictionary *sourceProject = [self.results[sender.tag] mutableCopy];
    if ([sourceProject[@"isUnavailable"] boolValue]) return;
    NSString *projectID = [sourceProject[@"id"] isKindOfClass:NSString.class] ? sourceProject[@"id"] : @"";
    if (projectID.length == 0) {
        [self showError:@"This Modrinth result has no valid project ID."];
        return;
    }

    self.isQuickPreparing = YES;
    self.navigationItem.prompt = @"Finding the newest compatible version…";
    [self.tableView reloadData];

    __weak typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        LauncherContentLibraryViewController *strongSelf = weakSelf;
        if (!strongSelf) return;

        if ([sourceProject[@"apiSource"] integerValue] == 2) {
            NSString *rawID = [projectID hasPrefix:@"curseforge:"]
                ? [projectID substringFromIndex:@"curseforge:".length] : projectID;
            NSCharacterSet *digits = NSCharacterSet.decimalDigitCharacterSet;
            NSNumber *modID = rawID.length > 0 &&
                [rawID rangeOfCharacterFromSet:digits.invertedSet].location == NSNotFound
                ? @((long long)rawID.longLongValue) : nil;
            CurseForgeAPI *api = [CurseForgeAPI new];
            NSDictionary *file = modID != nil
                ? [api loadCompatibleFileForModID:modID preferredFileID:nil gameVersion:gameVersion loader:loader] : nil;
            NSError *requestError = api.lastError;
            dispatch_async(dispatch_get_main_queue(), ^{
                LauncherContentLibraryViewController *owner = weakSelf;
                if (!owner) return;
                owner.isQuickPreparing = NO;
                owner.navigationItem.prompt = nil;
                [owner.tableView reloadData];
                if (owner.viewIfLoaded.window == nil) return;
                if (owner.searchGeneration != quickSearchGeneration || !owner.showingCurseForge ||
                    ![owner.gameVersionFilter isEqualToString:gameVersion] ||
                    ![owner.loaderFilter isEqualToString:loader]) {
                    [owner showError:@"The CurseForge catalog filters changed while Quick Download was checking the file. Run it again."];
                    return;
                }
                if (![file isKindOfClass:NSDictionary.class]) {
                    [owner showError:requestError.localizedDescription ?: @"No distributable CurseForge file matches the selected Minecraft version and loader."];
                    return;
                }
                NSMutableDictionary *curseProject = [sourceProject mutableCopy];
                curseProject[@"zlauncher.searchFilters"] = @{@"mcVersion": gameVersion, @"loader": loader, @"projectType": @"mod"};
                [owner confirmInstallCurseForgeFile:file project:curseProject version:@{}];
            });
            return;
        }

        ModrinthAPI *api = [ModrinthAPI new];
        NSMutableDictionary *project = [sourceProject mutableCopy];
        NSDictionary *remoteDetails = [api getEndpoint:[NSString stringWithFormat:@"project/%@", projectID] params:nil];
        NSError *detailsError = api.lastError;
        [api loadDetailsOfMod:project];
        NSError *versionsError = api.lastError;
        NSArray<NSDictionary *> *versions = [project[@"versionDetails"] isKindOfClass:NSArray.class]
            ? project[@"versionDetails"] : @[];

        NSDictionary *selectedVersion = nil;
        NSDictionary *selectedFile = nil;
        NSString *requiredExtension = [projectType isEqualToString:@"mod"] ? @"jar" : @"zip";
        NSArray<NSString *> *requiredLoaders = loader.length > 0 ? @[loader] : @[];
        for (NSDictionary *candidate in versions) {
            if (![strongSelf isModrinthVersion:candidate
                     compatibleWithGameVersions:@[gameVersion]
                                         loaders:requiredLoaders]) {
                continue;
            }
            NSDictionary *file = [strongSelf primaryFileForModrinthVersion:candidate];
            if (![file isKindOfClass:NSDictionary.class]) continue;
            NSString *filename = [file[@"filename"] isKindOfClass:NSString.class] ? file[@"filename"] : @"";
            if (![filename.pathExtension.lowercaseString isEqualToString:requiredExtension]) continue;

            if (!selectedVersion) {
                selectedVersion = candidate;
                selectedFile = file;
                continue;
            }
            NSString *candidateDate = [candidate[@"date_published"] isKindOfClass:NSString.class] ? candidate[@"date_published"] : @"";
            NSString *selectedDate = [selectedVersion[@"date_published"] isKindOfClass:NSString.class] ? selectedVersion[@"date_published"] : @"";
            if ([candidateDate compare:selectedDate options:NSLiteralSearch] == NSOrderedDescending) {
                selectedVersion = candidate;
                selectedFile = file;
            }
        }

        dispatch_async(dispatch_get_main_queue(), ^{
            LauncherContentLibraryViewController *owner = weakSelf;
            if (!owner) return;
            owner.isQuickPreparing = NO;
            owner.navigationItem.prompt = nil;
            [owner.tableView reloadData];
            if (owner.viewIfLoaded.window == nil) return;
            if (owner.searchGeneration != quickSearchGeneration ||
                ![owner.projectType isEqualToString:projectType] ||
                ![owner.gameVersionFilter isEqualToString:gameVersion] ||
                ![owner.loaderFilter isEqualToString:loader]) {
                [owner showError:@"The catalog filters changed while Quick Download was checking versions. Run it again with the current filters."];
                return;
            }

            if (!selectedVersion || !selectedFile) {
                NSString *message = versionsError.localizedDescription ?: detailsError.localizedDescription;
                [owner showError:message.length > 0 ? message :
                    [NSString stringWithFormat:@"No %@ version matched Minecraft %@%@. Change the version or loader filter and try again.",
                        requiredExtension.uppercaseString, gameVersion,
                        loader.length > 0 ? [@" / " stringByAppendingString:loader] : @""]];
                return;
            }

            if ([remoteDetails isKindOfClass:NSDictionary.class]) {
                project[@"projectDetails"] = remoteDetails;
                project[@"projectDetailsLoaded"] = @YES;
            }
            project[@"versionDetailsLoaded"] = @YES;
            [owner confirmInstallFile:selectedFile project:project version:selectedVersion];
        });
    });
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (self.showingInstalledContent) {
        [self showInstalledContentActionsForEntry:self.installedEntries[indexPath.row]];
        return;
    }
    if (indexPath.row >= self.results.count) return;
    NSMutableDictionary *item = self.results[indexPath.row];
    if (self.showingCurseForge) {
        self.navigationItem.prompt = @"Loading CurseForge files…";
        NSUInteger generation = self.searchGeneration;
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
            // Keep detail requests independent from the catalog search object's mutable lastError state.
            CurseForgeAPI *detailAPI = [CurseForgeAPI new];
            [detailAPI loadDetailsOfMod:item];
            NSError *fileError = detailAPI.lastError;
            dispatch_async(dispatch_get_main_queue(), ^{
                if (generation != self.searchGeneration || self.viewIfLoaded.window == nil) return;
                self.navigationItem.prompt = nil;
                if (![item[@"versionDetailsLoaded"] boolValue]) {
                    [self showError:fileError.localizedDescription ?: @"CurseForge did not return downloadable files for this project."];
                    return;
                }
                [self presentProjectDetails:item];
            });
        });
        return;
    }
    if ([item[@"isUnavailable"] boolValue]) {
        [self showError:@"This saved project is no longer available on Modrinth. Remove it with the star button or keep it as a reminder."];
        return;
    }
    if ([item[@"versionDetailsLoaded"] boolValue] && [item[@"projectDetailsLoaded"] boolValue]) {
        [self presentProjectDetails:item];
        return;
    }

    self.navigationItem.prompt = @"Loading project details…";
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSDictionary *details = [self.modrinth getEndpoint:[NSString stringWithFormat:@"project/%@", item[@"id"]] params:nil];
        NSError *detailError = self.modrinth.lastError;
        if (![item[@"versionDetailsLoaded"] boolValue]) {
            [self.modrinth loadDetailsOfMod:item];
        }
        NSError *versionError = self.modrinth.lastError;
        dispatch_async(dispatch_get_main_queue(), ^{
            self.navigationItem.prompt = nil;
            if (self.viewIfLoaded.window == nil) return;
            if ([details isKindOfClass:NSDictionary.class]) {
                item[@"projectDetails"] = details;
                item[@"projectDetailsLoaded"] = @YES;
            } else {
                item[@"projectDetailsLoaded"] = @NO;
            }
            if (![item[@"versionDetailsLoaded"] boolValue] && versionError != nil) {
                [self showError:versionError.localizedDescription ?: detailError.localizedDescription ?: @"Project information could not be loaded."];
                return;
            }
            [self presentProjectDetails:item];
        });
    });
}

- (void)presentProjectDetails:(NSMutableDictionary *)item {
    LauncherModrinthProjectViewController *detail = [[LauncherModrinthProjectViewController alloc] initWithProject:item];
    detail.isFavorite = [self isFavoriteProjectID:item[@"id"]];
    __weak typeof(self) weakSelf = self;
    detail.onFavoriteToggle = ^(NSDictionary *project) {
        [weakSelf toggleFavoriteProject:project];
    };
    detail.onChooseVersions = ^(NSDictionary *project) {
        if ([project[@"versionDetailsLoaded"] boolValue]) {
            [weakSelf showVersionChoicesForProject:project];
        } else {
            [weakSelf showError:@"No downloadable versions were found for this project."];
        }
    };
    [self.navigationController pushViewController:detail animated:YES];
}

- (void)showVersionChoicesForProject:(NSDictionary *)project {
    [self showVersionChoicesForProject:project startingAtIndex:0];
}

- (void)showVersionChoicesForProject:(NSDictionary *)project startingAtIndex:(NSUInteger)startIndex {
    NSArray<NSDictionary *> *versions = project[@"versionDetails"];
    if (versions.count == 0) {
        [self showError:@"This project does not have a downloadable version yet."];
        return;
    }
    if (startIndex >= versions.count) startIndex = 0;

    UIAlertController *sheet = [UIAlertController
        alertControllerWithTitle:project[@"title"] ?: @"Project versions"
        message:[NSString stringWithFormat:@"Versions %lu–%lu of %lu. Choose a Minecraft version and loader that match your installation.",
            (unsigned long)(startIndex + 1),
            (unsigned long)MIN(startIndex + 8, versions.count),
            (unsigned long)versions.count]
        preferredStyle:UIAlertControllerStyleActionSheet];

    NSUInteger endIndex = MIN(startIndex + 8, versions.count);
    for (NSUInteger index = startIndex; index < endIndex; index++) {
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

    if (startIndex > 0) {
        [sheet addAction:[UIAlertAction actionWithTitle:@"Previous 8 versions…" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
            [self showVersionChoicesForProject:project startingAtIndex:startIndex > 8 ? startIndex - 8 : 0];
        }]];
    }
    if (endIndex < versions.count) {
        [sheet addAction:[UIAlertAction actionWithTitle:@"Next 8 versions…" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
            [self showVersionChoicesForProject:project startingAtIndex:endIndex];
        }]];
    }

    [sheet addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    sheet.popoverPresentationController.sourceView = self.view;
    sheet.popoverPresentationController.sourceRect = CGRectMake(self.view.bounds.size.width / 2.0, self.view.bounds.size.height / 2.0, 1.0, 1.0);
    [self presentViewController:sheet animated:YES completion:nil];
}

- (NSString *)gameDirectoryForSelectedProfile {
    NSError *error = nil;
    NSDictionary *profile = [PLProfiles.current selectedProfile] ?: @{};
    NSString *versionID = [profile[@"lastVersionId"] isKindOfClass:NSString.class]
        ? profile[@"lastVersionId"] : @"latest-release";
    NSString *directory = [ZLauncherGameDataUtils gameDataDirectoryForProfile:profile
                                                            versionIdentifier:versionID
                                                                        error:&error];
    if (directory.length == 0 && error != nil) {
        NSLog(@"[ZLauncher] Failed to resolve selected installation game-data path: %@", error.localizedDescription);
    }
    return directory;
}

- (NSString *)targetFolderName {
    if ([self.projectType isEqualToString:@"resourcepack"]) return @"resourcepacks";
    if ([self.projectType isEqualToString:@"shader"]) return @"shaderpacks";
    return @"mods";
}

- (BOOL)isModrinthVersion:(NSDictionary *)candidate
       compatibleWithGameVersions:(NSArray<NSString *> *)gameVersions
                           loaders:(NSArray<NSString *> *)loaders {
    NSArray *candidateGameVersions = [candidate[@"game_versions"] isKindOfClass:NSArray.class] ? candidate[@"game_versions"] : @[];
    NSArray *candidateLoaders = [candidate[@"loaders"] isKindOfClass:NSArray.class] ? candidate[@"loaders"] : @[];

    BOOL gameMatches = gameVersions.count == 0;
    for (NSString *gameVersion in gameVersions) {
        if ([candidateGameVersions containsObject:gameVersion]) {
            gameMatches = YES;
            break;
        }
    }
    if (!gameMatches) return NO;

    if (loaders.count == 0 || candidateLoaders.count == 0) return YES;
    for (NSString *loader in loaders) {
        if ([candidateLoaders containsObject:loader]) return YES;
    }
    return NO;
}

- (NSDictionary *)primaryFileForModrinthVersion:(NSDictionary *)version {
    NSArray *files = [version[@"files"] isKindOfClass:NSArray.class] ? version[@"files"] : @[];
    NSDictionary *fallback = nil;
    for (id candidate in files) {
        if (![candidate isKindOfClass:NSDictionary.class]) continue;
        NSDictionary *file = (NSDictionary *)candidate;
        if (!fallback) fallback = file;
        id primary = file[@"primary"];
        if ([primary respondsToSelector:@selector(boolValue)] && [primary boolValue]) return file;
    }
    return fallback;
}

- (BOOL)appendModrinthVersionToInstallPlan:(NSDictionary *)version
                                     title:(NSString *)title
                              gameVersions:(NSArray<NSString *> *)gameVersions
                                   loaders:(NSArray<NSString *> *)loaders
                           targetDirectory:(NSString *)targetDirectory
                                   visited:(NSMutableSet<NSString *> *)visited
                                  plan:(NSMutableArray<NSDictionary *> *)plan
                             errorMessage:(NSString **)errorMessage {
    NSString *versionID = [version[@"id"] isKindOfClass:NSString.class] ? version[@"id"] : @"";
    NSString *projectID = [version[@"project_id"] isKindOfClass:NSString.class] ? version[@"project_id"] : @"";
    NSString *visitKey = versionID.length > 0 ? versionID : projectID;
    if (visitKey.length == 0) {
        if (errorMessage) *errorMessage = @"A required dependency did not include a Modrinth project or version ID.";
        return NO;
    }
    if ([visited containsObject:visitKey]) return YES;
    if (visited.count >= 128) {
        if (errorMessage) *errorMessage = @"This dependency graph is too large to install safely (limit: 128 projects).";
        return NO;
    }
    [visited addObject:visitKey];

    NSArray *dependencies = [version[@"dependencies"] isKindOfClass:NSArray.class] ? version[@"dependencies"] : @[];
    for (NSDictionary *dependency in dependencies) {
        NSString *dependencyType = dependency[@"dependency_type"];
        if (![dependencyType isEqualToString:@"required"]) continue;

        NSString *dependencyVersionID = [dependency[@"version_id"] isKindOfClass:NSString.class] ? dependency[@"version_id"] : @"";
        NSString *dependencyProjectID = [dependency[@"project_id"] isKindOfClass:NSString.class] ? dependency[@"project_id"] : @"";
        NSDictionary *resolvedVersion = nil;
        self.modrinth.lastError = nil;

        if (dependencyVersionID.length > 0) {
            resolvedVersion = [self.modrinth getEndpoint:[NSString stringWithFormat:@"version/%@", dependencyVersionID] params:nil];
            if (![resolvedVersion isKindOfClass:NSDictionary.class]) {
                if (errorMessage) *errorMessage = [NSString stringWithFormat:@"Could not fetch required dependency version %@.", dependencyVersionID];
                return NO;
            }
            if (![self isModrinthVersion:resolvedVersion compatibleWithGameVersions:gameVersions loaders:loaders]) {
                if (errorMessage) *errorMessage = [NSString stringWithFormat:@"Required dependency %@ does not match the selected Minecraft version or loader.", dependencyVersionID];
                return NO;
            }
        } else if (dependencyProjectID.length > 0) {
            NSArray *candidateVersions = [self.modrinth getEndpoint:[NSString stringWithFormat:@"project/%@/version", dependencyProjectID] params:nil];
            if (![candidateVersions isKindOfClass:NSArray.class]) {
                if (errorMessage) *errorMessage = [NSString stringWithFormat:@"Could not fetch versions for required dependency %@.", dependencyProjectID];
                return NO;
            }
            for (NSDictionary *candidate in candidateVersions) {
                if ([self isModrinthVersion:candidate compatibleWithGameVersions:gameVersions loaders:loaders] &&
                    [self primaryFileForModrinthVersion:candidate] != nil) {
                    resolvedVersion = candidate;
                    break;
                }
            }
            if (resolvedVersion == nil) {
                if (errorMessage) *errorMessage = [NSString stringWithFormat:@"No compatible version was found for required dependency %@.", dependencyProjectID];
                return NO;
            }
        } else {
            if (errorMessage) *errorMessage = @"A required dependency has no project ID or pinned version ID, so it cannot be installed automatically.";
            return NO;
        }

        NSDictionary *dependencyProject = nil;
        if (dependencyProjectID.length > 0) {
            self.modrinth.lastError = nil;
            dependencyProject = [self.modrinth getEndpoint:[NSString stringWithFormat:@"project/%@", dependencyProjectID] params:nil];
        }
        NSString *dependencyTitle = [dependencyProject[@"title"] isKindOfClass:NSString.class]
            ? dependencyProject[@"title"] : (dependencyProjectID.length > 0 ? dependencyProjectID : dependencyVersionID);

        if (![self appendModrinthVersionToInstallPlan:resolvedVersion
                                                title:dependencyTitle
                                         gameVersions:gameVersions
                                              loaders:loaders
                                      targetDirectory:targetDirectory
                                              visited:visited
                                                 plan:plan
                                          errorMessage:errorMessage]) {
            return NO;
        }
    }

    NSDictionary *file = [self primaryFileForModrinthVersion:version];
    if (![file isKindOfClass:NSDictionary.class]) {
        if (errorMessage) *errorMessage = [NSString stringWithFormat:@"%@ has no downloadable file.", title ?: @"A dependency"];
        return NO;
    }
    NSString *rawFilename = [file[@"filename"] isKindOfClass:NSString.class] ? file[@"filename"] : @"";
    NSString *filename = rawFilename.lastPathComponent;
    if (filename.length == 0 || [filename isEqualToString:@"."] || [filename isEqualToString:@".."] ||
        [filename rangeOfCharacterFromSet:NSCharacterSet.controlCharacterSet].location != NSNotFound ||
        ![filename.pathExtension.lowercaseString isEqualToString:@"jar"]) {
        if (errorMessage) *errorMessage = [NSString stringWithFormat:@"%@ is not a downloadable JAR mod.", title ?: filename];
        return NO;
    }

    NSString *targetPath = [targetDirectory stringByAppendingPathComponent:filename];
    NSString *gameDirectory = targetDirectory.stringByDeletingLastPathComponent;
    if (![ZLauncherGameDataUtils isPath:targetDirectory insideDirectory:gameDirectory] ||
        ![ZLauncherGameDataUtils isPath:targetPath insideDirectory:gameDirectory] ||
        ZLauncherContentPathContainsSymlink(targetDirectory, gameDirectory) ||
        ZLauncherContentPathContainsSymlink(targetPath, gameDirectory)) {
        if (errorMessage) *errorMessage = @"The mod installation path is outside the selected profile or crosses a symbolic link.";
        return NO;
    }
    NSDictionary *hashes = [file[@"hashes"] isKindOfClass:NSDictionary.class] ? file[@"hashes"] : @{};

    for (NSDictionary *plannedEntry in plan) {
        if ([plannedEntry[@"targetPath"] isEqualToString:targetPath]) {
            NSDictionary *plannedFile = plannedEntry[@"file"];
            NSDictionary *plannedHashes = [plannedFile[@"hashes"] isKindOfClass:NSDictionary.class] ? plannedFile[@"hashes"] : @{};
            BOOL sameContent = NO;
            for (NSString *algorithm in @[@"sha512", @"sha256", @"sha1"]) {
                NSString *incomingDigest = hashes[algorithm];
                NSString *plannedDigest = plannedHashes[algorithm];
                if ([incomingDigest isKindOfClass:NSString.class] && [plannedDigest isKindOfClass:NSString.class]) {
                    if ([incomingDigest caseInsensitiveCompare:plannedDigest] != NSOrderedSame) {
                        if (errorMessage) *errorMessage = [NSString stringWithFormat:@"Two required dependencies use the same filename (%@) but publish different contents.", filename];
                        return NO;
                    }
                    sameContent = YES;
                    break;
                }
            }
            if (sameContent) return YES;
            if (errorMessage) *errorMessage = [NSString stringWithFormat:@"Two required dependencies use the same filename (%@), but their contents cannot be safely identified as identical.", filename];
            return NO;
        }
    }

    if ([NSFileManager.defaultManager fileExistsAtPath:targetPath] &&
        [self verifyDownloadedFileAtPath:targetPath hashes:hashes error:nil]) {
        return YES;
    }

    [plan addObject:@{
        @"file": file,
        @"title": title ?: filename,
        @"targetPath": targetPath
    }];
    return YES;
}

- (void)prepareInstallPlanForFile:(NSDictionary *)file
                          project:(NSDictionary *)project
                          version:(NSDictionary *)version {
    (void)file;
    NSString *gameDirectory = [self gameDirectoryForSelectedProfile];
    if (gameDirectory.length == 0) {
        [self showError:@"The selected Minecraft profile has no valid game directory."];
        return;
    }
    NSString *targetDirectory = [[gameDirectory stringByAppendingPathComponent:@"mods"] stringByStandardizingPath];
    NSMutableArray<NSDictionary *> *plan = [NSMutableArray new];
    NSMutableSet<NSString *> *visited = [NSMutableSet new];
    NSArray<NSString *> *gameVersions = [version[@"game_versions"] isKindOfClass:NSArray.class] ? version[@"game_versions"] : @[];
    NSArray<NSString *> *loaders = [version[@"loaders"] isKindOfClass:NSArray.class] ? version[@"loaders"] : @[];
    self.navigationItem.prompt = @"Checking required dependencies…";

    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSString *dependencyError = nil;
        BOOL resolved = [self appendModrinthVersionToInstallPlan:version
                                                            title:project[@"title"] ?: @"Selected mod"
                                                     gameVersions:gameVersions
                                                          loaders:loaders
                                                  targetDirectory:targetDirectory
                                                          visited:visited
                                                             plan:plan
                                                      errorMessage:&dependencyError];
        dispatch_async(dispatch_get_main_queue(), ^{
            self.navigationItem.prompt = nil;
            if (!resolved) {
                [self showError:dependencyError ?: @"Could not resolve this mod's required dependencies."];
                return;
            }
            if (plan.count == 0) {
                [self showMessage:@"Already installed" message:@"The selected mod and all required dependencies are already installed and passed checksum verification."];
                return;
            }
            [self presentInstallPlan:plan targetDirectory:targetDirectory];
        });
    });
}

- (void)presentInstallPlan:(NSArray<NSDictionary *> *)plan targetDirectory:(NSString *)targetDirectory {
    BOOL isIOSFPSPack = plan.count > 0 && [plan.firstObject[@"zlauncher.iosFPSPack"] boolValue];
    NSMutableArray<NSString *> *lines = [NSMutableArray new];
    for (NSDictionary *item in plan) {
        NSDictionary *file = item[@"file"];
        [lines addObject:[NSString stringWithFormat:@"• %@", item[@"title"] ?: file[@"filename"] ?: @"Mod"]];
    }
    NSString *message = [NSString stringWithFormat:@"Z Launcher will install %lu required file(s), in dependency order:\n\n%@\n\nMinecraft version and loader compatibility were checked before downloading.",
        (unsigned long)plan.count, [lines componentsJoinedByString:@"\n"]];
    if (isIOSFPSPack) {
        message = [message stringByAppendingString:@"\n\nSodium is not included because its OpenGL translation-layer compatibility is not validated for this iOS renderer stack. The pack uses client-side optimizations with exact release compatibility checks."];
    }
    UIAlertController *confirmation = [UIAlertController
        alertControllerWithTitle:(isIOSFPSPack ? @"Install iOS FPS Pack?" : @"Install mod and dependencies?")
        message:message
        preferredStyle:UIAlertControllerStyleAlert];
    [confirmation addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    [confirmation addAction:[UIAlertAction actionWithTitle:@"Install" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        self.pendingInstallPlan = plan;
        self.pendingInstallDirectory = targetDirectory;
        self.pendingInstallPlanIndex = 0;
        self.pendingInstallIdentifier = NSUUID.UUID.UUIDString;
        self.cancelledByUser = NO;
        self.installingDependencyPlan = YES;
        [self updateCatalogHeaderForCurrentMode];
        if (![self persistPendingInstallPlan]) {
            [self clearPendingInstallPlan];
            [self showError:@"Could not save the installation queue. No downloads were started."];
            return;
        }

        self.downloadAlert = [UIAlertController
            alertControllerWithTitle:@"Installing mods"
            message:@"Preparing downloads…"
            preferredStyle:UIAlertControllerStyleAlert];
        __weak typeof(self) weakSelf = self;
        [self.downloadAlert addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:^(UIAlertAction *cancelAction) {
            weakSelf.cancelledByUser = YES;
            NSString *activeIdentifier = [weakSelf.activeDownloadIdentifier copy];
            if (activeIdentifier.length > 0) {
                [[ZLauncherBackgroundDownloadManager sharedManager]
                    cancelDownloadWithIdentifier:activeIdentifier];
            } else {
                [weakSelf.activeDownloadTask cancel];
            }
            [weakSelf clearPendingInstallPlan];
            [weakSelf finishDownloadWithTitle:nil message:nil];
        }]];
        [self presentViewController:self.downloadAlert animated:YES completion:^{
            [self downloadNextInstallPlanItem];
        }];
    }]];
    [self presentViewController:confirmation animated:YES completion:nil];
}

- (BOOL)hasValidModrinthDigest:(NSDictionary *)file {
    NSDictionary *hashes = [file[@"hashes"] isKindOfClass:NSDictionary.class] ? file[@"hashes"] : @{};
    NSDictionary<NSString *, NSNumber *> *requiredLengths = @{
        @"sha512": @(128),
        @"sha256": @(64),
        @"sha1": @(40)
    };
    NSCharacterSet *nonHex = [[NSCharacterSet characterSetWithCharactersInString:@"0123456789abcdef"] invertedSet];
    for (NSString *algorithm in @[@"sha512", @"sha256", @"sha1"]) {
        NSString *digest = [hashes[algorithm] isKindOfClass:NSString.class]
            ? [hashes[algorithm] lowercaseString] : @"";
        NSUInteger expectedLength = [requiredLengths[algorithm] unsignedIntegerValue];
        if (digest.length == expectedLength &&
            [digest rangeOfCharacterFromSet:nonHex].location == NSNotFound) return YES;
    }
    return NO;
}

- (void)installIOSFPSPack:(id)sender {
    (void)sender;
    if (self.showingCurseForge || ![self.projectType isEqualToString:@"mod"]) {
        [self showError:@"The iOS FPS pack is available from the Modrinth Mods catalog."];
        return;
    }
    if (self.isQuickPreparing || self.isLoading || self.installingDependencyPlan ||
        self.isResolvingDependencyPlan || self.activeDownloadTask != nil ||
        self.activeDownloadIdentifier.length > 0 || self.downloadAlert != nil) {
        [self showError:@"Finish the current search or download before preparing the FPS pack."];
        return;
    }

    NSString *gameVersion = [self.gameVersionFilter copy];
    NSString *loader = [self.loaderFilter.lowercaseString copy];
    if (gameVersion.length == 0) {
        [self showError:@"Choose an exact Minecraft version first. The FPS pack will not guess a version."];
        return;
    }
    if (![loader isEqualToString:@"fabric"] && ![loader isEqualToString:@"quilt"]) {
        [self showError:@"Choose Fabric or Quilt. Forge and NeoForge are not included in this pack yet."];
        return;
    }

    NSString *gameDirectory = [self gameDirectoryForSelectedProfile];
    NSString *targetDirectory = [[gameDirectory stringByAppendingPathComponent:@"mods"] stringByStandardizingPath];
    if (gameDirectory.length == 0 ||
        ![ZLauncherGameDataUtils isPath:targetDirectory insideDirectory:gameDirectory] ||
        ZLauncherContentPathContainsSymlink(targetDirectory, gameDirectory)) {
        [self showError:@"The selected installation's mods folder is invalid or crosses a symbolic link."];
        return;
    }

    NSUInteger generation = self.searchGeneration;
    self.isQuickPreparing = YES;
    self.navigationItem.prompt = @"Checking Lithium, FerriteCore and ImmediatelyFast…";
    [self updateCatalogHeaderForCurrentMode];

    NSArray<NSDictionary *> *curatedProjects = @[
        @{@"id":@"gvQqBUqZ", @"title":@"Lithium"},
        @{@"id":@"uXXizFIs", @"title":@"FerriteCore"},
        @{@"id":@"5ZwdcRci", @"title":@"ImmediatelyFast"}
    ];
    NSMutableArray<NSDictionary *> *plan = [NSMutableArray new];
    NSMutableSet<NSString *> *visited = [NSMutableSet new];
    ModrinthAPI *api = self.modrinth;
    __weak typeof(self) weakSelf = self;

    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSString *resolutionError = nil;
        BOOL resolved = YES;

        for (NSDictionary *entry in curatedProjects) {
            if (!resolved) break;
            NSString *projectID = entry[@"id"];
            NSString *title = entry[@"title"];

            api.lastError = nil;
            id projectValue = [api getEndpoint:[NSString stringWithFormat:@"project/%@", projectID] params:nil];
            if (![projectValue isKindOfClass:NSDictionary.class]) {
                resolutionError = api.lastError.localizedDescription ?: [NSString stringWithFormat:@"Could not load the Modrinth project %@.", title];
                resolved = NO;
                break;
            }

            NSDictionary *project = (NSDictionary *)projectValue;
            NSString *projectStatus = [project[@"status"] isKindOfClass:NSString.class] ? project[@"status"] : @"";
            NSString *projectType = [project[@"project_type"] isKindOfClass:NSString.class] ? project[@"project_type"] : @"";
            NSString *clientSide = [project[@"client_side"] isKindOfClass:NSString.class] ? project[@"client_side"] : @"";
            BOOL supportsClient = [clientSide isEqualToString:@"required"] || [clientSide isEqualToString:@"optional"];
            if (![projectStatus isEqualToString:@"approved"] ||
                ![projectType isEqualToString:@"mod"] || !supportsClient) {
                resolutionError = [NSString stringWithFormat:@"%@ is not approved as a client-side Minecraft mod. No files were queued.", title];
                resolved = NO;
                break;
            }

            api.lastError = nil;
            id versionsValue = [api getEndpoint:[NSString stringWithFormat:@"project/%@/version", projectID] params:nil];
            if (![versionsValue isKindOfClass:NSArray.class]) {
                resolutionError = api.lastError.localizedDescription ?: [NSString stringWithFormat:@"Could not load compatible versions for %@.", title];
                resolved = NO;
                break;
            }

            NSDictionary *bestVersion = nil;
            NSArray *versions = (NSArray *)versionsValue;
            for (id candidateValue in versions) {
                if (![candidateValue isKindOfClass:NSDictionary.class]) continue;
                NSDictionary *candidate = (NSDictionary *)candidateValue;
                NSString *versionType = [candidate[@"version_type"] isKindOfClass:NSString.class]
                    ? candidate[@"version_type"] : @"";
                if (![versionType isEqualToString:@"release"]) continue;
                NSArray *candidateGameVersions = [candidate[@"game_versions"] isKindOfClass:NSArray.class]
                    ? candidate[@"game_versions"] : @[];
                NSArray *candidateLoaders = [candidate[@"loaders"] isKindOfClass:NSArray.class]
                    ? candidate[@"loaders"] : @[];
                if (![candidateGameVersions containsObject:gameVersion] ||
                    ![candidateLoaders containsObject:loader] ||
                    ![self isModrinthVersion:candidate compatibleWithGameVersions:@[gameVersion] loaders:@[loader]]) {
                    continue;
                }

                NSDictionary *file = [self primaryFileForModrinthVersion:candidate];
                NSString *filename = [file[@"filename"] isKindOfClass:NSString.class]
                    ? [file[@"filename"] lastPathComponent] : @"";
                NSURL *downloadURL = [NSURL URLWithString:[file[@"url"] isKindOfClass:NSString.class] ? file[@"url"] : @""];
                if (![filename.pathExtension.lowercaseString isEqualToString:@"jar"] ||
                    ![downloadURL.scheme.lowercaseString isEqualToString:@"https"] ||
                    downloadURL.host.length == 0 || downloadURL.user.length > 0 ||
                    downloadURL.password.length > 0 || ![self hasValidModrinthDigest:file]) {
                    continue;
                }

                NSString *published = [candidate[@"date_published"] isKindOfClass:NSString.class]
                    ? candidate[@"date_published"] : @"";
                NSString *bestPublished = [bestVersion[@"date_published"] isKindOfClass:NSString.class]
                    ? bestVersion[@"date_published"] : @"";
                if (bestVersion == nil ||
                    [published compare:bestPublished options:NSLiteralSearch] == NSOrderedDescending) {
                    bestVersion = candidate;
                }
            }

            if (bestVersion == nil) {
                resolutionError = [NSString stringWithFormat:@"No stable %@ release of %@ supports Minecraft %@. No part of the FPS pack was installed.",
                    loader.capitalizedString, title, gameVersion];
                resolved = NO;
                break;
            }

            NSString *dependencyError = nil;
            if (![self appendModrinthVersionToInstallPlan:bestVersion
                                                    title:title
                                             gameVersions:@[gameVersion]
                                                  loaders:@[loader]
                                          targetDirectory:targetDirectory
                                                  visited:visited
                                                     plan:plan
                                              errorMessage:&dependencyError]) {
                resolutionError = dependencyError ?: [NSString stringWithFormat:@"Could not resolve the required dependencies for %@.", title];
                resolved = NO;
                break;
            }
        }

        dispatch_async(dispatch_get_main_queue(), ^{
            LauncherContentLibraryViewController *owner = weakSelf;
            if (!owner) return;
            owner.isQuickPreparing = NO;
            owner.navigationItem.prompt = nil;
            [owner updateCatalogHeaderForCurrentMode];
            if (owner.viewIfLoaded.window == nil) return;

            NSString *currentGameDirectory = [owner gameDirectoryForSelectedProfile];
            if (owner.searchGeneration != generation || owner.showingCurseForge ||
                ![owner.projectType isEqualToString:@"mod"] ||
                ![owner.gameVersionFilter isEqualToString:gameVersion] ||
                ![owner.loaderFilter.lowercaseString isEqualToString:loader] ||
                ![currentGameDirectory isEqualToString:gameDirectory]) {
                [owner showError:@"The catalog or compatibility filters changed while the FPS pack was being checked. Run it again."];
                return;
            }
            if (!resolved) {
                [owner showError:resolutionError ?: @"The complete FPS pack could not be resolved. No files were installed."];
                return;
            }
            if (plan.count == 0) {
                [owner showMessage:@"Already optimized" message:@"Lithium, FerriteCore, ImmediatelyFast and their required dependencies are already installed and verified for this profile."];
                return;
            }

            NSMutableArray<NSDictionary *> *taggedPlan = [NSMutableArray new];
            for (NSDictionary *item in plan) {
                NSMutableDictionary *tagged = [item mutableCopy];
                tagged[@"zlauncher.iosFPSPack"] = @YES;
                [taggedPlan addObject:tagged];
            }
            [owner presentInstallPlan:taggedPlan targetDirectory:targetDirectory];
        });
    });
}

- (BOOL)persistPendingInstallPlan {
    if (self.pendingInstallPlan.count == 0 ||
        self.pendingInstallDirectory.length == 0 ||
        self.pendingInstallIdentifier.length == 0) return NO;

    NSDictionary *state = @{
        @"formatVersion": @1,
        @"identifier": self.pendingInstallIdentifier,
        @"plan": self.pendingInstallPlan,
        @"targetDirectory": self.pendingInstallDirectory,
        @"index": @(self.pendingInstallPlanIndex)
    };
    NSError *serializationError = nil;
    NSData *data = [NSJSONSerialization dataWithJSONObject:state options:0 error:&serializationError];
    if (!data) {
        NSLog(@"[ZLauncher] Could not persist the mod installation queue: %@", serializationError.localizedDescription);
        return NO;
    }
    [[NSUserDefaults standardUserDefaults] setObject:data forKey:ZLModInstallPlanDefaultsKey];
    [[NSUserDefaults standardUserDefaults] removeObjectForKey:ZLLegacyModrinthInstallPlanDefaultsKey];
    return YES;
}

- (void)clearPendingInstallPlan {
    [[NSUserDefaults standardUserDefaults] removeObjectForKey:ZLModInstallPlanDefaultsKey];
        [[NSUserDefaults standardUserDefaults] removeObjectForKey:ZLLegacyModrinthInstallPlanDefaultsKey];
    self.pendingInstallPlan = nil;
    self.pendingInstallDirectory = nil;
    self.pendingInstallIdentifier = nil;
    self.pendingInstallPlanIndex = 0;
    self.activeDownloadIdentifier = nil;
    self.installingDependencyPlan = NO;
    if (self.viewIfLoaded.window != nil) [self updateCatalogHeaderForCurrentMode];
}

- (void)downloadNextInstallPlanItem {
    if (!self.installingDependencyPlan || self.cancelledByUser) {
        [self finishDownloadWithTitle:nil message:nil];
        [self clearPendingInstallPlan];
        return;
    }

    if (self.pendingInstallPlanIndex >= self.pendingInstallPlan.count) {
        NSUInteger installedCount = self.pendingInstallPlan.count;
        [self clearPendingInstallPlan];
        [self finishDownloadWithTitle:@"Installation complete"
                               message:[NSString stringWithFormat:@"Installed and verified %lu mod file(s), including required dependencies.", (unsigned long)installedCount]];
        return;
    }

    NSDictionary *entry = self.pendingInstallPlan[self.pendingInstallPlanIndex];
    NSDictionary *file = [entry[@"file"] isKindOfClass:NSDictionary.class] ? entry[@"file"] : nil;
    NSString *targetPath = [entry[@"targetPath"] isKindOfClass:NSString.class] ? entry[@"targetPath"] : nil;
    NSString *filename = targetPath.lastPathComponent;
    NSString *gameDirectory = self.pendingInstallDirectory.stringByDeletingLastPathComponent;
    NSURL *downloadURL = [NSURL URLWithString:[file[@"url"] isKindOfClass:NSString.class] ? file[@"url"] : @""];

    if (!file || targetPath.length == 0 ||
        downloadURL == nil || ![downloadURL.scheme.lowercaseString isEqualToString:@"https"] ||
        ![ZLauncherGameDataUtils isPath:targetPath insideDirectory:gameDirectory] ||
        ZLauncherContentPathContainsSymlink(targetPath, gameDirectory)) {
        [self finishDownloadWithTitle:@"Install stopped"
                               message:[NSString stringWithFormat:@"%@ has an invalid URL or destination path.", filename ?: @"The selected file"]];
        [self clearPendingInstallPlan];
        return;
    }

    NSString *status = [NSString stringWithFormat:@"Downloading %lu of %lu: %@",
        (unsigned long)(self.pendingInstallPlanIndex + 1),
        (unsigned long)self.pendingInstallPlan.count,
        filename];
    self.downloadAlert.message = status;

    NSString *taskIdentifier = [NSString stringWithFormat:@"%@-%lu",
        self.pendingInstallIdentifier, (unsigned long)self.pendingInstallPlanIndex];
    self.activeDownloadIdentifier = taskIdentifier;
    NSDictionary *taskMetadata = @{
        @"kind": @"modrinth-install-plan",
        @"planIdentifier": self.pendingInstallIdentifier,
        @"planIndex": @(self.pendingInstallPlanIndex),
        @"targetPath": targetPath,
        @"gameDirectory": gameDirectory
    };

    NSDictionary *requestHeaders = @{};
    if ([entry[@"apiSource"] integerValue] == 2) {
        NSString *apiKey = [CurseForgeAPI storedAPIKey];
        if (apiKey.length == 0) {
            [self finishDownloadWithTitle:@"CurseForge authentication required"
                message:@"The approved CurseForge API key is missing. Add it again with the key icon, then retry the installation."];
            [self clearPendingInstallPlan];
            return;
        }
        requestHeaders = @{@"x-api-key": apiKey};
    }

    __weak typeof(self) weakSelf = self;
    [[ZLauncherBackgroundDownloadManager sharedManager]
        downloadURL:downloadURL
        headers:requestHeaders
        identifier:taskIdentifier
        metadata:taskMetadata
        completion:^(NSURL *location, NSHTTPURLResponse *response, NSError *error) {
        typeof(self) strongSelf = weakSelf;
        if (!strongSelf) return;

        ZLauncherBackgroundDownloadManager *downloadManager = [ZLauncherBackgroundDownloadManager sharedManager];
        if (strongSelf.cancelledByUser || error.code == NSURLErrorCancelled) {
            dispatch_async(dispatch_get_main_queue(), ^{
                [downloadManager removeDownloadRecordForIdentifier:taskIdentifier];
                strongSelf.activeDownloadIdentifier = nil;
                [strongSelf finishDownloadWithTitle:nil message:nil];
                [strongSelf clearPendingInstallPlan];
            });
            return;
        }

        if (error != nil || response == nil ||
            ![response.URL.scheme.lowercaseString isEqualToString:@"https"] ||
            response.statusCode < 200 || response.statusCode >= 300 ||
            location == nil) {
            dispatch_async(dispatch_get_main_queue(), ^{
                [downloadManager removeDownloadRecordForIdentifier:taskIdentifier];
                strongSelf.activeDownloadIdentifier = nil;
                NSString *reason = error.code == 401 && [entry[@"apiSource"] integerValue] == 2
                    ? @"CurseForge rejected the CDN API key (HTTP 401). Re-enter an approved key with the key icon, then retry."
                    : (error.localizedDescription ?: @"The server returned an invalid response.");
                [strongSelf finishDownloadWithTitle:@"Install stopped"
                                             message:[NSString stringWithFormat:@"Could not download %@: %@", filename, reason]];
                [strongSelf clearPendingInstallPlan];
            });
            return;
        }

        NSDictionary *hashes = [file[@"hashes"] isKindOfClass:NSDictionary.class] ? file[@"hashes"] : @{};
        NSString *verificationError = nil;
        if (![strongSelf verifyDownloadedFileAtPath:location.path hashes:hashes error:&verificationError]) {
            dispatch_async(dispatch_get_main_queue(), ^{
                [downloadManager removeDownloadRecordForIdentifier:taskIdentifier];
                strongSelf.activeDownloadIdentifier = nil;
                [strongSelf finishDownloadWithTitle:@"Checksum verification failed"
                                             message:[NSString stringWithFormat:@"%@ was not installed. %@",
                                                filename, verificationError ?: @"The provider did not supply a valid supported checksum."]];
                [strongSelf clearPendingInstallPlan];
            });
            return;
        }

        NSError *installError = nil;
        if (![strongSelf installDownloadedFileAtURL:location
                                             toPath:targetPath
                              withinGameDirectory:gameDirectory
                                             error:&installError]) {
            dispatch_async(dispatch_get_main_queue(), ^{
                [downloadManager removeDownloadRecordForIdentifier:taskIdentifier];
                strongSelf.activeDownloadIdentifier = nil;
                [strongSelf finishDownloadWithTitle:@"Install stopped"
                                             message:[NSString stringWithFormat:@"Could not safely install %@: %@",
                                                filename, installError.localizedDescription ?: @"File operation failed."]];
                [strongSelf clearPendingInstallPlan];
            });
            return;
        }

        dispatch_async(dispatch_get_main_queue(), ^{
            [downloadManager removeDownloadRecordForIdentifier:taskIdentifier];
            strongSelf.activeDownloadIdentifier = nil;
            strongSelf.pendingInstallPlanIndex += 1;
            if (![strongSelf persistPendingInstallPlan]) {
                [strongSelf finishDownloadWithTitle:@"Installation paused"
                                             message:@"The file was installed, but the remaining queue could not be saved. Re-open Content Library to continue manually."];
                [strongSelf clearPendingInstallPlan];
                return;
            }
            [strongSelf downloadNextInstallPlanItem];
        });
    }];
}

- (void)restorePendingInstallPlanIfNeeded {
    if (self.installingDependencyPlan || self.viewIfLoaded.window == nil) return;

    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    NSData *data = [defaults dataForKey:ZLModInstallPlanDefaultsKey];
    if (data.length == 0) {
        data = [defaults dataForKey:ZLLegacyModrinthInstallPlanDefaultsKey];
        if (data.length > 0) {
            [defaults setObject:data forKey:ZLModInstallPlanDefaultsKey];
            [defaults removeObjectForKey:ZLLegacyModrinthInstallPlanDefaultsKey];
        }
    }
    if (data.length == 0) return;

    id object = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
    if (![object isKindOfClass:NSDictionary.class]) {
        [defaults removeObjectForKey:ZLModInstallPlanDefaultsKey];
        [defaults removeObjectForKey:ZLLegacyModrinthInstallPlanDefaultsKey];
        return;
    }
    NSDictionary *state = object;
    NSArray *plan = [state[@"plan"] isKindOfClass:NSArray.class] ? state[@"plan"] : nil;
    NSString *identifier = [state[@"identifier"] isKindOfClass:NSString.class] ? state[@"identifier"] : nil;
    NSString *targetDirectory = [state[@"targetDirectory"] isKindOfClass:NSString.class] ? state[@"targetDirectory"] : nil;
    NSUInteger index = [state[@"index"] respondsToSelector:@selector(unsignedIntegerValue)]
        ? [state[@"index"] unsignedIntegerValue] : NSUIntegerMax;
    NSString *gameDirectory = targetDirectory.stringByDeletingLastPathComponent;

    if (plan.count == 0 || identifier.length == 0 ||
        ![ZLauncherGameDataUtils isPath:targetDirectory insideDirectory:gameDirectory] ||
        ZLauncherContentPathContainsSymlink(targetDirectory, gameDirectory) ||
        index > plan.count) {
        if (identifier.length > 0 && index < plan.count) {
            NSString *staleTaskIdentifier = [NSString stringWithFormat:@"%@-%lu", identifier, (unsigned long)index];
            [[ZLauncherBackgroundDownloadManager sharedManager] cancelDownloadWithIdentifier:staleTaskIdentifier];
            [[ZLauncherBackgroundDownloadManager sharedManager] removeDownloadRecordForIdentifier:staleTaskIdentifier];
        }
        [defaults removeObjectForKey:ZLModInstallPlanDefaultsKey];
        [defaults removeObjectForKey:ZLLegacyModrinthInstallPlanDefaultsKey];
        return;
    }

    self.pendingInstallPlan = plan;
    self.pendingInstallDirectory = targetDirectory;
    self.pendingInstallIdentifier = identifier;
    self.pendingInstallPlanIndex = index;
    self.cancelledByUser = NO;
    self.installingDependencyPlan = YES;

    self.downloadAlert = [UIAlertController
        alertControllerWithTitle:@"Resuming mod installation"
        message:@"Reconnecting to the background download queue…"
        preferredStyle:UIAlertControllerStyleAlert];
    __weak typeof(self) weakSelf = self;
    [self.downloadAlert addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:^(UIAlertAction *action) {
        weakSelf.cancelledByUser = YES;
        if (weakSelf.activeDownloadIdentifier.length > 0) {
            [[ZLauncherBackgroundDownloadManager sharedManager]
                cancelDownloadWithIdentifier:weakSelf.activeDownloadIdentifier];
        } else {
            [weakSelf downloadNextInstallPlanItem];
        }
    }]];
    [self presentViewController:self.downloadAlert animated:YES completion:^{
        [self downloadNextInstallPlanItem];
    }];
}

- (BOOL)appendCurseForgeFileToInstallPlan:(NSDictionary *)file
                                           modID:(NSNumber *)modID
                                  preferredFileID:(NSNumber *)preferredFileID
                                           title:(NSString *)title
                                     gameVersion:(NSString *)gameVersion
                                          loader:(NSString *)loader
                                         resolver:(CurseForgeAPI *)resolver
                                  targetDirectory:(NSString *)targetDirectory
                                         visited:(NSMutableSet<NSString *> *)visited
                                            plan:(NSMutableArray<NSDictionary *> *)plan
                                   errorMessage:(NSString **)errorMessage {
    if (![modID isKindOfClass:NSNumber.class] || modID.longLongValue <= 0 ||
        modID.longLongValue > 2147483647LL ||
        ![file isKindOfClass:NSDictionary.class] ||
        ![resolver isKindOfClass:CurseForgeAPI.class]) {
        if (errorMessage) *errorMessage = @"CurseForge returned an invalid dependency record.";
        return NO;
    }

    NSString *visitKey = preferredFileID != nil
        ? [NSString stringWithFormat:@"%@:%@", modID, preferredFileID]
        : modID.stringValue;
    if ([visited containsObject:visitKey]) return YES;
    if (visited.count >= 128) {
        if (errorMessage) *errorMessage = @"This CurseForge dependency graph is too large to install safely (limit: 128 mods).";
        return NO;
    }
    [visited addObject:visitKey];

    NSString *filename = [file[@"filename"] isKindOfClass:NSString.class]
        ? [file[@"filename"] lastPathComponent] : @"";
    NSDictionary *hashes = [file[@"hashes"] isKindOfClass:NSDictionary.class] ? file[@"hashes"] : @{};
    NSString *sha1 = [hashes[@"sha1"] isKindOfClass:NSString.class] ? hashes[@"sha1"] : @"";
    NSArray<NSString *> *gameVersions = [file[@"game_versions"] isKindOfClass:NSArray.class]
        ? file[@"game_versions"] : @[];
    if (filename.length == 0 || [filename isEqualToString:@"."] || [filename isEqualToString:@".."] ||
        [filename rangeOfCharacterFromSet:NSCharacterSet.controlCharacterSet].location != NSNotFound ||
        ![filename.pathExtension.lowercaseString isEqualToString:@"jar"] ||
        sha1.length != 40 || gameVersion.length == 0 || ![gameVersions containsObject:gameVersion]) {
        if (errorMessage) *errorMessage = [NSString stringWithFormat:@"%@ has no safe JAR file matching Minecraft %@.", title ?: @"A CurseForge mod", gameVersion ?: @"the selected version"];
        return NO;
    }

    NSString *gameDirectory = targetDirectory.stringByDeletingLastPathComponent;
    NSString *targetPath = [targetDirectory stringByAppendingPathComponent:filename];
    if (![ZLauncherGameDataUtils isPath:targetDirectory insideDirectory:gameDirectory] ||
        ![ZLauncherGameDataUtils isPath:targetPath insideDirectory:gameDirectory] ||
        ZLauncherContentPathContainsSymlink(targetDirectory, gameDirectory) ||
        ZLauncherContentPathContainsSymlink(targetPath, gameDirectory)) {
        if (errorMessage) *errorMessage = @"A CurseForge dependency destination is outside the selected profile or crosses a symbolic link.";
        return NO;
    }

    NSMutableDictionary *downloadableFile = [file mutableCopy];
    NSArray *dependencies = [downloadableFile[@"dependencies"] isKindOfClass:NSArray.class]
        ? downloadableFile[@"dependencies"] : @[];
    for (id candidate in dependencies) {
        if (![candidate isKindOfClass:NSDictionary.class]) continue;
        NSNumber *dependencyModID = [candidate[@"modId"] isKindOfClass:NSNumber.class]
            ? candidate[@"modId"] : nil;
        NSNumber *dependencyFileID = [candidate[@"fileId"] isKindOfClass:NSNumber.class]
            ? candidate[@"fileId"] : nil;
        if (dependencyModID == nil || dependencyModID.longLongValue <= 0 ||
            dependencyModID.longLongValue > 2147483647LL ||
            (dependencyFileID != nil && dependencyFileID.longLongValue <= 0)) {
            if (errorMessage) *errorMessage = [NSString stringWithFormat:@"%@ declares a required dependency with an invalid ID.", title ?: @"A CurseForge mod"];
            return NO;
        }

        NSDictionary *dependencyFile = [resolver loadCompatibleFileForModID:dependencyModID
                                                              preferredFileID:dependencyFileID
                                                                  gameVersion:gameVersion
                                                                       loader:loader];
        if (![dependencyFile isKindOfClass:NSDictionary.class]) {
            if (errorMessage) *errorMessage = resolver.lastError.localizedDescription ?: [NSString stringWithFormat:@"No compatible file was found for required CurseForge dependency #%@.", dependencyModID];
            return NO;
        }
        NSString *dependencyTitle = [NSString stringWithFormat:@"CurseForge dependency #%@", dependencyModID];
        if (![self appendCurseForgeFileToInstallPlan:dependencyFile
                                               modID:dependencyModID
                                      preferredFileID:dependencyFileID
                                               title:dependencyTitle
                                         gameVersion:gameVersion
                                              loader:loader
                                             resolver:resolver
                                      targetDirectory:targetDirectory
                                             visited:visited
                                                plan:plan
                                       errorMessage:errorMessage]) {
            return NO;
        }
    }

    for (NSDictionary *plannedEntry in plan) {
        if ([plannedEntry[@"targetPath"] isEqualToString:targetPath]) {
            NSDictionary *plannedFile = [plannedEntry[@"file"] isKindOfClass:NSDictionary.class]
                ? plannedEntry[@"file"] : @{};
            NSDictionary *plannedHashes = [plannedFile[@"hashes"] isKindOfClass:NSDictionary.class]
                ? plannedFile[@"hashes"] : @{};
            NSString *plannedSHA1 = [plannedHashes[@"sha1"] isKindOfClass:NSString.class]
                ? plannedHashes[@"sha1"] : @"";
            if (plannedSHA1.length > 0 &&
                [plannedSHA1 caseInsensitiveCompare:sha1] == NSOrderedSame) return YES;
            if (errorMessage) *errorMessage = [NSString stringWithFormat:@"Two CurseForge dependencies use the same filename (%@) but publish different file contents.", filename];
            return NO;
        }
    }

    if ([NSFileManager.defaultManager fileExistsAtPath:targetPath] &&
        [self verifyDownloadedFileAtPath:targetPath hashes:@{@"sha1":sha1} error:nil]) {
        return YES;
    }

    NSString *downloadURLString = [downloadableFile[@"url"] isKindOfClass:NSString.class]
        ? downloadableFile[@"url"] : @"";
    if (downloadURLString.length == 0) {
        NSNumber *fileID = [downloadableFile[@"fileId"] isKindOfClass:NSNumber.class]
            ? downloadableFile[@"fileId"] : nil;
        downloadURLString = [resolver downloadURLForModID:modID fileID:fileID] ?: @"";
    }
    NSURL *downloadURL = [NSURL URLWithString:downloadURLString];
    if (downloadURL == nil || ![downloadURL.scheme.lowercaseString isEqualToString:@"https"] ||
        downloadURL.host.length == 0 || downloadURL.user.length > 0 || downloadURL.password.length > 0) {
        if (errorMessage) *errorMessage = resolver.lastError.localizedDescription ?: [NSString stringWithFormat:@"%@ has no distributable HTTPS file URL.", title ?: filename];
        return NO;
    }
    downloadableFile[@"url"] = downloadURLString;

    [plan addObject:@{
        @"file": downloadableFile,
        @"title": title ?: filename,
        @"targetPath": targetPath,
        @"apiSource": @2
    }];
    return YES;
}

- (void)confirmInstallCurseForgeFile:(NSDictionary *)file
                               project:(NSDictionary *)project
                               version:(NSDictionary *)version {
    (void)version;
    if (self.isResolvingDependencyPlan || self.installingDependencyPlan ||
        self.activeDownloadTask != nil || self.downloadAlert != nil) {
        [self showError:@"Finish the current installation before starting another CurseForge install."];
        return;
    }

    NSDictionary *searchFilters = [project[@"zlauncher.searchFilters"] isKindOfClass:NSDictionary.class]
        ? project[@"zlauncher.searchFilters"] : @{};
    NSString *gameVersion = [searchFilters[@"mcVersion"] isKindOfClass:NSString.class]
        ? searchFilters[@"mcVersion"] : @"";
    NSString *loader = [searchFilters[@"loader"] isKindOfClass:NSString.class]
        ? searchFilters[@"loader"] : @"";
    NSString *rawProjectID = [project[@"id"] isKindOfClass:NSString.class] ? project[@"id"] : @"";
    if ([rawProjectID hasPrefix:@"curseforge:"]) {
        rawProjectID = [rawProjectID substringFromIndex:@"curseforge:".length];
    }
    NSCharacterSet *digits = NSCharacterSet.decimalDigitCharacterSet;
    NSNumber *modID = rawProjectID.length > 0 &&
        [rawProjectID rangeOfCharacterFromSet:digits.invertedSet].location == NSNotFound
        ? @((long long)rawProjectID.longLongValue) : nil;

    if (gameVersion.length == 0 || loader.length == 0 ||
        ![@[@"fabric", @"forge", @"neoforge", @"quilt"] containsObject:loader.lowercaseString] ||
        modID == nil || modID.longLongValue <= 0 || modID.longLongValue > 2147483647LL) {
        [self showError:@"Before installing from CurseForge, choose an exact Minecraft version and loader in the catalog filters. This prevents installing a mod for the wrong game profile."];
        return;
    }

    NSString *gameDirectory = [self gameDirectoryForSelectedProfile];
    if (gameDirectory.length == 0) {
        [self showError:@"The selected installation game-data directory is unavailable."];
        return;
    }
    NSString *targetDirectory = [[gameDirectory stringByAppendingPathComponent:@"mods"] stringByStandardizingPath];
    if (![ZLauncherGameDataUtils isPath:targetDirectory insideDirectory:gameDirectory] ||
        ZLauncherContentPathContainsSymlink(targetDirectory, gameDirectory)) {
        [self showError:@"The CurseForge mod destination is outside the selected installation or crosses a symbolic link."];
        return;
    }

    self.isResolvingDependencyPlan = YES;
    self.navigationItem.prompt = @"Resolving required CurseForge dependencies…";
    __weak typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        CurseForgeAPI *resolver = [CurseForgeAPI new];
        NSMutableArray<NSDictionary *> *plan = [NSMutableArray new];
        NSMutableSet<NSString *> *visited = [NSMutableSet new];
        NSString *dependencyError = nil;
        BOOL resolved = [weakSelf appendCurseForgeFileToInstallPlan:file
                                                              modID:modID
                                                     preferredFileID:nil
                                                              title:project[@"title"] ?: @"Selected CurseForge mod"
                                                        gameVersion:gameVersion
                                                             loader:loader
                                                            resolver:resolver
                                                     targetDirectory:targetDirectory
                                                            visited:visited
                                                               plan:plan
                                                      errorMessage:&dependencyError];
        dispatch_async(dispatch_get_main_queue(), ^{
            typeof(self) strongSelf = weakSelf;
            if (!strongSelf) return;
            strongSelf.isResolvingDependencyPlan = NO;
            strongSelf.navigationItem.prompt = nil;
            if (strongSelf.viewIfLoaded.window == nil) return;
            NSString *currentGameDirectory = [strongSelf gameDirectoryForSelectedProfile];
            if (![currentGameDirectory isEqualToString:gameDirectory]) {
                [strongSelf showError:@"The active installation changed while CurseForge dependencies were being resolved. Nothing was installed; open the intended profile and try again."];
                return;
            }
            if (!resolved) {
                [strongSelf showError:dependencyError ?: @"Could not resolve this CurseForge mod's required dependencies."];
                return;
            }
            if (plan.count == 0) {
                [strongSelf showMessage:@"Already installed" message:@"The selected CurseForge mod and all required dependencies are already installed and passed SHA-1 verification."];
                return;
            }
            [strongSelf presentInstallPlan:plan targetDirectory:targetDirectory];
        });
    });
}

- (void)confirmInstallFile:(NSDictionary *)file
                   project:(NSDictionary *)project
                   version:(NSDictionary *)version {
    if ([project[@"apiSource"] integerValue] == 2) {
        [self confirmInstallCurseForgeFile:file project:project version:version];
        return;
    }
    if ([self.projectType isEqualToString:@"mod"]) {
        [self prepareInstallPlanForFile:file project:project version:version];
        return;
    }

    NSString *rawFilename = [file[@"filename"] isKindOfClass:NSString.class] ? file[@"filename"] : @"";
    NSString *filename = rawFilename.lastPathComponent;
    if (filename.length == 0 || [filename isEqualToString:@"."] || [filename isEqualToString:@".."] ||
        [filename rangeOfCharacterFromSet:NSCharacterSet.controlCharacterSet].location != NSNotFound) {
        [self showError:@"The provider returned an unsafe filename. The file was not installed."];
        return;
    }
    NSString *extension = filename.pathExtension.lowercaseString;
    BOOL validFile = [self.projectType isEqualToString:@"resourcepack"]
        ? [extension isEqualToString:@"zip"]
        : [self.projectType isEqualToString:@"shader"] ? [extension isEqualToString:@"zip"] : NO;

    if (!validFile) {
        [self showError:[NSString stringWithFormat:@"The provider file is %@, but %@ projects need a ZIP file.",
            extension.length ? extension : @"unknown type", self.projectType]];
        return;
    }

    NSString *baseDirectory = [self gameDirectoryForSelectedProfile];
    if (baseDirectory.length == 0) {
        [self showError:@"The selected installation game-data directory is unavailable."];
        return;
    }
    NSString *targetDirectory = [baseDirectory stringByAppendingPathComponent:[self targetFolderName]];
    NSString *targetPath = [targetDirectory stringByAppendingPathComponent:filename];
    if (![ZLauncherGameDataUtils isPath:targetDirectory insideDirectory:baseDirectory] ||
        ![ZLauncherGameDataUtils isPath:targetPath insideDirectory:baseDirectory] ||
        ZLauncherContentPathContainsSymlink(targetDirectory, baseDirectory) ||
        ZLauncherContentPathContainsSymlink(targetPath, baseDirectory)) {
        [self showError:@"The content destination is outside the selected installation or crosses a symbolic link."];
        return;
    }

    BOOL fileAlreadyExists = [NSFileManager.defaultManager fileExistsAtPath:targetPath];
    NSString *confirmationTitle = fileAlreadyExists ? @"Replace existing file?" : @"Install this file?";
    NSString *confirmationMessage = [NSString stringWithFormat:@"%@\n\nDestination: %@", filename, targetDirectory];
    UIAlertController *confirmation = [UIAlertController
        alertControllerWithTitle:confirmationTitle
        message:confirmationMessage
        preferredStyle:UIAlertControllerStyleAlert];

    [confirmation addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    [confirmation addAction:[UIAlertAction actionWithTitle:fileAlreadyExists ? @"Replace" : @"Install" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        [self beginDownloadFile:file toPath:targetPath project:project gameDirectory:baseDirectory];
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
                withinGameDirectory:(NSString *)gameDirectory
                             error:(NSError **)error {
    NSFileManager *fileManager = NSFileManager.defaultManager;
    NSString *parentDirectory = targetPath.stringByDeletingLastPathComponent;
    if (gameDirectory.length == 0 ||
        ![ZLauncherGameDataUtils isPath:targetPath insideDirectory:gameDirectory] ||
        ![ZLauncherGameDataUtils isPath:parentDirectory insideDirectory:gameDirectory] ||
        ZLauncherContentPathContainsSymlink(targetPath, gameDirectory) ||
        ZLauncherContentPathContainsSymlink(parentDirectory, gameDirectory)) {
        if (error) *error = [NSError errorWithDomain:@"ZLauncherContentLibrary" code:20
            userInfo:@{NSLocalizedDescriptionKey:@"The content destination escaped the selected installation or crossed a symbolic link."}];
        return NO;
    }
    NSError *directoryError = nil;
    if (![fileManager createDirectoryAtPath:parentDirectory withIntermediateDirectories:YES attributes:nil error:&directoryError]) {
        if (error) *error = directoryError;
        return NO;
    }
    if (![ZLauncherGameDataUtils isPath:targetPath insideDirectory:gameDirectory] ||
        ZLauncherContentPathContainsSymlink(targetPath, gameDirectory) ||
        ZLauncherContentPathContainsSymlink(parentDirectory, gameDirectory)) {
        if (error) *error = [NSError errorWithDomain:@"ZLauncherContentLibrary" code:21
            userInfo:@{NSLocalizedDescriptionKey:@"The content destination changed during installation and is no longer safe."}];
        return NO;
    }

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

- (BOOL)persistPendingSingleDownloadState:(NSDictionary *)state {
    if (![state isKindOfClass:NSDictionary.class] ||
        ![NSJSONSerialization isValidJSONObject:state]) return NO;
    NSData *data = [NSJSONSerialization dataWithJSONObject:state options:0 error:nil];
    if (!data) return NO;
    [[NSUserDefaults standardUserDefaults] setObject:data forKey:@"zlauncher.pending-content-download"];
    return YES;
}

- (void)clearPendingSingleDownloadState {
    [[NSUserDefaults standardUserDefaults] removeObjectForKey:@"zlauncher.pending-content-download"];
    self.activeDownloadIdentifier = nil;
}

- (void)restorePendingSingleDownloadIfNeeded {
    if (self.installingDependencyPlan || self.activeDownloadIdentifier.length > 0 ||
        self.viewIfLoaded.window == nil) return;

    NSData *data = [[NSUserDefaults standardUserDefaults] dataForKey:@"zlauncher.pending-content-download"];
    if (data.length == 0) return;
    id object = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
    if (![object isKindOfClass:NSDictionary.class]) {
        [self clearPendingSingleDownloadState];
        return;
    }

    NSDictionary *state = object;
    NSDictionary *file = [state[@"file"] isKindOfClass:NSDictionary.class] ? state[@"file"] : nil;
    NSDictionary *project = [state[@"project"] isKindOfClass:NSDictionary.class] ? state[@"project"] : @{};
    NSString *identifier = [state[@"identifier"] isKindOfClass:NSString.class] ? state[@"identifier"] : nil;
    NSString *targetPath = [state[@"targetPath"] isKindOfClass:NSString.class] ? state[@"targetPath"] : nil;
    NSString *gameDirectory = [state[@"gameDirectory"] isKindOfClass:NSString.class] ? state[@"gameDirectory"] : nil;
    NSURL *url = [NSURL URLWithString:[file[@"url"] isKindOfClass:NSString.class] ? file[@"url"] : @""];

    if (!file || identifier.length == 0 || targetPath.length == 0 ||
        gameDirectory.length == 0 || ![url.scheme.lowercaseString isEqualToString:@"https"] ||
        ![ZLauncherGameDataUtils isPath:targetPath insideDirectory:gameDirectory] ||
        ZLauncherContentPathContainsSymlink(targetPath, gameDirectory)) {
        if (identifier.length > 0) {
            [[ZLauncherBackgroundDownloadManager sharedManager] cancelDownloadWithIdentifier:identifier];
            [[ZLauncherBackgroundDownloadManager sharedManager] removeDownloadRecordForIdentifier:identifier];
        }
        [self clearPendingSingleDownloadState];
        return;
    }

    [self startSingleContentDownload:file
                            project:project
                          targetPath:targetPath
                       gameDirectory:gameDirectory
                          identifier:identifier
                            resuming:YES];
}

- (void)startSingleContentDownload:(NSDictionary *)file
                           project:(NSDictionary *)project
                         targetPath:(NSString *)targetPath
                      gameDirectory:(NSString *)gameDirectory
                         identifier:(NSString *)identifier
                           resuming:(BOOL)resuming {
    NSURL *downloadURL = [NSURL URLWithString:[file[@"url"] isKindOfClass:NSString.class] ? file[@"url"] : @""];
    if (!downloadURL || ![downloadURL.scheme.lowercaseString isEqualToString:@"https"]) {
        [[ZLauncherBackgroundDownloadManager sharedManager] removeDownloadRecordForIdentifier:identifier];
        [self clearPendingSingleDownloadState];
        [self showError:@"The provider returned an invalid HTTPS download URL."];
        return;
    }

    NSDictionary *requestHeaders = @{};
    if ([project[@"apiSource"] integerValue] == 2) {
        NSString *apiKey = [CurseForgeAPI storedAPIKey];
        if (apiKey.length == 0) {
            [[ZLauncherBackgroundDownloadManager sharedManager] removeDownloadRecordForIdentifier:identifier];
            [self clearPendingSingleDownloadState];
            [self showError:@"The approved CurseForge API key is missing. Add it again with the key icon before downloading."];
            return;
        }
        requestHeaders = @{@"x-api-key": apiKey};
    }

    self.cancelledByUser = NO;
    self.activeDownloadIdentifier = identifier;
    self.downloadAlert = [UIAlertController
        alertControllerWithTitle:(resuming ? @"Resuming download" : @"Downloading")
        message:file[@"filename"] ?: @"Content file"
        preferredStyle:UIAlertControllerStyleAlert];

    __weak typeof(self) weakSelf = self;
    [self.downloadAlert addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:^(UIAlertAction *action) {
        weakSelf.cancelledByUser = YES;
        [[ZLauncherBackgroundDownloadManager sharedManager] cancelDownloadWithIdentifier:identifier];
        [weakSelf clearPendingSingleDownloadState];
        [weakSelf finishDownloadWithTitle:nil message:nil];
    }]];
    [self presentViewController:self.downloadAlert animated:YES completion:nil];

    [[ZLauncherBackgroundDownloadManager sharedManager]
        downloadURL:downloadURL
        headers:requestHeaders
        identifier:identifier
        metadata:@{@"kind":@"content-library-file",
                   @"targetPath":targetPath,
                   @"gameDirectory":gameDirectory,
                   @"filename":file[@"filename"] ?: targetPath.lastPathComponent}
        completion:^(NSURL *location, NSHTTPURLResponse *response, NSError *error) {
        typeof(self) strongSelf = weakSelf;
        if (!strongSelf) return;
        ZLauncherBackgroundDownloadManager *downloadManager = [ZLauncherBackgroundDownloadManager sharedManager];

        if (strongSelf.cancelledByUser || error.code == NSURLErrorCancelled) {
            dispatch_async(dispatch_get_main_queue(), ^{
                [downloadManager removeDownloadRecordForIdentifier:identifier];
                [strongSelf clearPendingSingleDownloadState];
                [strongSelf finishDownloadWithTitle:nil message:nil];
            });
            return;
        }

        if (error || !location || !response ||
            ![response.URL.scheme.lowercaseString isEqualToString:@"https"] ||
            response.statusCode < 200 || response.statusCode >= 300) {
            dispatch_async(dispatch_get_main_queue(), ^{
                [downloadManager removeDownloadRecordForIdentifier:identifier];
                [strongSelf clearPendingSingleDownloadState];
                NSString *failureMessage = error.code == 401 && [project[@"apiSource"] integerValue] == 2
                ? @"CurseForge rejected the CDN API key (HTTP 401). Re-enter an approved key with the key icon, then retry."
                : (error.localizedDescription ?: @"The provider returned an invalid HTTPS response.");
            [strongSelf finishDownloadWithTitle:@"Download failed" message:failureMessage];
            });
            return;
        }

        NSNumber *expectedSize = file[@"size"];
        NSDictionary *attributes = [NSFileManager.defaultManager attributesOfItemAtPath:location.path error:nil];
        unsigned long long actualSize = [attributes[NSFileSize] unsignedLongLongValue];
        if (expectedSize.unsignedLongLongValue > 0 &&
            actualSize != expectedSize.unsignedLongLongValue) {
            dispatch_async(dispatch_get_main_queue(), ^{
                [downloadManager removeDownloadRecordForIdentifier:identifier];
                [strongSelf clearPendingSingleDownloadState];
                [strongSelf finishDownloadWithTitle:@"Verification failed"
                                             message:@"The downloaded file size did not match the provider metadata."];
            });
            return;
        }

        NSDictionary *hashes = [file[@"hashes"] isKindOfClass:NSDictionary.class] ? file[@"hashes"] : @{};
        NSString *verificationError = nil;
        if (![strongSelf verifyDownloadedFileAtPath:location.path hashes:hashes error:&verificationError]) {
            dispatch_async(dispatch_get_main_queue(), ^{
                [downloadManager removeDownloadRecordForIdentifier:identifier];
                [strongSelf clearPendingSingleDownloadState];
                [strongSelf finishDownloadWithTitle:@"Verification failed"
                                             message:verificationError ?: @"The downloaded file could not be verified. It was not installed."];
            });
            return;
        }

        NSError *moveError = nil;
        if (![strongSelf installDownloadedFileAtURL:location
                                             toPath:targetPath
                              withinGameDirectory:gameDirectory
                                             error:&moveError]) {
            dispatch_async(dispatch_get_main_queue(), ^{
                [downloadManager removeDownloadRecordForIdentifier:identifier];
                [strongSelf clearPendingSingleDownloadState];
                [strongSelf finishDownloadWithTitle:@"Install failed"
                                             message:moveError.localizedDescription ?: @"Could not move the downloaded file into the game folder."];
            });
            return;
        }

        dispatch_async(dispatch_get_main_queue(), ^{
            NSString *projectName = project[@"title"] ?: @"Content";
            [downloadManager removeDownloadRecordForIdentifier:identifier];
            [strongSelf clearPendingSingleDownloadState];
            [strongSelf finishDownloadWithTitle:@"Installed"
                                         message:[NSString stringWithFormat:@"%@ was installed into %@.",
                                                  projectName, targetPath.stringByDeletingLastPathComponent]];
        });
    }];
}

- (void)beginDownloadFile:(NSDictionary *)file
                   toPath:(NSString *)targetPath
                  project:(NSDictionary *)project
            gameDirectory:(NSString *)gameDirectory {
    NSURL *downloadURL = [NSURL URLWithString:[file[@"url"] isKindOfClass:NSString.class] ? file[@"url"] : @""];
    if (downloadURL == nil || ![downloadURL.scheme.lowercaseString isEqualToString:@"https"]) {
        [self showError:@"The provider returned an invalid download URL."];
        return;
    }

    NSError *directoryError = nil;
    NSString *directory = targetPath.stringByDeletingLastPathComponent;
    if (![ZLauncherGameDataUtils isPath:targetPath insideDirectory:gameDirectory] ||
        ZLauncherContentPathContainsSymlink(targetPath, gameDirectory) ||
        ![NSFileManager.defaultManager createDirectoryAtPath:directory
                                 withIntermediateDirectories:YES
                                                  attributes:nil
                                                       error:&directoryError]) {
        [self showError:directoryError.localizedDescription ?: @"The content destination is invalid or could not be created."];
        return;
    }

    NSString *identifier = NSUUID.UUID.UUIDString;
    NSDictionary *state = @{
        @"formatVersion":@1,
        @"identifier":identifier,
        @"file":file,
        @"project":project ?: @{},
        @"targetPath":targetPath,
        @"gameDirectory":gameDirectory
    };
    if (![self persistPendingSingleDownloadState:state]) {
        [self showError:@"Could not save the download task. No file was installed."];
        return;
    }

    [self startSingleContentDownload:file
                            project:project ?: @{}
                          targetPath:targetPath
                       gameDirectory:gameDirectory
                          identifier:identifier
                            resuming:NO];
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
