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
MOLTENVK_VERSION="1.4.2"
MOLTENVK_URL="https://github.com/KhronosGroup/MoltenVK/releases/download/v1.4.2/MoltenVK-ios.tar"
MOLTENVK_SHA256="b5d947b1660e6e9fed40b9cd2387e160aaab9e80b775c0cef7e14059405178c1"
MAVEN_BASE="https://repo.maven.apache.org/maven2/org/lwjgl"

for tool in curl shasum unzip lipo otool make python3 tar; do
    command -v "$tool" >/dev/null 2>&1 || { echo "Missing required build tool: $tool" >&2; exit 1; }
done
test -x "$BOOTJDK/javac" || { echo "Missing javac: $BOOTJDK/javac" >&2; exit 1; }
test -x "$BOOTJDK/jar" || { echo "Missing jar tool: $BOOTJDK/jar" >&2; exit 1; }
test "$(uname -s)" = "Darwin" || { echo "LWJGL 3.4.3 iOS packaging requires macOS." >&2; exit 1; }

mkdir -p "$OUTPUT"
TMP_ROOT="$(printenv TMPDIR || echo /tmp)"
TMP="$(mktemp -d "$TMP_ROOT/zlauncher-lwjgl34.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT
mkdir -p "$OUTPUT/Frameworks341" "$OUTPUT/libs341"

download_sha256() {
    local url="$1" expected="$2" destination="$3"
    curl --proto '=https' --tlsv1.2 -fL --retry 3 --retry-delay 2 "$url" -o "$destination"
    printf '%s  %s\n' "$expected" "$destination" | shasum -a 256 -c -
}

echo "[LWJGL34] Downloading SDL $SDL_VERSION iOS arm64"
download_sha256 "$SDL_URL" "$SDL_SHA256" "$TMP/libSDL3.dylib"
cp "$TMP/libSDL3.dylib" "$OUTPUT/Frameworks341/libSDL3.dylib"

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
cp -R "$MOLTENVK_FRAMEWORK" "$OUTPUT/Frameworks341/MoltenVK.framework"
lipo "$OUTPUT/Frameworks341/MoltenVK.framework/MoltenVK" -verify_arch arm64 >/dev/null
otool -L "$OUTPUT/Frameworks341/MoltenVK.framework/MoltenVK" > "$TMP/moltenvk-linkage.txt"

echo "[LWJGL34] Downloading LWJGL $LWJGL_VERSION iOS arm64 natives"
download_sha256 "$LWJGL_URL" "$LWJGL_SHA256" "$TMP/lwjgl-ios-arm64.zip"
mkdir -p "$TMP/native-unpacked"
unzip -q "$TMP/lwjgl-ios-arm64.zip" -d "$TMP/native-unpacked"
find "$TMP/native-unpacked" -type f -name '*.dylib' -exec cp {} "$OUTPUT/Frameworks341/" \;

for dylib in libSDL3.dylib liblwjgl.dylib liblwjgl_opengl.dylib liblwjgl_stb.dylib liblwjgl_tinyfd.dylib; do
    test -s "$OUTPUT/Frameworks341/$dylib" || {
        echo "Required SDL/LWJGL native is missing: $dylib" >&2
        exit 1
    }
done

for dylib in "$OUTPUT"/Frameworks341/*.dylib; do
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
cp "$TMP/work/JavaApp/build/lwjgl.jar" "$OUTPUT/libs341/lwjgl.jar"

cat > "$OUTPUT/manifest.json" <<EOF
{
  "formatVersion": 1,
  "lwjglVersion": "$LWJGL_VERSION",
  "sdlVersion": "$SDL_VERSION",
  "moltenVKVersion": "$MOLTENVK_VERSION",
  "sdlLibrary": "Frameworks341/libSDL3.dylib",
  "vulkanLibrary": "Frameworks341/MoltenVK.framework/MoltenVK",
  "javaLibrary": "libs341/lwjgl.jar",
  "nativeLibraries": [
    "libSDL3.dylib",
    "liblwjgl.dylib",
    "liblwjgl_opengl.dylib",
    "liblwjgl_stb.dylib",
    "liblwjgl_tinyfd.dylib"
  ],
  "nativeSha256": {
    "libSDL3-ios-arm64.dylib": "$SDL_SHA256",
    "lwjgl-ios-arm64.zip": "$LWJGL_SHA256",
    "MoltenVK-ios.tar": "$MOLTENVK_SHA256"
  }
}
EOF

echo "[LWJGL34] Verifying staged runtime"
test -s "$OUTPUT/libs341/lwjgl.jar"
for dylib in "$OUTPUT"/Frameworks341/*.dylib; do
    lipo "$dylib" -verify_arch arm64 >/dev/null
done
echo "[LWJGL34] Staged SDL $SDL_VERSION + LWJGL $LWJGL_VERSION arm64 runtime."
