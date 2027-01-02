#!/usr/bin/env bash
set -euo pipefail

ROOT="$1"
OUTPUT="$2"
BOOTJDK="$3"
JOBS="$4"
if [[ -z "$JOBS" ]]; then JOBS=2; fi

LWJGL_VERSION="3.4.3"
SDL_VERSION="3.4.16"
SDL_URL="https://github.com/FlameLaunchers/FlameLauncher-SDL3/releases/download/sdl3-v3.4.16-3/libSDL3-ios-arm64.dylib"
SDL_SHA256="0d854eb04f3e9e027c93c7ddc4d8c3f3424c1d6408a05d4aaaf33d41f86e5a82"
LWJGL_URL="https://github.com/FlameLaunchers/FlameLauncher-SDL3/releases/download/lwjgl-v3.4.3-1/lwjgl-ios-arm64.zip"
LWJGL_SHA256="817f4abbcf3385720b7de07eab25377ac9af832ec8266ec02e73843359660224"
SHADERC_TAG="v2026.4"
SHADERC_COMMIT="b64fd42c4a2a9d501c47aca5d3571f7673a5e9cc"
SPIRV_CROSS_COMMIT="41c2648c7d1d45b9c97922af2f6ad75e26802c29"
MOLTENVK_VERSION="1.4.2"
MOLTENVK_URL="https://github.com/KhronosGroup/MoltenVK/releases/download/v1.4.2/MoltenVK-ios.tar"
MOLTENVK_SHA256="b5d947b1660e6e9fed40b9cd2387e160aaab9e80b775c0cef7e14059405178c1"
MAVEN_BASE="https://repo.maven.apache.org/maven2/org/lwjgl"

for tool in curl shasum unzip lipo otool make python3 tar git cmake ninja nm install_name_tool xcrun; do
    command -v "$tool" >/dev/null 2>&1 || { echo "Missing required build tool: $tool" >&2; exit 1; }
done
test -x "$BOOTJDK/javac" || { echo "Missing javac: $BOOTJDK/javac" >&2; exit 1; }
test -x "$BOOTJDK/jar" || { echo "Missing jar tool: $BOOTJDK/jar" >&2; exit 1; }
test "$(uname -s)" = "Darwin" || { echo "LWJGL 3.4.3 iOS packaging requires macOS." >&2; exit 1; }

mkdir -p "$OUTPUT"
TMP_ROOT="$(printenv TMPDIR || echo /tmp)"
TMP="$(mktemp -d "$TMP_ROOT/zlauncher-lwjgl34.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT
mkdir -p "$OUTPUT/Frameworks343" "$OUTPUT/Frameworks" "$OUTPUT/libs343"

download_sha256() {
    local url="$1" expected="$2" destination="$3"
    curl --proto '=https' --tlsv1.2 -fL --retry 3 --retry-delay 2 "$url" -o "$destination"
    printf '%s  %s\n' "$expected" "$destination" | shasum -a 256 -c -
}

echo "[LWJGL34] Downloading SDL $SDL_VERSION iOS arm64"
download_sha256 "$SDL_URL" "$SDL_SHA256" "$TMP/libSDL3.dylib"
cp "$TMP/libSDL3.dylib" "$OUTPUT/Frameworks343/libSDL3.dylib"

# Minecraft 26.3+ uses Vulkan through SDL3. Bundle the official dynamic iOS
# MoltenVK framework (not the macOS build and not an Android Vulkan driver).
echo "[LWJGL34] Downloading MoltenVK $MOLTENVK_VERSION iOS framework"
download_sha256 "$MOLTENVK_URL" "$MOLTENVK_SHA256" "$TMP/MoltenVK-ios.tar"
tar -xf "$TMP/MoltenVK-ios.tar" -C "$TMP"
MOLTENVK_FRAMEWORK="$TMP/MoltenVK/MoltenVK/dynamic/MoltenVK.xcframework/ios-arm64/MoltenVK.framework"
test -s "$MOLTENVK_FRAMEWORK/MoltenVK" || {
    echo "MoltenVK $MOLTENVK_VERSION iOS arm64 dynamic framework is missing from the release archive." >&2
    exit 1
}
cp -R "$MOLTENVK_FRAMEWORK" "$OUTPUT/Frameworks/MoltenVK.framework"
lipo "$OUTPUT/Frameworks/MoltenVK.framework/MoltenVK" -verify_arch arm64 >/dev/null
otool -L "$OUTPUT/Frameworks/MoltenVK.framework/MoltenVK" > "$TMP/moltenvk-linkage.txt"

echo "[LWJGL34] Downloading LWJGL $LWJGL_VERSION iOS arm64 natives"
download_sha256 "$LWJGL_URL" "$LWJGL_SHA256" "$TMP/lwjgl-ios-arm64.zip"
mkdir -p "$TMP/native-unpacked"
unzip -q "$TMP/lwjgl-ios-arm64.zip" -d "$TMP/native-unpacked"
find "$TMP/native-unpacked" -type f -name '*.dylib' -exec cp {} "$OUTPUT/Frameworks343/" \;

for dylib in libSDL3.dylib liblwjgl.dylib liblwjgl_opengl.dylib liblwjgl_stb.dylib liblwjgl_tinyfd.dylib; do
    test -s "$OUTPUT/Frameworks343/$dylib" || {
        echo "Required SDL/LWJGL native is missing: $dylib" >&2
        exit 1
    }
done

for dylib in "$OUTPUT"/Frameworks343/*.dylib; do
    lipo "$dylib" -verify_arch arm64 >/dev/null
done

echo "[LWJGL34] Preparing isolated JavaApp build"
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
    curl --proto '=https' --tlsv1.2 -fL --retry 3 --retry-delay 2 "$base.sha1" -o "$sha_file"
    local expected
    expected="$(tr -d '[:space:]' < "$sha_file")"
    [[ "$expected" =~ ^[0-9a-fA-F]{40}$ ]] || {
        echo "Invalid Maven SHA-1 sidecar for $module" >&2
        exit 1
    }
    curl --proto '=https' --tlsv1.2 -fL --retry 3 --retry-delay 2 "$base" -o "$target"
    printf '%s  %s\n' "$expected" "$target" | shasum -a 1 -c -
}

for module in \
    lwjgl \
    lwjgl-glfw \
    lwjgl-opengl \
    lwjgl-openal \
    lwjgl-stb \
    lwjgl-tinyfd \
    lwjgl-vma \
    lwjgl-freetype \
    lwjgl-nanovg \
    lwjgl-vulkan \
    lwjgl-shaderc \
    lwjgl-spvc \
    lwjgl-jemalloc \
    lwjgl-sdl; do
    download_maven_module "$module"
done

GLFW_SOURCE="src/lwjgl/org/lwjgl/glfw/GLFW.java"
test -s "$GLFW_SOURCE" || { echo "Missing custom GLFW bridge source: $GLFW_SOURCE" >&2; exit 1; }
python3 - "$GLFW_SOURCE" <<'PY'
from pathlib import Path
import sys

path = Path(sys.argv[1])
source = path.read_text(encoding="utf-8")

def replace_once(old: str, new: str, label: str) -> None:
    global source
    if new in source:
        return
    if old not in source:
        raise SystemExit(f"Refusing LWJGL 3.4.3 patch: anchor not found: {label}")
    source = source.replace(old, new, 1)

replace_once(
    "invokeI(!isCalledFromLWJGLX, __functionAddress)",
    "invokeI(!isCalledFromLWJGLX ? 1 : 0, __functionAddress)",
    "JNI.invokeI boolean-to-int signature"
)

platform_block = """    public static int glfwGetPlatform() {
        return GLFW_PLATFORM_X11;
    }"""
platform_addition = platform_block + """

    /** Report only the platform implemented by this iOS GLFW compatibility bridge. */
    public static boolean glfwPlatformSupported(int platform) {
        return platform == glfwGetPlatform();
    }"""
replace_once(platform_block, platform_addition, "glfwPlatformSupported")

monitor_anchor = """    @Nullable
    @NativeType("GLFWmonitor **")
    public static PointerBuffer glfwGetMonitors() {"""
if monitor_anchor not in source:
    raise SystemExit("Refusing LWJGL 3.4.3 patch: glfwGetMonitors anchor not found")
monitor_addition = """    /** iOS exposes one display through this compatibility bridge. */
    public static String glfwGetMonitorName(@NativeType("GLFWmonitor *") long monitor) {
        return "iOS Display";
    }

    @Nullable
    @NativeType("GLFWmonitor **")
    public static PointerBuffer glfwGetMonitors() {"""
replace_once(monitor_anchor, monitor_addition, "glfwGetMonitorName")

replace_once(
    "        return internalGetWindow(window).inputModes.get(mode);",
    """        Integer value = internalGetWindow(window).inputModes.get(mode);
        if (value != null) return value;
        return mode == GLFW_CURSOR ? GLFW_CURSOR_NORMAL : GLFW_FALSE;""",
    "null-safe glfwGetInputMode"
)

ime_anchor = monitor_addition
ime_addition = """    /** LWJGL 3.4.3 IME ABI. iOS text composition is handled by the launcher overlay. */
    public static GLFWPreeditCallback glfwSetPreeditCallback(long window, GLFWPreeditCallbackI cbfun) {
        return null;
    }

    public static GLFWIMEStatusCallback glfwSetIMEStatusCallback(long window, GLFWIMEStatusCallbackI cbfun) {
        return null;
    }

    public static void glfwSetPreeditCursorRectangle(long window, int x, int y, int w, int h) {
    }

""" + monitor_addition
replace_once(ime_anchor, ime_addition, "LWJGL 3.4.3 IME callbacks")

path.write_text(source, encoding="utf-8")
print("Applied version-checked GLFW compatibility patch.")
PY

echo "[LWJGL34] Compiling the isolated Java LWJGL jar"
make -C "$TMP/work/JavaApp" -j"$JOBS" BOOTJDK="$BOOTJDK"
test -s "$TMP/work/JavaApp/build/lwjgl.jar" || {
    echo "The isolated LWJGL 3.4.3 jar was not produced." >&2
    exit 1
}
"$BOOTJDK/jar" tf "$TMP/work/JavaApp/build/lwjgl.jar" | grep -q '^org/lwjgl/sdl/SDL.class$'
"$BOOTJDK/jar" tf "$TMP/work/JavaApp/build/lwjgl.jar" | grep -q '^org/lwjgl/glfw/GLFW.class$'
cp "$TMP/work/JavaApp/build/lwjgl.jar" "$OUTPUT/libs343/lwjgl.jar"

cat > "$OUTPUT/libs343/manifest.json" <<EOF
{
  "formatVersion": 1,
  "lwjglVersion": "$LWJGL_VERSION",
  "glfwBridge": "zlauncher-ios",
  "sdlVersion": "$SDL_VERSION",
  "moltenVKVersion": "$MOLTENVK_VERSION",
  "sdlLibrary": "Frameworks343/libSDL3.dylib",
  "vulkanLibrary": "Frameworks/MoltenVK.framework/MoltenVK",
  "javaLibrary": "libs343/lwjgl.jar",
  "nativeLibraries": [
    "libSDL3.dylib",
    "liblwjgl.dylib",
    "liblwjgl_opengl.dylib",
    "liblwjgl_stb.dylib",
    "liblwjgl_tinyfd.dylib",
    "libshaderc.dylib",
    "libspirv-cross.dylib"
  ],
  "nativeSha256": {
    "libSDL3-ios-arm64.dylib": "$SDL_SHA256",
    "lwjgl-ios-arm64.zip": "$LWJGL_SHA256",
    "MoltenVK-ios.tar": "$MOLTENVK_SHA256"
  }
}
EOF

echo "[LWJGL34] Verifying staged runtime"
test -s "$OUTPUT/libs343/lwjgl.jar"
for dylib in "$OUTPUT"/Frameworks343/*.dylib; do
    lipo "$dylib" -verify_arch arm64 >/dev/null
done
# Minecraft 26.3 loads Shaderc at runtime. Java bindings alone are insufficient.
echo "[LWJGL34] Building pinned Shaderc $SHADERC_TAG (iOS arm64)"
git clone --depth 1 --branch "$SHADERC_TAG" https://github.com/google/shaderc.git "$TMP/shaderc-src"
test "$(git -C "$TMP/shaderc-src" rev-parse HEAD)" = "$SHADERC_COMMIT" || { echo "Shaderc tag resolved to an unexpected commit." >&2; exit 1; }
python3 "$TMP/shaderc-src/utils/git-sync-deps"
cmake -S "$TMP/shaderc-src" -B "$TMP/shaderc-build" -G Ninja \
    -DCMAKE_SYSTEM_NAME=iOS \
    -DCMAKE_OSX_SYSROOT="$(xcrun --sdk iphoneos --show-sdk-path)" \
    -DCMAKE_OSX_ARCHITECTURES=arm64 \
    -DCMAKE_OSX_DEPLOYMENT_TARGET=15.0 \
    -DCMAKE_BUILD_TYPE=Release \
    -DSHADERC_SKIP_TESTS=ON \
    -DSHADERC_SKIP_EXAMPLES=ON \
    -DSHADERC_SKIP_COPYRIGHT_CHECK=ON \
    -DSHADERC_ENABLE_WERROR_COMPILE=OFF \
    -DBUILD_SHARED_LIBS=OFF \
    -DSPIRV_SKIP_EXECUTABLES=ON \
    -DSPIRV_SKIP_TESTS=ON \
    -DENABLE_GLSLANG_BINARIES=OFF
cmake --build "$TMP/shaderc-build" --target shaderc_shared -j "$JOBS"
SHADERC_LIBRARY="$(find "$TMP/shaderc-build" -name 'libshaderc_shared*.dylib' -print -quit)"
test -n "$SHADERC_LIBRARY" || { echo "Shaderc iOS shared library was not produced." >&2; exit 1; }
lipo "$SHADERC_LIBRARY" -verify_arch arm64 >/dev/null
SHADERC_SYMBOLS="$(nm -gU "$SHADERC_LIBRARY")"
for symbol in _shaderc_compile_options_initialize _shaderc_compile_options_set_max_id_bound _shaderc_compile_into_spv _shaderc_compiler_initialize _shaderc_result_get_bytes; do
    case "$SHADERC_SYMBOLS" in *" T $symbol"*) ;; *) echo "Required Shaderc symbol is missing: $symbol" >&2; exit 1 ;; esac
done
install_name_tool -id "@rpath/libshaderc.dylib" "$SHADERC_LIBRARY"
cp "$SHADERC_LIBRARY" "$OUTPUT/Frameworks343/libshaderc.dylib"

# LWJGL SPVC loads Khronos SPIRV-Cross through the C shared library.
echo "[LWJGL34] Building pinned SPIRV-Cross commit $SPIRV_CROSS_COMMIT (iOS arm64)"
git init -q "$TMP/spirv-cross-src"
git -C "$TMP/spirv-cross-src" remote add origin https://github.com/KhronosGroup/SPIRV-Cross.git
git -C "$TMP/spirv-cross-src" fetch --depth 1 origin "$SPIRV_CROSS_COMMIT"
git -C "$TMP/spirv-cross-src" checkout --detach FETCH_HEAD
test "$(git -C "$TMP/spirv-cross-src" rev-parse HEAD)" = "$SPIRV_CROSS_COMMIT" || { echo "SPIRV-Cross resolved to an unexpected commit." >&2; exit 1; }
cmake -S "$TMP/spirv-cross-src" -B "$TMP/spirv-cross-build" -G Ninja \
    -DCMAKE_SYSTEM_NAME=iOS \
    -DCMAKE_OSX_SYSROOT="$(xcrun --sdk iphoneos --show-sdk-path)" \
    -DCMAKE_OSX_ARCHITECTURES=arm64 \
    -DCMAKE_OSX_DEPLOYMENT_TARGET=15.0 \
    -DCMAKE_BUILD_TYPE=Release \
    -DSPIRV_CROSS_SHARED=ON \
    -DSPIRV_CROSS_STATIC=OFF \
    -DSPIRV_CROSS_CLI=OFF \
    -DSPIRV_CROSS_ENABLE_TESTS=OFF \
    -DBUILD_SHARED_LIBS=OFF
cmake --build "$TMP/spirv-cross-build" --target spirv-cross-c-shared -j "$JOBS"
SPIRV_CROSS_LIBRARY="$(find "$TMP/spirv-cross-build" -name 'libspirv-cross-c-shared*.dylib' -print -quit)"
test -n "$SPIRV_CROSS_LIBRARY" || { echo "SPIRV-Cross iOS C shared library was not produced." >&2; exit 1; }
lipo "$SPIRV_CROSS_LIBRARY" -verify_arch arm64 >/dev/null
SPIRV_SYMBOLS="$(nm -gU "$SPIRV_CROSS_LIBRARY")"
for symbol in _spvc_context_create _spvc_context_destroy; do
    case "$SPIRV_SYMBOLS" in *" T $symbol"*) ;; *) echo "Required SPIRV-Cross symbol is missing: $symbol" >&2; exit 1 ;; esac
done
install_name_tool -id "@rpath/libspirv-cross.dylib" "$SPIRV_CROSS_LIBRARY"
cp "$SPIRV_CROSS_LIBRARY" "$OUTPUT/Frameworks343/libspirv-cross.dylib"

echo "[LWJGL34] Final runtime verification"
for dylib in \
    "$OUTPUT/Frameworks343/libSDL3.dylib" \
    "$OUTPUT/Frameworks343/liblwjgl.dylib" \
    "$OUTPUT/Frameworks343/liblwjgl_opengl.dylib" \
    "$OUTPUT/Frameworks343/liblwjgl_stb.dylib" \
    "$OUTPUT/Frameworks343/liblwjgl_tinyfd.dylib" \
    "$OUTPUT/Frameworks343/libshaderc.dylib" \
    "$OUTPUT/Frameworks343/libspirv-cross.dylib"; do
    test -s "$dylib" || { echo "Missing native runtime library: $dylib" >&2; exit 1; }
    lipo "$dylib" -verify_arch arm64 >/dev/null
    otool -L "$dylib" > "$TMP/$(basename "$dylib").dependencies.txt"
done

test -s "$OUTPUT/Frameworks/MoltenVK.framework/MoltenVK" || {
    echo "Missing MoltenVK dynamic framework executable." >&2
    exit 1
}
lipo "$OUTPUT/Frameworks/MoltenVK.framework/MoltenVK" -verify_arch arm64 >/dev/null
test -s "$OUTPUT/libs343/lwjgl.jar"
test -s "$OUTPUT/libs343/manifest.json"
python3 - "$OUTPUT/libs343/manifest.json" "$OUTPUT" <<'PY'
import json
import pathlib
import sys

manifest_path = pathlib.Path(sys.argv[1])
output_root = pathlib.Path(sys.argv[2])
manifest = json.loads(manifest_path.read_text(encoding="utf-8"))
for relative in manifest["nativeLibraries"]:
    if not (output_root / "Frameworks343" / relative).is_file():
        raise SystemExit(f"Manifest native library is missing: {relative}")
for key in ("lwjglVersion", "glfwBridge", "sdlVersion", "moltenVKVersion"):
    if not manifest.get(key):
        raise SystemExit(f"Manifest metadata is missing: {key}")
if manifest["vulkanLibrary"] != "Frameworks/MoltenVK.framework/MoltenVK":
    raise SystemExit("Manifest has an unexpected MoltenVK framework path.")
if not (output_root / manifest["vulkanLibrary"]).is_file():
    raise SystemExit("Manifest MoltenVK library path does not exist.")
print("Runtime manifest and all native-library paths verified.")
PY

echo "[LWJGL34] Staged SDL $SDL_VERSION + LWJGL $LWJGL_VERSION arm64 runtime."
