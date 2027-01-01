#!/usr/bin/env python3
"""Source-level regression contracts for the Z Launcher download progress UI."""
from pathlib import Path
import sys

source = Path(__file__).resolve().parents[1].joinpath("DownloadProgressViewController.m").read_text(encoding="utf-8")
checks = {
    "uses Z Launcher theme colors": "ZLThemeBackgroundColor" in source and "ZLThemePrimaryColor" in source,
    "uses an owned progress ring instead of private Workflow UI": "ZLDownloadProgressRingView" in source and "WFWorkflowProgressView" not in source and "WorkflowUIServices" not in source and "dlopen(" not in source,
    "shows overall progress and a percentage": "totalProgressView" in source and "percentLabel" in source and "fractionCompleted" in source,
    "preserves per-file progress observation": "CellProgressObserverContext" in source and "localizedAdditionalDescription" in source,
    "cleans up every observed file progress": "observedCellProgresses" in source and "removeObserver:self" in source,
    "preserves cancel confirmation and task cancellation": "Cancel downloads?" in source and "cancelDownloads" in source,
}
failed = [name for name, passed in checks.items() if not passed]
for name, passed in checks.items():
    print(("PASS" if passed else "FAIL") + ": " + name)
if failed:
    sys.exit(1)
print(f"All {len(checks)} download-progress UI contracts passed.")
