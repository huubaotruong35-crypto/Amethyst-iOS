#import "LauncherRendererSettingsViewController.h"
#import <math.h>
#import <CoreFoundation/CoreFoundation.h>
#import <errno.h>
#import <sys/stat.h>

#import "LauncherPreferences.h"
#import "ios_uikit_bridge.h"
#import "PLProfiles.h"
#import "ZLauncherGameDataUtils.h"
#import "utils.h"
#import "ZLauncherTheme.h"

@interface LauncherRendererSettingsViewController ()
@property(nonatomic) NSMutableDictionary<NSString *, id> *configuration;
@property(nonatomic) NSString *configurationDirectory;
@property(nonatomic) NSString *configurationPath;
@property(nonatomic) NSArray<NSDictionary *> *settingGroups;
@property(nonatomic, copy) NSString *activeVersionID;
@property(nonatomic, copy) NSString *graphicsAPISelection;
- (BOOL)saveConfiguration;
- (BOOL)activeVersionSupportsGraphicsAPI;
- (NSString *)graphicsAPIOptionsPath;
- (NSString *)loadGraphicsAPIValue;
- (BOOL)saveGraphicsAPIValue:(NSString *)value;
@end


@interface ZLRendererOrderEditorViewController : UITableViewController
@property(nonatomic, copy) NSString *editorTitle;
@property(nonatomic, strong) NSMutableArray<NSDictionary *> *orderedOptions;
@property(nonatomic, copy) void (^saveHandler)(NSArray<NSString *> *orderedValues);
@property(nonatomic, copy) void (^resetHandler)(void);
@end

@implementation ZLRendererOrderEditorViewController

- (instancetype)initWithTitle:(NSString *)title
                      options:(NSArray<NSDictionary *> *)options
                        order:(NSArray<NSString *> *)order
                   saveHandler:(void (^)(NSArray<NSString *> *))saveHandler
                  resetHandler:(void (^)(void))resetHandler {
    self = [super initWithStyle:UITableViewStyleInsetGrouped];
    if (self) {
        _editorTitle = [title copy];
        _saveHandler = [saveHandler copy];
        _resetHandler = [resetHandler copy];
        NSMutableDictionary<NSString *, NSDictionary *> *byValue = [NSMutableDictionary dictionary];
        for (NSDictionary *option in options) {
            NSString *value = [option[@"value"] isKindOfClass:NSString.class] ? option[@"value"] : nil;
            if (value.length > 0) byValue[value] = option;
        }
        _orderedOptions = [NSMutableArray array];
        NSMutableSet<NSString *> *seen = [NSMutableSet set];
        for (NSString *value in order) {
            NSDictionary *option = byValue[value];
            if (option && ![seen containsObject:value]) {
                [_orderedOptions addObject:option];
                [seen addObject:value];
            }
        }
        for (NSDictionary *option in options) {
            NSString *value = option[@"value"];
            if (value.length > 0 && ![seen containsObject:value]) {
                [_orderedOptions addObject:option];
                [seen addObject:value];
            }
        }
    }
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    ZLApplyThemeToViewController(self);
    self.tableView.backgroundColor = ZLThemeBackgroundColor();
    self.tableView.separatorColor = ZLThemeOutlineColor();
    self.title = self.editorTitle;
    self.tableView.allowsSelection = NO;
    self.tableView.tableFooterView = [UIView new];
    self.tableView.editing = YES;
    self.navigationItem.leftBarButtonItem =
        [[UIBarButtonItem alloc] initWithTitle:@"Use default"
                                         style:UIBarButtonItemStylePlain
                                        target:self
                                        action:@selector(resetOrder)];
    self.navigationItem.rightBarButtonItem =
        [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone
                                                     target:self
                                                     action:@selector(saveOrder)];
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return self.orderedOptions.count;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    static NSString * const reuseIdentifier = @"renderer-multidraw-order";
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:reuseIdentifier];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle
                                      reuseIdentifier:reuseIdentifier];
    }
    NSDictionary *option = self.orderedOptions[indexPath.row];
    cell.textLabel.text = option[@"title"] ?: option[@"value"];
    cell.detailTextLabel.text = option[@"detail"];
    cell.backgroundColor = ZLThemeSurfaceColor();
    cell.contentView.backgroundColor = ZLThemeSurfaceColor();
    cell.textLabel.textColor = ZLThemeTextColor();
    cell.textLabel.font = [UIFont systemFontOfSize:14.5 weight:UIFontWeightSemibold];
    cell.detailTextLabel.textColor = ZLThemeSecondaryTextColor();
    cell.layer.cornerRadius = 14.0;
    cell.layer.cornerCurve = kCACornerCurveContinuous;
    cell.clipsToBounds = YES;
    cell.selectionStyle = UITableViewCellSelectionStyleNone;
    cell.showsReorderControl = YES;
    return cell;
}

- (BOOL)tableView:(UITableView *)tableView canMoveRowAtIndexPath:(NSIndexPath *)indexPath {
    return YES;
}

- (void)tableView:(UITableView *)tableView
 moveRowAtIndexPath:(NSIndexPath *)sourceIndexPath
      toIndexPath:(NSIndexPath *)destinationIndexPath {
    if (sourceIndexPath.row >= self.orderedOptions.count ||
        destinationIndexPath.row >= self.orderedOptions.count) return;
    NSDictionary *item = self.orderedOptions[sourceIndexPath.row];
    [self.orderedOptions removeObjectAtIndex:sourceIndexPath.row];
    [self.orderedOptions insertObject:item atIndex:destinationIndexPath.row];
}

- (void)saveOrder {
    NSMutableArray<NSString *> *values = [NSMutableArray arrayWithCapacity:self.orderedOptions.count];
    for (NSDictionary *option in self.orderedOptions) {
        NSString *value = [option[@"value"] isKindOfClass:NSString.class] ? option[@"value"] : nil;
        if (value.length > 0) [values addObject:value];
    }
    if (self.saveHandler) self.saveHandler(values);
    [self dismissViewControllerAnimated:YES completion:nil];
}

- (void)resetOrder {
    if (self.resetHandler) self.resetHandler();
    [self dismissViewControllerAnimated:YES completion:nil];
}

@end

static BOOL ZLIsJSONBooleanValue(id value) {
    if (![value isKindOfClass:NSNumber.class]) return NO;
    return CFGetTypeID((__bridge CFTypeRef)value) == CFBooleanGetTypeID();
}

static NSString *ZLRendererBaseGameVersionIdentifier(NSString *versionID, NSDictionary *profile) {
    if (![versionID isKindOfClass:NSString.class] || versionID.length == 0 || versionID.length > 128) return nil;
    NSString *baseDirectory = [ZLauncherGameDataUtils gameDataDirectoryForProfile:profile ?: @{} error:nil];
    if (baseDirectory.length == 0) return versionID;

    NSCharacterSet *unsafeCharacters = [NSCharacterSet characterSetWithCharactersInString:@"/\\:"];
    NSString *current = versionID;
    NSMutableSet<NSString *> *visited = [NSMutableSet set];
    for (NSUInteger depth = 0; depth < 8 && current.length > 0; depth++) {
        if ([visited containsObject:current] ||
            [current rangeOfCharacterFromSet:unsafeCharacters].location != NSNotFound ||
            [current rangeOfCharacterFromSet:NSCharacterSet.controlCharacterSet].location != NSNotFound) break;
        [visited addObject:current];

        NSString *jsonPath = [[baseDirectory stringByAppendingPathComponent:
            [NSString stringWithFormat:@"versions/%@/%@.json", current, current]] stringByStandardizingPath];
        if (![ZLauncherGameDataUtils isPath:jsonPath insideDirectory:baseDirectory]) break;
        struct stat jsonInfo;
        if (lstat(jsonPath.fileSystemRepresentation, &jsonInfo) != 0 ||
            !S_ISREG(jsonInfo.st_mode) || S_ISLNK(jsonInfo.st_mode) ||
            jsonInfo.st_size <= 0 || jsonInfo.st_size > 2 * 1024 * 1024) break;

        NSData *jsonData = [NSData dataWithContentsOfFile:jsonPath];
        NSDictionary *json = jsonData
            ? [NSJSONSerialization JSONObjectWithData:jsonData options:0 error:nil] : nil;
        NSString *parent = [json[@"inheritsFrom"] isKindOfClass:NSString.class] ? json[@"inheritsFrom"] : nil;
        if (parent.length == 0 || [parent isEqualToString:current] ||
            [parent rangeOfCharacterFromSet:unsafeCharacters].location != NSNotFound ||
            [parent rangeOfCharacterFromSet:NSCharacterSet.controlCharacterSet].location != NSNotFound) break;
        current = parent;
    }
    return current;
}

static BOOL ZLParseRendererVersionID(NSString *versionID, NSDictionary *profile,
                                     NSInteger *majorOut, NSInteger *minorOut) {
    NSString *resolvedVersionID = ZLRendererBaseGameVersionIdentifier(versionID, profile);
    if (resolvedVersionID.length == 0) return NO;
    NSString *pattern = ([resolvedVersionID hasPrefix:@"fabric-loader-"] ||
                         [resolvedVersionID hasPrefix:@"quilt-loader-"])
        ? @"([0-9]+)\\.([0-9]+)(?:\\.([0-9]+))?$"
        : @"^([0-9]+)\\.([0-9]+)(?:\\.([0-9]+))?";
    NSRegularExpression *expression = [NSRegularExpression
        regularExpressionWithPattern:pattern options:0 error:nil];
    NSTextCheckingResult *match = [expression firstMatchInString:resolvedVersionID
        options:0 range:NSMakeRange(0, resolvedVersionID.length)];
    if (!match || match.numberOfRanges < 3) return NO;
    if (majorOut) *majorOut = [[resolvedVersionID substringWithRange:[match rangeAtIndex:1]] integerValue];
    if (minorOut) *minorOut = [[resolvedVersionID substringWithRange:[match rangeAtIndex:2]] integerValue];
    return YES;
}

@implementation LauncherRendererSettingsViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    ZLApplyThemeToViewController(self);
    self.view.backgroundColor = ZLThemeBackgroundColor();

    self.title = localize(@"Renderer settings", nil);
    self.tableView = [[UITableView alloc] initWithFrame:CGRectZero style:UITableViewStyleInsetGrouped];
    self.tableView.keyboardDismissMode = UIScrollViewKeyboardDismissModeInteractive;
    self.tableView.backgroundColor = ZLThemeBackgroundColor();
    self.tableView.separatorColor = ZLThemeOutlineColor();
    UIBarButtonItem *safePresetItem =
        [[UIBarButtonItem alloc] initWithImage:[UIImage systemImageNamed:@"checkmark.shield"]
                                         style:UIBarButtonItemStylePlain
                                        target:self
                                        action:@selector(applyIOSCompatibilityPreset)];
    safePresetItem.accessibilityLabel = localize(@"renderer.safe_preset", nil);
    UIBarButtonItem *resetItem =
        [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemRefresh
                                                       target:self
                                                       action:@selector(resetRendererSettings)];
    self.navigationItem.rightBarButtonItems = @[resetItem, safePresetItem];

    NSDictionary *selectedProfile = PLProfiles.current.selectedProfile ?: @{};
    NSString *profileVersion = [selectedProfile[@"lastVersionId"] isKindOfClass:NSString.class]
        ? selectedProfile[@"lastVersionId"] : nil;
    if ([profileVersion isEqualToString:@"latest-release"]) {
        NSString *resolved = getPrefObject(@"internal.latest_version.release");
        if (resolved.length > 0) profileVersion = resolved;
    } else if ([profileVersion isEqualToString:@"latest-snapshot"]) {
        NSString *resolved = getPrefObject(@"internal.latest_version.snapshot");
        if (resolved.length > 0) profileVersion = resolved;
    }
    self.activeVersionID = profileVersion ?: @"";
    self.graphicsAPISelection = [self loadGraphicsAPIValue];
    BOOL supportsGraphicsAPI = [self activeVersionSupportsGraphicsAPI];

    NSArray<NSString *> *rendererKeys = getRendererKeys(NO);
    NSArray<NSString *> *rendererNames = getRendererNames(NO);
    NSMutableArray<NSDictionary *> *overrideChoices = [NSMutableArray arrayWithObject:@{
        @"title": @"Follow profile renderer",
        @"value": @""
    }];
    for (NSUInteger index = 0; index < rendererKeys.count && index < rendererNames.count; index++) {
        NSString *key = rendererKeys[index];
        NSString *title = rendererNames[index];
        if ([key isEqualToString:@"auto"]) title = @"Automatic (recommended)";
        [overrideChoices addObject:@{@"title": title, @"value": key}];
    }

    NSString *windowBackendDetail = @"Select a Minecraft version in Profile settings to see its detected window backend.";
    if (self.activeVersionID.length > 0) {
        NSInteger major = 0, minor = 0;
        if (!ZLParseRendererVersionID(self.activeVersionID, selectedProfile, &major, &minor)) {
            windowBackendDetail = [NSString stringWithFormat:@"Could not parse the Minecraft version suffix in %@. Auto will validate the version metadata before launch.", self.activeVersionID];
        } else if (major > 26 || (major == 26 && minor >= 3)) {
            windowBackendDetail = [NSString stringWithFormat:@"%@ uses SDL3 with LWJGL 3.4.3 and the bundled MoltenVK 1.4.2 runtime. Auto detects this from the version metadata; do not force the legacy GLFW path.", self.activeVersionID];
        } else if (major == 26 && minor == 2) {
            windowBackendDetail = [NSString stringWithFormat:@"%@ declares LWJGL 3.4.1 with GLFW. Z Launcher selects a matched LWJGL 3.4.1 Java/native pair with the iOS GLFW bridge, not mixed 3.3.3 and 3.4.x files.", self.activeVersionID];
        } else {
            windowBackendDetail = [NSString stringWithFormat:@"%@ uses the legacy GLFW/LWJGL 3.3.3 bundle when its version metadata declares that runtime. Auto checks the exact LWJGL coordinates before launch.", self.activeVersionID];
        }
    }

    NSError *pathError = nil;
    self.configurationDirectory = self.activeVersionID.length > 0
        ? [ZLauncherGameDataUtils mobileGluesConfigurationDirectoryForProfile:selectedProfile
                                                              versionIdentifier:self.activeVersionID
                                                                          error:&pathError]
        : [ZLauncherGameDataUtils mobileGluesConfigurationDirectoryForProfile:selectedProfile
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
            @"title": @"Minecraft Graphics API",
            @"footer": supportsGraphicsAPI
                ? @"Saved in this Minecraft version's isolated options.txt. Default leaves Minecraft's fallback policy in control. Prefer Vulkan uses MoltenVK on iOS and remains experimental; Minecraft may fall back to OpenGL if Vulkan cannot initialize."
                : @"Minecraft added this option in 26.2, but Vulkan preference is exposed only for the verified SDL3 26.3+ path. The 26.2 GLFW path uses the matched LWJGL 3.4.1 compatibility runtime.",
            @"rows": @[
                @{
                    @"key": @"graphicsAPI",
                    @"title": @"Graphics API preference",
                    @"type": supportsGraphicsAPI ? @"choice" : @"info",
                    @"default": @"default",
                    @"detail": @"Choose the graphics API Minecraft should prefer.",
                    @"choices": @[
                        @{@"title": @"Default (game-managed)", @"value": @"default"},
                        @{@"title": @"Prefer OpenGL", @"value": @"opengl"},
                        @{@"title": @"Prefer Vulkan (experimental)", @"value": @"vulkan"}
                    ]
                }
            ]
        },
        @{
            @"title": @"Version-specific renderer",
            @"footer": self.activeVersionID.length > 0
                ? [NSString stringWithFormat:@"This override applies only to %@ in the selected profile. Follow profile renderer inherits the profile-level choice; Automatic runs the compatibility policy using version and mod metadata.", self.activeVersionID]
                : @"Select a Minecraft version in Profile settings before creating a per-version renderer override.",
            @"rows": @[
                @{
                    @"key": @"rendererOverride",
                    @"title": self.activeVersionID.length > 0
                        ? [NSString stringWithFormat:@"Renderer for %@", self.activeVersionID]
                        : @"Renderer override",
                    @"type": self.activeVersionID.length > 0 ? @"choice" : @"info",
                    @"default": @"",
                    @"choices": overrideChoices,
                    @"detail": @"No Minecraft version is selected."
                }
            ]
        },
        @{
            @"title": @"Selection policy",
            @"footer": @"Auto is the recommended setting. It reads installed mod metadata and the Minecraft version, then chooses only a renderer whose native library is bundled in this iOS app.",
            @"rows": @[
                @{
                    @"title": @"Automatic renderer policy",
                    @"type": @"info",
                    @"detail": @"Graphics-stack metadata such as Sodium, Embeddium, Iris, OptiFine, Indium and Distant Horizons is treated as a MobileGlues hint. Other gameplay and map mods do not force a renderer. This is a compatibility heuristic, not a guarantee; use the per-version override when testing a different bundled renderer. Very old Minecraft versions use GL4ES; modern vanilla versions use ANGLE when available, with a bundled-renderer fallback."
                }
            ]
        },
        @{
            @"title": @"Compatibility",
            @"footer": @"These settings are applied by MobileGlues on the next launch. Automatic error handling is the safe default; suppressing GL errors should be used only to diagnose a specific incompatible mod.",
            @"rows": @[
                @{
                    @"key": @"enableNoError", @"title": @"OpenGL error handling", @"type": @"choice",
                    @"default": @0,
                    @"choices": @[
                        @{@"title": @"Automatic / normal checks (recommended)", @"value": @0},
                        @{@"title": @"Ignore partial errors (debug only)", @"value": @2},
                        @{@"title": @"Ignore all errors (debug only)", @"value": @3}
                    ]
                },
                @{
                    @"title": @"MobileGlues ANGLE backend",
                    @"type": @"info",
                    @"detail": @"MobileGlues' internal ANGLE loader is disabled in this Apple build. Do not force enableAngle here. To test ANGLE, choose the separate Z Launcher ANGLE renderer; it requires Minecraft 1.17 or newer."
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
            @"footer": @"iOS compatibility default: report OpenGL 3.3 and disable Direct State Access. MobileGlues capability-filters MultiDraw paths against the active GLES driver; unsupported paths fall back to unrolled draws. The reported version does not create GPU features. Automatic (0) uses MobileGlues' compiled OpenGL 4.0 default; choose a higher level only for a mod that requires it.",
            @"rows": @[
                @{
                    @"key": @"customGLVersion", @"title": @"Reported OpenGL version", @"type": @"choice",
                    @"default": @33,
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
                    @"default": @NO
                }
            ]
        },
        @{
            @"title": @"Performance",
            @"footer": @"Auto prioritizes batched MultiDraw paths that the driver confirms it supports, then keeps unrolled compatibility draws as the universal fallback. MobileGlues checks both the advertised capability and the resolved entry point before selecting a backend; unavailable extensions are skipped rather than called blindly.",
            @"rows": @[
                @{
                    @"key": @"maxGlslCacheSize", @"title": @"Shader cache limit", @"type": @"slider",
                    @"default": @30, @"min": @0, @"max": @256
                },
                @{
                    @"key": @"multidrawOrder", @"title": @"Global MultiDraw priority", @"type": @"orderedChoice",
                    @"defaultOrder": @[@"native", @"multiindirect", @"multibasevertex", @"multiarrays", @"indirect", @"basevertex", @"unroll", @"compute"],
                    @"choices": @[
                        @{@ "title": @"Native / upstream automatic", @"value": @"native", @"detail": @"Use MobileGlues' native strategy for each GL entry point."},
                        @{@ "title": @"MultiDrawIndirect", @"value": @"multiindirect"},
                        @{@ "title": @"MultiBaseVertex", @"value": @"multibasevertex"},
                        @{@ "title": @"MultiDrawArrays", @"value": @"multiarrays"},
                        @{@ "title": @"Indirect", @"value": @"indirect"},
                        @{@ "title": @"BaseVertex", @"value": @"basevertex"},
                        @{@ "title": @"Unrolled compatibility draws", @"value": @"unroll"},
                        @{@ "title": @"Compute-shader fusion", @"value": @"compute"}
                    ]
                },
                @{
                    @"key": @"multidrawOrderArrays", @"title": @"glMultiDrawArrays priority", @"type": @"orderedChoice",
                    @"defaultOrder": @[@"unroll", @"multiarrays", @"multiindirect"],
                    @"inheritFrom": @"multidrawOrder", @"nativeValue": @"multiarrays",
                    @"choices": @[
                        @{@ "title": @"MultiDrawArrays", @"value": @"multiarrays"},
                        @{@ "title": @"MultiDrawIndirect", @"value": @"multiindirect"},
                        @{@ "title": @"Unrolled compatibility draws", @"value": @"unroll"}
                    ]
                },
                @{
                    @"key": @"multidrawOrderElements", @"title": @"glMultiDrawElements priority", @"type": @"orderedChoice",
                    @"defaultOrder": @[@"unroll", @"multiarrays", @"multibasevertex", @"indirect", @"multiindirect"],
                    @"inheritFrom": @"multidrawOrder", @"nativeValue": @"multiarrays",
                    @"choices": @[
                        @{@ "title": @"MultiDrawElements", @"value": @"multiarrays"},
                        @{@ "title": @"MultiDrawIndirect", @"value": @"multiindirect"},
                        @{@ "title": @"MultiBaseVertex", @"value": @"multibasevertex"},
                        @{@ "title": @"Indirect", @"value": @"indirect"},
                        @{@ "title": @"Unrolled compatibility draws", @"value": @"unroll"}
                    ]
                },
                @{
                    @"key": @"multidrawOrderElementsBaseVertex", @"title": @"glMultiDrawElementsBaseVertex priority", @"type": @"orderedChoice",
                    @"defaultOrder": @[@"unroll", @"basevertex", @"multibasevertex", @"indirect", @"multiindirect", @"compute"],
                    @"inheritFrom": @"multidrawOrder", @"nativeValue": @"multibasevertex",
                    @"choices": @[
                        @{@ "title": @"MultiBaseVertex", @"value": @"multibasevertex"},
                        @{@ "title": @"MultiDrawIndirect", @"value": @"multiindirect"},
                        @{@ "title": @"Indirect", @"value": @"indirect"},
                        @{@ "title": @"BaseVertex", @"value": @"basevertex"},
                        @{@ "title": @"Unrolled compatibility draws", @"value": @"unroll"},
                        @{@ "title": @"Compute-shader fusion", @"value": @"compute"}
                    ]
                },
                @{
                    @"key": @"multidrawOrderArraysIndirect", @"title": @"glMultiDrawArraysIndirect priority", @"type": @"orderedChoice",
                    @"defaultOrder": @[@"multiindirect", @"indirect"],
                    @"inheritFrom": @"multidrawOrder", @"nativeValue": @"multiindirect",
                    @"choices": @[
                        @{@ "title": @"MultiDrawIndirect", @"value": @"multiindirect"},
                        @{@ "title": @"Indirect", @"value": @"indirect"}
                    ]
                },
                @{
                    @"key": @"multidrawOrderElementsIndirect", @"title": @"glMultiDrawElementsIndirect priority", @"type": @"orderedChoice",
                    @"defaultOrder": @[@"multiindirect", @"indirect"],
                    @"inheritFrom": @"multidrawOrder", @"nativeValue": @"multiindirect",
                    @"choices": @[
                        @{@ "title": @"MultiDrawIndirect", @"value": @"multiindirect"},
                        @{@ "title": @"Indirect", @"value": @"indirect"}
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
                    @"detail": windowBackendDetail
                },
                @{
                    @"title": @"GL4ES 1.1.7",
                    @"type": @"info",
                    @"detail": @"Built from the pinned upstream source and compiled as an arm64 iOS library during the native build."
                },
                @{
                    @"title": @"MobileGlues 2.0.1",
                    @"type": @"info",
                    @"detail": @"Uses the pinned upstream source with the iOS configuration bridge. Android APK packages are not substituted for iOS native code."
                },
                @{
                    @"title": @"SFPEW compatibility layer",
                    @"type": @"info",
                    @"detail": @"SFPEW is not bundled in this iOS target. MobileGlues therefore requires Minecraft 1.17 or newer here; older versions must use GL4ES or another compatible renderer."
                },
                @{
                    @"title": @"Vulkan / MoltenVK",
                    @"type": @"info",
                    @"detail": @"The SDL3 runtime bundles MoltenVK 1.4.2 for Vulkan-on-Metal. This is the iOS Vulkan implementation, not a selectable driver plug-in. Android Turnip and Adreno/Mali driver modules cannot be loaded by this iOS app."
                },
                @{
                    @"title": @"Zink renderer",
                    @"type": @"info",
                    @"detail": @"The legacy OSMesa/Zink entry is hidden from the renderer picker until its iOS Vulkan path is verified on device. Use MobileGlues or ANGLE for a supported OpenGL renderer."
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

        // MobileGlues' cJSON config_get_int accepts JSON numbers only. Older
        // Z Launcher builds wrote UISwitch values as JSON booleans, which the
        // native parser treated as "missing" and silently ignored.
        NSMutableDictionary *preMigration = [self.configuration mutableCopy];
        BOOL migratedConfigurationValues = NO;
        NSArray<NSString *> *integerBooleanKeys = @[
            @"enableExtComputeShader",
            @"enableExtTimerQuery",
            @"enableExtDirectStateAccess",
            @"enableNoError"
        ];
        for (NSString *key in integerBooleanKeys) {
            id value = self.configuration[key];
            if (ZLIsJSONBooleanValue(value)) {
                self.configuration[key] = @([value boolValue] ? 1 : 0);
                migratedConfigurationValues = YES;
            }
        }

        // On the Apple bridge, enableNoError=0 (Auto) and =1 (Disable)
        // both resolve to IgnoreErrorLevel::None. Normalize the obsolete
        // duplicate value so the picker never displays two identical modes.
        id noErrorValue = self.configuration[@"enableNoError"];
        if ([noErrorValue isKindOfClass:NSNumber.class] &&
            !ZLIsJSONBooleanValue(noErrorValue) &&
            [noErrorValue integerValue] == 1) {
            self.configuration[@"enableNoError"] = @0;
            migratedConfigurationValues = YES;
        }

        if (migratedConfigurationValues && ![self saveConfiguration]) {
            self.configuration = preMigration;
        }
        return;
    }

    NSString *backupPath = [self.configurationPath stringByAppendingFormat:@".invalid-%@", NSUUID.UUID.UUIDString];
    NSError *backupError = nil;
    [NSFileManager.defaultManager moveItemAtPath:self.configurationPath toPath:backupPath error:&backupError];
    showDialog(@"MobileGlues config was invalid",
               backupError ? (error.localizedDescription ?: backupError.localizedDescription)
                           : @"The invalid config was preserved as a backup. Defaults are shown until you save a setting.");
}

- (NSArray<NSString *> *)defaultOrderForRow:(NSDictionary *)row {
    NSArray<NSDictionary *> *options = [row[@"choices"] isKindOfClass:NSArray.class] ? row[@"choices"] : @[];
    NSMutableSet<NSString *> *allowedValues = [NSMutableSet set];
    for (NSDictionary *option in options) {
        NSString *value = [option[@"value"] isKindOfClass:NSString.class] ? option[@"value"] : nil;
        if (value.length > 0) [allowedValues addObject:value];
    }

    NSArray<NSString *> *fallback = [row[@"defaultOrder"] isKindOfClass:NSArray.class]
        ? row[@"defaultOrder"] : @[];
    NSString *inheritFrom = [row[@"inheritFrom"] isKindOfClass:NSString.class] ? row[@"inheritFrom"] : nil;
    if (inheritFrom.length == 0) return fallback;

    NSDictionary *globalRow = nil;
    for (NSDictionary *group in self.settingGroups) {
        for (NSDictionary *candidate in group[@"rows"]) {
            if ([candidate[@"key"] isEqualToString:inheritFrom]) {
                globalRow = candidate;
                break;
            }
        }
        if (globalRow) break;
    }

    NSArray<NSString *> *globalDefault = [globalRow[@"defaultOrder"] isKindOfClass:NSArray.class]
        ? globalRow[@"defaultOrder"] : @[];
    NSString *globalStored = [self.configuration[inheritFrom] isKindOfClass:NSString.class]
        ? self.configuration[inheritFrom] : nil;
    NSArray<NSString *> *globalOrder = globalStored.length > 0
        ? [globalStored componentsSeparatedByString:@","] : globalDefault;

    NSString *nativeValue = [row[@"nativeValue"] isKindOfClass:NSString.class] ? row[@"nativeValue"] : nil;
    NSMutableArray<NSString *> *result = [NSMutableArray array];
    NSMutableSet<NSString *> *seen = [NSMutableSet set];
    for (NSString *rawValue in globalOrder) {
        NSString *value = [rawValue isEqualToString:@"native"] ? nativeValue : rawValue;
        if (value.length > 0 && [allowedValues containsObject:value] && ![seen containsObject:value]) {
            [result addObject:value];
            [seen addObject:value];
        }
    }
    for (NSString *value in fallback) {
        if ([allowedValues containsObject:value] && ![seen containsObject:value]) {
            [result addObject:value];
            [seen addObject:value];
        }
    }
    return result;
}

- (NSArray<NSString *> *)orderedValuesForRow:(NSDictionary *)row {
    NSString *stored = [self.configuration[row[@"key"]] isKindOfClass:NSString.class]
        ? self.configuration[row[@"key"]] : nil;
    NSArray<NSString *> *defaultOrder = [self defaultOrderForRow:row];
    NSArray<NSString *> *storedValues = stored.length > 0 ? [stored componentsSeparatedByString:@","] : @[];
    if (storedValues.count == 0) return defaultOrder;

    NSMutableArray<NSString *> *result = [NSMutableArray array];
    NSMutableSet<NSString *> *seen = [NSMutableSet set];
    NSMutableSet<NSString *> *allowed = [NSMutableSet setWithArray:defaultOrder];
    for (NSString *value in storedValues) {
        if ([allowed containsObject:value] && ![seen containsObject:value]) {
            [result addObject:value];
            [seen addObject:value];
        }
    }
    for (NSString *value in defaultOrder) {
        if (![seen containsObject:value]) [result addObject:value];
    }
    return result;
}

- (BOOL)saveOrderedValues:(NSArray<NSString *> *)values forRow:(NSDictionary *)row {
    NSString *key = row[@"key"];
    NSArray<NSString *> *defaultOrder = [self defaultOrderForRow:row];
    id previousValue = self.configuration[key];
    if ([values isEqualToArray:defaultOrder]) {
        [self.configuration removeObjectForKey:key];
    } else {
        self.configuration[key] = [values componentsJoinedByString:@","];
    }
    if (![self saveConfiguration]) {
        if (previousValue) self.configuration[key] = previousValue;
        else [self.configuration removeObjectForKey:key];
        return NO;
    }
    [self.tableView reloadData];
    return YES;
}

- (void)presentOrderEditorForRow:(NSDictionary *)row {
    NSArray *options = [row[@"choices"] isKindOfClass:NSArray.class] ? row[@"choices"] : @[];
    NSArray *currentOrder = [self orderedValuesForRow:row];
    __weak typeof(self) weakSelf = self;
    ZLRendererOrderEditorViewController *editor =
        [[ZLRendererOrderEditorViewController alloc] initWithTitle:row[@"title"]
                                                           options:options
                                                             order:currentOrder
                                                        saveHandler:^(NSArray<NSString *> *orderedValues) {
        [weakSelf saveOrderedValues:orderedValues forRow:row];
    } resetHandler:^{
        typeof(self) strongSelf = weakSelf;
        if (!strongSelf) return;
        NSString *key = row[@"key"];
        id previousValue = strongSelf.configuration[key];
        [strongSelf.configuration removeObjectForKey:key];
        if (![strongSelf saveConfiguration]) {
            if (previousValue) strongSelf.configuration[key] = previousValue;
            [strongSelf.tableView reloadData];
        } else {
            [strongSelf.tableView reloadData];
        }
    }];
    UINavigationController *navigation = [[UINavigationController alloc] initWithRootViewController:editor];
    navigation.modalPresentationStyle = UIModalPresentationFormSheet;
    [self presentViewController:navigation animated:YES completion:nil];
}

- (BOOL)activeVersionSupportsGraphicsAPI {
    NSInteger major = 0, minor = 0;
    NSDictionary *profile = PLProfiles.current.selectedProfile ?: @{};
    if (!ZLParseRendererVersionID(self.activeVersionID, profile, &major, &minor)) return NO;
    return major > 26 || (major == 26 && minor >= 3);
}

- (NSString *)graphicsAPIOptionsPath {
    NSDictionary *profile = PLProfiles.current.selectedProfile ?: @{};
    NSError *error = nil;
    NSString *gameDirectory = [ZLauncherGameDataUtils gameDataDirectoryForProfile:profile
                                                                  versionIdentifier:self.activeVersionID
                                                                              error:&error];
    if (gameDirectory.length == 0) return nil;
    NSString *optionsPath = [gameDirectory stringByAppendingPathComponent:@"options.txt"];
    if (![ZLauncherGameDataUtils isPath:optionsPath insideDirectory:gameDirectory]) return nil;
    return optionsPath;
}

- (NSString *)loadGraphicsAPIValue {
    NSString *optionsPath = [self graphicsAPIOptionsPath];
    if (optionsPath.length == 0) return @"default";

    struct stat fileInfo;
    if (lstat(optionsPath.fileSystemRepresentation, &fileInfo) != 0 ||
        !S_ISREG(fileInfo.st_mode) || S_ISLNK(fileInfo.st_mode) || fileInfo.st_size > 1024 * 1024) {
        return @"default";
    }

    NSString *contents = [NSString stringWithContentsOfFile:optionsPath
                                                   encoding:NSUTF8StringEncoding
                                                      error:nil];
    if (contents.length == 0) return @"default";
    for (NSString *line in [contents componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet]) {
        if (![line hasPrefix:@"preferredGraphicsBackend:"]) continue;
        NSString *value = [[line substringFromIndex:@"preferredGraphicsBackend:".length]
            stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        if ([value isEqualToString:@"default"] || [value isEqualToString:@"opengl"] ||
            [value isEqualToString:@"vulkan"]) {
            return value;
        }
    }
    return @"default";
}

- (BOOL)saveGraphicsAPIValue:(NSString *)value {
    if (![self activeVersionSupportsGraphicsAPI] ||
        ![@[@"default", @"opengl", @"vulkan"] containsObject:value]) {
        showDialog(@"Graphics API", @"Choose a supported Minecraft version and a valid graphics API option.");
        return NO;
    }

    NSString *optionsPath = [self graphicsAPIOptionsPath];
    if (optionsPath.length == 0) {
        showDialog(@"Graphics API", @"The selected profile's game-data directory is unavailable or unsafe.");
        return NO;
    }

    NSString *gameDirectory = [optionsPath stringByDeletingLastPathComponent];
    NSError *error = nil;
    if (![NSFileManager.defaultManager createDirectoryAtPath:gameDirectory
                                 withIntermediateDirectories:YES
                                                  attributes:nil
                                                       error:&error]) {
        showDialog(@"Graphics API", error.localizedDescription ?: @"Could not prepare the game-data directory.");
        return NO;
    }

    struct stat fileInfo;
    int statResult = lstat(optionsPath.fileSystemRepresentation, &fileInfo);
    int statError = errno;
    BOOL fileExists = statResult == 0;
    if (fileExists && (!S_ISREG(fileInfo.st_mode) || S_ISLNK(fileInfo.st_mode) ||
                       fileInfo.st_size > 1024 * 1024)) {
        showDialog(@"Graphics API", @"The existing options.txt is not a regular, bounded file. It was left unchanged.");
        return NO;
    }
    if (!fileExists && statError != ENOENT) {
        showDialog(@"Graphics API", @"Could not safely inspect options.txt. It was left unchanged.");
        return NO;
    }

    NSString *contents = @"";
    if (fileExists) {
        contents = [NSString stringWithContentsOfFile:optionsPath
                                             encoding:NSUTF8StringEncoding
                                                error:&error];
        if (contents == nil) {
            showDialog(@"Graphics API", error.localizedDescription ?: @"Could not read options.txt.");
            return NO;
        }
    }

    BOOL hadTrailingNewline = [contents hasSuffix:@"\n"] || [contents hasSuffix:@"\r"];
    contents = [contents stringByReplacingOccurrencesOfString:@"\r\n" withString:@"\n"];
    contents = [contents stringByReplacingOccurrencesOfString:@"\r" withString:@"\n"];
    NSMutableArray<NSString *> *lines = contents.length > 0
        ? [[contents componentsSeparatedByString:@"\n"] mutableCopy]
        : [NSMutableArray array];
    NSMutableArray<NSString *> *updatedLines = [NSMutableArray array];
    BOOL replaced = NO;
    NSString *settingLine = [@"preferredGraphicsBackend:" stringByAppendingString:value];
    for (NSString *line in lines) {
        if ([line hasPrefix:@"preferredGraphicsBackend:"]) {
            if (!replaced) [updatedLines addObject:settingLine];
            replaced = YES;
        } else {
            [updatedLines addObject:line];
        }
    }
    if (!replaced) [updatedLines addObject:settingLine];

    NSString *updatedContents = [updatedLines componentsJoinedByString:@"\n"];
    if (hadTrailingNewline && ![updatedContents hasSuffix:@"\n"]) {
        updatedContents = [updatedContents stringByAppendingString:@"\n"];
    }
    NSData *data = [updatedContents dataUsingEncoding:NSUTF8StringEncoding];
    if (data == nil || ![data writeToFile:optionsPath options:NSDataWritingAtomic error:&error]) {
        showDialog(@"Graphics API", error.localizedDescription ?: @"Could not safely update options.txt.");
        return NO;
    }

    self.graphicsAPISelection = value;
    return YES;
}

- (id)valueForRow:(NSDictionary *)row {
    if ([row[@"key"] isEqualToString:@"graphicsAPI"]) {
        return self.graphicsAPISelection ?: @"default";
    }
    if ([row[@"key"] isEqualToString:@"rendererOverride"]) {
        NSDictionary *profile = PLProfiles.current.selectedProfile ?: @{};
        NSDictionary *overrides = [profile[@"rendererOverrides"] isKindOfClass:NSDictionary.class]
            ? profile[@"rendererOverrides"] : nil;
        NSString *value = [overrides[self.activeVersionID] isKindOfClass:NSString.class]
            ? overrides[self.activeVersionID] : nil;
        return value ?: @"";
    }
    if ([row[@"type"] isEqualToString:@"orderedChoice"]) {
        return [self orderedValuesForRow:row];
    }
    id value = self.configuration[row[@"key"]];
    return value ?: row[@"default"];
}

- (BOOL)saveRendererOverride:(NSString *)rendererKey {
    if (self.activeVersionID.length == 0) {
        showDialog(@"Renderer override", @"Select a Minecraft version in Profile settings first.");
        return NO;
    }

    NSMutableDictionary *profile = PLProfiles.current.selectedProfile;
    if (![profile isKindOfClass:NSMutableDictionary.class]) return NO;
    id existing = profile[@"rendererOverrides"];
    NSMutableDictionary *overrides = [existing isKindOfClass:NSDictionary.class]
        ? [existing mutableCopy] : [NSMutableDictionary dictionary];

    if (rendererKey.length == 0) {
        [overrides removeObjectForKey:self.activeVersionID];
    } else {
        if (![getRendererKeys(NO) containsObject:rendererKey]) {
            showDialog(@"Renderer override", @"That renderer is not bundled or is not validated for iOS.");
            return NO;
        }
        overrides[self.activeVersionID] = rendererKey;
    }

    if (overrides.count > 0) profile[@"rendererOverrides"] = overrides;
    else [profile removeObjectForKey:@"rendererOverrides"];
    [PLProfiles.current save];
    return YES;
}

- (NSString *)displayValueForRow:(NSDictionary *)row {
    if ([row[@"type"] isEqualToString:@"orderedChoice"]) {
        NSString *stored = [self.configuration[row[@"key"]] isKindOfClass:NSString.class]
            ? self.configuration[row[@"key"]] : nil;
        if (stored.length == 0) {
            return row[@"inheritFrom"] ? @"Inherit global order" : @"Upstream default order";
        }
        NSArray<NSString *> *values = [self orderedValuesForRow:row];
        NSMutableArray<NSString *> *labels = [NSMutableArray array];
        for (NSString *value in values) {
            for (NSDictionary *option in row[@"choices"]) {
                if ([option[@"value"] isEqualToString:value]) {
                    [labels addObject:option[@"title"] ?: value];
                    break;
                }
            }
        }
        return [labels componentsJoinedByString:@"  ›  "];
    }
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

- (void)applyIOSCompatibilityPreset {
    UIAlertController *confirmation =
        [UIAlertController alertControllerWithTitle:localize(@"renderer.safe_preset", nil)
                                            message:localize(@"renderer.safe_preset.confirm", nil)
                                     preferredStyle:UIAlertControllerStyleAlert];
    [confirmation addAction:[UIAlertAction actionWithTitle:localize(@"Cancel", nil)
                                                      style:UIAlertActionStyleCancel
                                                    handler:nil]];
    __weak LauncherRendererSettingsViewController *weakSelf = self;
    [confirmation addAction:[UIAlertAction actionWithTitle:localize(@"Apply", nil)
                                                      style:UIAlertActionStyleDefault
                                                    handler:^(UIAlertAction *action) {
        LauncherRendererSettingsViewController *strongSelf = weakSelf;
        if (!strongSelf) return;

        NSMutableDictionary *previousConfiguration = [strongSelf.configuration mutableCopy];
        strongSelf.configuration[@"enableNoError"] = @0;
        strongSelf.configuration[@"enableExtComputeShader"] = @0;
        strongSelf.configuration[@"enableExtTimerQuery"] = @0;
        strongSelf.configuration[@"enableExtDirectStateAccess"] = @0;
        strongSelf.configuration[@"customGLVersion"] = @33;
        strongSelf.configuration[@"maxGlslCacheSize"] = @30;
        strongSelf.configuration[@"fsr1Setting"] = @0;
        strongSelf.configuration[@"multidrawOrder"] =
            @"unroll,native,multiarrays,multiindirect,multibasevertex,indirect,basevertex,compute";

        // Per-entry lists otherwise override the global safe order. Remove only
        // renderer-owned keys; preserve unrelated config.json settings.
        [strongSelf.configuration removeObjectsForKeys:@[
            @"multidrawOrderArrays",
            @"multidrawOrderElements",
            @"multidrawOrderElementsBaseVertex",
            @"multidrawOrderArraysIndirect",
            @"multidrawOrderElementsIndirect",
            @"enableANGLE",
            @"enableExtGL43",
            @"angleDepthClearFixMode",
            @"multidrawMode",
            @"multidrawModeArrays",
            @"multidrawModeElements",
            @"multidrawModeElementsBaseVertex",
            @"multidrawModeArraysIndirect",
            @"multidrawModeElementsIndirect",
            @"multidrawDisableBackends"
        ]];

        if (![strongSelf saveConfiguration]) {
            strongSelf.configuration = previousConfiguration;
            [strongSelf.tableView reloadData];
            return;
        }

        [strongSelf.tableView reloadData];
        showDialog(localize(@"renderer.safe_preset.applied", nil),
                   localize(@"renderer.safe_preset.applied.detail", nil));
    }]];
    [self presentViewController:confirmation animated:YES completion:nil];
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
            @"enableANGLE", @"enableExtGL43", @"angleDepthClearFixMode",
            @"multidrawMode", @"multidrawModeArrays", @"multidrawModeElements",
            @"multidrawModeElementsBaseVertex", @"multidrawModeArraysIndirect",
            @"multidrawModeElementsIndirect", @"multidrawDisableBackends"
        ];
        NSMutableDictionary *previousConfiguration = [strongSelf.configuration mutableCopy];
        [strongSelf.configuration removeObjectsForKeys:keys];
        if ([strongSelf saveConfiguration]) {
            [strongSelf.tableView reloadData];
        } else {
            strongSelf.configuration = previousConfiguration;
            [strongSelf.tableView reloadData];
        }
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
    cell.textLabel.textColor = ZLThemeTextColor();
    cell.textLabel.font = [UIFont systemFontOfSize:14.5 weight:UIFontWeightSemibold];
    cell.detailTextLabel.textColor = ZLThemeSecondaryTextColor();
    cell.backgroundColor = ZLThemeSurfaceColor();
    cell.contentView.backgroundColor = ZLThemeSurfaceColor();
    cell.layer.cornerRadius = 14.0;
    cell.layer.cornerCurve = kCACornerCurveContinuous;
    cell.clipsToBounds = YES;
    cell.accessoryView = nil;
    cell.accessoryType = UITableViewCellAccessoryNone;
    cell.selectionStyle = UITableViewCellSelectionStyleNone;

    if ([type isEqualToString:@"switch"]) {
        UISwitch *toggle = [[UISwitch alloc] init];
        toggle.onTintColor = ZLThemePrimaryColor();
        toggle.on = [[self valueForRow:row] boolValue];
        toggle.tag = indexPath.section * 100 + indexPath.row;
        [toggle addTarget:self action:@selector(settingSwitchChanged:) forControlEvents:UIControlEventValueChanged];
        cell.accessoryView = toggle;
        cell.detailTextLabel.text = nil;
    } else if ([type isEqualToString:@"slider"]) {
        UISlider *slider = [[UISlider alloc] initWithFrame:CGRectMake(0, 0, 142, 32)];
        slider.tintColor = ZLThemePrimaryColor();
        slider.minimumValue = [row[@"min"] floatValue];
        slider.maximumValue = [row[@"max"] floatValue];
        slider.value = [[self valueForRow:row] floatValue];
        slider.continuous = NO;
        slider.tag = indexPath.section * 100 + indexPath.row;
        [slider addTarget:self action:@selector(settingSliderChanged:) forControlEvents:UIControlEventValueChanged];
        cell.accessoryView = slider;
        cell.detailTextLabel.text = [self displayValueForRow:row];
    } else if ([type isEqualToString:@"choice"] || [type isEqualToString:@"orderedChoice"]) {
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        cell.selectionStyle = UITableViewCellSelectionStyleDefault;
        cell.detailTextLabel.text = [self displayValueForRow:row];
    } else {
        cell.detailTextLabel.text = row[@"detail"];
    }

    return cell;
}

- (void)applyChoiceValue:(id)optionValue row:(NSDictionary *)row indexPath:(NSIndexPath *)indexPath {
    BOOL saved = NO;
    if ([row[@"key"] isEqualToString:@"rendererOverride"]) {
        saved = [self saveRendererOverride:optionValue];
    } else if ([row[@"key"] isEqualToString:@"graphicsAPI"]) {
        saved = [self saveGraphicsAPIValue:optionValue];
    } else {
        id previousValue = self.configuration[row[@"key"]];
        self.configuration[row[@"key"]] = optionValue;
        saved = [self saveConfiguration];
        if (!saved) {
            if (previousValue) self.configuration[row[@"key"]] = previousValue;
            else [self.configuration removeObjectForKey:row[@"key"]];
        }
    }
    if (saved) {
        [self.tableView reloadRowsAtIndexPaths:@[indexPath]
                              withRowAnimation:UITableViewRowAnimationNone];
    }
}

- (NSString *)confirmationMessageForChoice:(id)value row:(NSDictionary *)row {
    NSString *key = row[@"key"];
    if ([key isEqualToString:@"graphicsAPI"] && [value isEqualToString:@"vulkan"]) {
        return @"Prefer Vulkan is experimental and may be slower or fail on some iOS devices. Minecraft can fall back to OpenGL if Vulkan cannot initialize. Choose Default for the safest game-managed behavior.";
    }
    if ([key isEqualToString:@"customGLVersion"] && [value integerValue] != 0) {
        return @"This only changes the OpenGL version MobileGlues reports to Minecraft. It does not add GPU features or make unsupported functions available. Some mods may fail or crash when the reported version is too high.";
    }
    if ([key isEqualToString:@"enableNoError"] && [value integerValue] >= 2) {
        return @"This suppresses some or all OpenGL error checks. It can hide real driver problems and make debugging harder; it is not a guaranteed FPS boost.";
    }
    if ([key isEqualToString:@"fsr1Setting"] && [value integerValue] > 0) {
        return @"FSR 1 changes how the game image is upscaled. It may improve performance at lower render resolution, but can alter sharpness and increase GPU work. You can switch it off again if the image looks wrong.";
    }
    return nil;
}

- (BOOL)saveSwitchValue:(BOOL)enabled row:(NSDictionary *)row indexPath:(NSIndexPath *)indexPath {
    NSString *key = row[@"key"];
    id previousValue = self.configuration[key];
    self.configuration[key] = @(enabled ? 1 : 0);
    if (![self saveConfiguration]) {
        if (previousValue) self.configuration[key] = previousValue;
        else [self.configuration removeObjectForKey:key];
        [self.tableView reloadRowsAtIndexPaths:@[indexPath]
                              withRowAnimation:UITableViewRowAnimationNone];
        return NO;
    }
    [self.tableView reloadRowsAtIndexPaths:@[indexPath]
                          withRowAnimation:UITableViewRowAnimationNone];
    return YES;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    NSDictionary *row = self.settingGroups[indexPath.section][@"rows"][indexPath.row];
    if ([row[@"type"] isEqualToString:@"orderedChoice"]) {
        [self presentOrderEditorForRow:row];
        return;
    }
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
            NSString *warning = [strongSelf confirmationMessageForChoice:optionValue row:row];
            if (warning.length > 0) {
                UIAlertController *confirmation =
                    [UIAlertController alertControllerWithTitle:@"Advanced renderer setting"
                                                        message:warning
                                                 preferredStyle:UIAlertControllerStyleAlert];
                [confirmation addAction:[UIAlertAction actionWithTitle:localize(@"Cancel", nil)
                                                                  style:UIAlertActionStyleCancel
                                                                handler:nil]];
                [confirmation addAction:[UIAlertAction actionWithTitle:@"Apply"
                                                                  style:UIAlertActionStyleDefault
                                                                handler:^(UIAlertAction *confirmAction) {
                    [strongSelf applyChoiceValue:optionValue row:row indexPath:indexPath];
                }]];
                [strongSelf presentViewController:confirmation animated:YES completion:nil];
            } else {
                [strongSelf applyChoiceValue:optionValue row:row indexPath:indexPath];
            }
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

    if ([row[@"key"] isEqualToString:@"enableExtComputeShader"] && sender.isOn) {
        sender.on = NO;
        UIAlertController *confirmation =
            [UIAlertController alertControllerWithTitle:@"Enable compute-shader extension?"
                                                message:@"This exposes an optional compute-shader path. If the current GPU or Minecraft version does not support the required functions, rendering may fail or fall back. Keep it off unless you are testing a game that needs it."
                                         preferredStyle:UIAlertControllerStyleAlert];
        [confirmation addAction:[UIAlertAction actionWithTitle:localize(@"Cancel", nil)
                                                          style:UIAlertActionStyleCancel
                                                        handler:nil]];
        __weak typeof(self) weakSelf = self;
        [confirmation addAction:[UIAlertAction actionWithTitle:@"Enable"
                                                          style:UIAlertActionStyleDefault
                                                        handler:^(UIAlertAction *action) {
            typeof(self) strongSelf = weakSelf;
            if (strongSelf) [strongSelf saveSwitchValue:YES row:row indexPath:indexPath];
        }]];
        [self presentViewController:confirmation animated:YES completion:nil];
        return;
    }

    // Store numeric JSON values: MobileGlues' cJSON config_get_int does not
    // accept true/false JSON booleans.
    [self saveSwitchValue:sender.isOn row:row indexPath:indexPath];
}

- (void)settingSliderChanged:(UISlider *)sender {
    NSIndexPath *indexPath = nil;
    NSDictionary *row = [self rowForTag:sender.tag indexPath:&indexPath];
    if (!row) return;
    NSInteger value = (NSInteger)lroundf(sender.value);
    id previousValue = [self valueForRow:row];
    self.configuration[row[@"key"]] = @(value);
    if (![self saveConfiguration]) {
        if (previousValue) self.configuration[row[@"key"]] = previousValue;
        else [self.configuration removeObjectForKey:row[@"key"]];
        sender.value = [previousValue respondsToSelector:@selector(floatValue)] ? [previousValue floatValue] : [row[@"default"] floatValue];
        return;
    }
    [self.tableView reloadRowsAtIndexPaths:@[indexPath] withRowAnimation:UITableViewRowAnimationNone];
}

@end
