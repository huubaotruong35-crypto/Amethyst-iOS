#import "ZLauncherSDL3Bridge.h"
#import "ZLauncherFPSMonitor.h"
#include "fishhook.h"

#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>
#include <ctype.h>
#include <dlfcn.h>
#include <math.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stdbool.h>
#include <stdint.h>
#include <stddef.h>
#include <string.h>

typedef struct {
    uint32_t type, reserved;
    uint64_t timestamp;
    uint32_t windowID, which;
    int32_t scancode;
    uint32_t key;
    uint16_t mod, raw;
    bool down, repeat;
} ZLSDLKeyboardEvent;

typedef struct {
    uint32_t type, reserved;
    uint64_t timestamp;
    uint32_t windowID;
    const char *text;
} ZLSDLTextInputEvent;

typedef struct {
    uint32_t type, reserved;
    uint64_t timestamp;
    uint32_t windowID, which, state;
    float x, y, xrel, yrel;
} ZLSDLMouseMotionEvent;

typedef struct {
    uint32_t type, reserved;
    uint64_t timestamp;
    uint32_t windowID, which;
    uint8_t button;
    bool down;
    uint8_t clicks, padding;
    float x, y;
} ZLSDLMouseButtonEvent;

typedef struct {
    uint32_t type, reserved;
    uint64_t timestamp;
    uint32_t windowID, which;
    float x, y;
    int32_t direction;
    float mouse_x, mouse_y;
    int32_t integer_x, integer_y;
} ZLSDLMouseWheelEvent;

typedef union {
    uint32_t type;
    ZLSDLKeyboardEvent key;
    ZLSDLTextInputEvent text;
    ZLSDLMouseMotionEvent motion;
    ZLSDLMouseButtonEvent button;
    ZLSDLMouseWheelEvent wheel;
    uint8_t padding[128];
} ZLSDLEvent;

_Static_assert(sizeof(ZLSDLKeyboardEvent) == 40, "SDL3 keyboard ABI mismatch");
_Static_assert(sizeof(ZLSDLTextInputEvent) == 32, "SDL3 text ABI mismatch");
_Static_assert(sizeof(ZLSDLMouseMotionEvent) == 48, "SDL3 mouse-motion ABI mismatch");
_Static_assert(sizeof(ZLSDLMouseButtonEvent) == 40, "SDL3 mouse-button ABI mismatch");
_Static_assert(sizeof(ZLSDLMouseWheelEvent) == 56, "SDL3 mouse-wheel ABI mismatch");
_Static_assert(sizeof(ZLSDLEvent) == 128, "SDL3 event union ABI mismatch");
_Static_assert(offsetof(ZLSDLKeyboardEvent, scancode) == 24, "SDL3 keyboard scancode offset mismatch");
_Static_assert(offsetof(ZLSDLKeyboardEvent, down) == 36, "SDL3 keyboard down offset mismatch");
_Static_assert(offsetof(ZLSDLTextInputEvent, text) == 24, "SDL3 text pointer offset mismatch");
_Static_assert(offsetof(ZLSDLMouseMotionEvent, state) == 24, "SDL3 motion state offset mismatch");
_Static_assert(offsetof(ZLSDLMouseMotionEvent, x) == 28, "SDL3 motion x offset mismatch");
_Static_assert(offsetof(ZLSDLMouseButtonEvent, button) == 24, "SDL3 button offset mismatch");
_Static_assert(offsetof(ZLSDLMouseButtonEvent, down) == 25, "SDL3 button-down offset mismatch");
_Static_assert(offsetof(ZLSDLMouseButtonEvent, x) == 28, "SDL3 button x offset mismatch");
_Static_assert(offsetof(ZLSDLMouseWheelEvent, x) == 24, "SDL3 wheel x offset mismatch");
_Static_assert(offsetof(ZLSDLMouseWheelEvent, integer_x) == 44, "SDL3 wheel integer offset mismatch");

enum {
    ZLSDL_EVENT_KEY_DOWN = 0x300,
    ZLSDL_EVENT_KEY_UP = 0x301,
    ZLSDL_EVENT_TEXT_INPUT = 0x303,
    ZLSDL_EVENT_MOUSE_MOTION = 0x400,
    ZLSDL_EVENT_MOUSE_BUTTON_DOWN = 0x401,
    ZLSDL_EVENT_MOUSE_BUTTON_UP = 0x402,
    ZLSDL_EVENT_MOUSE_WHEEL = 0x403
};
enum {
    ZLSDL_KMOD_SHIFT = 0x0003,
    ZLSDL_KMOD_LSHIFT = 0x0001, ZLSDL_KMOD_RSHIFT = 0x0002,
    ZLSDL_KMOD_LCTRL = 0x0040, ZLSDL_KMOD_RCTRL = 0x0080,
    ZLSDL_KMOD_LALT = 0x0100, ZLSDL_KMOD_RALT = 0x0200,
    ZLSDL_KMOD_LGUI = 0x0400, ZLSDL_KMOD_RGUI = 0x0800,
    ZLSDL_KMOD_NUM = 0x1000, ZLSDL_KMOD_CAPS = 0x2000
};

typedef void (*ZLSDLSetMainReadyFn)(void);
typedef bool (*ZLSDLPushEventFn)(ZLSDLEvent *);
typedef void *(*ZLSDLGetFocusFn)(void);
typedef uint32_t (*ZLSDLGetWindowIDFn)(void *);
typedef bool (*ZLSDLGetWindowSizeFn)(void *, int *, int *);
typedef bool (*ZLSDLGetKeyFromScancodeFn)(int32_t, uint16_t, bool);
typedef uint32_t (*ZLSDLKeyFromScancodeFn)(int32_t, uint16_t, bool);
typedef void (*ZLSDLSetModStateFn)(uint16_t);
typedef bool (*ZLSDLGetWindowRelativeMouseModeFn)(void *);

typedef bool (*ZLSDLGLSwapWindowFunction)(void *window);
static ZLSDLGLSwapWindowFunction g_originalSDLGLSwapWindow = NULL;

@interface ZLSDL3UIKitAdoptionCache : NSObject
@property(nonatomic, weak) UIView *hostView;
@property(nonatomic, weak) UIWindow *hostWindow;
@property(nonatomic, weak) UIWindow *sdlWindow;
@property(nonatomic, weak) UIView *contentView;
@end

@implementation ZLSDL3UIKitAdoptionCache
@end

// SDL's UIKit controller is hosted inside the launcher's game surface. Keep only
// weak references so this optimization never extends a scene or view's lifetime.
static ZLSDL3UIKitAdoptionCache *g_sdl3UIKitAdoptionCache;

static bool ZLTrackedSDLGLSwapWindow(void *window) {
    if (!g_originalSDLGLSwapWindow) return false;
    bool swapped = g_originalSDLGLSwapWindow(window);
    if (swapped) ZLRecordPresentedFrame();
    return swapped;
}

static BOOL ZLInstallSDL3FPSHook(void *handle) {
    if (!handle || !dlsym(handle, "SDL_GL_SwapWindow")) return NO;

    struct rebinding binding = {
        .name = "SDL_GL_SwapWindow",
        .replacement = (void *)ZLTrackedSDLGLSwapWindow,
        .replaced = (void **)&g_originalSDLGLSwapWindow
    };
    int result = rebind_symbols(&binding, 1);
    if (result != 0 || !g_originalSDLGLSwapWindow) {
        NSLog(@"[ZLSDL3] FPS capture hook could not bind SDL_GL_SwapWindow.");
        return NO;
    }
    return YES;
}

static struct {
    void *handle;
    ZLSDLSetMainReadyFn setMainReady;
    ZLSDLPushEventFn pushEvent;
    ZLSDLGetFocusFn getKeyboardFocus;
    ZLSDLGetFocusFn getMouseFocus;
    ZLSDLGetWindowIDFn getWindowID;
    ZLSDLGetWindowSizeFn getWindowSize;
    ZLSDLGetWindowSizeFn getWindowSizeInPixels;
    ZLSDLKeyFromScancodeFn getKeyFromScancode;
    ZLSDLSetModStateFn setModState;
    ZLSDLGetWindowRelativeMouseModeFn getWindowRelativeMouseMode;
    BOOL active;
} g_sdl3;

static pthread_mutex_t g_textMutex = PTHREAD_MUTEX_INITIALIZER;
static unichar g_pendingHighSurrogate = 0;
static char g_textRing[512][8];
static atomic_uint g_textRingIndex = 0;
static int g_framebufferWidth = 0;
static int g_framebufferHeight = 0;
static float g_lastMouseX = 0.0f;
static float g_lastMouseY = 0.0f;

static NSError *ZLSDL3MakeError(NSInteger code, NSString *message) {
    return [NSError errorWithDomain:@"ZLauncherSDL3" code:code
                           userInfo:@{NSLocalizedDescriptionKey: message ?: @"SDL3 setup failed."}];
}

static BOOL ZLSDL3InstallSoftKeyboardGuard(void) {
    static dispatch_once_t onceToken;
    static BOOL didInstall = NO;
    dispatch_once(&onceToken, ^{
        Class controllerClass = NSClassFromString(@"SDL_uikitviewcontroller");
        SEL selector = NSSelectorFromString(@"startTextInput");
        Method method = controllerClass ? class_getInstanceMethod(controllerClass, selector) : NULL;
        Ivar textFieldIvar = controllerClass ? class_getInstanceVariable(controllerClass, "textField") : NULL;
        if (!method || !textFieldIvar) {
            NSLog(@"[ZLSDL3] Could not locate SDL UIKit text-input entry point.");
            return;
        }

        IMP original = method_getImplementation(method);
        bool (*originalCall)(id, SEL) = (bool (*)(id, SEL))original;
        IMP replacement = imp_implementationWithBlock(^bool(id object) {
            UITextField *field = object_getIvar(object, textFieldIvar);
            if (field && field.inputView == nil) {
                field.inputView = [[UIView alloc] initWithFrame:CGRectZero];
            }
            return originalCall(object, selector);
        });
        method_setImplementation(method, replacement);
        didInstall = YES;
    });
    return didInstall;
}

static void *ZLSDL3FocusedWindow(BOOL preferMouse) {
    if (!g_sdl3.active) return NULL;
    void *window = NULL;
    if (preferMouse && g_sdl3.getMouseFocus) window = g_sdl3.getMouseFocus();
    if (!window && g_sdl3.getKeyboardFocus) window = g_sdl3.getKeyboardFocus();
    if (!window && !preferMouse && g_sdl3.getMouseFocus) window = g_sdl3.getMouseFocus();
    return window;
}

static uint32_t ZLSDL3WindowID(BOOL preferMouse) {
    void *window = ZLSDL3FocusedWindow(preferMouse);
    return window && g_sdl3.getWindowID ? g_sdl3.getWindowID(window) : 0;
}

static uint16_t ZLSDL3MapModifiers(int glfwModifiers) {
    uint16_t modifiers = 0;
    if (glfwModifiers & 0x0001) modifiers |= ZLSDL_KMOD_SHIFT;
    if (glfwModifiers & 0x0002) modifiers |= ZLSDL_KMOD_LCTRL;
    if (glfwModifiers & 0x0004) modifiers |= ZLSDL_KMOD_LALT;
    if (glfwModifiers & 0x0008) modifiers |= ZLSDL_KMOD_LGUI;
    if (glfwModifiers & 0x0010) modifiers |= ZLSDL_KMOD_CAPS;
    if (glfwModifiers & 0x0020) modifiers |= ZLSDL_KMOD_NUM;
    return modifiers;
}

static int32_t ZLSDL3MapGLFWKey(int key) {
    if (key >= 65 && key <= 90) return 4 + key - 65;
    if (key >= 49 && key <= 57) return 30 + key - 49;
    if (key == 48) return 39;
    if (key >= 290 && key <= 301) return 58 + key - 290;
    if (key >= 302 && key <= 313) return 104 + key - 302;
    switch (key) {
        case 32: return 44; case 39: return 52; case 44: return 54; case 45: return 45;
        case 46: return 55; case 47: return 56; case 59: return 51; case 61: return 46;
        case 91: return 47; case 92: return 49; case 93: return 48; case 96: return 53;
        case 256: return 41; case 257: return 40; case 258: return 43; case 259: return 42;
        case 260: return 73; case 261: return 76; case 262: return 79; case 263: return 80;
        case 264: return 81; case 265: return 82; case 266: return 75; case 267: return 78;
        case 268: return 74; case 269: return 77; case 280: return 57; case 281: return 71;
        case 282: return 83; case 283: return 70; case 284: return 72;
        case 320: return 98; case 321: return 89; case 322: return 90; case 323: return 91;
        case 324: return 92; case 325: return 93; case 326: return 94; case 327: return 95;
        case 328: return 96; case 329: return 97; case 330: return 99; case 331: return 84;
        case 332: return 85; case 333: return 86; case 334: return 87; case 335: return 88;
        case 336: return 103; case 340: return 225; case 341: return 224; case 342: return 226;
        case 343: return 227; case 344: return 229; case 345: return 228; case 346: return 230;
        case 347: return 231; case 348: return 118;
        default: return 0;
    }
}

static void ZLSDL3CoordinateScale(void *window, float *scaleX, float *scaleY) {
    *scaleX = 1.0f;
    *scaleY = 1.0f;
    if (!window || !g_sdl3.getWindowSize) return;

    int logicalWidth = 0, logicalHeight = 0;
    int pixelWidth = g_framebufferWidth, pixelHeight = g_framebufferHeight;
    if (!g_sdl3.getWindowSize(window, &logicalWidth, &logicalHeight) ||
        logicalWidth <= 0 || logicalHeight <= 0) return;
    if (g_sdl3.getWindowSizeInPixels) {
        int actualPixelWidth = 0, actualPixelHeight = 0;
        if (g_sdl3.getWindowSizeInPixels(window, &actualPixelWidth, &actualPixelHeight) &&
            actualPixelWidth > 0 && actualPixelHeight > 0) {
            pixelWidth = actualPixelWidth;
            pixelHeight = actualPixelHeight;
        }
    }
    if (pixelWidth > 0 && pixelHeight > 0) {
        *scaleX = (float)logicalWidth / (float)pixelWidth;
        *scaleY = (float)logicalHeight / (float)pixelHeight;
    }
}

static BOOL ZLSDL3PushUTF8(const char *utf8) {
    uint32_t windowID = ZLSDL3WindowID(NO);
    if (!g_sdl3.active || !g_sdl3.pushEvent || windowID == 0 || !utf8 || !*utf8) return NO;

    unsigned slot = atomic_fetch_add_explicit(&g_textRingIndex, 1, memory_order_relaxed) % 512;
    strlcpy(g_textRing[slot], utf8, sizeof(g_textRing[slot]));
    ZLSDLEvent event = {0};
    event.text.type = ZLSDL_EVENT_TEXT_INPUT;
    event.text.windowID = windowID;
    event.text.text = g_textRing[slot];
    (void)g_sdl3.pushEvent(&event);
    return YES;
}

BOOL ZLSDL3Prepare(NSString *libraryPath, NSError **error) {
    if (g_sdl3.active) return YES;
    ZLSetFPSCaptureAvailable(NO);
    if (![libraryPath isKindOfClass:NSString.class] || libraryPath.length == 0 ||
        ![NSFileManager.defaultManager fileExistsAtPath:libraryPath]) {
        if (error) *error = ZLSDL3MakeError(1, @"The SDL3 iOS library is missing from this app build.");
        return NO;
    }

    void *handle = dlopen(libraryPath.fileSystemRepresentation, RTLD_NOW | RTLD_GLOBAL);
    if (!handle) {
        const char *message = dlerror();
        if (error) *error = ZLSDL3MakeError(2, [NSString stringWithFormat:@"Unable to load SDL3: %s", message ?: "unknown error"]);
        return NO;
    }

#define ZLSDL3_LOAD(field, symbol) g_sdl3.field = (__typeof__(g_sdl3.field))dlsym(handle, symbol)
    ZLSDL3_LOAD(setMainReady, "SDL_SetMainReady");
    ZLSDL3_LOAD(pushEvent, "SDL_PushEvent");
    ZLSDL3_LOAD(getKeyboardFocus, "SDL_GetKeyboardFocus");
    ZLSDL3_LOAD(getMouseFocus, "SDL_GetMouseFocus");
    ZLSDL3_LOAD(getWindowID, "SDL_GetWindowID");
    ZLSDL3_LOAD(getWindowSize, "SDL_GetWindowSize");
    ZLSDL3_LOAD(getWindowSizeInPixels, "SDL_GetWindowSizeInPixels");
    ZLSDL3_LOAD(getKeyFromScancode, "SDL_GetKeyFromScancode");
    ZLSDL3_LOAD(setModState, "SDL_SetModState");
    ZLSDL3_LOAD(getWindowRelativeMouseMode, "SDL_GetWindowRelativeMouseMode");
#undef ZLSDL3_LOAD

    if (!g_sdl3.setMainReady || !g_sdl3.pushEvent || !g_sdl3.getKeyboardFocus ||
        !g_sdl3.getWindowID || !g_sdl3.getKeyFromScancode) {
        dlclose(handle);
        memset(&g_sdl3, 0, sizeof(g_sdl3));
        if (error) *error = ZLSDL3MakeError(3, @"The SDL3 library is missing required iOS input symbols.");
        return NO;
    }

    setenv("SDL_ENABLE_SCREEN_KEYBOARD", "0", 1);
    setenv("SDL_ORIENTATIONS", "LandscapeLeft LandscapeRight", 1);

    __block BOOL prepared = NO;
    void (^prepareOnMain)(void) = ^{
        g_sdl3.setMainReady();
        prepared = ZLSDL3InstallSoftKeyboardGuard();
    };
    if (NSThread.isMainThread) prepareOnMain();
    else dispatch_sync(dispatch_get_main_queue(), prepareOnMain);

    if (!prepared) {
        dlclose(handle);
        memset(&g_sdl3, 0, sizeof(g_sdl3));
        if (error) *error = ZLSDL3MakeError(4, @"SDL3's iOS custom-keyboard guard could not be installed.");
        return NO;
    }

    BOOL fpsHookInstalled = ZLInstallSDL3FPSHook(handle);
    ZLSetFPSCaptureAvailable(fpsHookInstalled);
    g_sdl3.handle = handle;
    g_sdl3.active = YES;
    NSLog(@"[ZLSDL3] Prepared SDL3 %@ with an app-owned UIKit lifecycle (FPS capture: %@).",
          libraryPath.lastPathComponent, fpsHookInstalled ? @"available" : @"unsupported");
    return YES;
}

BOOL ZLSDL3IsActive(void) {
    return g_sdl3.active;
}

BOOL ZLSDL3HasFPSCapture(void) {
    return g_sdl3.active && g_originalSDLGLSwapWindow != NULL;
}

BOOL ZLSDL3IsGrabbing(void) {
    if (!g_sdl3.active || !g_sdl3.getWindowRelativeMouseMode) return NO;
    void *window = ZLSDL3FocusedWindow(NO);
    return window ? g_sdl3.getWindowRelativeMouseMode(window) : NO;
}

BOOL ZLSDL3PushKey(int glfwKey, int action, int mods) {
    if (!g_sdl3.active || !g_sdl3.pushEvent) return NO;
    uint32_t windowID = ZLSDL3WindowID(NO);
    if (!windowID) return YES;

    int32_t scancode = ZLSDL3MapGLFWKey(glfwKey);
    if (!scancode) return YES;
    uint16_t sdlMods = ZLSDL3MapModifiers(mods);
    if (g_sdl3.setModState) g_sdl3.setModState(sdlMods);

    ZLSDLEvent event = {0};
    event.key.type = action == 0 ? ZLSDL_EVENT_KEY_UP : ZLSDL_EVENT_KEY_DOWN;
    event.key.windowID = windowID;
    event.key.scancode = scancode;
    event.key.key = g_sdl3.getKeyFromScancode(scancode, sdlMods, true);
    event.key.mod = sdlMods;
    event.key.down = action != 0;
    event.key.repeat = action == 2;
    (void)g_sdl3.pushEvent(&event);
    return YES;
}

BOOL ZLSDL3PushCharCodeUnit(uint16_t codeUnit) {
    if (!g_sdl3.active) return NO;

    unichar units[2] = {0, 0};
    NSUInteger count = 1;
    pthread_mutex_lock(&g_textMutex);
    if (codeUnit >= 0xD800 && codeUnit <= 0xDBFF) {
        if (g_pendingHighSurrogate) units[0] = 0xFFFD;
        g_pendingHighSurrogate = codeUnit;
        pthread_mutex_unlock(&g_textMutex);
        return YES;
    }
    if (codeUnit >= 0xDC00 && codeUnit <= 0xDFFF) {
        if (g_pendingHighSurrogate) {
            units[0] = g_pendingHighSurrogate;
            units[1] = codeUnit;
            count = 2;
        } else {
            units[0] = 0xFFFD;
        }
        g_pendingHighSurrogate = 0;
    } else if (g_pendingHighSurrogate) {
        units[0] = 0xFFFD;
        units[1] = codeUnit;
        count = 2;
        g_pendingHighSurrogate = 0;
    } else {
        units[0] = codeUnit;
    }
    pthread_mutex_unlock(&g_textMutex);

    NSString *text = [NSString stringWithCharacters:units length:count];
    return ZLSDL3PushUTF8(text.UTF8String);
}

BOOL ZLSDL3PushMouseButton(int glfwButton, int action) {
    if (!g_sdl3.active || !g_sdl3.pushEvent) return NO;
    uint32_t windowID = ZLSDL3WindowID(YES);
    if (!windowID) return YES;
    static const uint8_t sdlButtons[] = {1, 3, 2, 4, 5, 6, 7, 8};
    if (glfwButton < 0 || glfwButton >= (int)(sizeof(sdlButtons) / sizeof(sdlButtons[0]))) return YES;

    ZLSDLEvent event = {0};
    event.button.type = action == 0 ? ZLSDL_EVENT_MOUSE_BUTTON_UP : ZLSDL_EVENT_MOUSE_BUTTON_DOWN;
    event.button.windowID = windowID;
    event.button.button = sdlButtons[glfwButton];
    event.button.down = action != 0;
    event.button.clicks = 1;
    event.button.x = g_lastMouseX;
    event.button.y = g_lastMouseY;
    (void)g_sdl3.pushEvent(&event);
    return YES;
}

BOOL ZLSDL3PushMouseMotion(double cursorX, double cursorY, double deltaX, double deltaY) {
    if (!g_sdl3.active || !g_sdl3.pushEvent) return NO;
    void *window = ZLSDL3FocusedWindow(YES);
    uint32_t windowID = window && g_sdl3.getWindowID ? g_sdl3.getWindowID(window) : 0;
    if (!windowID) return YES;

    float scaleX = 1.0f, scaleY = 1.0f;
    ZLSDL3CoordinateScale(window, &scaleX, &scaleY);
    g_lastMouseX = (float)cursorX * scaleX;
    g_lastMouseY = (float)cursorY * scaleY;

    ZLSDLEvent event = {0};
    event.motion.type = ZLSDL_EVENT_MOUSE_MOTION;
    event.motion.windowID = windowID;
    event.motion.x = g_lastMouseX;
    event.motion.y = g_lastMouseY;
    event.motion.xrel = (float)deltaX * scaleX;
    event.motion.yrel = (float)deltaY * scaleY;
    (void)g_sdl3.pushEvent(&event);
    return YES;
}

BOOL ZLSDL3PushScroll(double xOffset, double yOffset) {
    if (!g_sdl3.active || !g_sdl3.pushEvent) return NO;
    uint32_t windowID = ZLSDL3WindowID(YES);
    if (!windowID) return YES;

    ZLSDLEvent event = {0};
    event.wheel.type = ZLSDL_EVENT_MOUSE_WHEEL;
    event.wheel.windowID = windowID;
    event.wheel.x = (float)xOffset;
    event.wheel.y = (float)yOffset;
    event.wheel.direction = 0;
    event.wheel.mouse_x = g_lastMouseX;
    event.wheel.mouse_y = g_lastMouseY;
    event.wheel.integer_x = (int32_t)lrint(xOffset);
    event.wheel.integer_y = (int32_t)lrint(yOffset);
    (void)g_sdl3.pushEvent(&event);
    return YES;
}

void ZLSDL3SetFramebufferSize(int width, int height) {
    g_framebufferWidth = MAX(0, width);
    g_framebufferHeight = MAX(0, height);
}

BOOL ZLSDL3AdoptUIKitWindowIntoView(UIView *hostView) {
    if (!NSThread.isMainThread || !g_sdl3.active || !hostView.window) return NO;
    UIWindow *hostWindow = hostView.window;

    // This runs from a CADisplayLink. Once the SDL view is hosted, avoid allocating
    // an array and scanning every UIWindow on every game frame. Weak references
    // naturally invalidate when UIKit tears down or reparents one of these views.
    if (g_sdl3UIKitAdoptionCache &&
        g_sdl3UIKitAdoptionCache.hostView == hostView &&
        g_sdl3UIKitAdoptionCache.hostWindow == hostWindow &&
        g_sdl3UIKitAdoptionCache.contentView.superview == hostView &&
        g_sdl3UIKitAdoptionCache.sdlWindow.rootViewController.view == g_sdl3UIKitAdoptionCache.contentView &&
        g_sdl3UIKitAdoptionCache.sdlWindow.hidden) {
        if (!hostWindow.isKeyWindow) [hostWindow makeKeyWindow];
        return YES;
    }

    NSMutableArray<UIWindow *> *windows = [NSMutableArray array];
    UIWindowScene *hostScene = hostWindow.windowScene;
    if (hostScene) [windows addObjectsFromArray:hostScene.windows];
    else {
        for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
            if ([scene isKindOfClass:UIWindowScene.class]) {
                [windows addObjectsFromArray:((UIWindowScene *)scene).windows];
            }
        }
    }

    for (UIWindow *window in windows) {
        if (window == hostWindow || !window.rootViewController) continue;
        NSString *name = NSStringFromClass(window.rootViewController.class);
        if ([name rangeOfString:@"SDL_uikitviewcontroller" options:NSCaseInsensitiveSearch].location == NSNotFound) continue;

        UIView *content = window.rootViewController.view;
        if (!content) continue;
        if (content.superview != hostView) {
            content.frame = hostView.bounds;
            content.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
            content.userInteractionEnabled = NO;
            [hostView insertSubview:content atIndex:0];
        }
        window.hidden = YES;
        [hostWindow makeKeyWindow];

        if (!g_sdl3UIKitAdoptionCache) {
            g_sdl3UIKitAdoptionCache = [ZLSDL3UIKitAdoptionCache new];
        }
        g_sdl3UIKitAdoptionCache.hostView = hostView;
        g_sdl3UIKitAdoptionCache.hostWindow = hostWindow;
        g_sdl3UIKitAdoptionCache.sdlWindow = window;
        g_sdl3UIKitAdoptionCache.contentView = content;
        return YES;
    }
    return NO;
}
