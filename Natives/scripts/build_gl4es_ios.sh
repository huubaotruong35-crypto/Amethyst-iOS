#!/usr/bin/env bash
set -euo pipefail
SDK_PATH="${1:?Pass the iPhoneOS SDK path}"
OUTPUT_DIR="${2:?Pass the output directory}"
JOBS="${3:-2}"

GL4ES_COMMIT="afa2a3466a91b6e84c284e95e7586107c4cbd869"
GL4ES_VERSION="1.1.7"
SOURCE_DIR="$OUTPUT_DIR/source"
BUILD_DIR="$OUTPUT_DIR/build"
LIBRARY_DIR="$OUTPUT_DIR/out"

rm -rf "$OUTPUT_DIR"
mkdir -p "$SOURCE_DIR" "$LIBRARY_DIR"

git -C "$SOURCE_DIR" init -q
git -C "$SOURCE_DIR" remote add origin https://github.com/ptitSeb/gl4es.git
git -C "$SOURCE_DIR" fetch --depth 1 origin "$GL4ES_COMMIT"
git -C "$SOURCE_DIR" checkout --detach FETCH_HEAD
test "$(git -C "$SOURCE_DIR" rev-parse HEAD)" = "$GL4ES_COMMIT"
python3 - "$SOURCE_DIR/version.h" "$GL4ES_VERSION" <<'PY'
import re
import sys
source = open(sys.argv[1], encoding="utf-8").read()
version = tuple(int(re.search(rf"^#define {name} (\d+)$", source, re.M).group(1))
                for name in ("MAJOR", "MINOR", "REVISION"))
expected = tuple(map(int, sys.argv[2].split(".")))
if version != expected:
    raise SystemExit(f"GL4ES version mismatch: expected {expected}, got {version}")
print(f"Verified GL4ES {'.'.join(map(str, version))}")
PY

# Apple Clang does not support GCC's function alias attribute. Keep GL4ES 1.1.7's
# two legacy ClientStatei entry points as ordinary forwarding functions on iOS.
python3 - "$SOURCE_DIR/src/gl/directstate.c" <<'PY'
from pathlib import Path
import sys

path = Path(sys.argv[1])
source = path.read_text(encoding="utf-8")
replacements = {
    "AliasDecl(void,gl4es_glEnableClientStatei,(GLenum array, GLuint index),gl4es_glEnableClientStateIndexed);":
        "void APIENTRY_GL4ES gl4es_glEnableClientStatei(GLenum array, GLuint index) {\n"
        "    gl4es_glEnableClientStateIndexed(array, index);\n"
        "}",
    "AliasDecl(void,gl4es_glDisableClientStatei,(GLenum array, GLuint index),gl4es_glDisableClientStateIndexed);":
        "void APIENTRY_GL4ES gl4es_glDisableClientStatei(GLenum array, GLuint index) {\n"
        "    gl4es_glDisableClientStateIndexed(array, index);\n"
        "}",
}
for old, new in replacements.items():
    count = source.count(old)
    if count != 1:
        raise SystemExit(f"Expected exactly one GL4ES alias declaration in {path}, found {count}: {old}")
    source = source.replace(old, new)

if "AliasDecl(" in source:
    raise SystemExit(f"Unpatched GL4ES alias declaration remains in {path}")
for symbol in (
    "gl4es_glEnableClientStatei(GLenum array, GLuint index)",
    "gl4es_glDisableClientStatei(GLenum array, GLuint index)",
):
    if symbol not in source:
        raise SystemExit(f"Darwin compatibility wrapper missing: {symbol}")
path.write_text(source, encoding="utf-8")
print("Applied Darwin-compatible GL4ES ClientStatei wrappers")
PY

# GL4ES disables ELF alias attributes on Apple. Create Mach-O branch trampolines
# from the public GL names to the hidden gl4es_* implementations, and explicitly
# export direct API functions that do not use AliasExport.
python3 - "$SOURCE_DIR/src/gl/attributes.h" <<'PY'
from pathlib import Path
import sys

path = Path(sys.argv[1])
source = path.read_text(encoding="utf-8")
marker = "/* ZLAUNCHER_IOS_DEFAULT_VISIBILITY */"
if marker in source:
    print("GL4ES iOS public API visibility patch already applied.")
    raise SystemExit(0)

old_export = """ #if defined(__EMSCRIPTEN__) || defined(__APPLE__)
   #define EXPORT
"""
new_export = """ /* ZLAUNCHER_IOS_DEFAULT_VISIBILITY */
 #if defined(__EMSCRIPTEN__)
   #define EXPORT
 #elif defined(__APPLE__)
   #define EXPORT __attribute__((visibility("default")))
"""
if source.count(old_export) != 1:
    raise SystemExit(f"Expected exactly one GL4ES Apple EXPORT definition in {path}")
source = source.replace(old_export, new_export, 1)

old_aliases = """  #define AliasExport(RET,NAME,X,DEF)       RET NAME##X DEF
  #define AliasExport_A(RET,NAME,X,DEF,INM) AliasExport(RET,NAME,X,DEF)
  #define AliasExport_D(RET,NAME,X,DEF)     AliasExport(RET,NAME,X,DEF)
  #define AliasExport_D_1(RET,NAME,X,DEF)   AliasExport(RET,NAME,X,DEF)
  #define AliasExport_M(RET,NAME,X,DEF,SUF) AliasExport(RET,NAME,X,DEF)
  #define AliasExport_V(RET,NAME)           AliasExport(RET,NAME,,(void))
  #define NonAliasExportDecl(RET,NAME,DEF)  RET NAME DEF
"""
new_aliases = r"""  #define _AliasExport_(RET,ENM,DEF,INM,SUF) \
      EXPORT RET APIENTRY_GL4ES ENM DEF; \
      __asm__(".globl _" #ENM "\n" \
              "_" #ENM ":\n" \
              "b _gl4es_" #INM "\n")
  #define AliasExport(RET,NAME,X,DEF) \
      _AliasExport_(RET,NAME##X,DEF,NAME,0)
  #define AliasExport_A(RET,NAME,X,DEF,INM) \
      _AliasExport_(RET,NAME##X,DEF,INM,0)
  #define AliasExport_D(RET,NAME,X,DEF) \
      _AliasExport_(RET,NAME##X,DEF,NAME,0)
  #define AliasExport_D_1(RET,NAME,X,DEF) \
      _AliasExport_(RET,NAME##X,DEF,NAME,0)
  #define AliasExport_M(RET,NAME,X,DEF,SUF) \
      _AliasExport_(RET,NAME##X,DEF,NAME,0)
  #define AliasExport_V(RET,NAME) \
      _AliasExport_(RET,NAME,(void),NAME,"0")
  #define NonAliasExportDecl(RET,NAME,DEF)  EXPORT RET NAME DEF
"""
if source.count(old_aliases) != 1:
    raise SystemExit(f"Expected exactly one GL4ES Apple AliasExport fallback block in {path}")
source = source.replace(old_aliases, new_aliases, 1)

for required in (
    "/* ZLAUNCHER_IOS_DEFAULT_VISIBILITY */",
    '#define EXPORT __attribute__((visibility("default")))',
    "#define _AliasExport_(RET,ENM,DEF,INM,SUF)",
    r'"b _gl4es_" #INM "\n")',
    "_AliasExport_(RET,NAME##X,DEF,NAME,0)",
    "_AliasExport_(RET,NAME##X,DEF,INM,0)",
    "EXPORT RET APIENTRY_GL4ES ENM DEF;",
    'new_aliases = r"""',
    "#define NonAliasExportDecl(RET,NAME,DEF)  EXPORT RET NAME DEF",
):
    if required not in source:
        raise SystemExit(f"GL4ES iOS Mach-O symbol trampoline patch incomplete: {required}")
path.write_text(source, encoding="utf-8")
print("Applied iOS Mach-O branch trampolines for GL4ES API aliases")
PY

# GL4ES is compiled with hidden visibility. These lifecycle functions are looked up
# by dlsym() from the launcher bridge, so explicitly export them on Darwin.
python3 - "$SOURCE_DIR/src/gl/init.c" <<'PY'
from pathlib import Path
import sys

path = Path(sys.argv[1])
source = path.read_text(encoding="utf-8")
replacements = {
    "void initialize_gl4es() {":
        "__attribute__((visibility(\"default\"))) void initialize_gl4es() {",
    "void close_gl4es() {":
        "__attribute__((visibility(\"default\"))) void close_gl4es() {",
}
for old, new in replacements.items():
    count = source.count(old)
    if count != 1:
        raise SystemExit(f"Expected exactly one GL4ES lifecycle definition in {path}, found {count}: {old}")
    source = source.replace(old, new)

for symbol in ("initialize_gl4es", "close_gl4es"):
    needle = f'__attribute__((visibility("default"))) void {symbol}() {{'
    if needle not in source:
        raise SystemExit(f"GL4ES lifecycle export annotation missing: {symbol}")
path.write_text(source, encoding="utf-8")
print("Marked GL4ES lifecycle functions as exported for dlsym")
PY

cmake -S "$SOURCE_DIR" -B "$BUILD_DIR" \
    -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_SYSTEM_NAME=iOS \
    -DCMAKE_SYSTEM_PROCESSOR=arm64 \
    -DCMAKE_OSX_SYSROOT="$SDK_PATH" \
    -DCMAKE_OSX_ARCHITECTURES=arm64 \
    -DCMAKE_OSX_DEPLOYMENT_TARGET=14.0 \
    -DCMAKE_TRY_COMPILE_TARGET_TYPE=STATIC_LIBRARY \
    -DCMAKE_LIBRARY_OUTPUT_DIRECTORY="$LIBRARY_DIR" \
    "-DCMAKE_C_FLAGS=-arch arm64 -DNO_INIT_CONSTRUCTOR -DGL4ES_COMPILE_FOR_USE_IN_SHARED_LIB" \
    -DSTATICLIB=OFF \
    -DGL4ES_AS_LIB=ON \
    -DNOX11=ON \
    -DNOEGL=ON \
    -DGBM=OFF \
    -DDEFAULT_ES=2 \
    "-DDEFAULT_GLES=@executable_path/Frameworks/libGLESv2.framework/libGLESv2" \
    "-DCMAKE_SHARED_LINKER_FLAGS=-framework OpenGLES"

cmake --build "$BUILD_DIR" --config Release --target GL --parallel "$JOBS"
LIBRARY="$LIBRARY_DIR/libGL.dylib"

echo "[GL4ES verify] Architecture: arm64"
lipo "$LIBRARY" -verify_arch arm64

echo "[GL4ES verify] Platform load-command metadata"
vtool -show-build "$LIBRARY" > "$OUTPUT_DIR/build-info.txt"
cat "$OUTPUT_DIR/build-info.txt"
if ! grep -qi "platform IOS" "$OUTPUT_DIR/build-info.txt"; then
    echo "[GL4ES verify] Expected iOS platform metadata; refusing to package a non-iOS binary." >&2
    exit 1
fi

echo "[GL4ES verify] Exported OpenGL and lifecycle symbols"
nm -gU "$LIBRARY" > "$OUTPUT_DIR/exported-symbols.txt"
for symbol in _glGetString _initialize_gl4es _close_gl4es; do
    if ! grep -Eq " $symbol$" "$OUTPUT_DIR/exported-symbols.txt"; then
        echo "[GL4ES verify] Required exported symbol is missing: $symbol" >&2
        grep -E "glGetString|initialize_gl4es|close_gl4es" "$OUTPUT_DIR/exported-symbols.txt" || true
        exit 1
    fi
done

echo "[GL4ES verify] Install name and framework dependencies"
install_name_tool -id "@rpath/libgl4es_117.dylib" "$LIBRARY"
cp "$LIBRARY" "$OUTPUT_DIR/libgl4es_117.dylib"
otool -L "$OUTPUT_DIR/libgl4es_117.dylib" > "$OUTPUT_DIR/dependencies.txt"
cat "$OUTPUT_DIR/dependencies.txt"
if ! grep -q "OpenGLES.framework/OpenGLES" "$OUTPUT_DIR/dependencies.txt"; then
    echo "[GL4ES verify] The iOS OpenGLES framework dependency is missing." >&2
    exit 1
fi
echo "Built GL4ES $GL4ES_VERSION for iOS arm64: $OUTPUT_DIR/libgl4es_117.dylib"
