#!/usr/bin/env python3
"""Apply the iOS-only config reader to the pinned MobileGlues submodule.

The upstream Android path already reads MG_DIR_PATH/config.json. Its Apple
branch used hard-coded defaults, so the Z Launcher iOS build needs this small,
version-checked patch before compiling the submodule.
"""
from pathlib import Path
import sys

if len(sys.argv) != 2:
    raise SystemExit("usage: patch_mobileglues_ios_config.py <settings.cpp>")

target = Path(sys.argv[1])
if not target.is_file():
    raise SystemExit(f"MobileGlues settings source not found: {target}")

source = target.read_text(encoding="utf-8")
marker = "// ZLAUNCHER_IOS_CONFIG_V1"
if marker in source:
    print("MobileGlues iOS config reader already applied.")
    raise SystemExit(0)

old = """#if defined(__APPLE__)
    global_settings.angle = AngleMode::Disabled;
    global_settings.ignore_error = IgnoreErrorLevel::Partial;
    global_settings.ext_gl43 = false;
    global_settings.ext_compute_shader = false;
    global_settings.max_glsl_cache_size = 30 * 1024 * 1024;
    global_settings.multidraw_mode = multidraw_mode_t::DrawElements;
    global_settings.angle_depth_clear_fix_mode = AngleDepthClearFixMode::Disabled;
    global_settings.ext_direct_state_access = true;
    global_settings.custom_gl_version = {0, 0, 0}; // will go default
    global_settings.fsr1_setting = FSR1_Quality_Preset::Disabled;

#else
"""

new = """#if defined(__APPLE__)
    // ZLAUNCHER_IOS_CONFIG_V1
    // main.cpp calls check_path()/config_refresh() before proc_init(), using
    // MG_DIR_PATH supplied by the launcher. Read only keys supported by this
    // pinned MobileGlues revision; Android-only GPU/Vulkan probes stay excluded.
    const int success = initialized;

    const int angleConfig = success ? config_get_int("enableANGLE") : 2;
    global_settings.angle = (angleConfig == 3) ? AngleMode::Enabled : AngleMode::Disabled;
    global_settings.buffer_coherent_as_flush = (global_settings.angle == AngleMode::Disabled);

    // Keep upstream's safe default. Error suppression is an explicit opt-in.
    int noErrorConfig = success ? config_get_int("enableNoError") : 0;
    if (noErrorConfig < 0 || noErrorConfig > 3) noErrorConfig = 0;
    if (noErrorConfig == 2) {
        global_settings.ignore_error = IgnoreErrorLevel::Partial;
    } else if (noErrorConfig == 3) {
        global_settings.ignore_error = IgnoreErrorLevel::Full;
    } else {
        global_settings.ignore_error = IgnoreErrorLevel::None;
    }

    global_settings.ext_gl43 = success && config_get_int("enableExtGL43") > 0;
    global_settings.ext_compute_shader = success && config_get_int("enableExtComputeShader") > 0;
    global_settings.ext_timer_query = success && config_get_int("enableExtTimerQuery") > 0;

    int directStateAccess = success ? config_get_int("enableExtDirectStateAccess") : -1;
    global_settings.ext_direct_state_access = directStateAccess < 0 ? true : directStateAccess > 0;

    int cacheSizeMiB = success ? config_get_int("maxGlslCacheSize") : -1;
    if (cacheSizeMiB < 0) cacheSizeMiB = 30;
    if (cacheSizeMiB > 2048) cacheSizeMiB = 2048;
    global_settings.max_glsl_cache_size = static_cast<size_t>(cacheSizeMiB) * 1024u * 1024u;

    int multidrawMode = success ? config_get_int("multidrawMode") : -1;
    if (multidrawMode < 0 || multidrawMode >= static_cast<int>(multidraw_mode_t::MaxValue)) {
        multidrawMode = static_cast<int>(multidraw_mode_t::Auto);
    }
    global_settings.multidraw_mode = static_cast<multidraw_mode_t>(multidrawMode);

    int depthFixMode = success ? config_get_int("angleDepthClearFixMode") : 0;
    if (depthFixMode < 0 || depthFixMode >= static_cast<int>(AngleDepthClearFixMode::MaxValue)) {
        depthFixMode = 0;
    }
    global_settings.angle_depth_clear_fix_mode = static_cast<AngleDepthClearFixMode>(depthFixMode);

    int customGLVersionInt = success ? config_get_int("customGLVersion") : 0;
    if (customGLVersionInt < 0) {
        customGLVersionInt = 0;
    } else if (customGLVersionInt > 46) {
        customGLVersionInt = 46;
    } else if (customGLVersionInt != 0 && customGLVersionInt < 32) {
        customGLVersionInt = 32;
    } else if (customGLVersionInt > 33 && customGLVersionInt < 40) {
        customGLVersionInt = 33;
    }
    global_settings.custom_gl_version = Version(customGLVersionInt);

    int fsr1Setting = success ? config_get_int("fsr1Setting") : 0;
    if (fsr1Setting < 0 || fsr1Setting >= static_cast<int>(FSR1_Quality_Preset::MaxValue)) {
        fsr1Setting = 0;
    }
    global_settings.fsr1_setting = static_cast<FSR1_Quality_Preset>(fsr1Setting);

#else
"""

if old not in source:
    raise SystemExit(
        "Pinned MobileGlues settings.cpp did not match the expected Apple defaults. "
        "Refusing to patch an unknown upstream revision."
    )

target.write_text(source.replace(old, new, 1), encoding="utf-8")
print("Applied verified Z Launcher iOS MobileGlues config reader.")
