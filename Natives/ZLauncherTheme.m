#import "ZLauncherTheme.h"
#import "LauncherPreferences.h"

NSString * const ZLauncherThemeDidChangeNotification = @"ZLauncherThemeDidChangeNotification";

static UIColor *ZLColorFromHex(uint32_t hex, CGFloat alpha) {
    return [UIColor colorWithRed:((hex >> 16) & 0xFF) / 255.0
                           green:((hex >> 8) & 0xFF) / 255.0
                            blue:(hex & 0xFF) / 255.0
                           alpha:alpha];
}

static uint32_t ZLPrimaryHexForCurrentTheme(void) {
    NSString *theme = [getPrefObject(@"general.theme") isKindOfClass:NSString.class]
        ? getPrefObject(@"general.theme") : @"embermire";
    if ([theme isEqualToString:@"velvet_rose"]) return 0xA64F69;
    if ([theme isEqualToString:@"mistwave"]) return 0x477E91;
    if ([theme isEqualToString:@"glacier"]) return 0x356FAD;
    if ([theme isEqualToString:@"verdant_field"]) return 0x527B55;
    if ([theme isEqualToString:@"urban_ash"]) return 0x626A78;
    return 0xA4512D;
}

UIUserInterfaceStyle ZLThemeUserInterfaceStyle(void) {
    NSString *appearance = [getPrefObject(@"general.appearance") isKindOfClass:NSString.class]
        ? getPrefObject(@"general.appearance") : @"system";
    if ([appearance isEqualToString:@"light"]) return UIUserInterfaceStyleLight;
    if ([appearance isEqualToString:@"dark"]) return UIUserInterfaceStyleDark;
    return UIUserInterfaceStyleUnspecified;
}

UIColor *ZLThemePrimaryColor(void) {
    return [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *traits) {
        return ZLColorFromHex(ZLPrimaryHexForCurrentTheme(), 1.0);
    }];
}

UIColor *ZLThemePrimaryContainerColor(void) {
    return [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *traits) {
        BOOL dark = traits.userInterfaceStyle == UIUserInterfaceStyleDark;
        return ZLColorFromHex(ZLPrimaryHexForCurrentTheme(), dark ? 0.28 : 0.14);
    }];
}

UIColor *ZLThemeAccentColor(void) {
    return [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *traits) {
        BOOL dark = traits.userInterfaceStyle == UIUserInterfaceStyleDark;
        return ZLColorFromHex(dark ? 0x78D8E8 : 0x2D8794, 1.0);
    }];
}

UIColor *ZLThemeBackgroundColor(void) {
    return [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *traits) {
        BOOL dark = traits.userInterfaceStyle == UIUserInterfaceStyleDark;
        return ZLColorFromHex(dark ? 0x111923 : 0xF5F1ED, 1.0);
    }];
}

UIColor *ZLThemeSurfaceColor(void) {
    return [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *traits) {
        BOOL dark = traits.userInterfaceStyle == UIUserInterfaceStyleDark;
        return ZLColorFromHex(dark ? 0x1C2734 : 0xFFFCF9, 1.0);
    }];
}

UIColor *ZLThemeSurfaceVariantColor(void) {
    return [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *traits) {
        BOOL dark = traits.userInterfaceStyle == UIUserInterfaceStyleDark;
        return ZLColorFromHex(dark ? 0x263443 : 0xEEE6E0, 1.0);
    }];
}

UIColor *ZLThemeTextColor(void) {
    return [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *traits) {
        BOOL dark = traits.userInterfaceStyle == UIUserInterfaceStyleDark;
        return ZLColorFromHex(dark ? 0xF1F4F7 : 0x292522, 1.0);
    }];
}

UIColor *ZLThemeSecondaryTextColor(void) {
    return [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *traits) {
        BOOL dark = traits.userInterfaceStyle == UIUserInterfaceStyleDark;
        return ZLColorFromHex(dark ? 0xB0BBC6 : 0x756E68, 1.0);
    }];
}

UIColor *ZLThemeOutlineColor(void) {
    return [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *traits) {
        BOOL dark = traits.userInterfaceStyle == UIUserInterfaceStyleDark;
        return ZLColorFromHex(dark ? 0x3C4A58 : 0xE3D9D1, 1.0);
    }];
}

UIColor *ZLThemeShadowColor(void) {
    return [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *traits) {
        return ZLColorFromHex(0x17120F, traits.userInterfaceStyle == UIUserInterfaceStyleDark ? 0.24 : 0.08);
    }];
}

void ZLApplyThemeToNavigationController(UINavigationController *navigationController) {
    if (!navigationController) return;

    UINavigationBarAppearance *bar = [UINavigationBarAppearance new];
    [bar configureWithOpaqueBackground];
    bar.backgroundColor = ZLThemeSurfaceColor();
    bar.titleTextAttributes = @{NSForegroundColorAttributeName: ZLThemeTextColor(),
                                NSFontAttributeName: [UIFont systemFontOfSize:16.0 weight:UIFontWeightSemibold]};
    bar.largeTitleTextAttributes = @{NSForegroundColorAttributeName: ZLThemeTextColor(),
                                     NSFontAttributeName: [UIFont systemFontOfSize:30.0 weight:UIFontWeightBold]};
    bar.shadowColor = UIColor.clearColor;
    navigationController.navigationBar.standardAppearance = bar;
    navigationController.navigationBar.scrollEdgeAppearance = bar;
    navigationController.navigationBar.compactAppearance = bar;
    navigationController.navigationBar.tintColor = ZLThemePrimaryColor();
    navigationController.navigationBar.prefersLargeTitles = NO;

    UIToolbarAppearance *toolbar = [UIToolbarAppearance new];
    [toolbar configureWithOpaqueBackground];
    toolbar.backgroundColor = ZLThemeSurfaceColor();
    toolbar.shadowColor = UIColor.clearColor;
    navigationController.toolbar.standardAppearance = toolbar;
    navigationController.toolbar.compactAppearance = toolbar;
    if (@available(iOS 15.0, *)) {
        navigationController.toolbar.scrollEdgeAppearance = toolbar;
    }
    navigationController.toolbar.tintColor = ZLThemePrimaryColor();
}


static void ZLApplyThemeToSubviews(UIView *view) {
    if (!view) return;
    if ([view isKindOfClass:UISearchBar.class]) {
        UISearchBar *searchBar = (UISearchBar *)view;
        searchBar.tintColor = ZLThemePrimaryColor();
        searchBar.barTintColor = ZLThemeBackgroundColor();
        if (@available(iOS 13.0, *)) {
            searchBar.searchTextField.textColor = ZLThemeTextColor();
            searchBar.searchTextField.backgroundColor = ZLThemeSurfaceVariantColor();
            searchBar.searchTextField.tintColor = ZLThemePrimaryColor();
        }
    } else if ([view isKindOfClass:UISegmentedControl.class]) {
        UISegmentedControl *segmented = (UISegmentedControl *)view;
        segmented.selectedSegmentTintColor = ZLThemePrimaryContainerColor();
        NSDictionary *normalAttributes = @{
            NSForegroundColorAttributeName: ZLThemeSecondaryTextColor(),
            NSFontAttributeName: [UIFont systemFontOfSize:13.0 weight:UIFontWeightMedium]
        };
        NSDictionary *selectedAttributes = @{
            NSForegroundColorAttributeName: ZLThemePrimaryColor(),
            NSFontAttributeName: [UIFont systemFontOfSize:13.0 weight:UIFontWeightSemibold]
        };
        [segmented setTitleTextAttributes:normalAttributes forState:UIControlStateNormal];
        [segmented setTitleTextAttributes:selectedAttributes forState:UIControlStateSelected];
    } else if ([view isKindOfClass:UISwitch.class]) {
        ((UISwitch *)view).onTintColor = ZLThemePrimaryColor();
    } else if ([view isKindOfClass:UISlider.class]) {
        UISlider *slider = (UISlider *)view;
        slider.minimumTrackTintColor = ZLThemePrimaryColor();
        slider.maximumTrackTintColor = ZLThemeOutlineColor();
    } else if ([view isKindOfClass:UIProgressView.class]) {
        UIProgressView *progress = (UIProgressView *)view;
        progress.progressTintColor = ZLThemePrimaryColor();
        progress.trackTintColor = ZLThemeOutlineColor();
    } else if ([view isKindOfClass:UIActivityIndicatorView.class]) {
        ((UIActivityIndicatorView *)view).color = ZLThemePrimaryColor();
    } else if ([view isKindOfClass:UIRefreshControl.class]) {
        ((UIRefreshControl *)view).tintColor = ZLThemePrimaryColor();
    } else if ([view isKindOfClass:UITextField.class]) {
        ((UITextField *)view).tintColor = ZLThemePrimaryColor();
    }
    for (UIView *subview in view.subviews) {
        ZLApplyThemeToSubviews(subview);
    }
}

void ZLApplyThemeToViewController(UIViewController *viewController) {
    if (!viewController || !viewController.isViewLoaded) return;
    viewController.view.tintColor = ZLThemePrimaryColor();
    viewController.view.backgroundColor = ZLThemeBackgroundColor();

    if ([viewController isKindOfClass:UINavigationController.class]) {
        ZLApplyThemeToNavigationController((UINavigationController *)viewController);
    } else if (viewController.navigationController) {
        ZLApplyThemeToNavigationController(viewController.navigationController);
    }

    if ([viewController isKindOfClass:UITableViewController.class]) {
        UITableView *table = ((UITableViewController *)viewController).tableView;
        table.backgroundColor = ZLThemeBackgroundColor();
        table.separatorColor = ZLThemeOutlineColor();
        table.sectionIndexColor = ZLThemePrimaryColor();
    }
    ZLApplyThemeToSubviews(viewController.view);
}

static void ZLApplyThemeToControllerTree(UIViewController *controller) {
    if (!controller) return;
    ZLApplyThemeToViewController(controller);

    if ([controller isKindOfClass:UISplitViewController.class]) {
        for (UIViewController *child in ((UISplitViewController *)controller).viewControllers) {
            ZLApplyThemeToControllerTree(child);
        }
        return;
    }
    if ([controller isKindOfClass:UINavigationController.class]) {
        for (UIViewController *child in ((UINavigationController *)controller).viewControllers) {
            ZLApplyThemeToControllerTree(child);
        }
    } else {
        for (UIViewController *child in controller.childViewControllers) {
            ZLApplyThemeToControllerTree(child);
        }
    }
}

void ZLApplyThemeToWindow(UIWindow *window) {
    if (!window) return;
    window.overrideUserInterfaceStyle = ZLThemeUserInterfaceStyle();
    window.tintColor = ZLThemePrimaryColor();
    if (window.rootViewController) {
        ZLApplyThemeToControllerTree(window.rootViewController);
    }
}

void ZLNotifyThemeChanged(void) {
    [[NSNotificationCenter defaultCenter] postNotificationName:ZLauncherThemeDidChangeNotification object:nil];
}
