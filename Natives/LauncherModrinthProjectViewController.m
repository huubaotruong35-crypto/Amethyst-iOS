#import "LauncherModrinthProjectViewController.h"
#import "UIImageView+AFNetworking.h"
#import "utils.h"
#import "ZLauncherTheme.h"

@interface LauncherModrinthProjectViewController ()
@property(nonatomic, copy) NSDictionary *project;
@property(nonatomic, strong) UIButton *favoriteButton;
@property(nonatomic, strong) UIButton *versionsButton;
@property(nonatomic, strong) UIButton *websiteButton;
@end

@implementation LauncherModrinthProjectViewController

- (instancetype)initWithProject:(NSDictionary *)project {
    self = [super init];
    if (self) {
        _project = [project copy];
        self.title = localize(@"zlauncher.project.details", nil);
    }
    return self;
}

- (UILabel *)labelWithText:(NSString *)text size:(CGFloat)size weight:(UIFontWeight)weight color:(UIColor *)color {
    UILabel *label = [UILabel new];
    label.translatesAutoresizingMaskIntoConstraints = NO;
    label.text = text ?: @"";
    label.font = [UIFont systemFontOfSize:size weight:weight];
    label.textColor = color;
    label.numberOfLines = 0;
    return label;
}

- (UIView *)sectionWithTitle:(NSString *)title content:(UIView *)content {
    UILabel *heading = [self labelWithText:title size:12.0 weight:UIFontWeightBold color:ZLThemeSecondaryTextColor()];
    UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:@[heading, content]];
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    stack.axis = UILayoutConstraintAxisVertical;
    stack.spacing = 8.0;

    UIView *container = [UIView new];
    container.translatesAutoresizingMaskIntoConstraints = NO;
    container.backgroundColor = ZLThemeSurfaceColor();
    container.layer.cornerRadius = 16.0;
    container.layer.cornerCurve = kCACornerCurveContinuous;
    [container addSubview:stack];
    [NSLayoutConstraint activateConstraints:@[
        [stack.topAnchor constraintEqualToAnchor:container.topAnchor constant:15.0],
        [stack.leadingAnchor constraintEqualToAnchor:container.leadingAnchor constant:15.0],
        [stack.trailingAnchor constraintEqualToAnchor:container.trailingAnchor constant:-15.0],
        [stack.bottomAnchor constraintEqualToAnchor:container.bottomAnchor constant:-15.0]
    ]];
    return container;
}

- (UIButton *)buttonWithTitle:(NSString *)title symbol:(NSString *)symbol primary:(BOOL)primary action:(SEL)action {
    UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
    button.translatesAutoresizingMaskIntoConstraints = NO;
    [button setTitle:title forState:UIControlStateNormal];
    [button setImage:[UIImage systemImageNamed:symbol] forState:UIControlStateNormal];
    button.titleLabel.font = [UIFont systemFontOfSize:15.0 weight:UIFontWeightSemibold];
    button.contentHorizontalAlignment = UIControlContentHorizontalAlignmentCenter;
    button.layer.cornerRadius = 15.0;
    button.layer.cornerCurve = kCACornerCurveContinuous;
    button.backgroundColor = primary ? ZLThemePrimaryColor() : ZLThemeSurfaceVariantColor();
    button.layer.borderWidth = primary ? 0.0 : 1.0;
    button.layer.borderColor = ZLThemeOutlineColor().CGColor;
    [button setTitleColor:primary ? UIColor.whiteColor : ZLThemeTextColor() forState:UIControlStateNormal];
    button.tintColor = primary ? UIColor.whiteColor : ZLThemeTextColor();
    button.contentEdgeInsets = UIEdgeInsetsMake(12.0, 12.0, 12.0, 12.0);
    [button addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    return button;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    ZLApplyThemeToViewController(self);
    self.view.backgroundColor = ZLThemeBackgroundColor();

    UIScrollView *scroll = [UIScrollView new];
    scroll.translatesAutoresizingMaskIntoConstraints = NO;
    scroll.alwaysBounceVertical = YES;
    scroll.showsVerticalScrollIndicator = NO;
    [self.view addSubview:scroll];

    UIStackView *content = [[UIStackView alloc] init];
    content.translatesAutoresizingMaskIntoConstraints = NO;
    content.axis = UILayoutConstraintAxisVertical;
    content.spacing = 14.0;
    [scroll addSubview:content];

    BOOL isCurseForge = [self.project[@"apiSource"] integerValue] == 2;
    NSString *providerName = isCurseForge ? @"CurseForge" : @"Modrinth";
    NSDictionary *details = [self.project[@"projectDetails"] isKindOfClass:NSDictionary.class] ? self.project[@"projectDetails"] : @{};
    UIImageView *icon = [UIImageView new];
    icon.translatesAutoresizingMaskIntoConstraints = NO;
    icon.contentMode = UIViewContentModeScaleAspectFill;
    icon.clipsToBounds = YES;
    icon.layer.cornerRadius = 18.0;
    icon.backgroundColor = ZLThemeSurfaceVariantColor();
    [NSLayoutConstraint activateConstraints:@[
        [icon.widthAnchor constraintEqualToConstant:82.0],
        [icon.heightAnchor constraintEqualToConstant:82.0]
    ]];
    NSString *imageURL = details[@"icon_url"] ?: self.project[@"imageUrl"];
    [icon setImageWithURL:[NSURL URLWithString:imageURL ?: @""] placeholderImage:[UIImage systemImageNamed:@"shippingbox.fill"]];

    UILabel *title = [self labelWithText:self.project[@"title"] ?: @"Untitled project"
                                    size:24.0 weight:UIFontWeightBold color:ZLThemeTextColor()];
    NSString *authorName = [self.project[@"author"] isKindOfClass:NSString.class] ? self.project[@"author"] : @"Unknown creator";
    UILabel *author = [self labelWithText:[NSString stringWithFormat:@"by %@", authorName]
                                     size:14.0 weight:UIFontWeightMedium color:ZLThemeSecondaryTextColor()];
    UIStackView *titleStack = [[UIStackView alloc] initWithArrangedSubviews:@[title, author]];
    titleStack.axis = UILayoutConstraintAxisVertical;
    titleStack.spacing = 5.0;
    UIStackView *hero = [[UIStackView alloc] initWithArrangedSubviews:@[icon, titleStack]];
    hero.axis = UILayoutConstraintAxisHorizontal;
    hero.alignment = UIStackViewAlignmentCenter;
    hero.spacing = 15.0;
    [content addArrangedSubview:hero];

    NSString *summary = self.project[@"description"] ?: @"";
    [content addArrangedSubview:[self sectionWithTitle:@"SUMMARY"
                                               content:[self labelWithText:summary size:15.0 weight:UIFontWeightRegular color:ZLThemeTextColor()]]];

    NSNumber *downloads = details[@"downloads"] ?: self.project[@"downloads"] ?: @0;
    NSNumber *followers = details[@"followers"] ?: @0;
    NSString *stats = isCurseForge
        ? [NSString stringWithFormat:@"%@ downloads · %@", [NSNumberFormatter localizedStringFromNumber:downloads numberStyle:NSNumberFormatterDecimalStyle], providerName]
        : [NSString stringWithFormat:@"%@ downloads   •   %@ followers",
            [NSNumberFormatter localizedStringFromNumber:downloads numberStyle:NSNumberFormatterDecimalStyle],
            [NSNumberFormatter localizedStringFromNumber:followers numberStyle:NSNumberFormatterDecimalStyle]];
    [content addArrangedSubview:[self sectionWithTitle:@"POPULARITY"
                                               content:[self labelWithText:stats size:15.0 weight:UIFontWeightMedium color:ZLThemeTextColor()]]];

    NSArray *categories = [details[@"categories"] isKindOfClass:NSArray.class] ? details[@"categories"] :
        ([self.project[@"categories"] isKindOfClass:NSArray.class] ? self.project[@"categories"] : @[]);
    NSString *categoryText = categories.count > 0 ? [categories componentsJoinedByString:@" · "] : @"Not provided by the project";
    [content addArrangedSubview:[self sectionWithTitle:@"CATEGORIES"
                                               content:[self labelWithText:categoryText size:14.0 weight:UIFontWeightRegular color:ZLThemeTextColor()]]];

    NSMutableOrderedSet<NSString *> *gameVersions = [NSMutableOrderedSet orderedSet];
    NSMutableOrderedSet<NSString *> *loaders = [NSMutableOrderedSet orderedSet];
    NSArray<NSDictionary *> *versions = [self.project[@"versionDetails"] isKindOfClass:NSArray.class] ? self.project[@"versionDetails"] : @[];
    for (NSDictionary *version in versions) {
        NSArray *supportedVersions = [version[@"game_versions"] isKindOfClass:NSArray.class] ? version[@"game_versions"] : @[];
        NSArray *supportedLoaders = [version[@"loaders"] isKindOfClass:NSArray.class] ? version[@"loaders"] : @[];
        for (id value in supportedVersions) if ([value isKindOfClass:NSString.class]) [gameVersions addObject:value];
        for (id value in supportedLoaders) if ([value isKindOfClass:NSString.class]) [loaders addObject:value];
    }
    NSString *versionText = gameVersions.count > 0 ? [[gameVersions array] componentsJoinedByString:@" · "] : @"Version compatibility unavailable";
    NSString *loaderText = loaders.count > 0 ? [[loaders array] componentsJoinedByString:@" · "] : @"Loader metadata unavailable";
    UIStackView *compatibility = [[UIStackView alloc] initWithArrangedSubviews:@[
        [self labelWithText:[NSString stringWithFormat:@"Minecraft: %@", versionText] size:14.0 weight:UIFontWeightRegular color:ZLThemeTextColor()],
        [self labelWithText:[NSString stringWithFormat:@"Loaders: %@", loaderText] size:14.0 weight:UIFontWeightRegular color:ZLThemeTextColor()]
    ]];
    compatibility.axis = UILayoutConstraintAxisVertical;
    compatibility.spacing = 7.0;
    [content addArrangedSubview:[self sectionWithTitle:@"COMPATIBILITY" content:compatibility]];

    if (isCurseForge) {
        NSString *website = [self.project[@"websiteUrl"] isKindOfClass:NSString.class] ? self.project[@"websiteUrl"] : @"";
        NSString *meta = [NSString stringWithFormat:@"Source: %@\nProject page: %@", providerName, website.length > 0 ? website : @"Not provided"];
        [content addArrangedSubview:[self sectionWithTitle:@"PROJECT INFORMATION"
            content:[self labelWithText:meta size:14.0 weight:UIFontWeightRegular color:ZLThemeTextColor()]]];
    } else {
        NSDictionary *license = [details[@"license"] isKindOfClass:NSDictionary.class] ? details[@"license"] : @{};
        NSString *licenseName = license[@"name"] ?: @"License not listed";
        NSString *clientSide = details[@"client_side"] ?: @"unknown";
        NSString *serverSide = details[@"server_side"] ?: @"unknown";
        NSString *meta = [NSString stringWithFormat:@"License: %@\nClient: %@  •  Server: %@", licenseName, clientSide, serverSide];
        [content addArrangedSubview:[self sectionWithTitle:@"PROJECT INFORMATION"
                                               content:[self labelWithText:meta size:14.0 weight:UIFontWeightRegular color:ZLThemeTextColor()]]];
    }

    NSString *body = [details[@"body"] isKindOfClass:NSString.class] ? details[@"body"] : @"";
    if (body.length > 0) {
        UITextView *descriptionView = [UITextView new];
        descriptionView.translatesAutoresizingMaskIntoConstraints = NO;
        descriptionView.text = body;
        descriptionView.font = [UIFont systemFontOfSize:14.0];
        descriptionView.textColor = ZLThemeTextColor();
        descriptionView.backgroundColor = UIColor.clearColor;
        descriptionView.editable = NO;
        descriptionView.scrollEnabled = NO;
        descriptionView.selectable = YES;
        [descriptionView.heightAnchor constraintGreaterThanOrEqualToConstant:90.0].active = YES;
        [content addArrangedSubview:[self sectionWithTitle:@"DESCRIPTION" content:descriptionView]];
    }

    self.favoriteButton = [self buttonWithTitle:@"" symbol:@"star" primary:NO action:@selector(toggleFavorite:)];
    self.versionsButton = [self buttonWithTitle:@"Choose version" symbol:@"arrow.down.circle.fill" primary:YES action:@selector(chooseVersion:)];
    self.versionsButton.enabled = [self.project[@"versionDetailsLoaded"] boolValue] && versions.count > 0;
    self.versionsButton.alpha = self.versionsButton.enabled ? 1.0 : 0.45;
    UIStackView *actions = [[UIStackView alloc] initWithArrangedSubviews:@[self.favoriteButton, self.versionsButton]];
    actions.axis = UILayoutConstraintAxisHorizontal;
    actions.spacing = 10.0;
    actions.distribution = UIStackViewDistributionFillEqually;
    [content addArrangedSubview:actions];
    [self refreshFavoriteButton];

    NSString *websiteString = isCurseForge
        ? ([self.project[@"websiteUrl"] isKindOfClass:NSString.class] ? self.project[@"websiteUrl"] : @"")
        : ([details[@"source_url"] isKindOfClass:NSString.class] ? details[@"source_url"] : @"");
    NSURL *websiteURL = [NSURL URLWithString:websiteString];
    if ([websiteURL.scheme.lowercaseString isEqualToString:@"https"] && websiteURL.host.length > 0) {
        self.websiteButton = [self buttonWithTitle:@"Open project page" symbol:@"arrow.up.right.square" primary:NO action:@selector(openProjectWebsite:)];
        [content addArrangedSubview:self.websiteButton];
    }

    [NSLayoutConstraint activateConstraints:@[
        [scroll.topAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.topAnchor],
        [scroll.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [scroll.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [scroll.bottomAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.bottomAnchor],
        [content.topAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.topAnchor constant:18.0],
        [content.leadingAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.leadingAnchor constant:18.0],
        [content.trailingAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.trailingAnchor constant:-18.0],
        [content.bottomAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.bottomAnchor constant:-22.0],
        [content.widthAnchor constraintEqualToAnchor:scroll.frameLayoutGuide.widthAnchor constant:-36.0]
    ]];
}

- (void)refreshFavoriteButton {
    [self.favoriteButton setTitle:self.isFavorite ? @"Saved" : @"Save" forState:UIControlStateNormal];
    [self.favoriteButton setImage:[UIImage systemImageNamed:self.isFavorite ? @"star.fill" : @"star"] forState:UIControlStateNormal];
    self.favoriteButton.tintColor = self.isFavorite ? UIColor.systemYellowColor : ZLThemePrimaryColor();
}

- (void)toggleFavorite:(id)sender {
    self.isFavorite = !self.isFavorite;
    if (self.onFavoriteToggle) self.onFavoriteToggle(self.project);
    [self refreshFavoriteButton];
}

- (void)chooseVersion:(id)sender {
    if (self.onChooseVersions) self.onChooseVersions(self.project);
}

- (void)openProjectWebsite:(id)sender {
    BOOL isCurseForge = [self.project[@"apiSource"] integerValue] == 2;
    NSDictionary *details = [self.project[@"projectDetails"] isKindOfClass:NSDictionary.class] ? self.project[@"projectDetails"] : @{};
    NSString *value = isCurseForge
        ? ([self.project[@"websiteUrl"] isKindOfClass:NSString.class] ? self.project[@"websiteUrl"] : @"")
        : ([details[@"source_url"] isKindOfClass:NSString.class] ? details[@"source_url"] : @"");
    NSURL *url = [NSURL URLWithString:value];
    if ([url.scheme.lowercaseString isEqualToString:@"https"] && url.host.length > 0) {
        [UIApplication.sharedApplication openURL:url options:@{} completionHandler:nil];
    }
}

@end
