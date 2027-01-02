#!/usr/bin/env python3
"""Release policy: publish one full runtime-complete IPA/TIPA, never Lite variants."""
from pathlib import Path

workflow = Path(".github/workflows/development.yml").read_text(encoding="utf-8")
makefile = Path("Makefile").read_text(encoding="utf-8")
readme = Path("README.md").read_text(encoding="utf-8")

assert "SLIMMED ?= 0" in makefile
assert "SLIMMED_ONLY ?= 0" in makefile

build_start = workflow.index("- name: Build full runtime-complete iOS arm64 IPA and TrollStore TIPA")
build_end = workflow.index("\n      - name:", build_start + 1)
build = workflow[build_start:build_end]
assert 'gmake -j"$JOBS" dsym package package-trollstore' in build
assert "SLIMMED=1" not in build
assert "export SLIMMED" not in build
assert "rm -f artifacts/ZLauncher-slimmed-*.ipa artifacts/ZLauncher-slimmed-*.tipa" in build

verify_start = workflow.index("- name: Verify full runtime-complete build outputs")
verify_end = workflow.index("\n      - name:", verify_start + 1)
verify = workflow[verify_start:verify_end]
assert "ZLauncher-*-ios.ipa" in verify
assert "ZLauncher-*-ios-trollstore.tipa" in verify
assert "ZLauncher-slimmed-*" in verify
assert "wc -l | tr -d" in verify
assert "for runtime in 8 17 21 25" in verify
assert "java-$runtime-openjdk/release" in verify
assert "SLIMMED" not in verify

sideload = workflow.split("- name: Upload sideload IPA files (SideStore, AltStore, eSign)", 1)[1].split("- name:", 1)[0]
trollstore = workflow.split("- name: Upload TrollStore-only TIPA files", 1)[1].split("- name:", 1)[0]
assert "z-launcher-ios-sideload-full-" in sideload and "github.sha" in sideload
assert "path: artifacts/ZLauncher-*-ios.ipa" in sideload
assert "z-launcher-ios-trollstore-full-" in trollstore and "github.sha" in trollstore
assert "path: artifacts/ZLauncher-*-ios-trollstore.tipa" in trollstore
assert "artifacts/*.ipa" not in sideload
assert "artifacts/*.tipa" not in trollstore

assert "one runtime-complete IPA" in readme
assert "runtime-omitting Lite package is no longer published" in readme
assert "one runtime-complete TIPA" in readme

print("Full runtime-complete single-package release policy contracts passed.")
