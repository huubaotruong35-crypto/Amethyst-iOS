#!/usr/bin/env python3
"""Regression contracts for the development workflow and public project README."""
from pathlib import Path
import sys

ROOT = Path(__file__).resolve().parents[2]
workflow_path = ROOT / ".github" / "workflows" / "development.yml"
readme_path = ROOT / "README.md"
makefile_path = ROOT / "Makefile"
backup_path = ROOT / ".github" / "workflows" / "development.yml.bak"

workflow = workflow_path.read_text(encoding="utf-8")
readme = readme_path.read_text(encoding="utf-8")
makefile = makefile_path.read_text(encoding="utf-8")
jre_unpack = makefile.split("METHOD_JAVA_UNPACK = \\\n", 1)[1].split("\n\n# Function to codesign binaries.", 1)[0]
event_block = workflow.split("on:\n", 1)[1].split("\nconcurrency:", 1)[0]

checks = {
    "push trigger targets main": "  push:\n    branches:\n      - main" in event_block,
    "pull-request trigger is retained": "  pull_request:" in event_block and "branches-ignore:" in event_block,
    "manual workflow dispatch is retained": "  workflow_dispatch:" in event_block,
    "CI runs this regression contract": "python3 Natives/scripts/test_zlauncher_ci_contract.py" in workflow,
    "README badge targets this repository and main": (
        "Z-Launcher-iOS/actions/workflows/development.yml/badge.svg?branch=main" in readme
    ),
    "README contains no stale feature-branch marker": "z-launcher/phase-1-branding" not in readme,
    "README has no appended legacy duplicate": "=======\nZ Launcher (iOS)" not in readme,
    "obsolete development workflow backup is removed": not backup_path.exists(),
    "Java download errors propagate the real shell status through Make": (
        "|| exit $$?;" in jre_unpack and "|| exit $?;" not in jre_unpack
    ),
    "Java archives are discovered by the shell without Make command expansion": (
        "set -- jre$(1)-*.tar.xz;" in jre_unpack
        and 'if [ ! -f "$$1" ]; then' in jre_unpack
        and "$(ls jre" not in jre_unpack
    ),
    "existing Java runtimes skip unpacking and new archives are removed safely": (
        'if [ ! -f "java-$(1)-openjdk/release" ]; then' in jre_unpack
        and 'tar xvf "$$1" -C java-$(1)-openjdk || exit $$?;' in jre_unpack
        and 'rm -f "$$1";' in jre_unpack
        and 'if [ -f "$(ls jre*.tar.xz)"' not in makefile
    ),
    "workflow can read the prior successful debug artifact": (
        "actions: read" in workflow
        and "GH_TOKEN: ${{ github.token }}" in workflow
        and "restore_jre_runtimes.py --depends-dir Natives/depends" in workflow
    ),
    "workflow restores and saves only the iOS arm64 Java runtime cache": all(token in workflow for token in (
        "actions/cache/restore@v4",
        "actions/cache/save@v4",
        "zlauncher-ios-arm64-jre-runtimes-v1",
        "steps.jre-cache-ready.outputs.ready == 'true'",
        "Natives/depends/java-8-openjdk",
        "Natives/depends/java-17-openjdk",
        "Natives/depends/java-21-openjdk",
        "Natives/depends/java-25-openjdk",
    )),
    "JRE restore behavior has a runnable CI regression suite": (
        "python3 Natives/scripts/test_zlauncher_jre_restore.py" in workflow
    ),
}
failed = [name for name, passed in checks.items() if not passed]
for name, passed in checks.items():
    print(("PASS" if passed else "FAIL") + ": " + name)
if failed:
    sys.exit(1)
print(f"All {len(checks)} CI and documentation contracts passed.")
