#import "SurfaceViewController.h"

#include "jni.h"
#include <assert.h>
#include <dlfcn.h>

#include <pthread.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <sys/types.h>

#include "EGL/egl.h"
#include "EGL/eglext.h"
#include "GL/osmesa.h"

#include "glfw_keycodes.h"
#include "ctxbridges/bridge_tbl.h"
#include "ctxbridges/osmesa_internal.h"
#include "utils.h"

// One thread-local EGL/OSMesa context pointer shared by all bridge translation units.
// Keeping this in one .m file avoids a separate static TLS copy per include.
__thread basic_render_window_t *currentBundle = NULL;

int clientAPI;

typedef void (*ZLInitializeGL4ESFunction)(void);
typedef void (*ZLCloseGL4ESFunction)(void);
static void *g_rendererLibraryHandle = NULL;
static ZLInitializeGL4ESFunction g_gl4esInitialize = NULL;
static ZLCloseGL4ESFunction g_gl4esClose = NULL;
static bool g_isGL4ESRenderer = false;
static bool g_gl4esInitialized = false;
static pthread_mutex_t g_gl4esInitMutex = PTHREAD_MUTEX_INITIALIZER;
static pthread_mutex_t g_openGLInitMutex = PTHREAD_MUTEX_INITIALIZER;
static BOOL g_openGLInitialized = NO;
static basic_render_window_t *g_lastGLContext = NULL;

static void ZLInitializeGL4ESIfNeeded(void) {
    pthread_mutex_lock(&g_gl4esInitMutex);
    if (g_isGL4ESRenderer && g_gl4esInitialize && !g_gl4esInitialized && br_get_current()) {
        g_gl4esInitialize();
        g_gl4esInitialized = true;
        NSDebugLog(@"EGLBridge: GL4ES initialized after the EGL context became current");
    }
    pthread_mutex_unlock(&g_gl4esInitMutex);
}

void JNI_LWJGL_changeRenderer(const char* value_c) {
    JNIEnv *env;
    (*runtimeJavaVMPtr)->GetEnv(runtimeJavaVMPtr, (void **)&env, JNI_VERSION_1_4);
    jstring key = (*env)->NewStringUTF(env, "org.lwjgl.opengl.libname");
    jstring value = (*env)->NewStringUTF(env, value_c);
    jclass clazz = (*env)->FindClass(env, "java/lang/System");
    jmethodID method = (*env)->GetStaticMethodID(env, clazz, "setProperty", "(Ljava/lang/String;Ljava/lang/String;)Ljava/lang/String;");
    (*env)->CallStaticObjectMethod(env, clazz, method, key, value);
}

void pojavTerminate() {
    CallbackBridge_nativeSetInputReady(NO);

    // GLFW may unbind its context before terminating. Restore the last iOS
    // EGL context on this thread so GL4ES can release GPU-backed state and the
    // bridge can destroy the actual surface/context instead of leaking it.
    pthread_mutex_lock(&g_openGLInitMutex);
    if (g_openGLInitialized && g_lastGLContext && br_make_current) {
        br_make_current(g_lastGLContext);
    }

    pthread_mutex_lock(&g_gl4esInitMutex);
    if (g_isGL4ESRenderer && g_gl4esInitialized && g_gl4esClose) {
        g_gl4esClose();
        NSDebugLog(@"EGLBridge: GL4ES shutdown completed before EGL context teardown");
    }
    g_gl4esInitialized = false;
    g_gl4esInitialize = NULL;
    g_gl4esClose = NULL;
    g_isGL4ESRenderer = false;
    pthread_mutex_unlock(&g_gl4esInitMutex);

    if (g_openGLInitialized && br_terminate) {
        br_terminate();
    }
    g_openGLInitialized = NO;
    g_lastGLContext = NULL;
    pthread_mutex_unlock(&g_openGLInitMutex);
}

void* pojavGetCurrentContext() {
    return br_get_current();
}

int pojavInit(BOOL useStackQueue) {
    clientAPI = GLFW_OPENGL_API;
    isInputReady = 1;
    isUseStackQueueCall = useStackQueue;
    return JNI_TRUE;
}

int pojavInitOpenGL() {
    NSString *renderer = NSProcessInfo.processInfo.environment[@"RENDERER"] ?: @"auto";
    BOOL isAuto = [renderer isEqualToString:@"auto"];
    if (isAuto || [renderer isEqualToString:@ RENDERER_NAME_GL4ES]) {
        // At this point, if renderer is still auto (unspecified major version), pick gl4es
        renderer = @ RENDERER_NAME_GL4ES;
        setenv("RENDERER", renderer.UTF8String, 1);
        set_gl_bridge_tbl();
    } else if ([renderer isEqualToString:@ RENDERER_NAME_MOBILEGLUES]) {
        renderer = @ RENDERER_NAME_MOBILEGLUES;
        setenv("RENDERER", renderer.UTF8String, 1);
        set_gl_bridge_tbl();
    } else if ([renderer isEqualToString:@ RENDERER_NAME_MTL_ANGLE]) {
        set_gl_bridge_tbl();
    } else if ([renderer hasPrefix:@"libOSMesa"]) {
        setenv("GALLIUM_DRIVER","zink",1);
        set_osm_bridge_tbl();
    }
    JNI_LWJGL_changeRenderer(renderer.UTF8String);
    // Preload the selected renderer and fail early if its embedded dylib cannot load.
    pthread_mutex_lock(&g_gl4esInitMutex);
    g_isGL4ESRenderer = [renderer isEqualToString:@ RENDERER_NAME_GL4ES];
    g_gl4esInitialized = false;
    g_gl4esInitialize = NULL;
    g_gl4esClose = NULL;
    pthread_mutex_unlock(&g_gl4esInitMutex);

    if (g_rendererLibraryHandle) {
        dlclose(g_rendererLibraryHandle);
        g_rendererLibraryHandle = NULL;
    }

    NSString *rendererPath = [NSString stringWithFormat:@"@rpath/%@", renderer];
    dlerror();
    g_rendererLibraryHandle = dlopen(rendererPath.UTF8String, RTLD_LAZY | RTLD_GLOBAL);
    if (!g_rendererLibraryHandle) {
        const char *loadError = dlerror();
        NSDebugLog(@"EGLBridge: failed to load renderer %@: %s", renderer,
                   loadError ? loadError : "unknown error");
        return 1;
    }

    if (g_isGL4ESRenderer) {
        dlerror();
        ZLInitializeGL4ESFunction initializeFunction =
            (ZLInitializeGL4ESFunction)dlsym(g_rendererLibraryHandle, "initialize_gl4es");
        const char *initializeSymbolError = dlerror();

        dlerror();
        ZLCloseGL4ESFunction closeFunction =
            (ZLCloseGL4ESFunction)dlsym(g_rendererLibraryHandle, "close_gl4es");
        const char *closeSymbolError = dlerror();

        if (initializeSymbolError || !initializeFunction || closeSymbolError || !closeFunction) {
            NSDebugLog(@"EGLBridge: GL4ES lifecycle symbols are unavailable (init: %s, close: %s)",
                       initializeSymbolError ? initializeSymbolError : (initializeFunction ? "ok" : "missing"),
                       closeSymbolError ? closeSymbolError : (closeFunction ? "ok" : "missing"));
            dlclose(g_rendererLibraryHandle);
            g_rendererLibraryHandle = NULL;
            return 1;
        }
        pthread_mutex_lock(&g_gl4esInitMutex);
        g_gl4esInitialize = initializeFunction;
        g_gl4esClose = closeFunction;
        pthread_mutex_unlock(&g_gl4esInitMutex);
    }

    if (!br_init) {
        NSDebugLog(@"EGLBridge: renderer bridge has no init function");
        if (g_rendererLibraryHandle) {
            dlclose(g_rendererLibraryHandle);
            g_rendererLibraryHandle = NULL;
        }
        pthread_mutex_lock(&g_gl4esInitMutex);
        g_gl4esInitialize = NULL;
        g_gl4esClose = NULL;
        g_isGL4ESRenderer = false;
        pthread_mutex_unlock(&g_gl4esInitMutex);
        return 1;
    }

    if (!br_init()) {
        NSDebugLog(@"EGLBridge: renderer bridge initialization failed; cleaning up partial EGL state");
        if (br_terminate) br_terminate();
        if (g_rendererLibraryHandle) {
            dlclose(g_rendererLibraryHandle);
            g_rendererLibraryHandle = NULL;
        }
        pthread_mutex_lock(&g_gl4esInitMutex);
        g_gl4esInitialize = NULL;
        g_gl4esClose = NULL;
        g_isGL4ESRenderer = false;
        g_gl4esInitialized = false;
        pthread_mutex_unlock(&g_gl4esInitMutex);
        return 1;
    }

    return 0;
}

void pojavSetWindowHint(int hint, int value) {
    if (hint == GLFW_CLIENT_API) {
        clientAPI = value;
    } else if (strcmp(getenv("RENDERER"), "auto")==0 && hint == GLFW_CONTEXT_VERSION_MAJOR) {
        switch (value) {
            case 1:
            case 2:
                setenv("RENDERER", RENDERER_NAME_GL4ES, 1);
                JNI_LWJGL_changeRenderer(RENDERER_NAME_GL4ES);
                break;
            // case 4: use Zink?
            default:
                setenv("RENDERER", RENDERER_NAME_MOBILEGLUES, 1);
                JNI_LWJGL_changeRenderer(RENDERER_NAME_MOBILEGLUES);
                break;
        }
    }
}

void pojavSwapBuffers() {
    br_swap_buffers();
}

void pojavMakeCurrent(basic_render_window_t* window) {
    pthread_mutex_lock(&g_openGLInitMutex);
    if (g_openGLInitialized && br_make_current) {
        if (window) g_lastGLContext = window;
        br_make_current(window);
        ZLInitializeGL4ESIfNeeded();
    }
    pthread_mutex_unlock(&g_openGLInitMutex);
}

void* pojavCreateContext(basic_render_window_t* contextSrc) {
    if (clientAPI == GLFW_NO_API) {
        // Game has selected Vulkan API to render
        return (__bridge void *)SurfaceViewController.surface.layer;
    }

    pthread_mutex_lock(&g_openGLInitMutex);
    if (!g_openGLInitialized) {
        if (pojavInitOpenGL() != 0) {
            pthread_mutex_unlock(&g_openGLInitMutex);
            NSDebugLog(@"EGLBridge: renderer initialization failed; refusing to create a GL context");
            return NULL;
        }
        g_openGLInitialized = YES;
    }

    basic_render_window_t *context = br_init_context(contextSrc);
    if (context) g_lastGLContext = context;
    pthread_mutex_unlock(&g_openGLInitMutex);
    return context;
}

void pojavSwapInterval(int interval) {
    if (!br_swap_interval) return;
    br_swap_interval(interval);
}
