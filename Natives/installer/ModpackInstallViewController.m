#import "ModpackInstallViewController.h"
#import "UIKit+AFNetworking.h"
#import "modpack/ModrinthAPI.h"
#import "modpack/CurseForgeAPI.h"
#import "modpack/ModpackAPI.h"
#import "ZLauncherTheme.h"
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#include <math.h>

static NSString *ZLModpackCountText(NSNumber *number) {
    NSNumber *value = [number isKindOfClass:NSNumber.class] ? number : @0;
    return [NSNumberFormatter localizedStringFromNumber:value numberStyle:NSNumberFormatterDecimalStyle];
}

static NSString *ZLModpackJoinedValues(NSArray *values, NSUInteger limit) {
    if (![values isKindOfClass:NSArray.class] || values.count == 0) return @"Not provided";
    NSMutableArray<NSString *> *items = [NSMutableArray new];
    for (id value in values) {
        if (![value isKindOfClass:NSString.class] || [value length] == 0) continue;
        [items addObject:value];
        if (items.count >= limit) break;
    }
    if (items.count == 0) return @"Not provided";
    NSString *result = [items componentsJoinedByString:@" · "];
    if (values.count > items.count) result = [result stringByAppendingFormat:@"  +%lu", (unsigned long)(values.count - items.count)];
    return result;
}

static UILabel *ZLModpackLabel(NSString *text, CGFloat size, UIFontWeight weight, UIColor *color, NSUInteger lines) {
    UILabel *label = [UILabel new];
    label.translatesAutoresizingMaskIntoConstraints = NO;
    label.text = text ?: @"";
    label.font = [UIFont systemFontOfSize:size weight:weight];
    label.textColor = color;
    label.numberOfLines = (NSInteger)lines;
    label.lineBreakMode = NSLineBreakByTruncatingTail;
    return label;
}

@interface ZLModpackCardCell : UITableViewCell
@property(nonatomic, strong) UIImageView *projectIconView;
@property(nonatomic, strong) UILabel *titleLabel;
@property(nonatomic, strong) UILabel *authorLabel;
@property(nonatomic, strong) UILabel *summaryLabel;
@property(nonatomic, strong) UILabel *downloadLabel;
@property(nonatomic, strong) UIView *cardView;
- (void)configureWithProject:(NSDictionary *)project;
@end

@implementation ZLModpackCardCell

- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier {
    self = [super initWithStyle:style reuseIdentifier:reuseIdentifier];
    if (!self) return nil;

    self.backgroundColor = UIColor.clearColor;
    self.contentView.backgroundColor = UIColor.clearColor;
    self.selectionStyle = UITableViewCellSelectionStyleNone;

    self.cardView = [UIView new];
    self.cardView.translatesAutoresizingMaskIntoConstraints = NO;
    self.cardView.backgroundColor = ZLThemeSurfaceColor();
    self.cardView.layer.cornerRadius = 19.0;
    self.cardView.layer.cornerCurve = kCACornerCurveContinuous;
    self.cardView.layer.borderWidth = 1.0;
    self.cardView.layer.borderColor = ZLThemeOutlineColor().CGColor;
    [self.contentView addSubview:self.cardView];

    self.projectIconView = [UIImageView new];
    self.projectIconView.translatesAutoresizingMaskIntoConstraints = NO;
    self.projectIconView.contentMode = UIViewContentModeScaleAspectFill;
    self.projectIconView.clipsToBounds = YES;
    self.projectIconView.layer.cornerRadius = 15.0;
    self.projectIconView.layer.cornerCurve = kCACornerCurveContinuous;
    self.projectIconView.backgroundColor = ZLThemeSurfaceVariantColor();
    [self.cardView addSubview:self.projectIconView];

    self.titleLabel = ZLModpackLabel(@"", 16.0, UIFontWeightBold, ZLThemeTextColor(), 2);
    self.authorLabel = ZLModpackLabel(@"", 12.5, UIFontWeightMedium, ZLThemeSecondaryTextColor(), 1);
    self.summaryLabel = ZLModpackLabel(@"", 13.0, UIFontWeightRegular, ZLThemeSecondaryTextColor(), 2);
    self.downloadLabel = ZLModpackLabel(@"", 11.5, UIFontWeightSemibold, ZLThemeAccentColor(), 1);

    UIStackView *metadata = [[UIStackView alloc] initWithArrangedSubviews:@[self.authorLabel, self.downloadLabel]];
    metadata.translatesAutoresizingMaskIntoConstraints = NO;
    metadata.axis = UILayoutConstraintAxisHorizontal;
    metadata.alignment = UIStackViewAlignmentCenter;
    metadata.spacing = 10.0;
    metadata.distribution = UIStackViewDistributionFillProportionally;

    UIStackView *textStack = [[UIStackView alloc] initWithArrangedSubviews:@[self.titleLabel, metadata, self.summaryLabel]];
    textStack.translatesAutoresizingMaskIntoConstraints = NO;
    textStack.axis = UILayoutConstraintAxisVertical;
    textStack.alignment = UIStackViewAlignmentLeading;
    textStack.spacing = 4.0;
    [self.cardView addSubview:textStack];

    UIImageView *chevron = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"chevron.right"]];
    chevron.translatesAutoresizingMaskIntoConstraints = NO;
    chevron.tintColor = ZLThemeSecondaryTextColor();
    chevron.contentMode = UIViewContentModeScaleAspectFit;
    [self.cardView addSubview:chevron];

    [NSLayoutConstraint activateConstraints:@[
        [self.cardView.leadingAnchor constraintEqualToAnchor:self.contentView.leadingAnchor constant:10.0],
        [self.cardView.trailingAnchor constraintEqualToAnchor:self.contentView.trailingAnchor constant:-10.0],
        [self.cardView.topAnchor constraintEqualToAnchor:self.contentView.topAnchor constant:6.0],
        [self.cardView.bottomAnchor constraintEqualToAnchor:self.contentView.bottomAnchor constant:-6.0],
        [self.projectIconView.leadingAnchor constraintEqualToAnchor:self.cardView.leadingAnchor constant:14.0],
        [self.projectIconView.topAnchor constraintEqualToAnchor:self.cardView.topAnchor constant:14.0],
        [self.projectIconView.widthAnchor constraintEqualToConstant:68.0],
        [self.projectIconView.heightAnchor constraintEqualToConstant:68.0],
        [chevron.trailingAnchor constraintEqualToAnchor:self.cardView.trailingAnchor constant:-13.0],
        [chevron.centerYAnchor constraintEqualToAnchor:self.cardView.centerYAnchor],
        [chevron.widthAnchor constraintEqualToConstant:11.0],
        [chevron.heightAnchor constraintEqualToConstant:17.0],
        [textStack.leadingAnchor constraintEqualToAnchor:self.projectIconView.trailingAnchor constant:13.0],
        [textStack.trailingAnchor constraintEqualToAnchor:chevron.leadingAnchor constant:-9.0],
        [textStack.topAnchor constraintEqualToAnchor:self.cardView.topAnchor constant:13.0],
        [textStack.bottomAnchor constraintLessThanOrEqualToAnchor:self.cardView.bottomAnchor constant:-12.0],
        [self.cardView.heightAnchor constraintGreaterThanOrEqualToConstant:112.0]
    ]];
    self.accessibilityTraits = UIAccessibilityTraitButton;
    return self;
}

- (void)prepareForReuse {
    [super prepareForReuse];
    self.projectIconView.image = [UIImage systemImageNamed:@"shippingbox.fill"];
}

- (void)configureWithProject:(NSDictionary *)project {
    NSString *title = [project[@"title"] isKindOfClass:NSString.class] ? project[@"title"] : @"Untitled modpack";
    NSString *author = [project[@"author"] isKindOfClass:NSString.class] && [project[@"author"] length] > 0 ? project[@"author"] : @"Unknown author";
    NSString *summary = [project[@"description"] isKindOfClass:NSString.class] ? project[@"description"] : @"No description provided.";
    self.titleLabel.text = title;
    self.authorLabel.text = [NSString stringWithFormat:@"by %@", author];
    self.summaryLabel.text = summary;
    self.downloadLabel.text = [NSString stringWithFormat:@"↓ %@ downloads", ZLModpackCountText(project[@"downloads"])];
    self.accessibilityLabel = [NSString stringWithFormat:@"%@, by %@. %@ downloads.", title, author, ZLModpackCountText(project[@"downloads"])];
    NSString *imageURL = [project[@"imageUrl"] isKindOfClass:NSString.class] ? project[@"imageUrl"] : @"";
    [self.projectIconView setImageWithURL:[NSURL URLWithString:imageURL] placeholderImage:[UIImage systemImageNamed:@"shippingbox.fill"]];
    self.cardView.backgroundColor = ZLThemeSurfaceColor();
    self.cardView.layer.borderColor = ZLThemeOutlineColor().CGColor;
    self.titleLabel.textColor = ZLThemeTextColor();
    self.authorLabel.textColor = ZLThemeSecondaryTextColor();
    self.summaryLabel.textColor = ZLThemeSecondaryTextColor();
    self.downloadLabel.textColor = ZLThemeAccentColor();
}

@end

@interface ZLModpackDetailViewController : UIViewController
@property(nonatomic, copy) NSDictionary *project;
@property(nonatomic, strong) UIImage *projectImage;
@property(nonatomic, copy) void (^onInstallVersion)(NSUInteger versionIndex);
- (instancetype)initWithProject:(NSDictionary *)project image:(UIImage *)image;
@end

@implementation ZLModpackDetailViewController

- (instancetype)initWithProject:(NSDictionary *)project image:(UIImage *)image {
    self = [super init];
    if (self) {
        _project = [project copy];
        _projectImage = image;
        self.title = @"Modpack details";
    }
    return self;
}

- (UIView *)cardWithContent:(UIView *)content {
    UIView *card = [UIView new];
    card.translatesAutoresizingMaskIntoConstraints = NO;
    card.backgroundColor = ZLThemeSurfaceColor();
    card.layer.cornerRadius = 18.0;
    card.layer.cornerCurve = kCACornerCurveContinuous;
    card.layer.borderWidth = 1.0;
    card.layer.borderColor = ZLThemeOutlineColor().CGColor;
    content.translatesAutoresizingMaskIntoConstraints = NO;
    [card addSubview:content];
    [NSLayoutConstraint activateConstraints:@[
        [content.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:15.0],
        [content.trailingAnchor constraintEqualToAnchor:card.trailingAnchor constant:-15.0],
        [content.topAnchor constraintEqualToAnchor:card.topAnchor constant:14.0],
        [content.bottomAnchor constraintEqualToAnchor:card.bottomAnchor constant:-14.0]
    ]];
    return card;
}

- (UIButton *)installButtonWithIndex:(NSUInteger)index {
    UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
    button.translatesAutoresizingMaskIntoConstraints = NO;
    [button setTitle:@"Install this version" forState:UIControlStateNormal];
    [button setImage:[UIImage systemImageNamed:@"arrow.down.circle.fill"] forState:UIControlStateNormal];
    button.tintColor = UIColor.whiteColor;
    [button setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
    button.titleLabel.font = [UIFont systemFontOfSize:14.0 weight:UIFontWeightBold];
    button.backgroundColor = ZLThemePrimaryColor();
    button.layer.cornerRadius = 13.0;
    button.layer.cornerCurve = kCACornerCurveContinuous;
    button.contentEdgeInsets = UIEdgeInsetsMake(11.0, 14.0, 11.0, 14.0);
    button.tag = (NSInteger)index;
    [button addTarget:self action:@selector(installVersion:) forControlEvents:UIControlEventTouchUpInside];
    button.accessibilityLabel = [NSString stringWithFormat:@"Install modpack version %lu", (unsigned long)(index + 1)];
    return button;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    ZLApplyThemeToViewController(self);
    self.view.backgroundColor = ZLThemeBackgroundColor();
    self.navigationItem.prompt = @"Choose a compatible release";

    UIScrollView *scroll = [UIScrollView new];
    scroll.translatesAutoresizingMaskIntoConstraints = NO;
    scroll.alwaysBounceVertical = YES;
    scroll.showsVerticalScrollIndicator = NO;
    [self.view addSubview:scroll];

    UIStackView *content = [[UIStackView alloc] init];
    content.translatesAutoresizingMaskIntoConstraints = NO;
    content.axis = UILayoutConstraintAxisVertical;
    content.spacing = 13.0;
    content.layoutMargins = UIEdgeInsetsMake(15.0, 15.0, 22.0, 15.0);
    content.layoutMarginsRelativeArrangement = YES;
    [scroll addSubview:content];

    UIImageView *icon = [UIImageView new];
    icon.translatesAutoresizingMaskIntoConstraints = NO;
    icon.contentMode = UIViewContentModeScaleAspectFill;
    icon.clipsToBounds = YES;
    icon.layer.cornerRadius = 18.0;
    icon.layer.cornerCurve = kCACornerCurveContinuous;
    icon.backgroundColor = ZLThemeSurfaceVariantColor();
    icon.image = self.projectImage ?: [UIImage systemImageNamed:@"shippingbox.fill"];
    [NSLayoutConstraint activateConstraints:@[
        [icon.widthAnchor constraintEqualToConstant:78.0],
        [icon.heightAnchor constraintEqualToConstant:78.0]
    ]];

    NSString *titleText = self.project[@"title"] ?: @"Untitled modpack";
    NSString *authorText = self.project[@"author"] ?: @"Unknown author";
    UILabel *title = ZLModpackLabel(titleText, 22.0, UIFontWeightBold, ZLThemeTextColor(), 2);
    UILabel *author = ZLModpackLabel([NSString stringWithFormat:@"by %@", authorText], 13.0, UIFontWeightMedium, ZLThemeSecondaryTextColor(), 1);
    UILabel *downloads = ZLModpackLabel([NSString stringWithFormat:@"↓ %@ downloads", ZLModpackCountText(self.project[@"downloads"])], 12.0, UIFontWeightSemibold, ZLThemeAccentColor(), 1);
    UIStackView *titleStack = [[UIStackView alloc] initWithArrangedSubviews:@[title, author, downloads]];
    titleStack.axis = UILayoutConstraintAxisVertical;
    titleStack.alignment = UIStackViewAlignmentLeading;
    titleStack.spacing = 4.0;
    UIStackView *hero = [[UIStackView alloc] initWithArrangedSubviews:@[icon, titleStack]];
    hero.translatesAutoresizingMaskIntoConstraints = NO;
    hero.axis = UILayoutConstraintAxisHorizontal;
    hero.alignment = UIStackViewAlignmentCenter;
    hero.spacing = 14.0;
    [content addArrangedSubview:hero];

    UILabel *summaryHeading = ZLModpackLabel(@"ABOUT THIS MODPACK", 11.0, UIFontWeightBold, ZLThemeSecondaryTextColor(), 1);
    UILabel *summary = ZLModpackLabel(self.project[@"description"] ?: @"No description provided.", 14.0, UIFontWeightRegular, ZLThemeTextColor(), 0);
    UIStackView *summaryStack = [[UIStackView alloc] initWithArrangedSubviews:@[summaryHeading, summary]];
    summaryStack.axis = UILayoutConstraintAxisVertical;
    summaryStack.spacing = 8.0;
    [content addArrangedSubview:[self cardWithContent:summaryStack]];

    NSArray<NSDictionary *> *versions = [self.project[@"versionDetails"] isKindOfClass:NSArray.class] ? self.project[@"versionDetails"] : @[];
    NSMutableOrderedSet<NSString *> *allGameVersions = [NSMutableOrderedSet orderedSet];
    NSMutableOrderedSet<NSString *> *allLoaders = [NSMutableOrderedSet orderedSet];
    for (NSDictionary *version in versions) {
        NSArray *gameVersions = [version[@"game_versions"] isKindOfClass:NSArray.class] ? version[@"game_versions"] : @[];
        NSArray *loaders = [version[@"loaders"] isKindOfClass:NSArray.class] ? version[@"loaders"] : @[];
        for (id value in gameVersions) if ([value isKindOfClass:NSString.class]) [allGameVersions addObject:value];
        for (id value in loaders) if ([value isKindOfClass:NSString.class]) [allLoaders addObject:value];
    }

    UILabel *compatibilityHeading = ZLModpackLabel(@"COMPATIBILITY", 11.0, UIFontWeightBold, ZLThemeSecondaryTextColor(), 1);
    UILabel *gameVersionsLabel = ZLModpackLabel([NSString stringWithFormat:@"Minecraft  ·  %@", ZLModpackJoinedValues(allGameVersions.array, 7)], 13.0, UIFontWeightMedium, ZLThemeTextColor(), 3);
    UILabel *loadersLabel = ZLModpackLabel([NSString stringWithFormat:@"Loaders  ·  %@", ZLModpackJoinedValues(allLoaders.array, 7)], 13.0, UIFontWeightMedium, ZLThemeTextColor(), 2);
    UIStackView *compatibilityStack = [[UIStackView alloc] initWithArrangedSubviews:@[compatibilityHeading, gameVersionsLabel, loadersLabel]];
    compatibilityStack.axis = UILayoutConstraintAxisVertical;
    compatibilityStack.spacing = 8.0;
    [content addArrangedSubview:[self cardWithContent:compatibilityStack]];

    UILabel *versionsHeading = ZLModpackLabel(@"AVAILABLE VERSIONS", 11.0, UIFontWeightBold, ZLThemeSecondaryTextColor(), 1);
    [content addArrangedSubview:versionsHeading];

    if (versions.count == 0) {
        UILabel *empty = ZLModpackLabel(@"No installable versions were returned by this provider for this project.", 14.0, UIFontWeightRegular, ZLThemeSecondaryTextColor(), 0);
        [content addArrangedSubview:[self cardWithContent:empty]];
    } else {
        [versions enumerateObjectsUsingBlock:^(NSDictionary *version, NSUInteger index, BOOL *stop) {
            NSString *versionName = version[@"name"] ?: version[@"version_number"] ?: @"Version";
            NSString *versionNumber = version[@"version_number"] ?: @"";
            NSArray *gameVersions = [version[@"game_versions"] isKindOfClass:NSArray.class] ? version[@"game_versions"] : @[];
            NSArray *loaders = [version[@"loaders"] isKindOfClass:NSArray.class] ? version[@"loaders"] : @[];
            NSDictionary *file = [version[@"primaryFile"] isKindOfClass:NSDictionary.class] ? version[@"primaryFile"] : @{};
            NSString *fileName = [file[@"filename"] isKindOfClass:NSString.class] ? file[@"filename"] : @"Package file";
            NSString *sizeText = [file[@"size"] isKindOfClass:NSNumber.class]
                ? [NSByteCountFormatter stringFromByteCount:[file[@"size"] longLongValue] countStyle:NSByteCountFormatterCountStyleFile]
                : @"Size not listed";

            UILabel *name = ZLModpackLabel(versionName, 15.0, UIFontWeightBold, ZLThemeTextColor(), 2);
            UILabel *number = ZLModpackLabel(versionNumber, 11.5, UIFontWeightMedium, ZLThemeSecondaryTextColor(), 1);
            UILabel *game = ZLModpackLabel([NSString stringWithFormat:@"Minecraft  ·  %@", ZLModpackJoinedValues(gameVersions, 5)], 12.5, UIFontWeightMedium, ZLThemeTextColor(), 2);
            UILabel *loader = ZLModpackLabel([NSString stringWithFormat:@"Loader  ·  %@", ZLModpackJoinedValues(loaders, 4)], 12.5, UIFontWeightMedium, ZLThemeTextColor(), 2);
            UILabel *fileInfo = ZLModpackLabel([NSString stringWithFormat:@"%@  ·  %@", fileName, sizeText], 11.5, UIFontWeightRegular, ZLThemeSecondaryTextColor(), 2);
            UIButton *install = [self installButtonWithIndex:index];

            UIStackView *versionStack = [[UIStackView alloc] initWithArrangedSubviews:@[name, number, game, loader, fileInfo, install]];
            versionStack.axis = UILayoutConstraintAxisVertical;
            versionStack.alignment = UIStackViewAlignmentLeading;
            versionStack.spacing = 7.0;
            [install.heightAnchor constraintGreaterThanOrEqualToConstant:42.0].active = YES;
            [content addArrangedSubview:[self cardWithContent:versionStack]];
        }];
    }

    [NSLayoutConstraint activateConstraints:@[
        [scroll.topAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.topAnchor],
        [scroll.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [scroll.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [scroll.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],
        [content.topAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.topAnchor],
        [content.leadingAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.leadingAnchor],
        [content.trailingAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.trailingAnchor],
        [content.bottomAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.bottomAnchor],
        [content.widthAnchor constraintEqualToAnchor:scroll.frameLayoutGuide.widthAnchor]
    ]];
}

- (void)installVersion:(UIButton *)sender {
    if (self.onInstallVersion) self.onInstallVersion((NSUInteger)sender.tag);
}

@end

@interface ModpackInstallViewController () <UISearchResultsUpdating, UIDocumentPickerDelegate>
@property(nonatomic, strong) UISearchController *searchController;
@property(nonatomic, strong) NSMutableArray<NSMutableDictionary *> *list;
@property(nonatomic, strong) NSMutableDictionary *filters;
@property(nonatomic, strong) ModpackAPI *activeAPI;
@property(nonatomic, strong) UISegmentedControl *providerSelector;
@property(nonatomic) BOOL showingCurseForge;
@property(nonatomic, strong) UIView *catalogHeader;
@property(nonatomic, strong) UIButton *versionFilterButton;
@property(nonatomic, strong) UIButton *loaderFilterButton;
@property(nonatomic, strong) UIButton *sortFilterButton;
@property(nonatomic, copy) NSString *errorMessage;
@property(nonatomic) NSUInteger searchGeneration;
@property(nonatomic) BOOL isLoading;
@property(nonatomic) BOOL isLoadingDetails;
@property(nonatomic) NSUInteger detailsGeneration;
@property(nonatomic) BOOL reachedLastPage;
@property(nonatomic) BOOL paginationFailed;
@property(nonatomic) BOOL isImportingArchive;
@end

@implementation ModpackInstallViewController

- (instancetype)init {
    self = [super initWithStyle:UITableViewStylePlain];
    if (self) self.title = @"Modpacks";
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    ZLApplyThemeToViewController(self);
    self.view.backgroundColor = ZLThemeBackgroundColor();
    self.tableView.backgroundColor = ZLThemeBackgroundColor();
    self.tableView.separatorStyle = UITableViewCellSeparatorStyleNone;
    self.tableView.rowHeight = 132.0;
    self.tableView.estimatedRowHeight = 140.0;
    self.tableView.contentInset = UIEdgeInsetsMake(5.0, 0.0, 18.0, 0.0);
    self.tableView.keyboardDismissMode = UIScrollViewKeyboardDismissModeInteractive;
    self.tableView.allowsSelection = YES;

    if (self.navigationController.presentingViewController != nil) {
        self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemClose
                                                                                               target:self
                                                                                               action:@selector(actionClose)];
    }
    UIBarButtonItem *refreshItem = [[UIBarButtonItem alloc] initWithImage:[UIImage systemImageNamed:@"arrow.clockwise"]
                                                                      style:UIBarButtonItemStylePlain
                                                                     target:self
                                                                     action:@selector(reloadModpacks)];
    refreshItem.accessibilityLabel = @"Refresh modpacks";
    UIBarButtonItem *importItem = [[UIBarButtonItem alloc] initWithImage:[UIImage systemImageNamed:@"doc.badge.plus"]
                                                                    style:UIBarButtonItemStylePlain
                                                                   target:self
                                                                   action:@selector(importLocalModpackArchive)];
    UIBarButtonItem *apiKeyItem = [[UIBarButtonItem alloc] initWithImage:[UIImage systemImageNamed:@"key.horizontal"]
                                                                  style:UIBarButtonItemStylePlain
                                                                 target:self
                                                                 action:@selector(manageCurseForgeAPIKey)];
    apiKeyItem.accessibilityLabel = @"Manage CurseForge API key";
    self.navigationItem.rightBarButtonItems = @[apiKeyItem, importItem, refreshItem];
    importItem.accessibilityLabel = @"Import ZIP, Modrinth or CurseForge modpack";

    self.searchController = [[UISearchController alloc] initWithSearchResultsController:nil];
    self.searchController.searchResultsUpdater = self;
    self.searchController.obscuresBackgroundDuringPresentation = NO;
    self.searchController.hidesNavigationBarDuringPresentation = NO;
    self.searchController.searchBar.placeholder = @"Search Modrinth modpacks";
    self.searchController.searchBar.tintColor = ZLThemePrimaryColor();
    self.navigationItem.searchController = self.searchController;
    self.definesPresentationContext = YES;

    self.activeAPI = [ModrinthAPI new];
    self.list = [NSMutableArray new];
    self.filters = [@{
        @"isModpack": @YES,
        @"projectType": @"modpack",
        @"name": @"",
        @"sort": @"relevance"
    } mutableCopy];

    [self buildCatalogHeader];
    [self updateFilterTitles];
    [self updateEmptyState];
    [self loadSearchResultsWithPrevList:NO];
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    if (self.catalogHeader && fabs(self.catalogHeader.frame.size.width - self.tableView.bounds.size.width) > 0.5) {
        CGRect frame = self.catalogHeader.frame;
        frame.size.width = self.tableView.bounds.size.width;
        self.catalogHeader.frame = frame;
        [self.catalogHeader setNeedsLayout];
        [self.catalogHeader layoutIfNeeded];
        self.tableView.tableHeaderView = self.catalogHeader;
    }
}

- (UIButton *)filterButtonWithSymbol:(NSString *)symbol action:(SEL)action {
    UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
    button.translatesAutoresizingMaskIntoConstraints = NO;
    button.backgroundColor = ZLThemeSurfaceColor();
    button.layer.cornerRadius = 14.0;
    button.layer.cornerCurve = kCACornerCurveContinuous;
    button.layer.borderWidth = 1.0;
    button.layer.borderColor = ZLThemeOutlineColor().CGColor;
    button.contentEdgeInsets = UIEdgeInsetsMake(9.0, 10.0, 9.0, 10.0);
    button.titleLabel.font = [UIFont systemFontOfSize:12.5 weight:UIFontWeightSemibold];
    button.tintColor = ZLThemeTextColor();
    [button setTitleColor:ZLThemeTextColor() forState:UIControlStateNormal];
    [button setImage:[UIImage systemImageNamed:symbol] forState:UIControlStateNormal];
    button.imageEdgeInsets = UIEdgeInsetsMake(0.0, -3.0, 0.0, 4.0);
    [button addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    return button;
}

- (void)buildCatalogHeader {
    UIView *header = [[UIView alloc] initWithFrame:CGRectMake(0.0, 0.0, self.tableView.bounds.size.width, 180.0)];
    header.backgroundColor = ZLThemeBackgroundColor();
    self.catalogHeader = header;

    self.providerSelector = [[UISegmentedControl alloc] initWithItems:@[@"Modrinth", @"CurseForge"]];
    self.providerSelector.translatesAutoresizingMaskIntoConstraints = NO;
    self.providerSelector.selectedSegmentIndex = self.showingCurseForge ? 1 : 0;
    self.providerSelector.tintColor = ZLThemePrimaryColor();
    [self.providerSelector addTarget:self action:@selector(changeProvider:) forControlEvents:UIControlEventValueChanged];
    [header addSubview:self.providerSelector];

    UILabel *eyebrow = ZLModpackLabel(self.showingCurseForge ? @"CURSEFORGE  /  MINECRAFT" : @"MODRINTH  /  MINECRAFT", 10.5, UIFontWeightBold, ZLThemeAccentColor(), 1);
    UILabel *title = ZLModpackLabel(@"Find your next world", 22.0, UIFontWeightBold, ZLThemeTextColor(), 1);
    UILabel *subtitle = ZLModpackLabel(@"Explore modpacks built by the Minecraft community.", 12.5, UIFontWeightRegular, ZLThemeSecondaryTextColor(), 2);

    UIStackView *heading = [[UIStackView alloc] initWithArrangedSubviews:@[eyebrow, title, subtitle]];
    heading.translatesAutoresizingMaskIntoConstraints = NO;
    heading.axis = UILayoutConstraintAxisVertical;
    heading.spacing = 3.0;
    [header addSubview:heading];

    self.versionFilterButton = [self filterButtonWithSymbol:@"gamecontroller" action:@selector(openVersionFilter:)];
    self.loaderFilterButton = [self filterButtonWithSymbol:@"puzzlepiece.extension" action:@selector(openLoaderFilter:)];
    self.sortFilterButton = [self filterButtonWithSymbol:@"arrow.up.arrow.down" action:@selector(openSortFilter:)];
    UIStackView *filters = [[UIStackView alloc] initWithArrangedSubviews:@[self.versionFilterButton, self.loaderFilterButton, self.sortFilterButton]];
    filters.translatesAutoresizingMaskIntoConstraints = NO;
    filters.axis = UILayoutConstraintAxisHorizontal;
    filters.alignment = UIStackViewAlignmentCenter;
    filters.distribution = UIStackViewDistributionFillEqually;
    filters.spacing = 7.0;
    [header addSubview:filters];

    [NSLayoutConstraint activateConstraints:@[
        [self.providerSelector.leadingAnchor constraintEqualToAnchor:header.leadingAnchor constant:15.0],
        [self.providerSelector.trailingAnchor constraintEqualToAnchor:header.trailingAnchor constant:-15.0],
        [self.providerSelector.topAnchor constraintEqualToAnchor:header.topAnchor constant:8.0],
        [self.providerSelector.heightAnchor constraintEqualToConstant:32.0],
        [heading.leadingAnchor constraintEqualToAnchor:header.leadingAnchor constant:15.0],
        [heading.trailingAnchor constraintEqualToAnchor:header.trailingAnchor constant:-15.0],
        [heading.topAnchor constraintEqualToAnchor:self.providerSelector.bottomAnchor constant:8.0],
        [filters.leadingAnchor constraintEqualToAnchor:header.leadingAnchor constant:15.0],
        [filters.trailingAnchor constraintEqualToAnchor:header.trailingAnchor constant:-15.0],
        [filters.topAnchor constraintEqualToAnchor:heading.bottomAnchor constant:10.0],
        [filters.heightAnchor constraintEqualToConstant:39.0]
    ]];
    self.tableView.tableHeaderView = header;
}


- (void)changeProvider:(UISegmentedControl *)sender {
    BOOL wantsCurseForge = sender.selectedSegmentIndex == 1;
    if (wantsCurseForge && ![CurseForgeAPI hasAPIKey]) {
        sender.selectedSegmentIndex = 0;
        [self manageCurseForgeAPIKey];
        return;
    }
    self.showingCurseForge = wantsCurseForge;
    self.searchController.searchBar.placeholder = wantsCurseForge
        ? @"Search CurseForge modpacks" : @"Search Modrinth modpacks";
    [self buildCatalogHeader];
    [self loadSearchResultsWithPrevList:NO];
}

- (void)manageCurseForgeAPIKey {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"CurseForge API key"
        message:@"Add your own approved CurseForge API key. Z Launcher stores it in iOS Keychain and does not display or log the saved value."
        preferredStyle:UIAlertControllerStyleAlert];
    [alert addTextFieldWithConfigurationHandler:^(UITextField *field) {
        field.placeholder = @"Paste API key";
        field.secureTextEntry = YES;
        field.autocapitalizationType = UITextAutocapitalizationTypeNone;
        field.autocorrectionType = UITextAutocorrectionTypeNo;
        field.spellCheckingType = UITextSpellCheckingTypeNo;
        field.textContentType = UITextContentTypeNone;
    }];
    [alert addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:@"Save key" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        NSString *value = alert.textFields.firstObject.text ?: @"";
        NSError *saveError = nil;
        if (![CurseForgeAPI saveAPIKey:value error:&saveError]) {
            UIAlertController *failure = [UIAlertController alertControllerWithTitle:@"Could not save API key"
                message:saveError.localizedDescription ?: @"iOS Keychain rejected this API key."
                preferredStyle:UIAlertControllerStyleAlert];
            [failure addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleCancel handler:nil]];
            [self presentViewController:failure animated:YES completion:nil];
            return;
        }
        self.showingCurseForge = YES;
        self.providerSelector.selectedSegmentIndex = 1;
        self.searchController.searchBar.placeholder = @"Search CurseForge modpacks";
        [self buildCatalogHeader];
        [self loadSearchResultsWithPrevList:NO];
    }]];
    if ([CurseForgeAPI hasAPIKey]) {
        [alert addAction:[UIAlertAction actionWithTitle:@"Remove saved key" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action) {
            [CurseForgeAPI removeAPIKey];
            if (self.showingCurseForge) {
                self.showingCurseForge = NO;
                self.providerSelector.selectedSegmentIndex = 0;
                self.searchController.searchBar.placeholder = @"Search Modrinth modpacks";
                [self buildCatalogHeader];
                [self loadSearchResultsWithPrevList:NO];
            }
        }]];
    }
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)updateFilterTitles {
    NSString *version = self.filters[@"mcVersion"];
    NSString *loader = self.filters[@"loader"];
    NSString *sort = self.filters[@"sort"];
    [self.versionFilterButton setTitle:version.length > 0 ? version : @"Any version" forState:UIControlStateNormal];
    [self.loaderFilterButton setTitle:loader.length > 0 ? loader.capitalizedString : @"Any loader" forState:UIControlStateNormal];
    NSDictionary *sortTitles = @{
        @"relevance": @"Relevant",
        @"downloads": @"Popular",
        @"follows": @"Following",
        @"newest": @"Newest",
        @"updated": @"Updated"
    };
    [self.sortFilterButton setTitle:sortTitles[sort] ?: @"Relevant" forState:UIControlStateNormal];
}

- (void)updateSearchResultsForSearchController:(UISearchController *)searchController {
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(runDebouncedSearch) object:nil];
    [self performSelector:@selector(runDebouncedSearch) withObject:nil afterDelay:0.4];
}

- (void)runDebouncedSearch {
    self.filters[@"name"] = self.searchController.searchBar.text ?: @"";
    [self loadSearchResultsWithPrevList:NO];
}


- (void)importLocalModpackArchive {
    if (self.isImportingArchive) return;
    self.isImportingArchive = YES;
    UTType *zipType = [UTType typeWithFilenameExtension:@"zip" conformingToType:UTTypeArchive];
    UTType *mrpackType = [UTType typeWithFilenameExtension:@"mrpack" conformingToType:UTTypeArchive];
    NSMutableArray<UTType *> *allowedTypes = [NSMutableArray new];
    if (zipType) [allowedTypes addObject:zipType];
    if (mrpackType) [allowedTypes addObject:mrpackType];
    if (allowedTypes.count == 0) {
        self.isImportingArchive = NO;
        [self presentImportError:@"This iOS version cannot open ZIP modpack files."];
        return;
    }
    UIDocumentPickerViewController *picker =
        [[UIDocumentPickerViewController alloc] initForOpeningContentTypes:allowedTypes asCopy:YES];
    picker.delegate = self;
    picker.allowsMultipleSelection = NO;
    picker.modalPresentationStyle = UIModalPresentationFormSheet;
    [self presentViewController:picker animated:YES completion:nil];
}

- (void)documentPickerWasCancelled:(UIDocumentPickerViewController *)controller {
    self.isImportingArchive = NO;
}

- (void)documentPicker:(UIDocumentPickerViewController *)controller didPickDocumentAtURL:(NSURL *)url {
    self.isImportingArchive = NO;
    if (![url isFileURL]) {
        [self presentImportError:@"The selected archive is not a local file."];
        return;
    }
    BOOL accessed = [url startAccessingSecurityScopedResource];
    NSString *extension = [@[@"zip", @"mrpack"] containsObject:url.pathExtension.lowercaseString]
        ? url.pathExtension.lowercaseString : @"zip";
    NSString *filename = [NSString stringWithFormat:@"zlauncher-import-%@.%@",
        NSUUID.UUID.UUIDString.lowercaseString, extension];
    NSURL *destinationURL = [NSURL fileURLWithPath:
        [NSTemporaryDirectory() stringByAppendingPathComponent:filename]];
    __block NSError *copyError = nil;
    __block BOOL copied = NO;
    NSFileCoordinator *coordinator = [[NSFileCoordinator alloc] initWithFilePresenter:nil];
    [coordinator coordinateReadingItemAtURL:url options:0 error:&copyError byAccessor:^(NSURL *coordinatedURL) {
        copied = [NSFileManager.defaultManager copyItemAtURL:coordinatedURL
                                                       toURL:destinationURL
                                                       error:&copyError];
    }];
    if (accessed) [url stopAccessingSecurityScopedResource];
    if (!copied || copyError) {
        [NSFileManager.defaultManager removeItemAtURL:destinationURL error:nil];
        [self presentImportError:copyError.localizedDescription ?: @"Could not copy the selected modpack archive."];
        return;
    }
    [self handoffImportedArchiveAtPath:destinationURL.path];
}

- (void)presentImportError:(NSString *)message {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Could not import modpack"
                                                                   message:message ?: @"The archive could not be opened."
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)handoffImportedArchiveAtPath:(NSString *)archivePath {
    if (archivePath.length == 0) {
        [self presentImportError:@"The copied modpack archive path is missing."];
        return;
    }
    void (^postImport)(void) = ^{
        [NSNotificationCenter.defaultCenter postNotificationName:@"ImportLocalModpackArchive"
                                                            object:nil
                                                          userInfo:@{@"archivePath": archivePath}];
    };
    UINavigationController *navigationController = self.navigationController;
    if (navigationController.presentingViewController != nil) {
        [navigationController dismissViewControllerAnimated:YES completion:postImport];
        return;
    }
    NSUInteger browserIndex = [navigationController.viewControllers indexOfObject:self];
    if (browserIndex != NSNotFound && browserIndex > 0) {
        UIViewController *destination = navigationController.viewControllers[browserIndex - 1];
        [navigationController popToViewController:destination animated:YES];
        id<UIViewControllerTransitionCoordinator> coordinator = navigationController.transitionCoordinator;
        if (coordinator) {
            [coordinator animateAlongsideTransition:nil completion:^(id<UIViewControllerTransitionCoordinatorContext> context) {
                postImport();
            }];
        } else {
            dispatch_async(dispatch_get_main_queue(), postImport);
        }
    } else {
        postImport();
    }
}

- (void)reloadModpacks {
    self.filters[@"name"] = self.searchController.searchBar.text ?: @"";
    [self loadSearchResultsWithPrevList:NO];
}

- (void)loadSearchResultsWithPrevList:(BOOL)previousPage {
    if (self.isLoadingDetails) return;
    if (previousPage && (self.isLoading || self.reachedLastPage)) return;
    self.isLoading = YES;
    NSUInteger generation = ++self.searchGeneration;
    NSDictionary *filterSnapshot = [self.filters copy];
    NSMutableArray *previousResults = previousPage ? self.list.mutableCopy : nil;
    BOOL useCurseForge = self.showingCurseForge;
    self.errorMessage = nil;
    if (!previousPage) {
        [self.list removeAllObjects];
        self.reachedLastPage = NO;
        self.paginationFailed = NO;
    } else {
        self.paginationFailed = NO;
    }
    [self updateEmptyState];
    self.tableView.allowsSelection = NO;

    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        ModpackAPI *api = useCurseForge ? (ModpackAPI *)[CurseForgeAPI new] : (ModpackAPI *)[ModrinthAPI new];
        NSMutableArray *loaded = [api searchModWithFilters:filterSnapshot previousPageResult:previousResults];
        NSError *requestError = api.lastError;
        BOOL reachedLastPage = api.reachedLastPage;
        dispatch_async(dispatch_get_main_queue(), ^{
            if (generation != self.searchGeneration) return;
            self.isLoading = NO;
            self.tableView.allowsSelection = !self.isLoadingDetails;
            if (loaded != nil) {
                self.list = loaded;
                self.activeAPI = api;
                self.reachedLastPage = reachedLastPage;
                self.errorMessage = nil;
                self.paginationFailed = NO;
            } else {
                NSString *providerName = useCurseForge ? @"CurseForge" : @"Modrinth";
                self.errorMessage = requestError.localizedDescription ?: [NSString stringWithFormat:@"%@ could not load modpacks. Check your connection and try again.", providerName];
                self.paginationFailed = previousPage;
            }
            [self.tableView reloadData];
            [self updateEmptyState];
            [self updatePaginationFooter];
        });
    });
}

- (void)updateEmptyState {
    if (self.list.count > 0) {
        self.tableView.backgroundView = nil;
        return;
    }

    UIView *container = [[UIView alloc] initWithFrame:self.tableView.bounds];
    container.backgroundColor = UIColor.clearColor;
    UIStackView *stack = [[UIStackView alloc] init];
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    stack.axis = UILayoutConstraintAxisVertical;
    stack.alignment = UIStackViewAlignmentCenter;
    stack.spacing = 9.0;

    UIImageView *icon = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:self.errorMessage.length > 0 ? @"wifi.exclamationmark" : @"shippingbox"]];
    icon.translatesAutoresizingMaskIntoConstraints = NO;
    icon.tintColor = ZLThemeSecondaryTextColor();
    [icon.widthAnchor constraintEqualToConstant:34.0].active = YES;
    [icon.heightAnchor constraintEqualToConstant:34.0].active = YES;

    NSString *providerName = self.showingCurseForge ? @"CurseForge" : @"Modrinth";
    NSString *headingText = self.isLoading ? @"Finding modpacks…" : (self.errorMessage.length > 0 ? @"Could not load modpacks" : @"A world of modpacks awaits");
    NSString *messageText = self.isLoading ? [NSString stringWithFormat:@"Connecting to %@ and loading the catalog.", providerName] :
        (self.errorMessage.length > 0 ? self.errorMessage : @"Search by name, Minecraft version or loader.");
    UILabel *heading = ZLModpackLabel(headingText, 16.0, UIFontWeightBold, ZLThemeTextColor(), 2);
    heading.textAlignment = NSTextAlignmentCenter;
    UILabel *message = ZLModpackLabel(messageText, 13.0, UIFontWeightRegular, ZLThemeSecondaryTextColor(), 0);
    message.textAlignment = NSTextAlignmentCenter;

    [stack addArrangedSubview:icon];
    [stack addArrangedSubview:heading];
    [stack addArrangedSubview:message];
    if (self.errorMessage.length > 0 && !self.isLoading) {
        UIButton *retry = [UIButton buttonWithType:UIButtonTypeSystem];
        [retry setTitle:@"Try again" forState:UIControlStateNormal];
        [retry setImage:[UIImage systemImageNamed:@"arrow.clockwise"] forState:UIControlStateNormal];
        retry.tintColor = ZLThemePrimaryColor();
        retry.titleLabel.font = [UIFont systemFontOfSize:14.0 weight:UIFontWeightBold];
        [retry addTarget:self action:@selector(reloadModpacks) forControlEvents:UIControlEventTouchUpInside];
        [stack addArrangedSubview:retry];
    }
    [container addSubview:stack];
    [NSLayoutConstraint activateConstraints:@[
        [stack.centerXAnchor constraintEqualToAnchor:container.centerXAnchor],
        [stack.centerYAnchor constraintEqualToAnchor:container.centerYAnchor],
        [stack.leadingAnchor constraintGreaterThanOrEqualToAnchor:container.leadingAnchor constant:28.0],
        [stack.trailingAnchor constraintLessThanOrEqualToAnchor:container.trailingAnchor constant:-28.0],
        [stack.widthAnchor constraintLessThanOrEqualToConstant:460.0]
    ]];
    self.tableView.backgroundView = container;
}

- (void)updatePaginationFooter {
    if (!self.paginationFailed || self.list.count == 0) {
        self.tableView.tableFooterView = [UIView new];
        return;
    }

    UIView *footer = [[UIView alloc] initWithFrame:CGRectMake(0.0, 0.0, self.tableView.bounds.size.width, 54.0)];
    UIButton *retry = [UIButton buttonWithType:UIButtonTypeSystem];
    retry.frame = CGRectMake(12.0, 4.0, MAX(180.0, footer.bounds.size.width - 24.0), 42.0);
    retry.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    [retry setTitle:@"Could not load more  ·  Tap to retry" forState:UIControlStateNormal];
    retry.titleLabel.font = [UIFont systemFontOfSize:13.0 weight:UIFontWeightSemibold];
    retry.tintColor = ZLThemePrimaryColor();
    [retry addTarget:self action:@selector(retryPagination) forControlEvents:UIControlEventTouchUpInside];
    [footer addSubview:retry];
    self.tableView.tableFooterView = footer;
}

- (void)retryPagination {
    if (!self.paginationFailed || self.isLoading || self.reachedLastPage) return;
    self.paginationFailed = NO;
    [self updatePaginationFooter];
    [self loadSearchResultsWithPrevList:YES];
}

- (void)openVersionFilter:(id)sender {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Minecraft version"
                                                                   message:@"Enter an exact Minecraft version, such as 1.20.1. Leave blank to show all versions."
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addTextFieldWithConfigurationHandler:^(UITextField *field) {
        field.placeholder = @"1.20.1";
        field.text = self.filters[@"mcVersion"];
        field.autocapitalizationType = UITextAutocapitalizationTypeNone;
        field.autocorrectionType = UITextAutocorrectionTypeNo;
        field.keyboardType = UIKeyboardTypeNumbersAndPunctuation;
    }];
    [alert addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:@"Clear" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action) {
        [self.filters removeObjectForKey:@"mcVersion"];
        [self updateFilterTitles];
        [self loadSearchResultsWithPrevList:NO];
    }]];
    [alert addAction:[UIAlertAction actionWithTitle:@"Apply" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        NSString *value = [alert.textFields.firstObject.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        if (value.length > 0) self.filters[@"mcVersion"] = value;
        else [self.filters removeObjectForKey:@"mcVersion"];
        [self updateFilterTitles];
        [self loadSearchResultsWithPrevList:NO];
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)openLoaderFilter:(id)sender {
    NSArray<NSDictionary *> *options = @[
        @{@"title": @"Any loader", @"value": @""},
        @{@"title": @"Fabric", @"value": @"fabric"},
        @{@"title": @"Forge", @"value": @"forge"},
        @{@"title": @"NeoForge", @"value": @"neoforge"},
        @{@"title": @"Quilt", @"value": @"quilt"}
    ];
    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:@"Mod loader"
                                                                   message:@"Filter modpacks by the loader used by the pack."
                                                            preferredStyle:UIAlertControllerStyleActionSheet];
    for (NSDictionary *option in options) {
        NSString *value = option[@"value"];
        NSString *title = [value isEqualToString:self.filters[@"loader"] ?: @""] ? [NSString stringWithFormat:@"✓ %@", option[@"title"]] : option[@"title"];
        [sheet addAction:[UIAlertAction actionWithTitle:title style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
            if (value.length > 0) self.filters[@"loader"] = value;
            else [self.filters removeObjectForKey:@"loader"];
            [self updateFilterTitles];
            [self loadSearchResultsWithPrevList:NO];
        }]];
    }
    [sheet addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    sheet.popoverPresentationController.sourceView = self.loaderFilterButton;
    sheet.popoverPresentationController.sourceRect = self.loaderFilterButton.bounds;
    [self presentViewController:sheet animated:YES completion:nil];
}

- (void)openSortFilter:(id)sender {
    NSArray<NSDictionary *> *options = @[
        @{@"title": @"Relevance", @"value": @"relevance"},
        @{@"title": @"Most downloads", @"value": @"downloads"},
        @{@"title": @"Most follows", @"value": @"follows"},
        @{@"title": @"Newest", @"value": @"newest"},
        @{@"title": @"Recently updated", @"value": @"updated"}
    ];
    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:@"Sort modpacks"
                                                                   message:self.showingCurseForge ? @"Choose how the CurseForge catalog should be ordered." : @"Choose how the Modrinth catalog should be ordered."
                                                            preferredStyle:UIAlertControllerStyleActionSheet];
    for (NSDictionary *option in options) {
        NSString *value = option[@"value"];
        NSString *title = [value isEqualToString:self.filters[@"sort"]] ? [NSString stringWithFormat:@"✓ %@", option[@"title"]] : option[@"title"];
        [sheet addAction:[UIAlertAction actionWithTitle:title style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
            self.filters[@"sort"] = value;
            [self updateFilterTitles];
            [self loadSearchResultsWithPrevList:NO];
        }]];
    }
    [sheet addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    sheet.popoverPresentationController.sourceView = self.sortFilterButton;
    sheet.popoverPresentationController.sourceRect = self.sortFilterButton.bounds;
    [self presentViewController:sheet animated:YES completion:nil];
}

- (void)actionClose {
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(runDebouncedSearch) object:nil];
    if (self.navigationController.presentingViewController != nil) {
        self.detailsGeneration += 1;
    self.isLoadingDetails = NO;
    [self.navigationController dismissViewControllerAnimated:YES completion:nil];
    } else {
        self.detailsGeneration += 1;
        self.isLoadingDetails = NO;
        [self.navigationController popViewControllerAnimated:YES];
    }
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    return 1;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return self.list.count;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    static NSString *identifier = @"ZLModpackCardCell";
    ZLModpackCardCell *cell = [tableView dequeueReusableCellWithIdentifier:identifier];
    if (!cell) cell = [[ZLModpackCardCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:identifier];
    if (indexPath.row < self.list.count) [cell configureWithProject:self.list[indexPath.row]];
    return cell;
}

- (void)tableView:(UITableView *)tableView willDisplayCell:(UITableViewCell *)cell forRowAtIndexPath:(NSIndexPath *)indexPath {
    if (self.list.count > 0 && !self.paginationFailed && indexPath.row >= (NSInteger)self.list.count - 3) {
        [self loadSearchResultsWithPrevList:YES];
    }
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (indexPath.row >= self.list.count || self.isLoading || self.isLoadingDetails) return;

    NSMutableDictionary *selectedProject = [self.list[indexPath.row] mutableCopy];
    ZLModpackCardCell *cell = (ZLModpackCardCell *)[tableView cellForRowAtIndexPath:indexPath];
    UIImage *selectedImage = [cell isKindOfClass:ZLModpackCardCell.class] ? cell.projectIconView.image : nil;
    self.isLoadingDetails = YES;
    BOOL useCurseForge = self.showingCurseForge;
    NSUInteger detailsGeneration = ++self.detailsGeneration;
    self.tableView.allowsSelection = NO;
    self.searchController.searchBar.userInteractionEnabled = NO;
    self.providerSelector.enabled = NO;
    self.versionFilterButton.enabled = NO;
    self.loaderFilterButton.enabled = NO;
    self.sortFilterButton.enabled = NO;
    for (UIBarButtonItem *item in self.navigationItem.rightBarButtonItems) item.enabled = NO;

    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        ModpackAPI *api = useCurseForge ? (ModpackAPI *)[CurseForgeAPI new] : (ModpackAPI *)[ModrinthAPI new];
        [api loadDetailsOfMod:selectedProject];
        NSError *requestError = api.lastError;
        dispatch_async(dispatch_get_main_queue(), ^{
            if (detailsGeneration != self.detailsGeneration) return;
            self.isLoadingDetails = NO;
            self.tableView.allowsSelection = !self.isLoading;
            self.searchController.searchBar.userInteractionEnabled = YES;
            self.providerSelector.enabled = YES;
            self.versionFilterButton.enabled = YES;
            self.loaderFilterButton.enabled = YES;
            self.sortFilterButton.enabled = YES;
            for (UIBarButtonItem *item in self.navigationItem.rightBarButtonItems) item.enabled = YES;
            if (![selectedProject[@"versionDetailsLoaded"] boolValue]) {
                [self presentLoadError:requestError];
                return;
            }
            self.activeAPI = api;
            ZLModpackDetailViewController *details = [[ZLModpackDetailViewController alloc] initWithProject:selectedProject image:selectedImage];
            __weak typeof(self) weakSelf = self;
            details.onInstallVersion = ^(NSUInteger versionIndex) {
                [weakSelf installProject:selectedProject image:selectedImage versionIndex:versionIndex];
            };
            [self.navigationController pushViewController:details animated:YES];
        });
    });
}

- (void)presentLoadError:(NSError *)error {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Could not load modpack details"
                                                                   message:error.localizedDescription ?: @"The selected provider did not return any installable versions."
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)installProject:(NSDictionary *)project image:(UIImage *)image versionIndex:(NSUInteger)versionIndex {
    NSArray *versions = [project[@"versionDetails"] isKindOfClass:NSArray.class] ? project[@"versionDetails"] : @[];
    if (versionIndex >= versions.count) {
        [self presentLoadError:nil];
        return;
    }

    if (image != nil) {
        NSString *iconPath = [NSTemporaryDirectory() stringByAppendingPathComponent:@"icon.png"];
        NSData *imageData = UIImagePNGRepresentation(image);
        if (imageData.length > 0) [imageData writeToFile:iconPath atomically:YES];
    }

    ModpackAPI *installer = self.activeAPI ?: (self.showingCurseForge ? (ModpackAPI *)[CurseForgeAPI new] : (ModpackAPI *)[ModrinthAPI new]);
    if (self.navigationController.presentingViewController != nil) {
        [self.navigationController dismissViewControllerAnimated:YES completion:^{
            [installer installModpackFromDetail:project atIndex:versionIndex];
        }];
    } else {
        NSUInteger browserIndex = [self.navigationController.viewControllers indexOfObject:self];
        if (browserIndex != NSNotFound && browserIndex > 0) {
            UIViewController *destination = self.navigationController.viewControllers[browserIndex - 1];
            [self.navigationController popToViewController:destination animated:YES];
            id<UIViewControllerTransitionCoordinator> coordinator = self.navigationController.transitionCoordinator;
            if (coordinator) {
                [coordinator animateAlongsideTransition:nil completion:^(id<UIViewControllerTransitionCoordinatorContext> context) {
                    [installer installModpackFromDetail:project atIndex:versionIndex];
                }];
            } else {
                dispatch_async(dispatch_get_main_queue(), ^{
                    [installer installModpackFromDetail:project atIndex:versionIndex];
                });
            }
        } else {
            [self.navigationController popViewControllerAnimated:YES];
            dispatch_async(dispatch_get_main_queue(), ^{
                [installer installModpackFromDetail:project atIndex:versionIndex];
            });
        }
    }
}

- (void)dealloc {
    [NSObject cancelPreviousPerformRequestsWithTarget:self];
}

@end
