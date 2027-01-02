#!/usr/bin/env python3
"""Apply the Z Launcher iOS settings bridge to the pinned MobileGlues 2.0.1 source.

MobileGlues v2.0.1.1 has the same renderer as v2.0.1; the hotfix only updates
its companion plugin UI. Apple builds use compile-time defaults and skip the
Android config reader. This guarded patch reads MG_DIR_PATH/config.json and
supplies iOS-safe defaults only when a setting is absent.
"""
from pathlib import Path
import sys

APPLE_MARKER = "// ZLAUNCHER_IOS_CONFIG_V2_0_1"
MULTIDRAW_MARKER = "// ZLAUNCHER_IOS_DRIVER_PREFERRED_MULTIDRAW_DEFAULT"
LEGACY_MULTIDRAW_MARKER = "// ZLAUNCHER_IOS_ES30_SAFE_MULTIDRAW_DEFAULT"

OLD_APPLE_BLOCK = """#if defined(__APPLE__)
    global_settings.angle = AngleMode::Disabled;
    global_settings.angle_config = AngleConfig::DisableIfPossible;
    global_settings.angle_supported = false;
    global_settings.ignore_error = IgnoreErrorLevel::Partial;
    global_settings.ext_compute_shader = false;
    global_settings.max_glsl_cache_size = 30 * 1024 * 1024;
    global_settings.angle_depth_clear_fix_mode = AngleDepthClearFixMode::Disabled;
    global_settings.ext_direct_state_access = true;
    global_settings.custom_gl_version = {0, 0, 0}; // will go default
    global_settings.fsr1_setting = FSR1_Quality_Preset::Disabled;
    global_settings.hide_mg_env_level = HideMGEnvLevel::Disabled;

#else
"""

NEW_APPLE_BLOCK = """#if defined(__APPLE__)
    // ZLAUNCHER_IOS_CONFIG_V2_0_1
    // MG_DIR_PATH/config.json is loaded by init_config() before proc_init().
    // MobileGlues' internal ANGLE loader is excluded on Apple in gles/loader.cpp;
    // the separate Z Launcher ANGLE renderer remains available in the picker.
    const int success = initialized;
    global_settings.angle = AngleMode::Disabled;
    global_settings.angle_config = AngleConfig::DisableIfPossible;
    global_settings.angle_supported = false;
    global_settings.buffer_coherent_as_flush = true;

    int noErrorConfig = success ? config_get_int("enableNoError") : 0;
    if (noErrorConfig < 0 || noErrorConfig > 3) noErrorConfig = 0;
    if (noErrorConfig == 2) {
        global_settings.ignore_error = IgnoreErrorLevel::Partial;
    } else if (noErrorConfig == 3) {
        global_settings.ignore_error = IgnoreErrorLevel::Full;
    } else {
        global_settings.ignore_error = IgnoreErrorLevel::None;
    }

    global_settings.ext_compute_shader = success && config_get_int("enableExtComputeShader") > 0;
    global_settings.ext_timer_query = success && config_get_int("enableExtTimerQuery") > 0;

    const int directStateAccess = success ? config_get_int("enableExtDirectStateAccess") : -1;
    // Explicit user choice wins; only missing values receive the safer iOS default.
    global_settings.ext_direct_state_access = directStateAccess < 0 ? false : directStateAccess > 0;

    int cacheSizeMiB = success ? config_get_int("maxGlslCacheSize") : -1;
    if (cacheSizeMiB < 0) cacheSizeMiB = 30;
    if (cacheSizeMiB > 8192) cacheSizeMiB = 8192;
    global_settings.max_glsl_cache_size = static_cast<size_t>(cacheSizeMiB) * 1024u * 1024u;

    // Internal ANGLE is unavailable in this Apple build; use the separate
    // Z Launcher ANGLE renderer when a profile specifically needs that backend.
    global_settings.angle_depth_clear_fix_mode = AngleDepthClearFixMode::Disabled;

    // Missing values use OpenGL 3.3 compatibility. Explicit 0 still means
    // "Automatic" and preserves MobileGlues' compiled OpenGL 4.0 default.
    int customGLVersionInt = success ? config_get_int("customGLVersion") : -1;
    if (customGLVersionInt < 0) customGLVersionInt = 33;
    const bool validCustomVersion =
        customGLVersionInt == 0 || customGLVersionInt == 32 || customGLVersionInt == 33 ||
        (customGLVersionInt >= 40 && customGLVersionInt <= 46);
    if (!validCustomVersion) customGLVersionInt = 33;
    if (customGLVersionInt == 0) {
        global_settings.custom_gl_version = Version();
    } else {
        global_settings.custom_gl_version = Version(customGLVersionInt / 10, customGLVersionInt % 10, 0);
    }

    int fsr1Setting = success ? config_get_int("fsr1Setting") : 0;
    if (fsr1Setting < 0 || fsr1Setting >= static_cast<int>(FSR1_Quality_Preset::MaxValue)) {
        fsr1Setting = 0;
    }
    global_settings.fsr1_setting = static_cast<FSR1_Quality_Preset>(fsr1Setting);
    global_settings.hide_mg_env_level = HideMGEnvLevel::Disabled;

#else
"""

OLD_MULTIDRAW_ORDER = """const char* const k_md_default_global_order[] = {
    "native", "multiindirect", "multibasevertex", "multiarrays", "indirect", "basevertex", "unroll", "compute",
};"""

LEGACY_MULTIDRAW_ORDER = """const char* const k_md_default_global_order[] = {
    // ZLAUNCHER_IOS_ES30_SAFE_MULTIDRAW_DEFAULT
    // Put the always-available unrolled implementation first for list-based APIs.
    // Upstream capability filtering still permits a faster backend if configured.
    "unroll", "native", "multiarrays", "multiindirect", "multibasevertex", "indirect", "basevertex", "compute",
};"""

NEW_MULTIDRAW_ORDER = """const char* const k_md_default_global_order[] = {
    // ZLAUNCHER_IOS_DRIVER_PREFERRED_MULTIDRAW_DEFAULT
    // Prefer a supported batched driver path; keep the universally available unroll path as the fallback.
    "native", "multiindirect", "multibasevertex", "multiarrays", "indirect", "basevertex", "unroll", "compute",
};"""


def patch_source(source: str) -> str:
    if APPLE_MARKER not in source:
        if OLD_APPLE_BLOCK not in source:
            raise ValueError(
                "MobileGlues settings.cpp does not match the expected 2.0.1 Apple defaults. "
                "Refusing to patch an unknown source revision."
            )
        source = source.replace(OLD_APPLE_BLOCK, NEW_APPLE_BLOCK, 1)
    else:
        required = (
            "directStateAccess < 0 ? false : directStateAccess > 0",
            'success ? config_get_int("customGLVersion") : -1',
            "if (customGLVersionInt < 0) customGLVersionInt = 33;",
        )
        if any(token not in source for token in required):
            raise ValueError("Existing Z Launcher MobileGlues Apple patch is incomplete or has unexpected defaults.")

    if MULTIDRAW_MARKER not in source:
        if LEGACY_MULTIDRAW_MARKER in source:
            if LEGACY_MULTIDRAW_ORDER not in source:
                raise ValueError("Existing legacy Z Launcher MobileGlues MultiDraw patch is incomplete.")
            source = source.replace(LEGACY_MULTIDRAW_ORDER, NEW_MULTIDRAW_ORDER, 1)
        elif OLD_MULTIDRAW_ORDER in source:
            source = source.replace(OLD_MULTIDRAW_ORDER, NEW_MULTIDRAW_ORDER, 1)
        else:
            raise ValueError(
                "MobileGlues MultiDraw default order does not match the pinned 2.0.1 source. "
                "Refusing to patch an unknown source revision."
            )
    elif (
        '"native", "multiindirect", "multibasevertex", "multiarrays"' not in source
        or '"basevertex", "unroll", "compute"' not in source
    ):
        raise ValueError("Existing Z Launcher MobileGlues MultiDraw patch is incomplete.")

    return source


def main() -> int:
    if len(sys.argv) != 2:
        raise SystemExit("usage: patch_mobileglues_ios_config.py <settings.cpp>")

    target = Path(sys.argv[1])
    if not target.is_file():
        raise SystemExit(f"MobileGlues settings source not found: {target}")

    source = target.read_text(encoding="utf-8")
    try:
        patched = patch_source(source)
    except ValueError as error:
        raise SystemExit(str(error)) from error

    if patched == source:
        print("MobileGlues 2.0.1 iOS safe config and driver-preferred MultiDraw order already applied.")
        return 0

    target.write_text(patched, encoding="utf-8")
    print("Applied Z Launcher iOS config bridge and capability-gated, driver-preferred MultiDraw defaults.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
