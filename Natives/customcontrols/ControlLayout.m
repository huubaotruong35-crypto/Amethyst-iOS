#import "ControlButton.h"
#import "ControlLayout.h"
#import "ControlSubButton.h"
#import "CustomControlsUtils.h"
#import "../LauncherPreferences.h"
#import "../ios_uikit_bridge.h"
#import "../utils.h"

static NSString *ZLNormalizedControlName(id rawName) {
    if (![rawName isKindOfClass:NSString.class]) return @"";
    return [[(NSString *)rawName stringByReplacingOccurrencesOfString:@"\n" withString:@" "]
        stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
}

static BOOL ZLHasBuiltinControlSignature(NSMutableDictionary *layoutDictionary) {
    NSArray *controls = [layoutDictionary[@"mControlDataList"] isKindOfClass:NSArray.class]
        ? layoutDictionary[@"mControlDataList"] : @[];
    NSMutableSet<NSString *> *names = [NSMutableSet set];
    for (id rawControl in controls) {
        if (![rawControl isKindOfClass:NSDictionary.class]) continue;
        NSString *name = ZLNormalizedControlName(rawControl[@"name"]);
        if (name.length > 0) [names addObject:name];
    }
    return [names containsObject:@"Jump"] &&
           [names containsObject:@"Shift"] &&
           [names containsObject:@"Left Click"] &&
           [names containsObject:@"Right Click"];
}

static void ZLApplyModernStyleToUntouchedControl(id rawControl) {
    if (![rawControl isKindOfClass:NSMutableDictionary.class]) return;
    NSMutableDictionary *control = (NSMutableDictionary *)rawControl;
    uint32_t background = (uint32_t)[control[@"bgColor"] intValue];
    CGFloat cornerRadius = [control[@"cornerRadius"] respondsToSelector:@selector(doubleValue)]
        ? [control[@"cornerRadius"] doubleValue] : 0.0;
    int32_t strokeColor = [control[@"strokeColor"] respondsToSelector:@selector(intValue)]
        ? [control[@"strokeColor"] intValue] : 0;
    if (background != 0x4D000000 || cornerRadius < 95.0 || strokeColor != -1) return;

    control[@"bgColor"] = @((int32_t)0x80232F3D);
    control[@"strokeColor"] = @((int32_t)0x88FFFFFF);
    control[@"strokeWidth"] = @(0.85);
    control[@"cornerRadius"] = @(30);
    control[@"opacity"] = @(0.94);
}

static void ZLMigrateBuiltinTouchAppearance(NSMutableDictionary *layoutDictionary) {
    if (![layoutDictionary isKindOfClass:NSMutableDictionary.class] ||
        [layoutDictionary[@"zLauncherTouchStyleVersion"] integerValue] >= 1 ||
        !ZLHasBuiltinControlSignature(layoutDictionary)) {
        return;
    }

    NSArray *controls = [layoutDictionary[@"mControlDataList"] isKindOfClass:NSArray.class]
        ? layoutDictionary[@"mControlDataList"] : @[];
    for (id control in controls) ZLApplyModernStyleToUntouchedControl(control);

    NSArray *drawers = [layoutDictionary[@"mDrawerDataList"] isKindOfClass:NSArray.class]
        ? layoutDictionary[@"mDrawerDataList"] : @[];
    for (id rawDrawer in drawers) {
        if (![rawDrawer isKindOfClass:NSDictionary.class]) continue;
        NSDictionary *drawer = (NSDictionary *)rawDrawer;
        ZLApplyModernStyleToUntouchedControl(drawer[@"properties"]);
        NSArray *subButtons = [drawer[@"buttonProperties"] isKindOfClass:NSArray.class]
            ? drawer[@"buttonProperties"] : @[];
        for (id subButton in subButtons) ZLApplyModernStyleToUntouchedControl(subButton);
    }
    layoutDictionary[@"zLauncherTouchStyleVersion"] = @1;
}

@interface ControlLayout ()
@end

@implementation ControlLayout

- (void)loadControlLayout:(NSMutableDictionary *)layoutDictionary {
    ZLMigrateBuiltinTouchAppearance(layoutDictionary);
    self.layoutDictionary = layoutDictionary;

    CGFloat savedScale = getPrefFloat(@"control.button_scale");
    loadControlObject(self, self.layoutDictionary);

    self.layoutDictionary[@"scaledAt"] = @(savedScale);
}

- (BOOL)loadControlFile:(NSString *)name {
    if (![name isKindOfClass:NSString.class] || name.length == 0 ||
        ![name.lastPathComponent isEqualToString:name] ||
        [name containsString:@"/"] || [name containsString:@"\\"] ||
        ![[name.pathExtension lowercaseString] isEqualToString:@"json"]) {
        showDialog(localize(@"Error", nil), @"Choose a valid control layout JSON file.");
        return NO;
    }

    const char *homePath = getenv("AME_HOME");
    if (!homePath) {
        showDialog(localize(@"Error", nil), @"The launcher data directory is unavailable.");
        return NO;
    }
    NSString *controlDirectory = [[NSString stringWithUTF8String:homePath]
        stringByAppendingPathComponent:@"controlmap"];
    NSString *controlFilePath = [controlDirectory stringByAppendingPathComponent:name];

    NSMutableDictionary *newLayout = parseJSONFromFile(controlFilePath);
    if (![newLayout isKindOfClass:NSMutableDictionary.class] ||
        newLayout[@"NSErrorObject"] != nil) {
        id parseError = [newLayout isKindOfClass:NSDictionary.class] ? newLayout[@"NSErrorObject"] : nil;
        showDialog(localize(@"Error", nil),
                   [NSString stringWithFormat:@"Could not open %@: %@",
                    controlFilePath, [parseError localizedDescription] ?: @"Invalid JSON layout."]);
        return NO;
    }

    // Validate and migrate before discarding the currently working controls.
    if (!convertLayoutIfNecessary(newLayout)) return NO;

    [self removeAllButtons];
    self.layoutDictionary = newLayout;
    [self loadControlLayout:self.layoutDictionary];
    return YES;
}

- (void)removeAllButtons {
    [self.subviews makeObjectsPerformSelector:@selector(removeFromSuperview)];
    [self.layoutDictionary removeAllObjects];
}

- (BOOL)canPerformAction:(SEL)action withSender:(id)sender
{
    return action == @selector(actionMenuExit:) ||
        action == @selector(actionMenuSave:) ||
        action == @selector(actionMenuLoad:) ||
        action == @selector(actionMenuImportLayout) ||
        action == @selector(actionMenuExportLayout) ||
        action == @selector(actionMenuImportLayout:) ||
        action == @selector(actionMenuExportLayout:) ||
        action == @selector(actionMenuStyleCabinet) ||
        action == @selector(actionMenuStyleCabinet:) ||
        action == @selector(actionMenuSetDef:) ||
        action == @selector(actionMenuAddButton:) ||
        action == @selector(actionMenuAddDrawer:) ||
        action == @selector(actionMenuAddSubButton:) ||
        action == @selector(actionMenuBtnCopy:) ||
        action == @selector(actionMenuBtnDelete:) ||
        action == @selector(actionMenuBtnEdit:) ||
        action == @selector(actionMenuBtnSafeArea:);
}

- (BOOL)canBecomeFirstResponder {
    return YES;
}

- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    UIView *result = [super hitTest:point withEvent:event];
    if (result == self && !isControlModifiable) {
        return nil;
    }
    return result;
}

- (void)setFrame:(CGRect)frame {
    [super setFrame:frame];

    for (UIView *view in self.subviews) {
        if (![view isKindOfClass:ControlButton.class]) {
            continue;
        }
        [(ControlButton *)view update];
    }

    CGFloat savedScale = getPrefFloat(@"control.button_scale");
    self.layoutDictionary[@"scaledAt"] = @(savedScale);
}

// https://nsantoine.dev/posts/CALayerCaptureHiding
- (void)hideViewFromCapture:(BOOL)hide {
    if ([self.layer respondsToSelector:@selector(disableUpdateMask)]) {
        NSUInteger hideFlag = (1 << 1) | (1 << 4);
        self.layer.disableUpdateMask = hide ? hideFlag : 0;
    }
}

@end
