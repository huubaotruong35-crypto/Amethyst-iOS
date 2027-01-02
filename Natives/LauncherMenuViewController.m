#import "authenticator/BaseAuthenticator.h"
#import "AccountListViewController.h"
#import "AFNetworking.h"
#import "ALTServerConnection.h"
#import "LauncherNavigationController.h"
#import "LauncherMenuViewController.h"
#import "LauncherContentLibraryViewController.h"
#import "LauncherDiagnosticsViewController.h"
#import "LauncherNewsViewController.h"
#import "LauncherPreferences.h"
#import "ZLauncherTheme.h"
#import "LauncherPreferencesViewController.h"
#import "LauncherProfilesViewController.h"
#import "PLProfiles.h"
#import "UIButton+AFNetworking.h"
#import "UIImageView+AFNetworking.h"
#import "UIKit+hook.h"
#import "ios_uikit_bridge.h"
#import "utils.h"
#include <math.h>

extern NSNotificationName const ZLauncherGameDidExitWithErrorNotification;

@implementation LauncherMenuCustomItem

+ (LauncherMenuCustomItem *)title:(NSString *)title imageName:(NSString *)imageName action:(id)action {
    LauncherMenuCustomItem *item = [[LauncherMenuCustomItem alloc] init];
    item.title = title;
    item.imageName = imageName;
    item.action = action;
    return item;
}

+ (LauncherMenuCustomItem *)vcClass:(Class)class {
    id vc = [class new];
    LauncherMenuCustomItem *item = [[LauncherMenuCustomItem alloc] init];
    item.title = [vc title];
    item.imageName = [vc imageName];
    // View controllers are put into an array to keep its state
    item.vcArray = @[vc];
    return item;
}

@end

@interface ZLauncherMenuCell : UITableViewCell
@property(nonatomic, strong) UIImageView *zIconView;
@property(nonatomic, strong) UILabel *zTitleLabel;
- (void)configureWithTitle:(NSString *)title image:(UIImage *)image active:(BOOL)active;
@end

@implementation ZLauncherMenuCell
- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier {
    self = [super initWithStyle:style reuseIdentifier:reuseIdentifier];
    if (!self) return nil;
    self.backgroundColor = UIColor.clearColor;
    self.contentView.backgroundColor = UIColor.clearColor;
    self.selectionStyle = UITableViewCellSelectionStyleNone;
    self.selectedBackgroundView = [UIView new];
    self.selectedBackgroundView.backgroundColor = ZLThemePrimaryContainerColor();
    self.selectedBackgroundView.layer.cornerCurve = kCACornerCurveContinuous;
    self.selectedBackgroundView.layer.cornerRadius = 17.0;

    self.zIconView = [UIImageView new];
    self.zIconView.translatesAutoresizingMaskIntoConstraints = NO;
    self.zIconView.contentMode = UIViewContentModeScaleAspectFit;
    [self.contentView addSubview:self.zIconView];

    self.zTitleLabel = [UILabel new];
    self.zTitleLabel.translatesAutoresizingMaskIntoConstraints = NO;
    self.zTitleLabel.font = [UIFont systemFontOfSize:14.5 weight:UIFontWeightSemibold];
    self.zTitleLabel.numberOfLines = 1;
    [self.contentView addSubview:self.zTitleLabel];

    [NSLayoutConstraint activateConstraints:@[
        [self.zIconView.leadingAnchor constraintEqualToAnchor:self.contentView.leadingAnchor constant:17.0],
        [self.zIconView.centerYAnchor constraintEqualToAnchor:self.contentView.centerYAnchor],
        [self.zIconView.widthAnchor constraintEqualToConstant:21.0],
        [self.zIconView.heightAnchor constraintEqualToConstant:21.0],
        [self.zTitleLabel.leadingAnchor constraintEqualToAnchor:self.zIconView.trailingAnchor constant:13.0],
        [self.zTitleLabel.trailingAnchor constraintEqualToAnchor:self.contentView.trailingAnchor constant:-14.0],
        [self.zTitleLabel.centerYAnchor constraintEqualToAnchor:self.contentView.centerYAnchor]
    ]];
    return self;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    self.selectedBackgroundView.frame = CGRectInset(self.bounds, 8.0, 3.0);
}

- (void)configureWithTitle:(NSString *)title image:(UIImage *)image active:(BOOL)active {
    self.zTitleLabel.text = title;
    self.zTitleLabel.textColor = active ? ZLThemePrimaryColor() : ZLThemeTextColor();
    self.zTitleLabel.font = [UIFont systemFontOfSize:14.5 weight:active ? UIFontWeightBold : UIFontWeightMedium];
    self.zIconView.image = [image imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
    self.zIconView.tintColor = active ? ZLThemePrimaryColor() : ZLThemeSecondaryTextColor();
    self.selectedBackgroundView.backgroundColor = ZLThemePrimaryContainerColor();
    self.accessibilityLabel = title;
    self.isAccessibilityElement = YES;
}
@end

@interface LauncherMenuViewController()
@property(nonatomic) NSMutableArray<LauncherMenuCustomItem*> *options;
@property(nonatomic) UILabel *statusLabel;
@property(nonatomic, strong) UILabel *jitSubtitleLabel;
@property(nonatomic, strong) UIButton *jitActionButton;
@property(nonatomic, strong) UIImageView *jitIconView;
@property(nonatomic, strong) UIView *jitStatusCard;
@property(nonatomic, strong) UIView *jitStatusHeader;
@property(nonatomic, copy) NSDictionary *pendingGameExitInfo;
@property(nonatomic) int lastSelectedIndex;
@end

@implementation LauncherMenuViewController

#define contentNavigationController ((LauncherNavigationController *)self.splitViewController.viewControllers[1])

- (void)viewDidLoad {
    [super viewDidLoad];
    
    self.isInitialVc = YES;
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(refreshZLauncherAppearance) name:ZLauncherThemeDidChangeNotification object:nil];
    
    UIImageView *brandIcon = [[UIImageView alloc] initWithImage:[UIImage imageNamed:@"AppLogo"]];
    brandIcon.translatesAutoresizingMaskIntoConstraints = NO;
    brandIcon.contentMode = UIViewContentModeScaleAspectFit;
    brandIcon.layer.cornerRadius = 8.0;
    brandIcon.layer.cornerCurve = kCACornerCurveContinuous;
    brandIcon.clipsToBounds = YES;
    [NSLayoutConstraint activateConstraints:@[
        [brandIcon.widthAnchor constraintEqualToConstant:30.0],
        [brandIcon.heightAnchor constraintEqualToConstant:30.0]
    ]];
    UILabel *brandTitle = [UILabel new];
    brandTitle.text = @"Z Launcher";
    brandTitle.font = [UIFont systemFontOfSize:15.0 weight:UIFontWeightBold];
    brandTitle.textColor = ZLThemeTextColor();
    UIStackView *titleView = [[UIStackView alloc] initWithArrangedSubviews:@[brandIcon, brandTitle]];
    titleView.axis = UILayoutConstraintAxisHorizontal;
    titleView.alignment = UIStackViewAlignmentCenter;
    titleView.spacing = 9.0;
    self.navigationItem.titleView = titleView;
    
    self.options = @[
        [LauncherMenuCustomItem vcClass:LauncherNewsViewController.class],
        [LauncherMenuCustomItem vcClass:LauncherProfilesViewController.class],
        [LauncherMenuCustomItem vcClass:LauncherContentLibraryViewController.class],
        [LauncherMenuCustomItem
            title:localize(@"Files", nil)
            imageName:@"folder.fill"
            action:^{
                [contentNavigationController performSelector:@selector(enterFileManager)];
            }],
        [LauncherMenuCustomItem vcClass:LauncherDiagnosticsViewController.class],
        [LauncherMenuCustomItem vcClass:LauncherPreferencesViewController.class],
    ].mutableCopy;
    if (realUIIdiom != UIUserInterfaceIdiomTV) {
        [self.options addObject:(id)[LauncherMenuCustomItem
                                     title:localize(@"launcher.menu.custom_controls", nil)
                                     imageName:@"slider.horizontal.3" action:^{
            [contentNavigationController performSelector:@selector(enterCustomControls)];
        }]];
    }
    [self.options addObject:
     (id)[LauncherMenuCustomItem
          title:localize(@"launcher.menu.execute_jar", nil)
          imageName:@"terminal" action:^{
        [contentNavigationController performSelector:@selector(enterModInstaller)];
    }]];

    
    self.tableView.backgroundColor = ZLThemeBackgroundColor();
    self.tableView.separatorStyle = UITableViewCellSeparatorStyleNone;
    self.tableView.rowHeight = 56.0;
    self.tableView.contentInset = UIEdgeInsetsMake(12.0, 0.0, 18.0, 0.0);
    self.tableView.scrollIndicatorInsets = UIEdgeInsetsMake(10.0, 0.0, 10.0, 0.0);
    self.tableView.tableFooterView = [UIView new];
    [self setupJITStatusHeader];
    [[NSNotificationCenter defaultCenter] addObserver:self
        selector:@selector(applicationDidBecomeActive:)
        name:UIApplicationDidBecomeActiveNotification
        object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self
        selector:@selector(handleGameDidExitWithError:)
        name:ZLauncherGameDidExitWithErrorNotification
        object:nil];
    
    self.navigationController.toolbarHidden = NO;
    UIActivityIndicatorViewStyle indicatorStyle = UIActivityIndicatorViewStyleMedium;
    UIActivityIndicatorView *toolbarIndicator = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:indicatorStyle];
    [toolbarIndicator startAnimating];
    self.toolbarItems = @[
        [[UIBarButtonItem alloc] initWithCustomView:toolbarIndicator],
        [[UIBarButtonItem alloc] init]
    ];
    self.toolbarItems[1].tintColor = ZLThemePrimaryColor();
    
    // Setup the account button
    self.accountBtnItem = [self drawAccountButton];
    
    [self updateAccountInfo];
    
    NSIndexPath *indexPath = [NSIndexPath indexPathForRow:0 inSection:0];
    [self.tableView selectRowAtIndexPath:indexPath animated:YES scrollPosition:UITableViewScrollPositionNone];
    [self tableView:self.tableView didSelectRowAtIndexPath:indexPath];
    self.lastSelectedIndex = 0;
    

}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    ZLApplyThemeToViewController(self);
    self.tableView.backgroundColor = ZLThemeBackgroundColor();
    [self.tableView reloadData];
    [self restoreHighlightedSelection];
    [self refreshJITStatus];
    dispatch_async(dispatch_get_main_queue(), ^{
        [self presentGameExitNoticeIfNeeded];
    });
}

- (void)refreshZLauncherAppearance {
    ZLApplyThemeToViewController(self);
    self.tableView.backgroundColor = ZLThemeBackgroundColor();
    self.toolbarItems[1].tintColor = ZLThemePrimaryColor();
    [self.tableView reloadData];
    [self updateAccountInfo];
    [self refreshJITStatus];
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self name:ZLauncherThemeDidChangeNotification object:nil];
    [[NSNotificationCenter defaultCenter] removeObserver:self name:UIApplicationDidBecomeActiveNotification object:nil];
    [[NSNotificationCenter defaultCenter] removeObserver:self name:ZLauncherGameDidExitWithErrorNotification object:nil];
}

- (void)setupJITStatusHeader {
    CGFloat width = CGRectGetWidth(self.tableView.bounds);
    if (width < 1.0) width = CGRectGetWidth(self.view.bounds);
    if (width < 1.0) width = 320.0;

    self.jitStatusHeader = [[UIView alloc] initWithFrame:CGRectMake(0, 0, width, 78.0)];
    UIView *card = [UIView new];
    card.translatesAutoresizingMaskIntoConstraints = NO;
    card.backgroundColor = ZLThemeSurfaceColor();
    card.layer.cornerRadius = 15.0;
    card.layer.cornerCurve = kCACornerCurveContinuous;
    card.layer.borderWidth = 1.0;
    card.layer.borderColor = ZLThemeOutlineColor().CGColor;
    [self.jitStatusHeader addSubview:card];
    self.jitStatusCard = card;

    self.jitIconView = [UIImageView new];
    self.jitIconView.translatesAutoresizingMaskIntoConstraints = NO;
    self.jitIconView.contentMode = UIViewContentModeScaleAspectFit;
    self.jitIconView.image = [UIImage systemImageNamed:@"bolt.fill"];
    [card addSubview:self.jitIconView];

    UIStackView *textStack = [UIStackView new];
    textStack.translatesAutoresizingMaskIntoConstraints = NO;
    textStack.axis = UILayoutConstraintAxisVertical;
    textStack.alignment = UIStackViewAlignmentLeading;
    textStack.spacing = 2.0;
    [card addSubview:textStack];

    self.statusLabel = [UILabel new];
    self.statusLabel.font = [UIFont systemFontOfSize:13.0 weight:UIFontWeightBold];
    self.statusLabel.numberOfLines = 1;
    [textStack addArrangedSubview:self.statusLabel];

    self.jitSubtitleLabel = [UILabel new];
    self.jitSubtitleLabel.font = [UIFont systemFontOfSize:10.5 weight:UIFontWeightRegular];
    self.jitSubtitleLabel.numberOfLines = 2;
    self.jitSubtitleLabel.textColor = ZLThemeSecondaryTextColor();
    [textStack addArrangedSubview:self.jitSubtitleLabel];

    self.jitActionButton = [UIButton buttonWithType:UIButtonTypeSystem];
    self.jitActionButton.translatesAutoresizingMaskIntoConstraints = NO;
    self.jitActionButton.titleLabel.font = [UIFont systemFontOfSize:12.0 weight:UIFontWeightBold];
    self.jitActionButton.layer.cornerRadius = 11.0;
    self.jitActionButton.layer.cornerCurve = kCACornerCurveContinuous;
    self.jitActionButton.contentEdgeInsets = UIEdgeInsetsMake(7.0, 10.0, 7.0, 10.0);
    [self.jitActionButton addTarget:self action:@selector(requestJITFromStatusTile)
                   forControlEvents:UIControlEventTouchUpInside];
    [card addSubview:self.jitActionButton];

    [NSLayoutConstraint activateConstraints:@[
        [card.leadingAnchor constraintEqualToAnchor:self.jitStatusHeader.leadingAnchor constant:10.0],
        [card.trailingAnchor constraintEqualToAnchor:self.jitStatusHeader.trailingAnchor constant:-10.0],
        [card.topAnchor constraintEqualToAnchor:self.jitStatusHeader.topAnchor constant:6.0],
        [card.bottomAnchor constraintEqualToAnchor:self.jitStatusHeader.bottomAnchor constant:-6.0],
        [self.jitIconView.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:12.0],
        [self.jitIconView.centerYAnchor constraintEqualToAnchor:card.centerYAnchor],
        [self.jitIconView.widthAnchor constraintEqualToConstant:23.0],
        [self.jitIconView.heightAnchor constraintEqualToConstant:23.0],
        [textStack.leadingAnchor constraintEqualToAnchor:self.jitIconView.trailingAnchor constant:9.0],
        [textStack.centerYAnchor constraintEqualToAnchor:card.centerYAnchor],
        [textStack.trailingAnchor constraintLessThanOrEqualToAnchor:self.jitActionButton.leadingAnchor constant:-8.0],
        [self.jitActionButton.trailingAnchor constraintEqualToAnchor:card.trailingAnchor constant:-10.0],
        [self.jitActionButton.centerYAnchor constraintEqualToAnchor:card.centerYAnchor],
        [self.jitActionButton.heightAnchor constraintGreaterThanOrEqualToConstant:32.0]
    ]];

    self.tableView.tableHeaderView = self.jitStatusHeader;
    [self refreshJITStatus];
}

- (void)applicationDidBecomeActive:(NSNotification *)notification {
    [self refreshJITStatus];
}

- (void)refreshJITStatus {
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{ [self refreshJITStatus]; });
        return;
    }
    if (!self.jitActionButton) return;

    BOOL ready = isJITEnabled(false);
    self.statusLabel.text = ready ? @"JIT đã bật · Sẵn sàng chơi" : @"JIT chưa bật";
    self.jitSubtitleLabel.text = ready
        ? @"Java runtime có thể được khởi chạy trong phiên này."
        : @"Minecraft Java cần JIT. Chạm nút để mở công cụ JIT đã hỗ trợ.";
    self.jitIconView.tintColor = ready ? UIColor.systemGreenColor : UIColor.systemRedColor;
    self.statusLabel.textColor = ready ? UIColor.systemGreenColor : UIColor.systemRedColor;
    self.jitActionButton.enabled = !ready;
    self.jitActionButton.alpha = ready ? 0.55 : 1.0;
    [self.jitActionButton setTitle:ready ? @"Đã sẵn sàng" : @"Bật JIT"
                           forState:UIControlStateNormal];
    self.jitActionButton.backgroundColor = ZLThemePrimaryContainerColor();
    [self.jitActionButton setTitleColor:ZLThemePrimaryColor() forState:UIControlStateNormal];
    self.jitStatusCard.backgroundColor = ZLThemeSurfaceColor();
    self.jitStatusCard.layer.borderColor = ZLThemeOutlineColor().CGColor;
    self.jitActionButton.accessibilityLabel = ready
        ? @"JIT đã bật cho phiên này"
        : @"Mở công cụ JIT được hỗ trợ để bật JIT";
}

- (void)requestJITFromStatusTile {
    // State is displayed by refreshJITStatus; the existing launch flow owns JIT checks and helper routing.
    [contentNavigationController requestJITFromHome];
}

- (void)handleGameDidExitWithError:(NSNotification *)notification {
    self.pendingGameExitInfo = [notification.userInfo copy] ?: @{};
    LauncherMenuCustomItem *diagnosticsItem = self.options.count > 4 ? self.options[4] : nil;
    UIViewController *diagnosticsController = diagnosticsItem.vcArray.firstObject;
    if (contentNavigationController.topViewController == diagnosticsController) {
        self.pendingGameExitInfo = nil;
        return;
    }

    if (self.isViewLoaded && self.view.window != nil) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [self presentGameExitNoticeIfNeeded];
        });
    }
}

- (void)presentGameExitNoticeIfNeeded {
    if (self.pendingGameExitInfo == nil || self.view.window == nil ||
        self.presentedViewController != nil) return;

    LauncherMenuCustomItem *diagnosticsItem = self.options.count > 4 ? self.options[4] : nil;
    UIViewController *diagnosticsController = diagnosticsItem.vcArray.firstObject;
    if (contentNavigationController.topViewController == diagnosticsController) {
        self.pendingGameExitInfo = nil;
        return;
    }

    NSInteger exitCode = [self.pendingGameExitInfo[@"exitCode"] integerValue];
    NSString *version = [self.pendingGameExitInfo[@"version"] isKindOfClass:NSString.class]
        ? self.pendingGameExitInfo[@"version"] : @"Minecraft";
    UIAlertController *alert = [UIAlertController
        alertControllerWithTitle:@"Minecraft vừa thoát bất thường"
        message:[NSString stringWithFormat:@"%@ đã kết thúc với mã thoát %ld. Nhật ký mới đã được ghi nhận. Z Launcher có thể phân tích và gợi ý bước kiểm tra an toàn.", version, (long)exitCode]
        preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"Phân tích ngay"
        style:UIAlertActionStyleDefault
        handler:^(UIAlertAction *action) {
            self.pendingGameExitInfo = nil;
            [self selectMenuItemAtIndex:4];
        }]];
    [alert addAction:[UIAlertAction actionWithTitle:@"Để sau"
        style:UIAlertActionStyleCancel
        handler:^(UIAlertAction *action) {
            self.pendingGameExitInfo = nil;
        }]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    if (self.jitStatusHeader) {
        CGFloat width = CGRectGetWidth(self.tableView.bounds);
        if (width > 0 && fabs(self.jitStatusHeader.frame.size.width - width) > 1.0) {
            CGRect frame = self.jitStatusHeader.frame;
            frame.size.width = width;
            self.jitStatusHeader.frame = frame;
            self.tableView.tableHeaderView = self.jitStatusHeader;
        }
    }
}

- (UIBarButtonItem *)drawAccountButton {
    if (!self.accountBtnItem) {
        self.accountButton = [UIButton buttonWithType:UIButtonTypeCustom];
        [self.accountButton addTarget:self action:@selector(selectAccount:) forControlEvents:UIControlEventPrimaryActionTriggered];
        self.accountButton.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeft;
        self.accountButton.contentEdgeInsets = UIEdgeInsetsMake(6.0, 10.0, 6.0, 12.0);
        self.accountButton.titleEdgeInsets = UIEdgeInsetsMake(0, 8, 0, -4);
        self.accountButton.imageView.contentMode = UIViewContentModeScaleAspectFit;
        self.accountButton.imageView.layer.cornerRadius = 15.0;
        self.accountButton.imageView.clipsToBounds = YES;
        self.accountButton.titleLabel.font = [UIFont systemFontOfSize:12.5 weight:UIFontWeightSemibold];
        self.accountButton.titleLabel.lineBreakMode = NSLineBreakByWordWrapping;
        self.accountButton.backgroundColor = ZLThemeSurfaceColor();
        self.accountButton.layer.cornerRadius = 17.0;
        self.accountButton.layer.cornerCurve = kCACornerCurveContinuous;
        self.accountButton.layer.borderWidth = 1.0;
        self.accountButton.layer.borderColor = ZLThemeOutlineColor().CGColor;
        self.accountButton.tintColor = ZLThemePrimaryColor();
        self.accountBtnItem = [[UIBarButtonItem alloc] initWithCustomView:self.accountButton];
    }

    [self updateAccountInfo];
    
    return self.accountBtnItem;
}

- (void)restoreHighlightedSelection {
    // Restore the selected row when the view appears again
    NSIndexPath *indexPath = [NSIndexPath indexPathForRow:self.lastSelectedIndex inSection:0];
    [self.tableView selectRowAtIndexPath:indexPath animated:NO scrollPosition:UITableViewScrollPositionNone];
}

- (void)selectMenuItemAtIndex:(NSUInteger)index {
    if (index >= self.options.count) {
        return;
    }
    NSIndexPath *indexPath = [NSIndexPath indexPathForRow:(NSInteger)index inSection:0];
    [self.tableView selectRowAtIndexPath:indexPath animated:YES scrollPosition:UITableViewScrollPositionNone];
    [self tableView:self.tableView didSelectRowAtIndexPath:indexPath];
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section
{
    return self.options.count;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    ZLauncherMenuCell *cell = [tableView dequeueReusableCellWithIdentifier:@"zlauncher.menu"];
    if (cell == nil) {
        cell = [[ZLauncherMenuCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"zlauncher.menu"];
    }

    LauncherMenuCustomItem *item = self.options[indexPath.row];
    NSString *imageName = [item imageName];
    UIImage *image = [UIImage systemImageNamed:imageName];
    if (!image) image = [UIImage imageNamed:imageName];
    [cell configureWithTitle:item.title image:image active:(indexPath.row == self.lastSelectedIndex)];
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath
{
    LauncherMenuCustomItem *selected = self.options[indexPath.row];
    
    if (selected.action != nil) {
        [self restoreHighlightedSelection];
        ((LauncherMenuCustomItem *)selected).action();
    } else {
        if(self.isInitialVc) {
            self.isInitialVc = NO;
        } else {
            self.options[self.lastSelectedIndex].vcArray = contentNavigationController.viewControllers;
            [contentNavigationController setViewControllers:selected.vcArray animated:NO];
            self.lastSelectedIndex = indexPath.row;
            [tableView reloadData];
        }
        selected.vcArray[0].navigationItem.rightBarButtonItem = self.accountBtnItem;
        selected.vcArray[0].navigationItem.leftBarButtonItem = self.splitViewController.displayModeButtonItem;
        selected.vcArray[0].navigationItem.leftItemsSupplementBackButton = true;
    }
}

- (void)selectAccount:(UIButton *)sender {
    AccountListViewController *vc = [[AccountListViewController alloc] init];
    vc.whenDelete = ^void(NSString* name) {
        if ([name isEqualToString:getPrefObject(@"internal.selected_account")]) {
            BaseAuthenticator.current = nil;
            setPrefObject(@"internal.selected_account", @"");
            [self updateAccountInfo];
        }
    };
    vc.whenItemSelected = ^void() {
        setPrefObject(@"internal.selected_account", BaseAuthenticator.current.authData[@"username"]);
        [self updateAccountInfo];
        if (sender != self.accountButton) {
            // Called from the play button, so call back to continue
            [sender sendActionsForControlEvents:UIControlEventPrimaryActionTriggered];
        }
    };
    vc.modalPresentationStyle = UIModalPresentationPopover;
    vc.preferredContentSize = CGSizeMake(350, 250);

    UIPopoverPresentationController *popoverController = vc.popoverPresentationController;
    popoverController.sourceView = sender;
    popoverController.sourceRect = sender.bounds;
    popoverController.permittedArrowDirections = UIPopoverArrowDirectionAny;
    popoverController.delegate = vc;
    [self presentViewController:vc animated:YES completion:nil];
}

- (void)updateAccountInfo {
    NSDictionary *selected = BaseAuthenticator.current.authData;
    CGSize size = CGSizeMake(contentNavigationController.view.frame.size.width, contentNavigationController.view.frame.size.height);
    
    if (selected == nil) {
        if((size.width / 3) > 200) {
            [self.accountButton setAttributedTitle:[[NSAttributedString alloc] initWithString:localize(@"login.option.select", nil)] forState:UIControlStateNormal];
        } else {
            [self.accountButton setAttributedTitle:(NSAttributedString *)@"" forState:UIControlStateNormal];
        }
        [self.accountButton setImage:[UIImage imageNamed:@"DefaultAccount"] forState:UIControlStateNormal];
        [self.accountButton sizeToFit];
        return;
    }

    // Remove the prefix "Demo." if there is
    BOOL isDemo = [selected[@"username"] hasPrefix:@"Demo."];
    NSMutableAttributedString *title = [[NSMutableAttributedString alloc] initWithString:[selected[@"username"] substringFromIndex:(isDemo?5:0)]];

    // Check if we're switching between demo and full mode
    BOOL shouldUpdateProfiles = (getenv("DEMO_LOCK")!=NULL) != isDemo;

    // Reset states
    unsetenv("DEMO_LOCK");
    setenv("GAME_DIR", [NSString stringWithFormat:@"%s/Library/Application Support/minecraft", getenv("AME_HOME")].UTF8String, 1);

    id subtitle;
    if (isDemo) {
        subtitle = localize(@"login.option.demo", nil);
        setenv("DEMO_LOCK", "1", 1);
        setenv("GAME_DIR", [NSString stringWithFormat:@"%s/.demo", getenv("AME_HOME")].UTF8String, 1);
    } else if (selected[@"xboxGamertag"] == nil) {
        subtitle = localize(@"login.option.local", nil);
    } else {
        // Display the Xbox gamertag for online accounts
        subtitle = selected[@"xboxGamertag"];
    }

    subtitle = [[NSAttributedString alloc] initWithString:subtitle attributes:@{NSFontAttributeName: [UIFont systemFontOfSize:12]}];
    [title appendAttributedString:[[NSAttributedString alloc] initWithString:@"\n" attributes:nil]];
    [title appendAttributedString:subtitle];
    
    if((size.width / 3) > 200) {
        [self.accountButton setAttributedTitle:title forState:UIControlStateNormal];
    } else {
        [self.accountButton setAttributedTitle:(NSAttributedString *)@"" forState:UIControlStateNormal];
    }
    
    // TODO: Add caching mechanism for profile pictures
    NSURL *url = [NSURL URLWithString:[selected[@"profilePicURL"] stringByReplacingOccurrencesOfString:@"\\/" withString:@"/"]];
    UIImage *placeholder = [UIImage imageNamed:@"DefaultAccount"];
    [self.accountButton setImageForState:UIControlStateNormal withURL:url placeholderImage:placeholder];
    [self.accountButton.imageView setImageWithURL:url placeholderImage:placeholder];
    [self.accountButton sizeToFit];

    // Update profiles and local version list if needed
    if (shouldUpdateProfiles) {
        [contentNavigationController fetchLocalVersionList];
        [contentNavigationController performSelector:@selector(reloadProfileList)];
    }

    // Update tableView whenever we have
    UITableViewController *tableVC = contentNavigationController.viewControllers.lastObject;
    if ([tableVC isKindOfClass:UITableViewController.class]) {
        [tableVC.tableView reloadData];
    }
}

- (void)displayProgress:(NSString *)status {
    if (status == nil) {
        [(UIActivityIndicatorView *)self.toolbarItems[0].customView stopAnimating];
    } else {
        self.toolbarItems[1].title = status;
    }
}

- (void)enableJITWithAltKit {
    [ALTServerManager.sharedManager startDiscovering];
    [ALTServerManager.sharedManager autoconnectWithCompletionHandler:^(ALTServerConnection *connection, NSError *error) {
        if (error) {
            NSLog(@"[AltKit] Could not auto-connect to server. %@", error.localizedRecoverySuggestion);
            [self displayProgress:localize(@"login.jit.fail", nil)];
            [self displayProgress:nil];
        }
        [connection enableUnsignedCodeExecutionWithCompletionHandler:^(BOOL success, NSError *error) {
            if (success) {
                NSLog(@"[AltKit] Successfully enabled JIT compilation!");
                [ALTServerManager.sharedManager stopDiscovering];
                [self displayProgress:localize(@"login.jit.enabled", nil)];
                [self displayProgress:nil];
            } else {
                NSLog(@"[AltKit] Error enabling JIT: %@", error.localizedRecoverySuggestion);
                [self displayProgress:localize(@"login.jit.fail", nil)];
                [self displayProgress:nil];
            }
            [connection disconnect];
        }];
    }];
}

@end
