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

int clientAPI;

typedef void (*ZLInitializeGL4ESFunction)(void);
static void *g_rendererLibraryHandle = NULL;
static ZLInitializeGL4ESFunction g_gl4esInitialize = NULL;
static bool g_isGL4ESRenderer = false;
static bool g_gl4esInitialized = false;
static pthread_mutex_t g_gl4esInitMutex = PTHREAD_MUTEX_INITIALIZER;

static void ZLInitializeGL4ESIfNeeded(void) {
    if (!g_isGL4ESRenderer || !g_gl4esInitialize || g_gl4esInitialized) return;

    pthread_mutex_lock(&g_gl4esInitMutex);
    if (!g_gl4esInitialized && br_get_current()) {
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
    if (!br_terminate) return;
    br_terminate();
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
    g_isGL4ESRenderer = [renderer isEqualToString:@ RENDERER_NAME_GL4ES];
    g_gl4esInitialized = false;
    g_gl4esInitialize = NULL;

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
        g_gl4esInitialize = (ZLInitializeGL4ESFunction)dlsym(g_rendererLibraryHandle, "initialize_gl4es");
        const char *symbolError = dlerror();
        if (symbolError || !g_gl4esInitialize) {
            NSDebugLog(@"EGLBridge: GL4ES initialize_gl4es symbol is unavailable: %s",
                       symbolError ? symbolError : "unknown symbol error");
            return 1;
        }
    }

    return !br_init();
    //return 0;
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
    br_make_current(window);
    ZLInitializeGL4ESIfNeeded();
}

void* pojavCreateContext(basic_render_window_t* contextSrc) {
    if (clientAPI == GLFW_NO_API) {
        // Game has selected Vulkan API to render
        return (__bridge void *)SurfaceViewController.surface.layer;
    }

    static BOOL inited = NO;
    if (!inited) {
        if (pojavInitOpenGL() != 0) {
            NSDebugLog(@"EGLBridge: renderer initialization failed; refusing to create a GL context");
            return NULL;
        }
        inited = YES;
    }

    return br_init_context(contextSrc);
}

void pojavSwapInterval(int interval) {
    if (!br_swap_interval) return;
    br_swap_interval(interval);
}
