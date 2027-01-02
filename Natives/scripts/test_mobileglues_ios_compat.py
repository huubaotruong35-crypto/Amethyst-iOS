#!/usr/bin/env python3
"""Regression coverage for the pinned MobileGlues 2.0.1 iOS compatibility bridge."""
from pathlib import Path
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[2]
PATCH = ROOT / "Natives/scripts/patch_mobileglues_ios_config.py"

# Minimal source fixture copied from the exact Apple defaults and MultiDraw table
# in the pinned upstream submodule. The real CI build applies the same patch to
# the complete upstream source and then compiles the MobileGlues target.
fixture = r"""
#if defined(__APPLE__)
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
    parse_multidraw_orders();
}
const char* const k_md_default_global_order[] = {
    "native", "multiindirect", "multibasevertex", "multiarrays", "indirect", "basevertex", "unroll", "compute",
};
static void parse_multidraw_orders() {
    const std::string raw_global = md_config_string("multidrawOrder");
}
"""

with tempfile.TemporaryDirectory(prefix="zlauncher-mobileglues-") as temp:
    source_path = Path(temp) / "settings.cpp"
    source_path.write_text(fixture, encoding="utf-8")
    result = subprocess.run(
        [sys.executable, str(PATCH), str(source_path)],
        capture_output=True,
        text=True,
        check=False,
    )
    assert result.returncode == 0, result.stdout + result.stderr
    patched = source_path.read_text(encoding="utf-8")

# Missing values must resolve to the iOS compatibility preset. Explicit JSON
# values still win: the fallback is conditional on cJSON returning "missing".
assert "directStateAccess < 0 ? false : directStateAccess > 0" in patched
assert 'success ? config_get_int("customGLVersion") : -1' in patched
assert "if (customGLVersionInt < 0) customGLVersionInt = 33;" in patched
assert "if (!validCustomVersion) customGLVersionInt = 33;" in patched

# MobileGlues walks this preference order and chooses the first supported
# backend. Unroll is always available, so forcing it to the front bypasses a
# supported batched driver path and adds avoidable CPU draw-call overhead.
expected_multidraw_order = (
    '"native", "multiindirect", "multibasevertex", "multiarrays", '
    '"indirect", "basevertex", "unroll", "compute"'
)
assert expected_multidraw_order in patched
assert '"unroll", "native"' not in patched
assert "parse_multidraw_orders();" in patched
assert 'md_config_string("multidrawOrder")' in patched

# Verify the pinned upstream selector still chooses the first supported backend.
upstream_settings = ROOT / "Natives/external/MobileGlues/MobileGlues-cpp/config/settings.cpp"
if upstream_settings.is_file():
    upstream_source = upstream_settings.read_text(encoding="utf-8")
    assert expected_multidraw_order in upstream_source, "Pinned upstream MultiDraw default changed; review before patching."
    assert "case B::Unroll:\n        return true;" in upstream_source
    assert "if (!md_backend_available(e, cand, md_caps)) continue;" in upstream_source

# Migrate worktrees that still contain the older unroll-first patch.
legacy_order = """const char* const k_md_default_global_order[] = {
    // ZLAUNCHER_IOS_ES30_SAFE_MULTIDRAW_DEFAULT
    // Put the always-available unrolled implementation first for list-based APIs.
    // Upstream capability filtering still permits a faster backend if configured.
    "unroll", "native", "multiarrays", "multiindirect", "multibasevertex", "indirect", "basevertex", "compute",
};"""
legacy_fixture = fixture.replace(
    """const char* const k_md_default_global_order[] = {
    "native", "multiindirect", "multibasevertex", "multiarrays", "indirect", "basevertex", "unroll", "compute",
};""",
    legacy_order,
    1,
)
assert legacy_fixture != fixture, "The old unroll-first fixture was not constructed."
with tempfile.TemporaryDirectory(prefix="zlauncher-mobileglues-legacy-") as temp:
    source_path = Path(temp) / "settings.cpp"
    source_path.write_text(legacy_fixture, encoding="utf-8")
    result = subprocess.run(
        [sys.executable, str(PATCH), str(source_path)],
        capture_output=True,
        text=True,
        check=False,
    )
    assert result.returncode == 0, result.stdout + result.stderr
    migrated = source_path.read_text(encoding="utf-8")
    assert expected_multidraw_order in migrated
    assert '"unroll", "native"' not in migrated

# Re-applying the patch is safe and must not change the source a second time.
with tempfile.TemporaryDirectory(prefix="zlauncher-mobileglues-idempotent-") as temp:
    source_path = Path(temp) / "settings.cpp"
    source_path.write_text(patched, encoding="utf-8")
    subprocess.run(
        [sys.executable, str(PATCH), str(source_path)],
        capture_output=True,
        text=True,
        check=True,
    )
    assert source_path.read_text(encoding="utf-8") == patched

# The obsolete v1 environment variable is user-customizable, not a v2 API.
java = (ROOT / "Natives/JavaLauncher.m").read_text(encoding="utf-8")
assert 'unsetenv("MG_MULTIDRAW_MODE")' in java
assert "Ignoring legacy MG_MULTIDRAW_MODE" in java

# Renderer settings expose a safe default, but keep the explicit user override
# and the valid desktop OpenGL levels. 3.4–3.9 are not OpenGL version levels.
renderer = (ROOT / "Natives/LauncherRendererSettingsViewController.m").read_text(encoding="utf-8")
assert '@"key": @"customGLVersion", @"title": @"Reported OpenGL version", @"type": @"choice"' in renderer
assert '@"default": @33' in renderer
assert '@"key": @"enableExtDirectStateAccess", @"title": @"Direct State Access extension", @"type": @"switch"' in renderer
assert '@"default": @NO' in renderer
for value in (32, 33, 40, 41, 42, 43, 44, 45, 46):
    assert f'@"value": @{value}' in renderer
for value in (34, 35, 36, 37, 38, 39):
    assert f'@"value": @{value}' not in renderer

# The launcher replaces its own split-view root with the game controller;
# the game surface and in-game controls are the only intended overlays.
bridge = (ROOT / "Natives/ios_uikit_bridge.m").read_text(encoding="utf-8")
surface = (ROOT / "Natives/SurfaceViewController.m").read_text(encoding="utf-8")
game_surface = (ROOT / "Natives/GameSurfaceView.m").read_text(encoding="utf-8")
assert "window.rootViewController = [[SurfaceViewController alloc] initWithMetadata:metadata]" in bridge
assert "window.rootViewController = tmpRootVC" in bridge
assert "[self.touchView addSubview:self.surfaceView]" in surface
assert "[self.rootView addSubview:self.touchView]" in surface
assert "[self.rootView addSubview:self.ctrlView]" in surface
assert "return CAMetalLayer.class" in game_surface

# Existing configurations can be migrated from the renderer screen with an explicit,
# user-confirmed preset. It preserves unrelated config keys and rolls back on failure.
assert "- (void)applyIOSCompatibilityPreset" in renderer
assert "renderer.safe_preset" in renderer
assert "enableExtDirectStateAccess" in renderer
assert "customGLVersion" in renderer
assert "multidrawOrder" in renderer
assert "removeObjectsForKeys" in renderer
assert "previousConfiguration" in renderer
assert "saveConfiguration" in renderer
assert "enableExtComputeShader" in renderer
assert "multidrawOrderArraysIndirect" in renderer

# The in-game control overlay must be transparent so it cannot black out the
# EGL/GLFW layer beneath it; the game surface itself remains opaque.
assert "self.rootView.backgroundColor = UIColor.clearColor;" in surface
assert "self.rootView.opaque = NO;" in surface
assert "self.ctrlView.backgroundColor = UIColor.clearColor;" in surface
assert "self.ctrlView.opaque = NO;" in surface

print("MobileGlues iOS safe defaults, legacy env filtering, OpenGL choices and game-surface contracts passed")
