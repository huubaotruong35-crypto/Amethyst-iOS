#import "LauncherRendererSettingsViewController.h"
#import <math.h>

#import "LauncherPreferences.h"
#import "ios_uikit_bridge.h"
#import "PLProfiles.h"
#import "ZLauncherGameDataUtils.h"
#import "utils.h"

@interface LauncherRendererSettingsViewController ()
@property(nonatomic) NSMutableDictionary<NSString *, id> *configuration;
@property(nonatomic) NSString *configurationDirectory;
@property(nonatomic) NSString *configurationPath;
@property(nonatomic) NSArray<NSDictionary *> *settingGroups;
@end

@implementation LauncherRendererSettingsViewController

- (void)viewDidLoad {
    [super viewDidLoad];

    self.title = @"Renderer settings";
    self.tableView = [[UITableView alloc] initWithFrame:CGRectZero style:UITableViewStyleInsetGrouped];
    self.tableView.keyboardDismissMode = UIScrollViewKeyboardDismissModeInteractive;
    self.navigationItem.rightBarButtonItem =
        [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemRefresh
                                                       target:self
                                                       action:@selector(resetRendererSettings)];

    NSError *pathError = nil;
    self.configurationDirectory =
        [ZLauncherGameDataUtils mobileGluesConfigurationDirectoryForProfile:PLProfiles.current.selectedProfile
                                                                       error:&pathError];
    if (self.configurationDirectory.length == 0) {
        self.configuration = [NSMutableDictionary dictionary];
        showDialog(localize(@"Renderer settings", nil),
                   pathError.localizedDescription ?: @"The selected installation path is unavailable.");
    } else {
        self.configurationPath = [self.configurationDirectory stringByAppendingPathComponent:@"config.json"];
        [self loadConfiguration];
    }

    self.settingGroups = @[
        @{
            @"title": @"Compatibility",
            @"footer": @"These settings are applied by MobileGlues on the next launch. Automatic error handling is the safe default; suppressing GL errors should be used only to diagnose a specific incompatible mod.",
            @"rows": @[
                @{
                    @"key": @"enableNoError", @"title": @"OpenGL error handling", @"type": @"choice",
                    @"default": @0,
                    @"choices": @[
                        @{@"title": @"Automatic (recommended)", @"value": @0},
                        @{@"title": @"Normal checks", @"value": @1},
                        @{@"title": @"Ignore partial errors (debug only)", @"value": @2},
                        @{@"title": @"Ignore all errors (debug only)", @"value": @3}
                    ]
                },
                @{
                    @"title": @"MobileGlues ANGLE backend",
                    @"type": @"info",
                    @"detail": @"The internal ANGLE loader is excluded from this iOS MobileGlues build. Use the separate ANGLE renderer in the renderer picker instead."
                },
                @{
                    @"title": @"ANGLE depth-clear workaround",
                    @"type": @"info",
                    @"detail": @"This workaround belongs to MobileGlues' internal ANGLE path and is inactive in the current iOS build."
                }
            ]
        },
        @{
            @"title": @"OpenGL",
            @"footer": @"A reported OpenGL version is a compatibility override only. It cannot add capabilities that the iPhone GPU or the selected renderer does not implement.",
            @"rows": @[
                @{
                    @"key": @"customGLVersion", @"title": @"Reported OpenGL version", @"type": @"choice",
                    @"default": @0,
                    @"choices": @[
                        @{@"title": @"Automatic", @"value": @0},
                        @{@"title": @"OpenGL 3.2", @"value": @32},
                        @{@"title": @"OpenGL 3.3", @"value": @33},
                        @{@"title": @"OpenGL 4.0", @"value": @40},
                        @{@"title": @"OpenGL 4.1", @"value": @41},
                        @{@"title": @"OpenGL 4.2", @"value": @42},
                        @{@"title": @"OpenGL 4.3", @"value": @43},
                        @{@"title": @"OpenGL 4.4", @"value": @44},
                        @{@"title": @"OpenGL 4.5", @"value": @45},
                        @{@"title": @"OpenGL 4.6", @"value": @46}
                    ]
                },
                @{
                    @"key": @"enableExtDirectStateAccess", @"title": @"Direct State Access extension", @"type": @"switch",
                    @"default": @YES
                }
            ]
        },
        @{
            @"title": @"Performance",
            @"footer": @"MultiDraw is configured as an ordered preference list. MobileGlues filters out strategies that are unavailable for the current GL entry point or GPU, then falls back through the remaining order. Per-entry overrides are optional; leave them inherited unless a specific game or mod needs a workaround.",
            @"rows": @[
                @{
                    @"key": @"maxGlslCacheSize", @"title": @"Shader cache limit", @"type": @"slider",
                    @"default": @30, @"min": @0, @"max": @256
                },
                @{
                    @"key": @"multidrawOrder", @"title": @"Global MultiDraw order", @"type": @"choice",
                    @"default": @"",
                    @"choices": @[
                        @{@"title": @"Automatic (upstream default)", @"value": @""},
                        @{@"title": @"Prefer native and batched paths", @"value": @"native,multiindirect,multibasevertex,multiarrays,indirect,basevertex,unroll,compute"},
                        @{@"title": @"Prefer indirect paths", @"value": @"multiindirect,indirect,native,multibasevertex,multiarrays,basevertex,unroll,compute"},
                        @{@"title": @"Prefer compatibility loops", @"value": @"unroll,indirect,basevertex,native,multiarrays,multiindirect,multibasevertex,compute"}
                    ]
                },
                @{
                    @"key": @"multidrawOrderArrays", @"title": @"glMultiDrawArrays order", @"type": @"choice",
                    @"default": @"",
                    @"choices": @[
                        @{@"title": @"Inherit global order", @"value": @""},
                        @{@"title": @"Prefer native MultiDrawArrays", @"value": @"multiarrays,multiindirect,unroll"},
                        @{@"title": @"Prefer MultiDrawIndirect", @"value": @"multiindirect,multiarrays,unroll"},
                        @{@"title": @"Prefer unrolled draws", @"value": @"unroll,multiindirect,multiarrays"}
                    ]
                },
                @{
                    @"key": @"multidrawOrderElements", @"title": @"glMultiDrawElements order", @"type": @"choice",
                    @"default": @"",
                    @"choices": @[
                        @{@"title": @"Inherit global order", @"value": @""},
                        @{@"title": @"Prefer native MultiDrawElements", @"value": @"multiarrays,multiindirect,multibasevertex,indirect,unroll"},
                        @{@"title": @"Prefer indirect paths", @"value": @"indirect,multiindirect,multiarrays,multibasevertex,unroll"},
                        @{@"title": @"Prefer unrolled draws", @"value": @"unroll,indirect,multiarrays,multiindirect,multibasevertex"}
                    ]
                },
                @{
                    @"key": @"multidrawOrderElementsBaseVertex", @"title": @"glMultiDrawElementsBaseVertex order", @"type": @"choice",
                    @"default": @"",
                    @"choices": @[
                        @{@"title": @"Inherit global order", @"value": @""},
                        @{@"title": @"Prefer native base-vertex batching", @"value": @"multibasevertex,multiindirect,indirect,basevertex,unroll,compute"},
                        @{@"title": @"Prefer single base-vertex draws", @"value": @"basevertex,multibasevertex,indirect,multiindirect,unroll,compute"},
                        @{@"title": @"Prefer compatibility loops", @"value": @"unroll,indirect,basevertex,multiindirect,multibasevertex,compute"}
                    ]
                },
                @{
                    @"key": @"multidrawOrderArraysIndirect", @"title": @"glMultiDrawArraysIndirect order", @"type": @"choice",
                    @"default": @"",
                    @"choices": @[
                        @{@"title": @"Inherit global order", @"value": @""},
                        @{@"title": @"Prefer MultiDrawIndirect", @"value": @"multiindirect,indirect"},
                        @{@"title": @"Prefer indirect fallback", @"value": @"indirect,multiindirect"}
                    ]
                },
                @{
                    @"key": @"multidrawOrderElementsIndirect", @"title": @"glMultiDrawElementsIndirect order", @"type": @"choice",
                    @"default": @"",
                    @"choices": @[
                        @{@"title": @"Inherit global order", @"value": @""},
                        @{@"title": @"Prefer MultiDrawIndirect", @"value": @"multiindirect,indirect"},
                        @{@"title": @"Prefer indirect fallback", @"value": @"indirect,multiindirect"}
                    ]
                },
                @{
                    @"key": @"enableExtComputeShader", @"title": @"Compute-shader extension", @"type": @"switch",
                    @"default": @NO
                },
                @{
                    @"key": @"enableExtTimerQuery", @"title": @"Timer-query extension", @"type": @"switch",
                    @"default": @NO
                },
                @{
                    @"key": @"fsr1Setting", @"title": @"FSR 1 scaling preset", @"type": @"choice",
                    @"default": @0,
                    @"choices": @[
                        @{@"title": @"Disabled", @"value": @0},
                        @{@"title": @"Ultra Quality", @"value": @1},
                        @{@"title": @"Quality", @"value": @2},
                        @{@"title": @"Balanced", @"value": @3},
                        @{@"title": @"Performance", @"value": @4}
                    ]
                }
            ]
        },
        @{
            @"title": @"Backend availability",
            @"footer": @"Only backends with an iOS implementation are selectable. Android native drivers and Android-only libraries are not copied into this iOS app.",
            @"rows": @[
                @{
                    @"title": @"Window backend",
                    @"type": @"info",
                    @"detail": @"Auto reads each installation version JSON and detects GLFW versus SDL3 plus its exact LWJGL version. This build ships LWJGL 3.3.3 with GLFW. Minecraft 26.2 requires 3.4.1 and Minecraft 26.3+ requires SDL3/LWJGL 3.4.3, so unsupported combinations are blocked before launch until their matching iOS runtime is bundled."
                },
                @{
                    @"title": @"SFPEW compatibility layer",
                    @"type": @"info",
                    @"detail": @"SFPEW is not bundled in this iOS target. It cannot be enabled by writing a setting to config.json."
                },
                @{
                    @"title": @"Turnip / Vulkan driver",
                    @"type": @"info",
                    @"detail": @"Turnip packages built for Android are ELF/Bionic driver modules, not iOS Mach-O frameworks. This iOS build does not bundle an installable Turnip driver."
                }
            ]
        }
    ];

    [self.tableView reloadData];
}

- (void)loadConfiguration {
    self.configuration = [NSMutableDictionary dictionary];
    if (self.configurationPath.length == 0) return;

    NSData *data = [NSData dataWithContentsOfFile:self.configurationPath];
    if (data.length == 0) return;

    NSError *error = nil;
    id parsed = [NSJSONSerialization JSONObjectWithData:data
                                                options:NSJSONReadingMutableContainers
                                                  error:&error];
    if ([parsed isKindOfClass:NSDictionary.class]) {
        [self.configuration addEntriesFromDictionary:parsed];
        return;
    }

    NSString *backupPath = [self.configurationPath stringByAppendingFormat:@".invalid-%@", NSUUID.UUID.UUIDString];
    NSError *backupError = nil;
    [NSFileManager.defaultManager moveItemAtPath:self.configurationPath toPath:backupPath error:&backupError];
    showDialog(@"MobileGlues config was invalid",
               backupError ? (error.localizedDescription ?: backupError.localizedDescription)
                           : @"The invalid config was preserved as a backup. Defaults are shown until you save a setting.");
}

- (id)valueForRow:(NSDictionary *)row {
    id value = self.configuration[row[@"key"]];
    return value ?: row[@"default"];
}

- (NSString *)displayValueForRow:(NSDictionary *)row {
    id value = [self valueForRow:row];
    if ([row[@"type"] isEqualToString:@"slider"]) {
        return [NSString stringWithFormat:@"%@ MiB", value ?: @0];
    }
    for (NSDictionary *choice in row[@"choices"]) {
        if ([choice[@"value"] isEqual:value]) return choice[@"title"];
    }
    return @"";
}

- (BOOL)saveConfiguration {
    if (self.configurationPath.length == 0 || self.configurationDirectory.length == 0) return NO;

    NSError *error = nil;
    if (![NSFileManager.defaultManager createDirectoryAtPath:self.configurationDirectory
                                 withIntermediateDirectories:YES
                                                  attributes:nil
                                                       error:&error]) {
        showDialog(localize(@"Error", nil), error.localizedDescription);
        return NO;
    }

    NSData *data = [NSJSONSerialization dataWithJSONObject:self.configuration
                                                   options:NSJSONWritingPrettyPrinted
                                                     error:&error];
    if (data == nil ||
        ![data writeToFile:self.configurationPath options:NSDataWritingAtomic error:&error]) {
        showDialog(localize(@"Error", nil), error.localizedDescription ?: @"Could not write MobileGlues config.json.");
        return NO;
    }
    return YES;
}

- (void)resetRendererSettings {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Reset renderer settings?"
                                                                   message:@"Only the MobileGlues settings managed by this screen will be removed. Other config.json keys are preserved."
                                                            preferredStyle:UIAlertControllerStyleActionSheet];
    __weak LauncherRendererSettingsViewController *weakSelf = self;
    [alert addAction:[UIAlertAction actionWithTitle:@"Reset" style:UIAlertActionStyleDestructive
                                             handler:^(UIAlertAction *action) {
        LauncherRendererSettingsViewController *strongSelf = weakSelf;
        if (!strongSelf) return;
        NSArray *keys = @[
            @"enableNoError", @"enableExtComputeShader", @"enableExtTimerQuery",
            @"enableExtDirectStateAccess", @"customGLVersion", @"fsr1Setting",
            @"maxGlslCacheSize", @"multidrawOrder", @"multidrawOrderArrays",
            @"multidrawOrderElements", @"multidrawOrderElementsBaseVertex",
            @"multidrawOrderArraysIndirect", @"multidrawOrderElementsIndirect",
            // Remove legacy settings from the earlier iOS MobileGlues bridge.
            @"enableANGLE", @"enableExtGL43", @"angleDepthClearFixMode", @"multidrawMode"
        ];
        [strongSelf.configuration removeObjectsForKeys:keys];
        if ([strongSelf saveConfiguration]) [strongSelf.tableView reloadData];
    }]];
    [alert addAction:[UIAlertAction actionWithTitle:localize(@"Cancel", nil)
                                              style:UIAlertActionStyleCancel handler:nil]];
    UITableViewCell *source = self.tableView.visibleCells.firstObject;
    alert.popoverPresentationController.sourceView = source ?: self.view;
    alert.popoverPresentationController.sourceRect = source ? source.bounds : self.view.bounds;
    [self presentViewController:alert animated:YES completion:nil];
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    return self.settingGroups.count;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return [self.settingGroups[section][@"rows"] count];
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    return self.settingGroups[section][@"title"];
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    return self.settingGroups[section][@"footer"];
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    NSDictionary *row = self.settingGroups[indexPath.section][@"rows"][indexPath.row];
    NSString *type = row[@"type"];
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"renderer-setting"];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle
                                      reuseIdentifier:@"renderer-setting"];
        cell.textLabel.numberOfLines = 0;
        cell.detailTextLabel.numberOfLines = 0;
    }

    cell.textLabel.text = row[@"title"];
    cell.detailTextLabel.textColor = UIColor.secondaryLabelColor;
    cell.accessoryView = nil;
    cell.accessoryType = UITableViewCellAccessoryNone;
    cell.selectionStyle = UITableViewCellSelectionStyleNone;

    if ([type isEqualToString:@"switch"]) {
        UISwitch *toggle = [[UISwitch alloc] init];
        toggle.on = [[self valueForRow:row] boolValue];
        toggle.tag = indexPath.section * 100 + indexPath.row;
        [toggle addTarget:self action:@selector(settingSwitchChanged:) forControlEvents:UIControlEventValueChanged];
        cell.accessoryView = toggle;
        cell.detailTextLabel.text = nil;
    } else if ([type isEqualToString:@"slider"]) {
        UISlider *slider = [[UISlider alloc] initWithFrame:CGRectMake(0, 0, 142, 32)];
        slider.minimumValue = [row[@"min"] floatValue];
        slider.maximumValue = [row[@"max"] floatValue];
        slider.value = [[self valueForRow:row] floatValue];
        slider.continuous = NO;
        slider.tag = indexPath.section * 100 + indexPath.row;
        [slider addTarget:self action:@selector(settingSliderChanged:) forControlEvents:UIControlEventValueChanged];
        cell.accessoryView = slider;
        cell.detailTextLabel.text = [self displayValueForRow:row];
    } else if ([type isEqualToString:@"choice"]) {
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        cell.selectionStyle = UITableViewCellSelectionStyleDefault;
        cell.detailTextLabel.text = [self displayValueForRow:row];
    } else {
        cell.detailTextLabel.text = row[@"detail"];
    }

    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    NSDictionary *row = self.settingGroups[indexPath.section][@"rows"][indexPath.row];
    if (![row[@"type"] isEqualToString:@"choice"]) return;

    UIAlertController *alert = [UIAlertController alertControllerWithTitle:row[@"title"]
                                                                   message:nil
                                                            preferredStyle:UIAlertControllerStyleActionSheet];
    __weak LauncherRendererSettingsViewController *weakSelf = self;
    for (NSDictionary *choice in row[@"choices"]) {
        id optionValue = choice[@"value"];
        BOOL isSelected = [[self valueForRow:row] isEqual:optionValue];
        NSString *choiceTitle = isSelected ? [@"✓ " stringByAppendingString:choice[@"title"]] : choice[@"title"];
        UIAlertAction *action = [UIAlertAction actionWithTitle:choiceTitle
                                                         style:UIAlertActionStyleDefault
                                                       handler:^(UIAlertAction *selectedAction) {
            LauncherRendererSettingsViewController *strongSelf = weakSelf;
            if (!strongSelf) return;
            strongSelf.configuration[row[@"key"]] = optionValue;
            if ([strongSelf saveConfiguration]) [strongSelf.tableView reloadRowsAtIndexPaths:@[indexPath]
                                                                              withRowAnimation:UITableViewRowAnimationNone];
        }];
        [alert addAction:action];
    }
    [alert addAction:[UIAlertAction actionWithTitle:localize(@"Cancel", nil)
                                              style:UIAlertActionStyleCancel handler:nil]];
    UITableViewCell *source = [tableView cellForRowAtIndexPath:indexPath];
    alert.popoverPresentationController.sourceView = source;
    alert.popoverPresentationController.sourceRect = source.bounds;
    [self presentViewController:alert animated:YES completion:nil];
}

- (NSDictionary *)rowForTag:(NSInteger)tag indexPath:(NSIndexPath **)indexPathOut {
    NSInteger section = tag / 100;
    NSInteger row = tag % 100;
    if (section < 0 || section >= (NSInteger)self.settingGroups.count) return nil;
    NSArray *rows = self.settingGroups[section][@"rows"];
    if (row < 0 || row >= (NSInteger)rows.count) return nil;
    if (indexPathOut) *indexPathOut = [NSIndexPath indexPathForRow:row inSection:section];
    return rows[row];
}

- (void)settingSwitchChanged:(UISwitch *)sender {
    NSIndexPath *indexPath = nil;
    NSDictionary *row = [self rowForTag:sender.tag indexPath:&indexPath];
    if (!row) return;
    self.configuration[row[@"key"]] = @(sender.isOn);
    if (![self saveConfiguration]) {
        sender.on = !sender.isOn;
        return;
    }
    [self.tableView reloadRowsAtIndexPaths:@[indexPath] withRowAnimation:UITableViewRowAnimationNone];
}

- (void)settingSliderChanged:(UISlider *)sender {
    NSIndexPath *indexPath = nil;
    NSDictionary *row = [self rowForTag:sender.tag indexPath:&indexPath];
    if (!row) return;
    NSInteger value = (NSInteger)lroundf(sender.value);
    self.configuration[row[@"key"]] = @(value);
    [self saveConfiguration];
    [self.tableView reloadRowsAtIndexPaths:@[indexPath] withRowAnimation:UITableViewRowAnimationNone];
}

@end
