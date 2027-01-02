#!/usr/bin/env bash
set -euo pipefail
ROOT="$1"
OUTPUT="$2"
BOOTJDK="$3"
JOBS="$4"
if [[ -z "$JOBS" ]]; then JOBS=2; fi

LWJGL_VERSION="3.4.1"
LIBFFI_VERSION="3.8.3"
LIBFFI_URL="https://github.com/libffi/libffi/releases/download/v3.8.3/libffi-3.8.3.tar.gz"
LIBFFI_SHA256="ec4eced49619165c5a18a66b00a0a501250e74eb1b0e7b6547c8beabf95a98e2"
SPIRV_CROSS_COMMIT="41c2648c7d1d45b9c97922af2f6ad75e26802c29"
MAVEN_BASE="https://repo.maven.apache.org/maven2/org/lwjgl"

for tool in curl shasum tar git lipo otool nm install_name_tool make clang xcrun python3 cmake ninja; do
    command -v "$tool" >/dev/null 2>&1 || { echo "Missing build tool: $tool" >&2; exit 1; }
done
test -x "$BOOTJDK/javac" || { echo "Missing JDK 8 javac: $BOOTJDK/javac" >&2; exit 1; }
test -x "$BOOTJDK/jar" || { echo "Missing JDK 8 jar: $BOOTJDK/jar" >&2; exit 1; }
case "$("$BOOTJDK/javac" -version 2>&1)" in *"1.8."*) ;; *) echo "LWJGL 3.4.1 bridge build requires JDK 8." >&2; exit 1 ;; esac
test "$(uname -s)" = "Darwin" || { echo "LWJGL 3.4.1 iOS native build requires macOS." >&2; exit 1; }

SDK="$(xcrun --sdk iphoneos --show-sdk-path)"
TMP_ROOT="$(printenv TMPDIR || echo /tmp)"
TMP="$(mktemp -d "$TMP_ROOT/zlauncher-lwjgl341.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT
mkdir -p "$OUTPUT/Frameworks341" "$OUTPUT/libs341"

download_sha256() {
    local url="$1" expected="$2" destination="$3"
    curl --proto '=https' --tlsv1.2 -fL --retry 3 --retry-delay 2 "$url" -o "$destination"
    printf '%s  %s\n' "$expected" "$destination" | shasum -a 256 -c -
}

echo "[LWJGL341] Downloading pinned libffi $LIBFFI_VERSION"
download_sha256 "$LIBFFI_URL" "$LIBFFI_SHA256" "$TMP/libffi.tar.gz"
tar -xzf "$TMP/libffi.tar.gz" -C "$TMP"
FFI_SOURCE="$TMP/libffi-$LIBFFI_VERSION"
test -x "$FFI_SOURCE/configure" || { echo "Pinned libffi archive is missing configure." >&2; exit 1; }
mkdir -p "$TMP/libffi-build"
(
    cd "$TMP/libffi-build"
    "$FFI_SOURCE/configure" --host=aarch64-apple-darwin \
        --disable-shared --enable-static --disable-docs \
        CC="clang -target arm64-apple-ios14.0 -isysroot $SDK" \
        CCAS="clang -target arm64-apple-ios14.0 -isysroot $SDK" \
        CFLAGS="-O2 -fPIC"
    make -j"$JOBS"
)
FFI_A="$(find "$TMP/libffi-build" -type f -name libffi.a -print -quit)"
test -s "$FFI_A" || { echo "libffi did not produce libffi.a." >&2; exit 1; }

echo "[LWJGL341] Cloning upstream LWJGL $LWJGL_VERSION"
git clone --depth 1 --branch "$LWJGL_VERSION" https://github.com/LWJGL/lwjgl3.git "$TMP/lwjgl3"
M="$TMP/lwjgl3/modules/lwjgl"
test -d "$M/core/src/main/c" || { echo "Unexpected LWJGL source layout." >&2; exit 1; }

mkdir -p "$TMP/shim/objc"
cat > "$TMP/shim/objc/objc-runtime.h" <<'HDR'
#pragma once
#include <objc/runtime.h>
#include <objc/message.h>
HDR

COMMON="-O2 -fPIC -DNDEBUG -DLWJGL_MACOS -DLWJGL_arm64 -target arm64-apple-ios14.0 -isysroot $SDK -Wno-everything -I$TMP/shim -I$BOOTJDK/../include -I$BOOTJDK/../include/darwin -I$M/core/src/main/c -I$M/core/src/main/c/libffi -I$M/core/src/main/c/libffi/aarch64 -I$M/core/src/main/c/macos -I$M/stb/src/main/c -I$M/tinyfd/src/main/c"

build_library() {
    local name="$1"
    local output="$2"
    shift 2
    local work="$TMP/objects-$name"
    mkdir -p "$work"
    (
        cd "$work"
        for source in "$@"; do clang $COMMON -c "$source"; done
        if [[ "$name" == "core" ]]; then
            clang -dynamiclib -o "$output" ./*.o "$FFI_A" \
                -target arm64-apple-ios14.0 -isysroot "$SDK" \
                -framework CoreFoundation -framework Foundation \
                -install_name "@rpath/$(basename "$output")"
        else
            clang -dynamiclib -o "$output" ./*.o \
                -target arm64-apple-ios14.0 -isysroot "$SDK" \
                -framework CoreFoundation -framework Foundation \
                -install_name "@rpath/$(basename "$output")"
        fi
    )
    lipo "$output" -verify_arch arm64 >/dev/null
    otool -L "$output" > "$TMP/$(basename "$output").dependencies.txt"
    echo "[LWJGL341] Built $(basename "$output")"
}

echo "[LWJGL341] Building iOS arm64 native libraries"
build_library core "$OUTPUT/Frameworks341/liblwjgl.dylib" \
    "$M"/core/src/main/c/*.c "$M"/core/src/generated/c/*.c "$M"/core/src/generated/c/macos/*.c

OPENGL_WORK="$TMP/objects-opengl"
mkdir -p "$OPENGL_WORK"
(
    cd "$OPENGL_WORK"
    while IFS= read -r -d '' source; do
        clang $COMMON -I"$M/opengl/src/main/c" -c "$source"
    done < <(find "$M/opengl/src/generated/c" -type f -name '*.c' ! -name '*WGL*.c' ! -name '*GLX*.c' -print0)
    clang -dynamiclib -o "$OUTPUT/Frameworks341/liblwjgl_opengl.dylib" ./*.o \
        -target arm64-apple-ios14.0 -isysroot "$SDK" \
        -framework CoreFoundation -framework Foundation \
        -install_name "@rpath/liblwjgl_opengl.dylib"
)
lipo "$OUTPUT/Frameworks341/liblwjgl_opengl.dylib" -verify_arch arm64 >/dev/null
build_library stb "$OUTPUT/Frameworks341/liblwjgl_stb.dylib" "$M"/stb/src/generated/c/*.c
build_library tinyfd "$OUTPUT/Frameworks341/liblwjgl_tinyfd.dylib" "$M"/tinyfd/src/generated/c/*.c "$M"/tinyfd/src/main/c/*.c

for library in liblwjgl.dylib liblwjgl_opengl.dylib liblwjgl_stb.dylib liblwjgl_tinyfd.dylib; do
    test -s "$OUTPUT/Frameworks341/$library"
    lipo "$OUTPUT/Frameworks341/$library" -verify_arch arm64 >/dev/null
done
nm -gU "$OUTPUT/Frameworks341/liblwjgl.dylib" | grep -q 'ffi_get_closure_size' || {
    echo "LWJGL 3.4.1 core is missing ffi_get_closure_size; callbacks will not initialize." >&2
    exit 1
}

echo "[LWJGL341] Preparing isolated JavaApp with exact Maven 3.4.1 jars"
mkdir -p "$TMP/work"
cp -R "$ROOT/JavaApp" "$TMP/work/JavaApp"
cd "$TMP/work/JavaApp"
rm -rf build
mkdir -p libs/lwjgl
LWX="$ROOT/JavaApp/libs/lwjgl/lwjgl-lwjglx.jar"
test -s "$LWX" || { echo "Missing launcher-specific lwjgl-lwjglx.jar" >&2; exit 1; }
find libs/lwjgl -maxdepth 1 -type f -name 'lwjgl*.jar' ! -name 'lwjgl-lwjglx.jar' -delete
cp "$LWX" libs/lwjgl/lwjgl-lwjglx.jar

download_maven_module() {
    local module="$1"
    local base="$MAVEN_BASE/$module/$LWJGL_VERSION/$module-$LWJGL_VERSION.jar"
    local target="libs/lwjgl/$module.jar"
    local sha_file="$TMP/$module.sha1"
    if ! curl --proto '=https' --tlsv1.2 -fL --retry 2 --retry-delay 1 "$base.sha1" -o "$sha_file"; then
        if [[ "$module" == "lwjgl-sdl" ]]; then
            echo "[LWJGL341] No SDL module for this GLFW-era version; skipping it."
            return 0
        fi
        echo "Missing exact Maven module: $module:$LWJGL_VERSION" >&2
        return 1
    fi
    local expected
    expected="$(tr -d '[:space:]' < "$sha_file")"
    [[ "$expected" =~ ^[0-9a-fA-F]{40}$ ]] || { echo "Invalid Maven SHA-1 for $module." >&2; return 1; }
    curl --proto '=https' --tlsv1.2 -fL --retry 3 --retry-delay 2 "$base" -o "$target"
    printf '%s  %s\n' "$expected" "$target" | shasum -a 1 -c -
}

for module in \
    lwjgl lwjgl-glfw lwjgl-opengl lwjgl-openal lwjgl-stb lwjgl-tinyfd \
    lwjgl-vma lwjgl-freetype lwjgl-nanovg lwjgl-vulkan lwjgl-shaderc \
    lwjgl-spvc lwjgl-jemalloc lwjgl-sdl; do
    download_maven_module "$module"
done

GLFW_SOURCE="src/lwjgl/org/lwjgl/glfw/GLFW.java"
test -s "$GLFW_SOURCE" || { echo "Missing custom iOS GLFW bridge source." >&2; exit 1; }
python3 - "$GLFW_SOURCE" <<'PY'
from pathlib import Path
import sys
path = Path(sys.argv[1])
source = path.read_text(encoding="utf-8")

def replace_once(old, new, label):
    global source
    if new in source:
        return
    if old not in source:
        raise SystemExit(f"Refusing LWJGL 3.4.1 patch: anchor not found: {label}")
    source = source.replace(old, new, 1)

platform = """    public static int glfwGetPlatform() {
        return GLFW_PLATFORM_X11;
    }"""
replace_once(platform, platform + """

    /** Report the platform implemented by this iOS compatibility bridge. */
    public static boolean glfwPlatformSupported(int platform) {
        return platform == glfwGetPlatform();
    }""", "glfwPlatformSupported")

monitor = """    @Nullable
    @NativeType("GLFWmonitor **")
    public static PointerBuffer glfwGetMonitors() {"""
if monitor not in source:
    raise SystemExit("Refusing LWJGL 3.4.1 patch: glfwGetMonitors anchor not found")
monitor_patch = """    /** iOS exposes one display through this compatibility bridge. */
    public static String glfwGetMonitorName(@NativeType("GLFWmonitor *") long monitor) {
        return "iOS Display";
    }

    /** LWJGL 3.4.1 IME registration. Text composition is handled by the launcher overlay. */
    public static GLFWPreeditCallback glfwSetPreeditCallback(long window, GLFWPreeditCallbackI cbfun) {
        return null;
    }

    public static GLFWIMEStatusCallback glfwSetIMEStatusCallback(long window, GLFWIMEStatusCallbackI cbfun) {
        return null;
    }

    public static void glfwSetPreeditCursorRectangle(long window, int x, int y, int w, int h) {
    }

""" + monitor
source = source.replace(monitor, monitor_patch, 1)

old = "        return internalGetWindow(window).inputModes.get(mode);"
new = """        Integer value = internalGetWindow(window).inputModes.get(mode);
        if (value != null) return value;
        return mode == GLFW_CURSOR ? GLFW_CURSOR_NORMAL : GLFW_FALSE;"""
replace_once(old, new, "null-safe glfwGetInputMode")
path.write_text(source, encoding="utf-8")
print("Applied LWJGL 3.4.1 iOS GLFW/IME compatibility methods.")
PY

make -C "$TMP/work/JavaApp" -j"$JOBS" BOOTJDK="$BOOTJDK"
test -s "$TMP/work/JavaApp/build/lwjgl.jar" || { echo "LWJGL 3.4.1 Java jar was not produced." >&2; exit 1; }
"$BOOTJDK/jar" tf "$TMP/work/JavaApp/build/lwjgl.jar" | grep -q '^org/lwjgl/glfw/GLFW.class$'
cp "$TMP/work/JavaApp/build/lwjgl.jar" "$OUTPUT/libs341/lwjgl.jar"

cat > "$OUTPUT/libs341/manifest.json" <<EOF
{
  "formatVersion": 1,
  "lwjglVersion": "$LWJGL_VERSION",
  "glfwBridge": "zlauncher-ios",
  "javaLibrary": "libs341/lwjgl.jar",
  "nativeLibraries": [
    "liblwjgl.dylib",
    "liblwjgl_opengl.dylib",
    "liblwjgl_stb.dylib",
    "liblwjgl_tinyfd.dylib",
    "libspirv-cross.dylib"
  ]
}
EOF
# Build SPIRV-Cross for iOS 14 specifically. Do not copy the 3.4.3 build,
# whose deployment target is iOS 15 and would fail to load on supported iOS 14 devices.
echo "[LWJGL341] Building pinned SPIRV-Cross for iOS 14 (arm64)"
git init -q "$TMP/spirv-cross-src"
git -C "$TMP/spirv-cross-src" remote add origin https://github.com/KhronosGroup/SPIRV-Cross.git
git -C "$TMP/spirv-cross-src" fetch --depth 1 origin "$SPIRV_CROSS_COMMIT"
git -C "$TMP/spirv-cross-src" checkout --detach FETCH_HEAD
test "$(git -C "$TMP/spirv-cross-src" rev-parse HEAD)" = "$SPIRV_CROSS_COMMIT" || {
    echo "SPIRV-Cross resolved to an unexpected commit." >&2
    exit 1
}
cmake -S "$TMP/spirv-cross-src" -B "$TMP/spirv-cross-build" -G Ninja \
    -DCMAKE_SYSTEM_NAME=iOS \
    -DCMAKE_OSX_SYSROOT="$SDK" \
    -DCMAKE_OSX_ARCHITECTURES=arm64 \
    -DCMAKE_OSX_DEPLOYMENT_TARGET=14.0 \
    -DCMAKE_BUILD_TYPE=Release \
    -DSPIRV_CROSS_SHARED=ON \
    -DSPIRV_CROSS_STATIC=OFF \
    -DSPIRV_CROSS_CLI=OFF \
    -DSPIRV_CROSS_ENABLE_TESTS=OFF \
    -DBUILD_SHARED_LIBS=OFF
cmake --build "$TMP/spirv-cross-build" --target spirv-cross-c-shared -j "$JOBS"
SPIRV_CROSS_LIBRARY="$(find "$TMP/spirv-cross-build" -name 'libspirv-cross-c-shared*.dylib' -print -quit)"
test -n "$SPIRV_CROSS_LIBRARY" || { echo "SPIRV-Cross iOS 14 library was not produced." >&2; exit 1; }
lipo "$SPIRV_CROSS_LIBRARY" -verify_arch arm64 >/dev/null
SPIRV_SYMBOLS="$(nm -gU "$SPIRV_CROSS_LIBRARY")"
for symbol in _spvc_context_create _spvc_context_destroy; do
    case "$SPIRV_SYMBOLS" in *" T $symbol"*) ;; *) echo "Required SPIRV-Cross symbol is missing: $symbol" >&2; exit 1 ;; esac
done
install_name_tool -id "@rpath/libspirv-cross.dylib" "$SPIRV_CROSS_LIBRARY"
cp "$SPIRV_CROSS_LIBRARY" "$OUTPUT/Frameworks341/libspirv-cross.dylib"
otool -L "$OUTPUT/Frameworks341/libspirv-cross.dylib" > "$TMP/spirv-cross-ios14.dependencies.txt"

test -s "$OUTPUT/libs341/lwjgl.jar"
test -s "$OUTPUT/libs341/manifest.json"
python3 - "$OUTPUT/libs341/manifest.json" "$OUTPUT/Frameworks341" <<'PY'
import json
import pathlib
import sys
manifest = json.loads(pathlib.Path(sys.argv[1]).read_text(encoding="utf-8"))
root = pathlib.Path(sys.argv[2])
for name in manifest["nativeLibraries"]:
    path = root / name
    if not path.is_file() or path.stat().st_size == 0:
        raise SystemExit(f"Manifest native library is missing or empty: {name}")
if manifest.get("lwjglVersion") != "3.4.1" or manifest.get("glfwBridge") != "zlauncher-ios":
    raise SystemExit("LWJGL 3.4.1 manifest does not identify its matching Java/GLFW bridge.")
print("LWJGL 3.4.1 Java/native manifest verified.")
PY
echo "[LWJGL341] Built exact Java 3.4.1 + native 3.4.1 iOS arm64 GLFW runtime."
