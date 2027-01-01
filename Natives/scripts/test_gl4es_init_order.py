#!/usr/bin/env python3
"""Source-contract tests for the iOS GL4ES/EGL lifecycle."""
from pathlib import Path

source = Path("Natives/egl_bridge.m").read_text(encoding="utf-8")
bridge_header = Path("Natives/ctxbridges/bridge_tbl.h").read_text(encoding="utf-8")
gl_bridge = Path("Natives/ctxbridges/gl_bridge.m").read_text(encoding="utf-8")
osm_bridge = Path("Natives/ctxbridges/osm_bridge.m").read_text(encoding="utf-8")
build = Path("Natives/scripts/build_gl4es_ios.sh").read_text(encoding="utf-8")
glfw = Path("JavaApp/src/lwjgl/org/lwjgl/glfw/GLFW.java").read_text(encoding="utf-8")


def function_body(source_text: str, signature: str) -> str:
    start = source_text.index(signature)
    opening = source_text.index("{", start)
    depth = 0
    state = "code"
    index = opening
    while index < len(source_text):
        char = source_text[index]
        next_char = source_text[index + 1] if index + 1 < len(source_text) else ""
        if state == "code":
            if char == '"':
                state = "string"
            elif char == "'":
                state = "char"
            elif char == "/" and next_char == "/":
                state = "line_comment"
                index += 1
            elif char == "/" and next_char == "*":
                state = "block_comment"
                index += 1
            elif char == "{":
                depth += 1
            elif char == "}":
                depth -= 1
                if depth == 0:
                    return source_text[opening + 1:index]
        elif state in ("string", "char"):
            if char == "\\":
                index += 1
            elif (state == "string" and char == '"') or (state == "char" and char == "'"):
                state = "code"
        elif state == "line_comment":
            if char == "\n":
                state = "code"
        elif state == "block_comment":
            if char == "*" and next_char == "/":
                state = "code"
                index += 1
        index += 1
    raise AssertionError(f"Unclosed function body: {signature}")


# The EGL bridge and both renderer bridge files must use the same TLS context.
assert "extern __thread basic_render_window_t *currentBundle;" in bridge_header
assert "static __thread basic_render_window_t* currentBundle;" not in bridge_header
assert source.count("__thread basic_render_window_t *currentBundle = NULL;") == 1
assert "currentBundle = (basic_render_window_t *)bundle;" in gl_bridge
assert "currentBundle = (basic_render_window_t *)bundle;" in osm_bridge

# GL4ES loads only after a renderer context is current.
init_body = function_body(source, "static void ZLInitializeGL4ESIfNeeded(void)")
assert "br_get_current()" in init_body
assert "g_gl4esInitialize()" in init_body

make_current_body = function_body(source, "void pojavMakeCurrent(basic_render_window_t* window)")
assert make_current_body.index("br_make_current(window)") < make_current_body.index("ZLInitializeGL4ESIfNeeded();")

init_open_body = function_body(source, "int pojavInitOpenGL()")
assert "RTLD_LAZY | RTLD_GLOBAL" in init_open_body
assert 'dlsym(g_rendererLibraryHandle, "initialize_gl4es")' in init_open_body
assert 'dlsym(g_rendererLibraryHandle, "close_gl4es")' in init_open_body
assert "if (!br_init)" in init_open_body
assert "if (!br_init())" in init_open_body
assert "br_terminate();" in init_open_body
assert "dlclose(g_rendererLibraryHandle)" in init_open_body
assert "return !br_init();" not in init_open_body
assert "return JNI_FALSE;" not in init_open_body

create_body = function_body(source, "void* pojavCreateContext(basic_render_window_t* contextSrc)")
assert create_body.index("pojavInitOpenGL() != 0") < create_body.index("g_openGLInitialized = YES")
assert "pthread_mutex_lock(&g_openGLInitMutex)" in create_body
assert "return NULL" in create_body
assert "g_lastGLContext = context;" in create_body

# The Java-side glfwTerminate() must actually call the native lifecycle hook.
assert 'Terminate = apiGetFunctionAddress(GLFW, "pojavTerminate")' in glfw
glfw_terminate_body = function_body(glfw, "public static void glfwTerminate()")
assert "Functions.Terminate" in glfw_terminate_body
assert "invokeV(__functionAddress)" in glfw_terminate_body

# Shutdown must restore the last EGL context, close GL4ES, then destroy EGL.
terminate_body = function_body(source, "void pojavTerminate()")
assert "g_openGLInitialized = NO;" in terminate_body
assert "g_gl4esInitialized = false;" in terminate_body
assert "br_make_current(g_lastGLContext)" in terminate_body
assert terminate_body.index("br_make_current(g_lastGLContext)") < terminate_body.index("g_gl4esClose()")
assert "g_gl4esClose()" in terminate_body
assert terminate_body.index("g_gl4esClose()") < terminate_body.index("br_terminate()")
assert terminate_body.index("br_terminate()") < terminate_body.index("g_lastGLContext = NULL;")

gl_terminate_start = gl_bridge.index("void gl_terminate()")
gl_terminate_open = gl_bridge.index("{", gl_terminate_start)
gl_terminate_end = gl_bridge.index("\n}", gl_terminate_open)
gl_terminate_body = gl_bridge[gl_terminate_open + 1:gl_terminate_end]
assert gl_terminate_body.index("if (currentBundle)") < gl_terminate_body.index("currentBundle->gl.surface")
assert "currentBundle = NULL;" in gl_terminate_body

# The source build must disable constructors, allow shared-library shutdown and
# export the two functions that the app resolves with dlsym().
assert "-DNO_INIT_CONSTRUCTOR" in build
assert "-DGL4ES_COMPILE_FOR_USE_IN_SHARED_LIB" in build
assert "for symbol in _glGetString _initialize_gl4es _close_gl4es; do" in build
assert 'grep -Eq " $symbol$"' in build
assert "GL4ES is compiled with hidden visibility" in build
assert '"$SOURCE_DIR/src/gl/init.c"' in build
default_visibility = r'__attribute__((visibility(\"default\")))'
assert default_visibility + " void initialize_gl4es() {" in build
assert default_visibility + " void close_gl4es() {" in build
assert "Expected exactly one GL4ES lifecycle definition" in build
assert "Marked GL4ES lifecycle functions as exported for dlsym" in build

# GL4ES 1.1.7's Apple fallback aliases must opt out of hidden visibility.
assert '"$SOURCE_DIR/src/gl/attributes.h"' in build
assert 'Expected exactly one GL4ES Apple EXPORT definition' in build
assert 'Expected exactly one GL4ES Apple AliasExport fallback block' in build
assert '#define EXPORT __attribute__((visibility("default")))' in build
assert '#define AliasExport(RET,NAME,X,DEF)       EXPORT RET NAME##X DEF' in build
assert 'Applied iOS default-visibility to GL4ES API aliases' in build

# Apple Clang does not support these GCC alias declarations. Verify the build
# script replaces exactly those APIs with forwarding functions.
assert '"$SOURCE_DIR/src/gl/directstate.c"' in build
assert "AliasDecl(void,gl4es_glEnableClientStatei" in build
assert "AliasDecl(void,gl4es_glDisableClientStatei" in build
assert "gl4es_glEnableClientStateIndexed(array, index);" in build
assert "gl4es_glDisableClientStateIndexed(array, index);" in build
assert r'gl4es_glEnableClientStatei(GLenum array, GLuint index) {\n' in build
assert r'gl4es_glDisableClientStatei(GLenum array, GLuint index) {\n' in build
assert r'gl4es_glEnableClientStateIndexed(array, index);\n' in build
assert r'gl4es_glDisableClientStateIndexed(array, index);\n' in build
assert 'if "AliasDecl(" in source:' in build

# Apple builds currently hide GL4ES' Aliased OpenGL API when the source
# fallback macros omit EXPORT. The iOS build script must annotate the exported
# entry points; the post-link nm check then proves glGetString is visible.
assert '"$SOURCE_DIR/src/gl/attributes.h"' in build
assert 'AliasExport(RET,NAME,X,DEF)       RET NAME##X DEF' in build
# Apple cannot use ELF alias attributes. Every public GL alias must be a
# Mach-O branch trampoline to its hidden gl4es_* implementation.
assert "#define _AliasExport_(RET,ENM,DEF,INM,SUF)" in build
assert '"b _gl4es_" #INM' in build
assert "#define AliasExport(RET,NAME,X,DEF)" in build
assert "_AliasExport_(RET,NAME##X,DEF,NAME,_SUFF(DEF))" in build
assert "_AliasExport_(RET,NAME##X,DEF,INM,_SUFF(DEF))" in build
assert "#define NonAliasExportDecl(RET,NAME,DEF)  EXPORT RET NAME DEF" in build
assert "AliasExport(RET,NAME,X,DEF)       RET NAME##X DEF" not in build
assert "Applied iOS default-visibility to GL4ES API aliases" in build
assert 'for symbol in _glGetString _initialize_gl4es _close_gl4es; do' in build

# lipo command syntax requires the input file before -verify_arch.
assert 'lipo "$LIBRARY" -verify_arch arm64' in build
assert 'lipo -verify_arch arm64 "$LIBRARY"' not in build
for marker in (
    "[GL4ES verify] Architecture: arm64",
    "[GL4ES verify] Platform load-command metadata",
    "[GL4ES verify] Exported OpenGL and lifecycle symbols",
    "[GL4ES verify] Install name and framework dependencies",
):
    assert marker in build

# Shell continuation must be one backslash only.
cmake_lines = [line for line in build.splitlines() if line.startswith("cmake -S ")]
assert len(cmake_lines) == 1
assert cmake_lines[0].endswith(chr(92))
assert not cmake_lines[0].endswith(chr(92) * 2)

print("GL4ES context initialization order checks passed")
