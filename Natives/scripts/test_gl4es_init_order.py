#!/usr/bin/env python3
from pathlib import Path

source = Path("Natives/egl_bridge.m").read_text(encoding="utf-8")
bridge_header = Path("Natives/ctxbridges/bridge_tbl.h").read_text(encoding="utf-8")
gl_bridge = Path("Natives/ctxbridges/gl_bridge.m").read_text(encoding="utf-8")
osm_bridge = Path("Natives/ctxbridges/osm_bridge.m").read_text(encoding="utf-8")
gl_bridge = Path("Natives/ctxbridges/gl_bridge.m").read_text(encoding="utf-8")
build = Path("Natives/scripts/build_gl4es_ios.sh").read_text(encoding="utf-8")

def function_body(signature: str) -> str:
    start = source.index(signature)
    opening = source.index("{", start)
    depth = 0
    for index in range(opening, len(source)):
        if source[index] == "{":
            depth += 1
        elif source[index] == "}":
            depth -= 1
            if depth == 0:
                return source[opening + 1:index]
    raise AssertionError(f"Unclosed function body: {signature}")

init_body = function_body("static void ZLInitializeGL4ESIfNeeded(void)")
assert "br_get_current()" in init_body
assert "g_gl4esInitialize()" in init_body

make_current_body = function_body("void pojavMakeCurrent(basic_render_window_t* window)")
assert make_current_body.index("br_make_current(window)") < make_current_body.index("ZLInitializeGL4ESIfNeeded();")

init_open_body = function_body("int pojavInitOpenGL()")
assert "RTLD_LAZY | RTLD_GLOBAL" in init_open_body
assert 'dlsym(g_rendererLibraryHandle, "initialize_gl4es")' in init_open_body
assert "return 1;" in init_open_body
assert "if (!br_init)" in init_open_body
assert "if (!br_init())" in init_open_body
assert "br_terminate();" in init_open_body
assert "dlclose(g_rendererLibraryHandle)" in init_open_body
assert "return !br_init();" not in init_open_body
assert "return JNI_FALSE;" not in init_open_body

create_body = function_body("void* pojavCreateContext(basic_render_window_t* contextSrc)")
assert create_body.index("pojavInitOpenGL() != 0") < create_body.index("g_openGLInitialized = YES")
assert "pthread_mutex_lock(&g_openGLInitMutex)" in create_body
assert "return NULL" in create_body
assert "g_lastGLContext = context;" in create_body

terminate_body = function_body("void pojavTerminate()")
assert "g_openGLInitialized = NO;" in terminate_body
assert "g_gl4esInitialized = false;" in terminate_body
assert "extern __thread basic_render_window_t *currentBundle;" in bridge_header
assert "static __thread basic_render_window_t* currentBundle;" not in bridge_header
assert source.count("__thread basic_render_window_t *currentBundle = NULL;") == 1
assert "currentBundle = (basic_render_window_t *)bundle;" in gl_bridge
assert "currentBundle = (basic_render_window_t *)bundle;" in osm_bridge
assert "br_get_current()" in init_body
assert "br_make_current(g_lastGLContext)" in terminate_body
assert terminate_body.index("br_make_current(g_lastGLContext)") < terminate_body.index("g_gl4esClose()")
assert terminate_body.index("br_terminate()") < terminate_body.index("g_lastGLContext = NULL;")
assert "g_gl4esClose()" in terminate_body
assert terminate_body.index("g_gl4esClose()") < terminate_body.index("br_terminate()")
assert "close_gl4es" in init_open_body
assert 'dlsym(g_rendererLibraryHandle, "close_gl4es")' in init_open_body

gl_terminate_start = gl_bridge.index("void gl_terminate()")
gl_terminate_open = gl_bridge.index("{", gl_terminate_start)
gl_terminate_end = gl_bridge.index("\n}", gl_terminate_open)
gl_terminate_body = gl_bridge[gl_terminate_open + 1:gl_terminate_end]
assert gl_terminate_body.index("if (currentBundle)") < gl_terminate_body.index("currentBundle->gl.surface")
assert "currentBundle = NULL;" in gl_terminate_body

assert "-DNO_INIT_CONSTRUCTOR" in build
assert "-DGL4ES_COMPILE_FOR_USE_IN_SHARED_LIB" in build
assert 'grep -Eq " _initialize_gl4es$"' in build
assert 'grep -Eq " _close_gl4es$"' in build

assert "Apple Clang does not support GCC's function alias attribute" in build

assert "GL4ES is compiled with hidden visibility" in build
assert "void initialize_gl4es() {" in build
assert "void close_gl4es() {" in build
assert "__attribute__((visibility(\\\"default\\\"))) void initialize_gl4es() {" in build
assert "__attribute__((visibility(\\\"default\\\"))) void close_gl4es() {" in build
assert "Marked GL4ES lifecycle functions as exported for dlsym" in build
assert '"$SOURCE_DIR/src/gl/init.c"' in build
assert 'visibility("default")' in build
assert 'Expected exactly one GL4ES lifecycle definition' in build
assert 'grep -Eq " _initialize_gl4es$"' in build
assert 'grep -Eq " _close_gl4es$"' in build

cmake_lines = [line for line in build.splitlines() if line.startswith("cmake -S ")]
assert len(cmake_lines) == 1
assert cmake_lines[0].endswith(chr(92))
assert not cmake_lines[0].endswith(chr(92) * 2)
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

assert "AliasDecl(void,gl4es_glEnableClientStatei" in build
assert "AliasDecl(void,gl4es_glDisableClientStatei" in build
assert "void APIENTRY_GL4ES gl4es_glEnableClientStatei(GLenum array, GLuint index)" in build
assert "void APIENTRY_GL4ES gl4es_glDisableClientStatei(GLenum array, GLuint index)" in build
assert "gl4es_glEnableClientStateIndexed(array, index);" in build
assert "gl4es_glDisableClientStateIndexed(array, index);" in build
print("GL4ES context initialization order checks passed")
