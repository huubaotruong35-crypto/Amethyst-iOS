#!/usr/bin/env python3
"""Behavioral tests for the iOS JRE cache and previous-build restore path."""
from __future__ import annotations

import hashlib
import io
from email.message import Message
import shutil
import sys
import tempfile
import unittest
import zipfile
from pathlib import Path
from unittest import mock

sys.path.insert(0, str(Path(__file__).resolve().parent))
import restore_jre_runtimes as restore  # noqa: E402

MAJORS = ("8", "17", "21", "25")
MACHO_ARM64 = bytes.fromhex("cffaedfe0c000001")


def make_debug_artifact(*, bad_major=None, missing=None, unsafe=False) -> bytes:
    nested = io.BytesIO()
    with zipfile.ZipFile(nested, "w", zipfile.ZIP_DEFLATED) as archive:
        for major in MAJORS:
            root = f"java_runtimes/java-{major}-openjdk/"
            archive.writestr(root, b"")
            version = "1.8.0_472" if major == "8" else f"{major}.0.1"
            arch = "x86_64" if major == bad_major else "aarch64"
            archive.writestr(root + "release", f'JAVA_VERSION="{version}"\nOS_NAME="Darwin"\nOS_ARCH="{arch}"\n')
            for rel, payload in (
                ("lib/server/libjvm.dylib", MACHO_ARM64 + b"jvm"),
                ("lib/libawt_xawt.dylib", MACHO_ARM64 + b"awt"),
            ):
                if missing != (major, rel):
                    archive.writestr(root + rel, payload)
        if unsafe:
            archive.writestr("java_runtimes/java-8-openjdk/../../escape.txt", b"unsafe")

    outer = io.BytesIO()
    with zipfile.ZipFile(outer, "w", zipfile.ZIP_DEFLATED) as archive:
        archive.writestr("java_runtimes.zip", nested.getvalue())
    return outer.getvalue()


class RestoreJreRuntimesTests(unittest.TestCase):
    def test_restores_java_8_17_21_25_and_validates_darwin_arm64_binaries(self):
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            payload = make_debug_artifact()
            artifact = root / "debug.zip"
            artifact.write_bytes(payload)
            depends = root / "depends"
            restore.restore_from_debug_artifact(artifact, depends, hashlib.sha256(payload).hexdigest())
            self.assertEqual(restore.validate_runtime_set(depends), (True, []))

    def test_rejects_checksum_mismatch_without_installing_partial_files(self):
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            artifact = root / "debug.zip"
            artifact.write_bytes(make_debug_artifact())
            with self.assertRaises(restore.RuntimeBundleError):
                restore.restore_from_debug_artifact(artifact, root / "depends", "0" * 64)
            self.assertFalse((root / "depends").exists())

    def test_rejects_android_or_wrong_architecture_runtime(self):
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            artifact = root / "debug.zip"
            artifact.write_bytes(make_debug_artifact(bad_major="21"))
            with self.assertRaises(restore.RuntimeBundleError):
                restore.restore_from_debug_artifact(artifact, root / "depends")
            self.assertFalse((root / "depends").exists())

    def test_rejects_a_runtime_missing_libjvm(self):
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            artifact = root / "debug.zip"
            artifact.write_bytes(make_debug_artifact(missing=("17", "lib/server/libjvm.dylib")))
            with self.assertRaises(restore.RuntimeBundleError):
                restore.restore_from_debug_artifact(artifact, root / "depends")
            self.assertFalse((root / "depends").exists())

    def test_rejects_zip_path_traversal(self):
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            artifact = root / "debug.zip"
            artifact.write_bytes(make_debug_artifact(unsafe=True))
            with self.assertRaises(restore.RuntimeBundleError):
                restore.restore_from_debug_artifact(artifact, root / "depends")
            self.assertFalse((root / "escape.txt").exists())

    def test_latest_valid_main_debug_artifact_is_selected_and_digest_checked(self):
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            payload = make_debug_artifact()
            saved = root / "known-good.zip"
            saved.write_bytes(payload)
            digest = hashlib.sha256(payload).hexdigest()
            metadata = {"artifacts": [
                {"name": "z-launcher-ios-debug-old", "expired": False, "created_at": "2026-12-31",
                 "digest": "sha256:" + digest, "archive_download_url": "https://example.invalid/old",
                 "workflow_run": {"head_branch": "main"}},
                {"name": "z-launcher-ios-debug-new", "expired": False, "created_at": "2027-01-01",
                 "digest": "sha256:" + digest, "archive_download_url": "https://example.invalid/new",
                 "workflow_run": {"head_branch": "main"}},
                {"name": "z-launcher-ios-debug-pr", "expired": False, "created_at": "2027-01-02",
                 "digest": "sha256:" + digest, "archive_download_url": "https://example.invalid/pr",
                 "workflow_run": {"head_branch": "feature"}},
                {"name": "z-launcher-ios-debug-expired", "expired": True, "created_at": "2027-01-03",
                 "digest": "sha256:" + digest, "archive_download_url": "https://example.invalid/expired",
                 "workflow_run": {"head_branch": "main"}},
            ]}
            def copy_artifact(url, token, destination):
                self.assertEqual(url, "https://example.invalid/new")
                self.assertEqual(token, "test-token")
                shutil.copyfile(saved, destination)
            with mock.patch.object(restore, "_api_json", return_value=metadata), mock.patch.object(
                restore, "_download_artifact", side_effect=copy_artifact
            ):
                name = restore.restore_latest_successful_artifact(
                    "owner/repo", "https://api.github.com", "test-token", root / "depends"
                )
            self.assertEqual(name, "z-launcher-ios-debug-new")
            self.assertEqual(restore.validate_runtime_set(root / "depends"), (True, []))

    def test_signed_blob_redirect_does_not_receive_github_bearer_token(self):
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            destination = root / "debug.zip"
            signed_url = "https://runtime-cache.blob.core.windows.net/container/artifact.zip?sig=temporary"
            github_request_url = "https://api.github.com/repos/owner/repo/actions/artifacts/1/zip"

            class RedirectingOpener:
                def open(self, request, timeout=0):
                    self.request = request
                    headers = Message()
                    headers["Location"] = signed_url
                    raise restore.urllib.error.HTTPError(
                        github_request_url, 302, "Found", headers, None
                    )

            class BlobResponse(io.BytesIO):
                headers = {"Content-Length": "8"}

            opener = RedirectingOpener()
            signed_requests = []

            def open_signed(request, timeout=0):
                signed_requests.append(request)
                return BlobResponse(b"debugzip")

            with mock.patch.object(restore.urllib.request, "build_opener", return_value=opener), mock.patch.object(
                restore.urllib.request, "urlopen", side_effect=open_signed
            ):
                restore._download_artifact(github_request_url, "github-secret", destination)

            self.assertEqual(opener.request.get_header("Authorization"), "Bearer github-secret")
            self.assertEqual(len(signed_requests), 1)
            self.assertIsNone(signed_requests[0].get_header("Authorization"))
            self.assertEqual(destination.read_bytes(), b"debugzip")

    def test_rejects_untrusted_artifact_redirect_hosts(self):
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            destination = root / "debug.zip"
            github_request_url = "https://api.github.com/repos/owner/repo/actions/artifacts/1/zip"

            class RedirectingOpener:
                def open(self, request, timeout=0):
                    headers = Message()
                    headers["Location"] = "https://evil.example/payload.zip"
                    raise restore.urllib.error.HTTPError(
                        github_request_url, 302, "Found", headers, None
                    )

            with mock.patch.object(restore.urllib.request, "build_opener", return_value=RedirectingOpener()), mock.patch.object(
                restore.urllib.request, "urlopen"
            ) as open_signed:
                with self.assertRaises(restore.RuntimeBundleError):
                    restore._download_artifact(github_request_url, "github-secret", destination)
                open_signed.assert_not_called()
            self.assertFalse(destination.exists())

    def test_partial_cache_is_removed_before_makefile_fallback(self):
        with tempfile.TemporaryDirectory() as temp:
            depends = Path(temp) / "depends"
            partial = depends / "java-8-openjdk"
            partial.mkdir(parents=True)
            (partial / "release").write_text('JAVA_VERSION="1.8.0_472"\nOS_NAME="Darwin"\nOS_ARCH="aarch64"\n')
            with mock.patch.dict("os.environ", {"GITHUB_REPOSITORY": "", "GH_TOKEN": ""}, clear=False):
                source = restore.prepare_runtime_cache(depends)
            self.assertEqual(source, "download-fallback")
            self.assertFalse(partial.exists())

    def test_validate_only_is_non_fatal_and_sets_ready_output(self):
        with tempfile.TemporaryDirectory() as temp:
            output = Path(temp) / "github-output"
            with mock.patch.dict("os.environ", {"GITHUB_OUTPUT": str(output)}, clear=False):
                result = restore.main(["--depends-dir", str(Path(temp) / "missing"), "--validate-only"])
            self.assertEqual(result, 0)
            self.assertIn("ready=false", output.read_text(encoding="utf-8"))

    def test_workflow_stages_valid_cached_runtimes_into_the_makefile_directory(self):
        repository_root = Path(__file__).resolve().parents[2]
        makefile = (repository_root / "Makefile").read_text(encoding="utf-8")
        workflow = (repository_root / ".github" / "workflows" / "development.yml").read_text(encoding="utf-8")
        for major in MAJORS:
            self.assertIn(f"$(SOURCEDIR)/depends/java-{major}-openjdk", makefile)
            self.assertIn(f"Natives/depends/java-{major}-openjdk", workflow)
            self.assertIn(f'depends/java-{major}-openjdk', workflow)
        self.assertIn("Stage validated Java runtimes at Makefile paths", workflow)
        self.assertIn("--depends-dir Natives/depends", workflow)
        self.assertIn("--depends-dir depends", workflow)


if __name__ == "__main__":
    unittest.main(verbosity=2)
