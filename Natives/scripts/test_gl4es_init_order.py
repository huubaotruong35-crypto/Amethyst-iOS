#!/usr/bin/env python3
from pathlib import Path

source = Path("Natives/egl_bridge.m").read_text(encoding="utf-8")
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
assert "return JNI_FALSE;" not in init_open_body

create_body = function_body("void* pojavCreateContext(basic_render_window_t* contextSrc)")
assert create_body.index("pojavInitOpenGL() != 0") < create_body.index("inited = YES")
assert "return NULL" in create_body

assert "-DNO_INIT_CONSTRUCTOR" in build
assert 'grep -Eq " _initialize_gl4es$"' in build
print("GL4ES context initialization order checks passed")
