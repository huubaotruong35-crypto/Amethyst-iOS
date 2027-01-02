#!/usr/bin/env python3
"""Regression contracts for crash triage and safe installed-mod auditing."""
from pathlib import Path
import sys

ROOT = Path(__file__).resolve().parents[1]
diagnostics = (ROOT / "LauncherDiagnosticsViewController.m").read_text(encoding="utf-8")
surface = (ROOT / "SurfaceViewController.m").read_text(encoding="utf-8")
menu = (ROOT / "LauncherMenuViewController.m").read_text(encoding="utf-8")
workflow = (ROOT.parent / ".github" / "workflows" / "development.yml").read_text(encoding="utf-8")

checks = {
    "classifies memory, Java, dependency, mod, renderer, native and JIT errors in Vietnamese":
        all(token in diagnostics for token in (
            "Thiếu bộ nhớ", "Phiên bản Java không tương thích",
            "Thiếu thư viện hoặc dependency", "Mod hoặc mod loader",
            "Renderer hoặc khởi tạo cửa sổ", "Lỗi native", "JIT chưa được cấp"
        )),
    "reads bounded log data off the main thread":
        "dispatch_get_global_queue(QOS_CLASS_USER_INITIATED" in diagnostics
        and "maximumReadBytes = 5ULL * 1024ULL * 1024ULL" in diagnostics
        and "25ULL * 1024ULL * 1024ULL" in diagnostics
        and "seekToFileOffset:fileSize - maximumReadBytes" in diagnostics,
    "retains useful crash exit metadata until the user opens diagnostics":
        "self.pendingExitInfo = [notification.userInfo copy]" in diagnostics
        and "self.shouldAnalyzeOnAppear = YES" in diagnostics
        and "self.lastExitCode = [self.pendingExitInfo" in diagnostics,
    "posts crash notices only after a nonzero exit and a fresh non-empty latestlog":
        "exitCode != 0" in surface
        and "logModifiedAt compare:launchStartedAt" in surface
        and '[logAttributes[NSFileSize] unsignedLongLongValue] > 0' in surface,
    "offers real repair paths into Java, Renderer, JIT and Mods":
        all(token in diagnostics for token in (
            "LauncherRendererSettingsViewController new",
            "LauncherPrefManageJREViewController new",
            "openModsFolder",
            "requestJITFromHome",
            'actionTitle = @"Bật JIT"'
        )),
    "contains only one asynchronous analyzer implementation":
        diagnostics.count("- (void)analyzeLatestLog {") == 1
        and "No common failure marker was recognized" not in diagnostics,
    "audits JAR files with a strict workload bound and no symlink traversal":
        "jarCount > 500" in diagnostics
        and "O_NOFOLLOW" in diagnostics
        and "S_ISLNK(fileInfo.st_mode)" in diagnostics,
    "mod audit never removes or rewrites user files":
        "Không file nào bị sửa hoặc xóa." in diagnostics
        and "removeItemAtPath:" not in diagnostics
        and "moveItemAtPath:" not in diagnostics,
    "keeps every diagnostic path inside the selected installation":
        "isPath:path insideDirectory:gameRoot" in diagnostics
        and "isPath:modsDirectory insideDirectory:gameRoot" in diagnostics,
    "prompts the user before automatic navigation and clears duplicate pending alerts":
        "Minecraft vừa thoát bất thường" in menu
        and "Phân tích ngay" in menu
        and "if (contentNavigationController.topViewController == diagnosticsController)" in menu
        and "self.pendingGameExitInfo = nil;" in menu,
    "runs the smart diagnostics contracts in CI":
        "test_zlauncher_smart_diagnostics.py" in workflow,
}
failed = [name for name, passed in checks.items() if not passed]
for name, passed in checks.items():
    print(("PASS" if passed else "FAIL") + ": " + name)
if failed:
    sys.exit(1)
print(f"All {len(checks)} smart diagnostics contracts passed.")
