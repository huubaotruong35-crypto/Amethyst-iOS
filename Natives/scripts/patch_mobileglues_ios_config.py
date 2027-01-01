#!/usr/bin/env python3
"""Apply the Z Launcher iOS settings bridge to the pinned MobileGlues 2.0.1 source.

The upstream Android path already reads MG_DIR_PATH/config.json. The Apple path
uses compile-time defaults, so this guarded patch reads only settings that exist
in the pinned 2.0.1 source. MultiDraw order parsing is upstream-owned and runs
after this block, so global and per-entry-point order keys work without a fork.
"""
from pathlib import Path
import sys

if len(sys.argv) != 2:
    raise SystemExit("usage: patch_mobileglues_ios_config.py <settings.cpp>")

target = Path(sys.argv[1])
if not target.is_file():
    raise SystemExit(f"MobileGlues settings source not found: {target}")

source = target.read_text(encoding="utf-8")
marker = "// ZLAUNCHER_IOS_CONFIG_V2_0_1"
if marker in source:
    print("MobileGlues 2.0.1 iOS config reader already applied.")
    raise SystemExit(0)

old = """#if defined(__APPLE__)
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

new = """#if defined(__APPLE__)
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

    // Match MobileGlues' upstream renderer defaults when a key is absent:
    // timer_query is enabled, while direct_state_access stays disabled.
    const int timerQuery = success ? config_get_int("enableExtTimerQuery") : -1;
    global_settings.ext_timer_query = timerQuery < 0 ? true : timerQuery > 0;

    const int directStateAccess = success ? config_get_int("enableExtDirectStateAccess") : -1;
    global_settings.ext_direct_state_access = directStateAccess > 0;

    int cacheSizeMiB = success ? config_get_int("maxGlslCacheSize") : -1;
    if (cacheSizeMiB < 0) cacheSizeMiB = 32;
    if (cacheSizeMiB > 8192) cacheSizeMiB = 8192;
    global_settings.max_glsl_cache_size = static_cast<size_t>(cacheSizeMiB) * 1024u * 1024u;

    // Internal ANGLE is unavailable in this Apple build, so its depth-clear
    // workaround is deliberately held at the neutral value.
    global_settings.angle_depth_clear_fix_mode = AngleDepthClearFixMode::Disabled;

    int customGLVersionInt = success ? config_get_int("customGLVersion") : 0;
    const bool validCustomVersion =
        customGLVersionInt == 0 || customGLVersionInt == 32 || customGLVersionInt == 33 ||
        (customGLVersionInt >= 40 && customGLVersionInt <= 46);
    if (!validCustomVersion) customGLVersionInt = 0;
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

if old not in source:
    raise SystemExit(
        "MobileGlues settings.cpp does not match the expected 2.0.1 Apple defaults. "
        "Refusing to patch an unknown source revision."
    )

target.write_text(source.replace(old, new, 1), encoding="utf-8")
print("Applied verified Z Launcher iOS config reader for MobileGlues 2.0.1.")
