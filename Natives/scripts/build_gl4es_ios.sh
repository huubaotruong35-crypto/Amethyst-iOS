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
test -s "$LIBRARY"
lipo "$LIBRARY" -verify_arch arm64
vtool -show-build "$LIBRARY" > "$OUTPUT_DIR/build-info.txt"
grep -qi "platform IOS" "$OUTPUT_DIR/build-info.txt"
nm -gU "$LIBRARY" > "$OUTPUT_DIR/exported-symbols.txt"
grep -Eq " _glGetString$" "$OUTPUT_DIR/exported-symbols.txt"
grep -Eq " _initialize_gl4es$" "$OUTPUT_DIR/exported-symbols.txt"
grep -Eq " _close_gl4es$" "$OUTPUT_DIR/exported-symbols.txt"
install_name_tool -id "@rpath/libgl4es_117.dylib" "$LIBRARY"
cp "$LIBRARY" "$OUTPUT_DIR/libgl4es_117.dylib"
otool -L "$OUTPUT_DIR/libgl4es_117.dylib" > "$OUTPUT_DIR/dependencies.txt"
grep -q "OpenGLES.framework/OpenGLES" "$OUTPUT_DIR/dependencies.txt"
cat > "$OUTPUT_DIR/manifest.json" <<EOF
{
  "renderer": "GL4ES",
  "version": "$GL4ES_VERSION",
  "source_commit": "$GL4ES_COMMIT",
  "platform": "iOS",
  "architecture": "arm64",
  "library": "libgl4es_117.dylib"
}
EOF
echo "Built GL4ES $GL4ES_VERSION for iOS arm64: $OUTPUT_DIR/libgl4es_117.dylib"
