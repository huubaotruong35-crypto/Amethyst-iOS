#!/usr/bin/env python3
"""Regression contracts for the renderer-backed Z Launcher FPS overlay."""
from pathlib import Path
import sys

ROOT = Path(__file__).resolve().parents[1]
monitor_h = (ROOT / "ZLauncherFPSMonitor.h").read_text(encoding="utf-8")
monitor = (ROOT / "ZLauncherFPSMonitor.m").read_text(encoding="utf-8")
overlay_h = (ROOT / "ZLauncherFPSOverlayView.h").read_text(encoding="utf-8")
overlay = (ROOT / "ZLauncherFPSOverlayView.m").read_text(encoding="utf-8")
sdl_h = (ROOT / "ZLauncherSDL3Bridge.h").read_text(encoding="utf-8")
surface_h = (ROOT / "SurfaceViewController.h").read_text(encoding="utf-8")
surface = (ROOT / "SurfaceViewController.m").read_text(encoding="utf-8")
external = (ROOT / "SurfaceViewController+ExternalDisplay.m").read_text(encoding="utf-8")
egl = (ROOT / "ctxbridges/gl_bridge.m").read_text(encoding="utf-8")
osm = (ROOT / "ctxbridges/osm_bridge.m").read_text(encoding="utf-8")
sdl = (ROOT / "ZLauncherSDL3Bridge.m").read_text(encoding="utf-8")
prefs = (ROOT / "PLPreferences.m").read_text(encoding="utf-8")
settings = (ROOT / "LauncherPreferencesViewController.m").read_text(encoding="utf-8")
cmake = (ROOT / "CMakeLists.txt").read_text(encoding="utf-8")
workflow = (ROOT.parent / ".github/workflows/development.yml").read_text(encoding="utf-8")

checks = {
    "FPS monitor uses an atomic renderer frame counter": all(token in monitor for token in (
        "atomic_uint_fast64_t", "atomic_fetch_add_explicit", "ZLRecordPresentedFrame",
        "atomic_load_explicit", "CACurrentMediaTime",
    )),
    "FPS samples are time-based and retain a bounded 15-sample history": all(token in monitor for token in (
        "ZLFPSSampleInterval = 1.0", "ZLFPSHistoryLimit = 15",
        "newFrames", "MAX(elapsed", "removeObjectsInRange",
    )),
    "FPS stays unknown until a fresh frame arrives after session start": "newFrames == 0 && !self.hasSample" in monitor,
    "unsupported renderers show no fabricated FPS value": all(token in monitor_h + monitor + overlay for token in (
        "ZLSetFPSCaptureAvailable", "hasSample", "framesPerSecond = -1", "FPS --",
    )),
    "process memory is measured as app resident memory": all(token in monitor for token in (
        "MACH_TASK_BASIC_INFO", "resident_size", "task_info",
    )),
    "EGL counts only successful buffer swaps": (
        "EGLBoolean didSwap" in egl
        and "if (didSwap == EGL_TRUE)" in egl
        and egl.index("if (didSwap == EGL_TRUE)") < egl.index("ZLRecordPresentedFrame();")
    ),
    "OSMesa counts after the image is submitted to the surface": (
        "SurfaceViewController.surface.layer.contents =" in osm
        and osm.index("SurfaceViewController.surface.layer.contents =") < osm.index("ZLRecordPresentedFrame();")
    ),
    "SDL3 OpenGL uses its bool swap result and fishhook rebinding": all(token in sdl for token in (
        "SDL_GL_SwapWindow", "rebind_symbols", "ZLTrackedSDLGLSwapWindow",
        "if (swapped) ZLRecordPresentedFrame();", "ZLSetFPSCaptureAvailable(fpsHookInstalled)",
    )),
    "SDL3 FPS capability is synchronized once after the bridge becomes active": (
        "ZLSDL3HasFPSCapture" in sdl_h + sdl
        and "sdl3FPSCaptureAvailabilitySynced" in surface
        and "if (!strongSelf.sdl3FPSCaptureAvailabilitySynced)" in surface
        and "strongSelf.sdl3FPSCaptureAvailabilitySynced = YES;" in surface
        and "ZLSetFPSCaptureAvailable(ZLSDL3HasFPSCapture())" in surface
    ),
    "SDL UIKit window adoption uses weak cached references before scanning windows": (
        "interface ZLSDL3UIKitAdoptionCache" in sdl
        and "property(nonatomic, weak) UIView *hostView" in sdl
        and "property(nonatomic, weak) UIView *contentView" in sdl
        and "g_sdl3UIKitAdoptionCache.contentView.superview == hostView" in sdl
        and sdl.index("g_sdl3UIKitAdoptionCache.contentView.superview == hostView")
            < sdl.index("NSMutableArray<UIWindow *> *windows")
        and all(token in sdl for token in (
            "g_sdl3UIKitAdoptionCache.hostView = hostView;",
            "g_sdl3UIKitAdoptionCache.hostWindow = hostWindow;",
            "g_sdl3UIKitAdoptionCache.sdlWindow = window;",
            "g_sdl3UIKitAdoptionCache.contentView = content;",
        ))
    ),
    "overlay is non-interactive and supports number and chart modes": all(token in overlay_h + overlay for token in (
        "ZLauncherFPSOverlayModeNumber", "ZLauncherFPSOverlayModeChart",
        "userInteractionEnabled = NO", "CAShapeLayer", "FPS --",
    )),
    "overlay opacity and optional process RAM are exposed": all(token in overlay for token in (
        "processMemoryBytes", "showMemory", "NSByteCountFormatter", "self.alpha",
    )),
    "hidden FPS chart yields layout constraints cleanly": all(token in overlay for token in (
        "chartWidthConstraint.priority = UILayoutPriorityDefaultHigh",
        "chartHeightConstraint.priority = UILayoutPriorityDefaultHigh",
    )),
    "surface controller places overlay above controls and updates from renderer samples": all(token in surface for token in (
        "ZLauncherFPSMonitor", "ZLauncherFPSOverlayView",
        "attachFPSOverlayToView:self.rootView", "refreshIfNeededIncludingProcessMemory",
        "self.gameTickDisplayLink", "updateFPSOverlay",
    )) and "attachFPSOverlayToView:(UIView *)container" in surface_h,
    "overlay follows the game to an external display and returns": all(token in external for token in (
        "attachFPSOverlayToView:secondWindow.rootViewController.view",
        "attachFPSOverlayToView:self.rootView",
    )),
    "FPS overlay defaults on with optional chart, RAM and opacity settings": all(token in prefs for token in (
        '@"fps_overlay_enabled": @YES', '@"fps_overlay_mode": @"number"',
        '@"fps_overlay_show_memory": @NO', '@"fps_overlay_opacity": @(90)',
    )),
    "settings expose all FPS overlay preferences": all(token in settings for token in (
        '@"key": @"fps_overlay_enabled"', '@"key": @"fps_overlay_mode"',
        '@"key": @"fps_overlay_show_memory"', '@"key": @"fps_overlay_opacity"',
    )),
    "native overlay sources are linked into the application": all(token in cmake for token in (
        "ZLauncherFPSMonitor.m", "ZLauncherFPSOverlayView.m",
    )),
    "CI runs the FPS overlay regression gate": "python3 Natives/scripts/test_zlauncher_fps_overlay.py" in workflow,
}

failed = [name for name, passed in checks.items() if not passed]
for name, passed in checks.items():
    print(("PASS" if passed else "FAIL") + ": " + name)
if failed:
    sys.exit(1)
print(f"All {len(checks)} renderer-backed FPS overlay contracts passed.")
