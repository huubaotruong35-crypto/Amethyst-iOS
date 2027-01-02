#import "authenticator/BaseAuthenticator.h"
#import "LauncherMenuViewController.h"
#import "LauncherNavigationController.h"
#import "LauncherNewsViewController.h"
#import "LauncherPreferences.h"
#import "LauncherPrefManageJREViewController.h"
#import "LauncherWorldManagerViewController.h"
#import "LauncherFileManagerViewController.h"
#import "LauncherServerManagerViewController.h"
#import "LauncherDiagnosticsViewController.h"
#import "ZLauncherGameDataUtils.h"
#import "PLProfiles.h"
#import "utils.h"
#import "ZLauncherTheme.h"
#include <stdlib.h>

@interface LauncherNewsViewController ()
@property(nonatomic, strong) UIScrollView *dashboardScrollView;
@property(nonatomic, strong) UILabel *installationNameLabel;
@property(nonatomic, strong) UILabel *installationVersionLabel;
@property(nonatomic, strong) UILabel *accountStatusLabel;
@property(nonatomic, strong) UILabel *jitStatusLabel;
@property(nonatomic, strong) UILabel *javaRuntimeStatusLabel;
@property(nonatomic, strong) UILabel *rendererStatusLabel;
@property(nonatomic, strong) UILabel *deviceReadinessLabel;
@property(nonatomic, strong) CAGradientLayer *heroGradientLayer;
@end

@implementation LauncherNewsViewController

- (id)init {
    self = [super init];
    if (self) {
        self.title = @"Home";
    }
    return self;
}

- (NSString *)imageName {
    return @"house.fill";
}

- (UILabel *)labelWithText:(NSString *)text
                      size:(CGFloat)size
                    weight:(UIFontWeight)weight
                     color:(UIColor *)color {
    UILabel *label = [UILabel new];
    label.translatesAutoresizingMaskIntoConstraints = NO;
    label.text = text;
    label.font = [UIFont systemFontOfSize:size weight:weight];
    label.textColor = color;
    label.numberOfLines = 0;
    return label;
}

- (UIView *)cardWithContent:(UIView *)content {
    UIView *card = [UIView new];
    card.translatesAutoresizingMaskIntoConstraints = NO;
    card.backgroundColor = ZLThemeSurfaceColor();
    card.layer.cornerRadius = 22.0;
    card.layer.shadowColor = ZLThemeShadowColor().CGColor;
    card.layer.shadowOpacity = 1.0;
    card.layer.shadowRadius = 12.0;
    card.layer.shadowOffset = CGSizeMake(0.0, 5.0);
    card.layer.cornerCurve = kCACornerCurveContinuous;
    card.layer.borderWidth = 1.0;
    card.layer.borderColor = ZLThemeOutlineColor().CGColor;

    content.translatesAutoresizingMaskIntoConstraints = NO;
    [card addSubview:content];
    [NSLayoutConstraint activateConstraints:@[
        [content.topAnchor constraintEqualToAnchor:card.topAnchor constant:18.0],
        [content.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:18.0],
        [content.trailingAnchor constraintEqualToAnchor:card.trailingAnchor constant:-18.0],
        [content.bottomAnchor constraintEqualToAnchor:card.bottomAnchor constant:-18.0]
    ]];
    return card;
}

- (UIButton *)buttonWithTitle:(NSString *)title
                       symbol:(NSString *)symbol
                      primary:(BOOL)primary
                       action:(SEL)action {
    UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
    button.translatesAutoresizingMaskIntoConstraints = NO;
    [button setTitle:title forState:UIControlStateNormal];
    [button setImage:[UIImage systemImageNamed:symbol] forState:UIControlStateNormal];
    button.titleLabel.font = [UIFont systemFontOfSize:15.0 weight:UIFontWeightSemibold];
    button.contentHorizontalAlignment = UIControlContentHorizontalAlignmentCenter;
    button.semanticContentAttribute = UISemanticContentAttributeForceLeftToRight;
    button.imageEdgeInsets = UIEdgeInsetsMake(0, -6, 0, 6);
    button.layer.cornerRadius = 16.0;
    button.layer.cornerCurve = kCACornerCurveContinuous;
    button.backgroundColor = primary ? ZLThemePrimaryColor() : ZLThemeSurfaceVariantColor();
    [button setTitleColor:primary ? UIColor.whiteColor : ZLThemeTextColor() forState:UIControlStateNormal];
    button.tintColor = primary ? UIColor.whiteColor : ZLThemeTextColor();
    button.contentEdgeInsets = UIEdgeInsetsMake(14.0, 17.0, 14.0, 17.0);
    button.layer.borderWidth = primary ? 0.0 : 1.0;
    button.layer.borderColor = ZLThemeOutlineColor().CGColor;
    [button addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    return button;
}

- (NSArray *)heroGradientColors {
    UIColor *primaryColor = [ZLThemePrimaryColor() resolvedColorWithTraitCollection:self.traitCollection];
    UIColor *accentColor = [ZLThemeAccentColor() resolvedColorWithTraitCollection:self.traitCollection];
    UIColor *depthColor = [[UIColor colorWithRed:0.10 green:0.17 blue:0.29 alpha:1.0]
        resolvedColorWithTraitCollection:self.traitCollection];

    return @[
        (__bridge id)primaryColor.CGColor,
        (__bridge id)accentColor.CGColor,
        (__bridge id)depthColor.CGColor
    ];
}

- (void)viewDidLoad {
    [super viewDidLoad];

    ZLApplyThemeToViewController(self);
    self.view.backgroundColor = ZLThemeBackgroundColor();

    UINavigationController *masterNavigation = self.splitViewController.viewControllers.firstObject;
    LauncherMenuViewController *menu = (LauncherMenuViewController *)masterNavigation.viewControllers.firstObject;
    self.navigationItem.leftBarButtonItem = self.splitViewController.displayModeButtonItem;
    self.navigationItem.rightBarButtonItem = [menu drawAccountButton];
    self.navigationItem.leftItemsSupplementBackButton = YES;

    self.dashboardScrollView = [UIScrollView new];
    self.dashboardScrollView.translatesAutoresizingMaskIntoConstraints = NO;
    self.dashboardScrollView.alwaysBounceVertical = YES;
    self.dashboardScrollView.showsVerticalScrollIndicator = NO;
    UIRefreshControl *dashboardRefresh = [UIRefreshControl new];
    dashboardRefresh.tintColor = ZLThemePrimaryColor();
    [dashboardRefresh addTarget:self action:@selector(refreshDashboardFromPull:)
               forControlEvents:UIControlEventValueChanged];
    self.dashboardScrollView.refreshControl = dashboardRefresh;
    [self.view addSubview:self.dashboardScrollView];

    UIStackView *contentStack = [[UIStackView alloc] init];
    contentStack.translatesAutoresizingMaskIntoConstraints = NO;
    contentStack.axis = UILayoutConstraintAxisVertical;
    contentStack.spacing = 16.0;
    contentStack.alignment = UIStackViewAlignmentFill;
    [self.dashboardScrollView addSubview:contentStack];

    UILabel *eyebrow = [self labelWithText:@"Z LAUNCHER  /  MINECRAFT JAVA"
                                      size:11.0
                                    weight:UIFontWeightBold
                                     color:[UIColor.whiteColor colorWithAlphaComponent:0.82]];
    UILabel *headline = [self labelWithText:@"Your next world starts here."
                                       size:28.0
                                     weight:UIFontWeightBold
                                      color:UIColor.whiteColor];
    UILabel *intro = [self labelWithText:@"Choose an installation, hit Play, and get into Minecraft."
                                    size:14.0
                                  weight:UIFontWeightMedium
                                   color:[UIColor.whiteColor colorWithAlphaComponent:0.88]];

    UIImageView *brandLogo = [[UIImageView alloc] initWithImage:[UIImage imageNamed:@"AppLogo"]];
    brandLogo.translatesAutoresizingMaskIntoConstraints = NO;
    brandLogo.contentMode = UIViewContentModeScaleAspectFit;
    brandLogo.layer.cornerRadius = 9.0;
    brandLogo.layer.cornerCurve = kCACornerCurveContinuous;
    brandLogo.clipsToBounds = YES;
    [NSLayoutConstraint activateConstraints:@[
        [brandLogo.widthAnchor constraintEqualToConstant:32.0],
        [brandLogo.heightAnchor constraintEqualToConstant:32.0]
    ]];
    UIStackView *brandRow = [[UIStackView alloc] initWithArrangedSubviews:@[brandLogo, eyebrow]];
    brandRow.axis = UILayoutConstraintAxisHorizontal;
    brandRow.alignment = UIStackViewAlignmentCenter;
    brandRow.spacing = 10.0;

    UIStackView *headerStack = [[UIStackView alloc] initWithArrangedSubviews:@[brandRow, headline, intro]];
    headerStack.translatesAutoresizingMaskIntoConstraints = NO;
    headerStack.axis = UILayoutConstraintAxisVertical;
    headerStack.spacing = 8.0;

    UIView *heroCard = [UIView new];
    heroCard.translatesAutoresizingMaskIntoConstraints = NO;
    heroCard.backgroundColor = ZLThemePrimaryColor();
    heroCard.layer.cornerRadius = 27.0;
    heroCard.layer.cornerCurve = kCACornerCurveContinuous;
    heroCard.layer.borderWidth = 1.0;
    heroCard.layer.borderColor = [UIColor.whiteColor colorWithAlphaComponent:0.18].CGColor;
    heroCard.clipsToBounds = YES;

    self.heroGradientLayer = [CAGradientLayer layer];
    self.heroGradientLayer.startPoint = CGPointMake(0.0, 0.0);
    self.heroGradientLayer.endPoint = CGPointMake(1.0, 1.0);
    self.heroGradientLayer.colors = [self heroGradientColors];
    [heroCard.layer insertSublayer:self.heroGradientLayer atIndex:0];

    UIImageView *heroMark = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"gamecontroller.fill"]];
    heroMark.translatesAutoresizingMaskIntoConstraints = NO;
    heroMark.contentMode = UIViewContentModeScaleAspectFit;
    heroMark.tintColor = UIColor.whiteColor;
    heroMark.alpha = 0.10;
    [heroCard addSubview:heroMark];
    [heroCard addSubview:headerStack];
    [NSLayoutConstraint activateConstraints:@[
        [headerStack.leadingAnchor constraintEqualToAnchor:heroCard.leadingAnchor constant:22.0],
        [headerStack.trailingAnchor constraintEqualToAnchor:heroCard.trailingAnchor constant:-22.0],
        [headerStack.topAnchor constraintEqualToAnchor:heroCard.topAnchor constant:22.0],
        [headerStack.bottomAnchor constraintEqualToAnchor:heroCard.bottomAnchor constant:-22.0],
        [heroMark.trailingAnchor constraintEqualToAnchor:heroCard.trailingAnchor constant:18.0],
        [heroMark.centerYAnchor constraintEqualToAnchor:heroCard.centerYAnchor],
        [heroMark.widthAnchor constraintEqualToConstant:124.0],
        [heroMark.heightAnchor constraintEqualToConstant:124.0]
    ]];
    [contentStack addArrangedSubview:heroCard];

    UIImageView *installationIcon = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"shippingbox.fill"]];
    installationIcon.translatesAutoresizingMaskIntoConstraints = NO;
    installationIcon.tintColor = ZLThemePrimaryColor();
    [NSLayoutConstraint activateConstraints:@[
        [installationIcon.widthAnchor constraintEqualToConstant:23.0],
        [installationIcon.heightAnchor constraintEqualToConstant:23.0]
    ]];

    UILabel *installationHeading = [self labelWithText:@"CURRENT INSTALLATION"
                                                   size:12.0
                                                 weight:UIFontWeightBold
                                                  color:UIColor.secondaryLabelColor];
    UIStackView *installationTitleRow = [[UIStackView alloc] initWithArrangedSubviews:@[installationIcon, installationHeading]];
    installationTitleRow.axis = UILayoutConstraintAxisHorizontal;
    installationTitleRow.alignment = UIStackViewAlignmentCenter;
    installationTitleRow.spacing = 9.0;

    self.installationNameLabel = [self labelWithText:@"Loading installation…"
                                                size:22.0
                                              weight:UIFontWeightBold
                                               color:UIColor.labelColor];
    self.installationVersionLabel = [self labelWithText:@""
                                                    size:14.0
                                                  weight:UIFontWeightMedium
                                                   color:UIColor.secondaryLabelColor];
    self.accountStatusLabel = [self labelWithText:@""
                                               size:13.0
                                             weight:UIFontWeightRegular
                                              color:UIColor.secondaryLabelColor];

    UIButton *playButton = [self buttonWithTitle:@"Play"
                                          symbol:@"play.fill"
                                         primary:YES
                                          action:@selector(playSelectedInstallation:)];
    UIButton *versionsButton = [self buttonWithTitle:@"Installations"
                                               symbol:@"square.stack.3d.up"
                                              primary:NO
                                               action:@selector(openInstallations:)];

    UIStackView *buttonRow = [[UIStackView alloc] initWithArrangedSubviews:@[playButton, versionsButton]];
    buttonRow.axis = UILayoutConstraintAxisHorizontal;
    buttonRow.spacing = 10.0;
    buttonRow.distribution = UIStackViewDistributionFillEqually;

    UIStackView *installationStack = [[UIStackView alloc] initWithArrangedSubviews:@[
        installationTitleRow,
        self.installationNameLabel,
        self.installationVersionLabel,
        self.accountStatusLabel,
        buttonRow
    ]];
    installationStack.translatesAutoresizingMaskIntoConstraints = NO;
    installationStack.axis = UILayoutConstraintAxisVertical;
    installationStack.spacing = 13.0;
    [contentStack addArrangedSubview:[self cardWithContent:installationStack]];

    UILabel *quickActionsTitle = [self labelWithText:@"QUICK ACCESS"
                                                size:12.0
                                              weight:UIFontWeightBold
                                               color:UIColor.secondaryLabelColor];
    [contentStack addArrangedSubview:quickActionsTitle];

    UIButton *settingsButton = [self buttonWithTitle:@"Settings"
                                               symbol:@"slider.horizontal.3"
                                              primary:NO
                                               action:@selector(openSettings:)];
    UIButton *controlsButton = [self buttonWithTitle:@"Touch controls"
                                               symbol:@"gamecontroller"
                                              primary:NO
                                               action:@selector(openControls:)];
    UIButton *diagnosticsButton = [self buttonWithTitle:@"Diagnostics"
                                                   symbol:@"stethoscope"
                                                  primary:NO
                                                   action:@selector(openDiagnostics:)];
    UIStackView *quickActions = [[UIStackView alloc] initWithArrangedSubviews:@[settingsButton, controlsButton, diagnosticsButton]];
    quickActions.axis = UILayoutConstraintAxisHorizontal;
    quickActions.spacing = 10.0;
    quickActions.distribution = UIStackViewDistributionFillEqually;
    [contentStack addArrangedSubview:quickActions];

    UIButton *worldsButton = [self buttonWithTitle:@"Worlds"
                                              symbol:@"globe.americas.fill"
                                             primary:NO
                                              action:@selector(openWorldManager:)];
    UIButton *filesButton = [self buttonWithTitle:@"Files"
                                             symbol:@"folder.fill"
                                            primary:NO
                                             action:@selector(openFileManager:)];
    UIButton *serversButton = [self buttonWithTitle:@"Servers"
                                               symbol:@"network"
                                              primary:NO
                                               action:@selector(openServerManager:)];
    UIStackView *worldTools = [[UIStackView alloc] initWithArrangedSubviews:@[worldsButton, filesButton, serversButton]];
    worldTools.axis = UILayoutConstraintAxisHorizontal;
    worldTools.spacing = 8.0;
    worldTools.distribution = UIStackViewDistributionFillEqually;
    [contentStack addArrangedSubview:worldTools];

    UIImageView *libraryIcon = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"square.grid.2x2.fill"]];
    libraryIcon.translatesAutoresizingMaskIntoConstraints = NO;
    libraryIcon.tintColor = ZLThemeAccentColor();
    [NSLayoutConstraint activateConstraints:@[
        [libraryIcon.widthAnchor constraintEqualToConstant:22.0],
        [libraryIcon.heightAnchor constraintEqualToConstant:22.0]
    ]];
    UILabel *libraryTitle = [self labelWithText:@"Content library"
                                           size:18.0
                                         weight:UIFontWeightBold
                                          color:UIColor.labelColor];
    UIStackView *libraryHeader = [[UIStackView alloc] initWithArrangedSubviews:@[libraryIcon, libraryTitle]];
    libraryHeader.axis = UILayoutConstraintAxisHorizontal;
    libraryHeader.alignment = UIStackViewAlignmentCenter;
    libraryHeader.spacing = 9.0;

    UILabel *libraryDescription = [self labelWithText:@"Browse Modrinth mods, resource packs and shaders, or search Minecraft mods on CurseForge with an approved API key. Modpacks use the existing Modrinth installer."
                                                  size:14.0
                                                weight:UIFontWeightRegular
                                                 color:UIColor.secondaryLabelColor];
    UIButton *browseLibraryButton = [self buttonWithTitle:@"Browse catalog"
                                                   symbol:@"magnifyingglass"
                                                  primary:NO
                                                   action:@selector(openContentLibrary:)];
    UIStackView *libraryStack = [[UIStackView alloc] initWithArrangedSubviews:@[
        libraryHeader,
        libraryDescription,
        browseLibraryButton
    ]];
    libraryStack.axis = UILayoutConstraintAxisVertical;
    libraryStack.spacing = 11.0;
    [contentStack addArrangedSubview:[self cardWithContent:libraryStack]];

    UIImageView *graphicsIcon = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"cpu.fill"]];
    graphicsIcon.translatesAutoresizingMaskIntoConstraints = NO;
    graphicsIcon.tintColor = ZLThemeAccentColor();
    [NSLayoutConstraint activateConstraints:@[
        [graphicsIcon.widthAnchor constraintEqualToConstant:22.0],
        [graphicsIcon.heightAnchor constraintEqualToConstant:22.0]
    ]];
    UILabel *graphicsTitle = [self labelWithText:@"Graphics engines"
                                            size:18.0
                                          weight:UIFontWeightBold
                                           color:UIColor.labelColor];
    UIStackView *graphicsHeader = [[UIStackView alloc] initWithArrangedSubviews:@[graphicsIcon, graphicsTitle]];
    graphicsHeader.axis = UILayoutConstraintAxisHorizontal;
    graphicsHeader.alignment = UIStackViewAlignmentCenter;
    graphicsHeader.spacing = 9.0;

    self.rendererStatusLabel = [self labelWithText:@"Loading renderer options…"
                                               size:14.0
                                             weight:UIFontWeightRegular
                                              color:UIColor.secondaryLabelColor];
    UIButton *graphicsButton = [self buttonWithTitle:@"Choose renderer"
                                               symbol:@"cpu"
                                              primary:NO
                                               action:@selector(openGraphicsSettings:)];
    UIButton *videoSettingsButton = [self buttonWithTitle:@"More video settings"
                                                   symbol:@"slider.horizontal.3"
                                                  primary:NO
                                                   action:@selector(openVideoSettings:)];
    UIStackView *graphicsStack = [[UIStackView alloc] initWithArrangedSubviews:@[
        graphicsHeader, self.rendererStatusLabel, graphicsButton, videoSettingsButton
    ]];
    graphicsStack.axis = UILayoutConstraintAxisVertical;
    graphicsStack.spacing = 11.0;
    [contentStack addArrangedSubview:[self cardWithContent:graphicsStack]];

    UIImageView *runtimeIcon = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"speedometer"]];
    runtimeIcon.translatesAutoresizingMaskIntoConstraints = NO;
    runtimeIcon.tintColor = ZLThemeAccentColor();
    [NSLayoutConstraint activateConstraints:@[
        [runtimeIcon.widthAnchor constraintEqualToConstant:22.0],
        [runtimeIcon.heightAnchor constraintEqualToConstant:22.0]
    ]];
    UILabel *runtimeTitle = [self labelWithText:@"Java & performance"
                                           size:18.0
                                         weight:UIFontWeightBold
                                          color:UIColor.labelColor];
    UIStackView *runtimeHeader = [[UIStackView alloc] initWithArrangedSubviews:@[runtimeIcon, runtimeTitle]];
    runtimeHeader.axis = UILayoutConstraintAxisHorizontal;
    runtimeHeader.alignment = UIStackViewAlignmentCenter;
    runtimeHeader.spacing = 9.0;

    self.jitStatusLabel = [self labelWithText:@"Checking JIT status…"
                                          size:14.0
                                        weight:UIFontWeightRegular
                                         color:UIColor.secondaryLabelColor];
    UILabel *javaDescription = [self labelWithText:@"The launcher can select a compatible Java runtime for the Minecraft version in this profile."
                                                size:14.0
                                              weight:UIFontWeightRegular
                                               color:UIColor.secondaryLabelColor];
    self.javaRuntimeStatusLabel = [self labelWithText:@"Checking installed Java runtimes…"
                                                  size:13.0
                                                weight:UIFontWeightMedium
                                                 color:UIColor.secondaryLabelColor];
    self.deviceReadinessLabel = [self labelWithText:@"Checking device memory and storage…"
                                                size:13.0
                                              weight:UIFontWeightRegular
                                               color:UIColor.secondaryLabelColor];
    UIButton *javaButton = [self buttonWithTitle:@"Manage Java runtimes"
                                          symbol:@"arrow.down.circle"
                                         primary:NO
                                          action:@selector(openJavaRuntimes:)];
    UIButton *jitButton = [self buttonWithTitle:@"Enable / verify JIT"
                                         symbol:@"bolt.fill"
                                        primary:YES
                                         action:@selector(enableJIT:)];
    UIStackView *runtimeStack = [[UIStackView alloc] initWithArrangedSubviews:@[
        runtimeHeader, javaDescription, self.javaRuntimeStatusLabel, self.jitStatusLabel, self.deviceReadinessLabel, javaButton, jitButton
    ]];
    runtimeStack.axis = UILayoutConstraintAxisVertical;
    runtimeStack.spacing = 11.0;
    [contentStack addArrangedSubview:[self cardWithContent:runtimeStack]];

    UILabel *runtimeNote = [self labelWithText:@"Native renderer libraries are included with the app build. iOS does not allow Z Launcher to download and load arbitrary renderer dylibs as plug-ins at runtime."

                                          size:12.0
                                        weight:UIFontWeightRegular
                                         color:UIColor.tertiaryLabelColor];
    runtimeNote.textAlignment = NSTextAlignmentCenter;
    [contentStack addArrangedSubview:runtimeNote];

    [NSLayoutConstraint activateConstraints:@[
        [self.dashboardScrollView.topAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.topAnchor],
        [self.dashboardScrollView.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [self.dashboardScrollView.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [self.dashboardScrollView.bottomAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.bottomAnchor],

        [contentStack.topAnchor constraintEqualToAnchor:self.dashboardScrollView.contentLayoutGuide.topAnchor constant:22.0],
        [contentStack.leadingAnchor constraintEqualToAnchor:self.dashboardScrollView.contentLayoutGuide.leadingAnchor constant:20.0],
        [contentStack.trailingAnchor constraintEqualToAnchor:self.dashboardScrollView.contentLayoutGuide.trailingAnchor constant:-20.0],
        [contentStack.bottomAnchor constraintEqualToAnchor:self.dashboardScrollView.contentLayoutGuide.bottomAnchor constant:-24.0],
        [contentStack.widthAnchor constraintEqualToAnchor:self.dashboardScrollView.frameLayoutGuide.widthAnchor constant:-40.0]
    ]];

    if (!isJailbroken && getPrefBool(@"warnings.limited_ram_warn") &&
        (roundf(NSProcessInfo.processInfo.physicalMemory / 0x1000000) < 3900)) {
        [self showWarningAlert:@"limited_ram" hasPreference:YES exitWhenCompleted:NO];
    }
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    self.heroGradientLayer.frame = self.heroGradientLayer.superlayer.bounds;
    self.heroGradientLayer.colors = [self heroGradientColors];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    ZLApplyThemeToViewController(self);
    [self refreshDashboard];
    UINavigationController *masterNavigation = self.splitViewController.viewControllers.firstObject;
    LauncherMenuViewController *menu = (LauncherMenuViewController *)masterNavigation.viewControllers.firstObject;
    self.navigationItem.rightBarButtonItem = [menu drawAccountButton];
}

- (void)refreshDashboardFromPull:(UIRefreshControl *)sender {
    [self refreshDashboard];
    [sender endRefreshing];
}

- (BOOL)isUsableJavaRuntimeAtPath:(NSString *)runtimePath {
    if (runtimePath.length == 0) return NO;

    BOOL isDirectory = NO;
    if (![NSFileManager.defaultManager fileExistsAtPath:runtimePath isDirectory:&isDirectory] || !isDirectory) {
        return NO;
    }

    for (NSString *relativePath in @[
        @"release",
        @"lib/server/libjvm.dylib",
        @"lib/libawt_xawt.dylib"
    ]) {
        BOOL isRequiredDirectory = NO;
        NSString *requiredPath = [runtimePath stringByAppendingPathComponent:relativePath];
        if (![NSFileManager.defaultManager fileExistsAtPath:requiredPath isDirectory:&isRequiredDirectory] ||
            isRequiredDirectory) {
            return NO;
        }
    }
    return YES;
}

- (void)refreshDashboard {
    [PLProfiles updateCurrent];
    NSDictionary *profile = [PLProfiles.current selectedProfile];
    NSString *profileName = PLProfiles.current.selectedProfileName ?: @"(Default)";
    NSString *version = profile[@"lastVersionId"] ?: @"latest-release";

    self.installationNameLabel.text = profileName;
    self.installationVersionLabel.text = [NSString stringWithFormat:@"Minecraft %@", version];

    NSString *username = BaseAuthenticator.current.authData[@"username"];
    self.accountStatusLabel.text = username.length > 0
        ? [NSString stringWithFormat:@"Signed in as %@", username]
        : @"No account selected yet";

    id javaHomesValue = getPrefObject(@"java.java_homes");
    NSDictionary *javaHomes = [javaHomesValue isKindOfClass:NSDictionary.class] ? javaHomesValue : @{};
    NSMutableArray<NSNumber *> *availableJavaMajors = [NSMutableArray new];
    NSMutableArray<NSNumber *> *incompleteJavaMajors = [NSMutableArray new];
    const char *homePath = getenv("AME_HOME");
    for (id rawKey in javaHomes) {
        if (![rawKey isKindOfClass:NSString.class]) continue;
        NSString *majorKey = (NSString *)rawKey;
        NSCharacterSet *nonDigits = NSCharacterSet.decimalDigitCharacterSet.invertedSet;
        if (majorKey.length == 0 || [majorKey rangeOfCharacterFromSet:nonDigits].location != NSNotFound || majorKey.integerValue <= 0) continue;
        NSString *runtimeName = [javaHomes[majorKey] isKindOfClass:NSString.class] ? javaHomes[majorKey] : @"";
        NSString *runtimePath = nil;
        if ([runtimeName isEqualToString:@"internal"]) {
            runtimePath = [[NSBundle.mainBundle.bundlePath stringByAppendingPathComponent:@"java_runtimes"]
                stringByAppendingPathComponent:[NSString stringWithFormat:@"java-%@-openjdk", majorKey]];
        } else if (runtimeName.length > 0 && homePath != NULL) {
            runtimePath = [[[NSString stringWithUTF8String:homePath] stringByAppendingPathComponent:@"java_runtimes"]
                stringByAppendingPathComponent:runtimeName];
        }
        BOOL isDirectory = NO;
        if (runtimePath.length > 0 &&
            [NSFileManager.defaultManager fileExistsAtPath:runtimePath isDirectory:&isDirectory] &&
            isDirectory) {
            if ([self isUsableJavaRuntimeAtPath:runtimePath]) {
                [availableJavaMajors addObject:@(majorKey.integerValue)];
            } else {
                [incompleteJavaMajors addObject:@(majorKey.integerValue)];
            }
        }
    }
    [availableJavaMajors sortUsingComparator:^NSComparisonResult(NSNumber *left, NSNumber *right) {
        return [right compare:left];
    }];
    [incompleteJavaMajors sortUsingComparator:^NSComparisonResult(NSNumber *left, NSNumber *right) {
        return [right compare:left];
    }];
    NSMutableArray<NSString *> *javaStatusLines = [NSMutableArray new];
    if (availableJavaMajors.count > 0) {
        NSMutableArray<NSString *> *javaLabels = [NSMutableArray new];
        for (NSNumber *major in availableJavaMajors) {
            [javaLabels addObject:[NSString stringWithFormat:@"Java %@", major]];
        }
        [javaStatusLines addObject:[NSString stringWithFormat:@"Installed: %@", [javaLabels componentsJoinedByString:@" · "]]];
    }
    if (incompleteJavaMajors.count > 0) {
        NSMutableArray<NSString *> *incompleteLabels = [NSMutableArray new];
        for (NSNumber *major in incompleteJavaMajors) {
            [incompleteLabels addObject:[NSString stringWithFormat:@"Java %@", major]];
        }
        [javaStatusLines addObject:[NSString stringWithFormat:@"Needs repair: %@. Open Runtime Manager to replace them.",
            [incompleteLabels componentsJoinedByString:@" · "]]];
    }
    self.javaRuntimeStatusLabel.textColor = incompleteJavaMajors.count > 0
        ? UIColor.systemOrangeColor : UIColor.secondaryLabelColor;
    self.javaRuntimeStatusLabel.text = javaStatusLines.count > 0
        ? [javaStatusLines componentsJoinedByString:@"\n"]
        : @"No Java runtime detected. Open Runtime Manager to install or import one.";

    self.jitStatusLabel.text = isJITEnabled(false)
        ? @"JIT is enabled for this session. Minecraft can use the JIT runtime."
        : @"JIT is not detected. A supported external JIT helper may be required on this iOS version.";

    NSArray<NSString *> *rendererKeys = getRendererKeys(NO);
    NSArray<NSString *> *rendererNames = getRendererNames(NO);
    NSString *selectedRenderer = getPrefObject(@"video.renderer");
    NSUInteger selectedIndex = [rendererKeys indexOfObject:selectedRenderer ?: @"auto"];
    NSString *selectedName = selectedIndex != NSNotFound && selectedIndex < rendererNames.count
        ? rendererNames[selectedIndex] : @"Automatic";
    self.rendererStatusLabel.text = [NSString stringWithFormat:@"Selected: %@\nIncluded options: %@",
        selectedName, [rendererNames componentsJoinedByString:@" · "]];
    unsigned long long physicalMemory = NSProcessInfo.processInfo.physicalMemory;
    NSString *memoryText = [NSByteCountFormatter stringFromByteCount:(long long)physicalMemory
                                                           countStyle:NSByteCountFormatterCountStyleMemory];
    NSDictionary *fileSystem = [NSFileManager.defaultManager attributesOfFileSystemForPath:NSHomeDirectory() error:nil];
    unsigned long long freeStorage = [fileSystem[NSFileSystemFreeSize] unsignedLongLongValue];
    NSString *storageText = freeStorage > 0
        ? [NSByteCountFormatter stringFromByteCount:(long long)freeStorage countStyle:NSByteCountFormatterCountStyleMemory]
        : @"Unavailable";
    self.deviceReadinessLabel.text = [NSString stringWithFormat:@"Device RAM: %@  ·  Free storage: %@",
        memoryText ?: @"Unavailable", storageText];
}

- (void)playSelectedInstallation:(id)sender {
    [(LauncherNavigationController *)self.navigationController launchFromHome];
}

- (void)openInstallations:(id)sender {
    [self selectSidebarItemAtIndex:1];
}

- (void)openContentLibrary:(id)sender {
    [self selectSidebarItemAtIndex:2];
}

- (void)openWorldManager:(id)sender {
    LauncherWorldManagerViewController *manager = [LauncherWorldManagerViewController new];
    [self.navigationController pushViewController:manager animated:YES];
}

- (void)openFileManager:(id)sender {
    NSError *error = nil;
    NSDictionary *profile = [PLProfiles.current selectedProfile] ?: @{};
    NSString *directory = [ZLauncherGameDataUtils gameDataDirectoryForProfile:profile error:&error];
    if (directory.length == 0) {
        UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"File Manager unavailable"
                                                                       message:error.localizedDescription ?: @"The selected installation folder could not be resolved."
                                                                preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:localize(@"OK", nil) style:UIAlertActionStyleDefault handler:nil]];
        [self presentViewController:alert animated:YES completion:nil];
        return;
    }
    LauncherFileManagerViewController *manager = [[LauncherFileManagerViewController alloc] initWithRootDirectory:directory currentDirectory:directory];
    [self.navigationController pushViewController:manager animated:YES];
}

- (void)openServerManager:(id)sender {
    LauncherServerManagerViewController *manager = [LauncherServerManagerViewController new];
    [self.navigationController pushViewController:manager animated:YES];
}

- (void)openDiagnostics:(id)sender {
    LauncherDiagnosticsViewController *diagnostics = [LauncherDiagnosticsViewController new];
    [self.navigationController pushViewController:diagnostics animated:YES];
}

- (void)openSettings:(id)sender {
    [self selectSidebarItemAtIndex:3];
}

- (void)openControls:(id)sender {
    [(LauncherNavigationController *)self.navigationController performSelector:@selector(enterCustomControls)];
}

- (void)openJavaRuntimes:(id)sender {
    LauncherPrefManageJREViewController *runtimeController = [[LauncherPrefManageJREViewController alloc] init];
    [self.navigationController pushViewController:runtimeController animated:YES];
}

- (void)openGraphicsSettings:(id)sender {
    NSArray<NSString *> *keys = getRendererKeys(NO);
    NSArray<NSString *> *names = getRendererNames(NO);
    if (keys.count == 0 || names.count == 0 || keys.count != names.count) {
        UIAlertController *error = [UIAlertController alertControllerWithTitle:@"Renderer list unavailable"
                                                                          message:@"This build did not expose a complete renderer list."
                                                                   preferredStyle:UIAlertControllerStyleAlert];
        [error addAction:[UIAlertAction actionWithTitle:localize(@"OK", nil) style:UIAlertActionStyleDefault handler:nil]];
        [self presentViewController:error animated:YES completion:nil];
        return;
    }

    NSString *currentKey = getPrefObject(@"video.renderer");
    UIAlertController *selector = [UIAlertController
        alertControllerWithTitle:@"Graphics renderer"
        message:@"Choose one of the renderer engines bundled with this Z Launcher build. Native renderer updates require a new signed app build."
        preferredStyle:UIAlertControllerStyleActionSheet];

    for (NSUInteger index = 0; index < keys.count; index++) {
        NSString *key = keys[index];
        NSString *name = names[index];
        NSString *title = [key isEqualToString:currentKey] ? [NSString stringWithFormat:@"✓ %@", name] : name;
        [selector addAction:[UIAlertAction actionWithTitle:title style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
            setPrefObject(@"video.renderer", key);
            [self refreshDashboard];
        }]];
    }

    [selector addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    selector.popoverPresentationController.sourceView = self.view;
    selector.popoverPresentationController.sourceRect = CGRectMake(self.view.bounds.size.width / 2.0,
                                                                     self.view.bounds.size.height / 2.0, 1.0, 1.0);
    [self presentViewController:selector animated:YES completion:nil];
}

- (void)openVideoSettings:(id)sender {
    [self selectSidebarItemAtIndex:3];
}

- (void)enableJIT:(id)sender {
    [(LauncherNavigationController *)self.navigationController requestJITFromHome];
}

- (void)selectSidebarItemAtIndex:(NSUInteger)index {
    UINavigationController *masterNavigation = self.splitViewController.viewControllers.firstObject;
    LauncherMenuViewController *menu = (LauncherMenuViewController *)masterNavigation.viewControllers.firstObject;
    [menu selectMenuItemAtIndex:index];
}

- (void)showWarningAlert:(NSString *)key hasPreference:(BOOL)isPreferenced exitWhenCompleted:(BOOL)shouldExit {
    UIAlertController *warning = [UIAlertController
        alertControllerWithTitle:localize([NSString stringWithFormat:@"login.warn.title.%@", key], nil)
        message:localize([NSString stringWithFormat:@"login.warn.message.%@", key], nil)
        preferredStyle:UIAlertControllerStyleAlert];

    UIAlertAction *action;
    if (isPreferenced) {
        action = [UIAlertAction actionWithTitle:localize(@"OK", nil)
                                           style:UIAlertActionStyleDestructive
                                         handler:^(UIAlertAction *alertAction) {
            setPrefBool([NSString stringWithFormat:@"warnings.%@_warn", key], NO);
        }];
    } else if (shouldExit) {
        action = [UIAlertAction actionWithTitle:localize(@"OK", nil)
                                           style:UIAlertActionStyleDestructive
                                         handler:^(UIAlertAction *alertAction) {
            [UIApplication.sharedApplication performSelector:@selector(suspend)];
            usleep(100 * 1000);
            exit(0);
        }];
    } else {
        action = [UIAlertAction actionWithTitle:localize(@"OK", nil)
                                           style:UIAlertActionStyleCancel
                                         handler:nil];
    }

    warning.popoverPresentationController.sourceView = self.view;
    warning.popoverPresentationController.sourceRect = self.view.bounds;
    [warning addAction:action];
    [self presentViewController:warning animated:YES completion:nil];
}

@end
