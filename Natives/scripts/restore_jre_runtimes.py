#!/usr/bin/env python3
"""Restore a verified iOS arm64 JRE bundle from a previous successful build."""
from __future__ import annotations

import argparse
import hashlib
import json
import os
import re
import shutil
import stat
import sys
import tempfile
import urllib.error
import urllib.parse
import urllib.request
import zipfile
from pathlib import Path, PurePosixPath
from typing import Any

RUNTIME_MAJORS = ("8", "17", "21", "25")
DEBUG_ARTIFACT_PREFIX = "z-launcher-ios-debug-"
CHUNK_SIZE = 1024 * 1024
MAX_ARTIFACT_BYTES = 512 * 1024 * 1024
MAX_EXPANDED_BYTES = 1024 * 1024 * 1024
MAX_ARCHIVE_ENTRIES = 2500


class RuntimeBundleError(RuntimeError):
    """A reusable JRE bundle is unsafe or incomplete."""


def _release_values(path: Path) -> dict[str, str]:
    values: dict[str, str] = {}
    try:
        lines = path.read_text(encoding="utf-8").splitlines()
    except (OSError, UnicodeError) as exc:
        raise RuntimeBundleError(f"Cannot read {path}: {exc}") from exc
    for line in lines:
        if "=" not in line:
            continue
        key, value = line.split("=", 1)
        values[key.strip()] = value.strip().strip('"')
    return values


def _is_arm64_macho(path: Path) -> bool:
    try:
        with path.open("rb") as stream:
            header = stream.read(8)
    except OSError:
        return False
    return (
        len(header) == 8
        and header[:4] == bytes.fromhex("cffaedfe")
        and int.from_bytes(header[4:8], "little") == 0x0100000C
    )


def validate_runtime_directory(directory: Path, major: str) -> list[str]:
    errors: list[str] = []
    if not directory.is_dir() or directory.is_symlink():
        return [f"Java {major}: runtime directory is missing or unsafe"]
    release = directory / "release"
    values = _release_values(release) if release.is_file() else {}
    if not values:
        errors.append(f"Java {major}: release metadata is missing")
    if values.get("OS_NAME") != "Darwin":
        errors.append(f"Java {major}: expected Darwin runtime")
    if values.get("OS_ARCH") != "aarch64":
        errors.append(f"Java {major}: expected aarch64 runtime")
    version = values.get("JAVA_VERSION", "")
    version_ok = version.startswith("1.8.") if major == "8" else version.startswith(f"{major}.")
    if not version_ok:
        errors.append(f"Java {major}: release metadata has incompatible version {version or 'unknown'}")

    for relative in ("lib/server/libjvm.dylib", "lib/libawt_xawt.dylib"):
        binary = directory / relative
        if not binary.is_file() or binary.is_symlink() or binary.stat().st_size < 8:
            errors.append(f"Java {major}: {relative} is missing or truncated")
        elif not _is_arm64_macho(binary):
            errors.append(f"Java {major}: {relative} is not Mach-O arm64")
    return errors


def validate_runtime_set(depends_dir: Path) -> tuple[bool, list[str]]:
    errors = []
    for major in RUNTIME_MAJORS:
        errors.extend(validate_runtime_directory(depends_dir / f"java-{major}-openjdk", major))
    return not errors, errors


def _safe_member(name: str) -> tuple[str, str] | None:
    path = PurePosixPath(name)
    if path.is_absolute() or any(part in ("", ".", "..") for part in path.parts):
        raise RuntimeBundleError(f"Unsafe archive path: {name!r}")
    if path.parts == ("java_runtimes",):
        return None
    if len(path.parts) < 2 or path.parts[0] != "java_runtimes":
        raise RuntimeBundleError(f"Unexpected archive path: {name!r}")
    match = re.fullmatch(r"java-(8|17|21|25)-openjdk", path.parts[1])
    if not match:
        raise RuntimeBundleError(f"Unexpected runtime directory: {path.parts[1]!r}")
    return match.group(1), "/".join(path.parts[2:])


def _extract_runtime_zip(runtime_zip_path: Path, staging_root: Path) -> None:
    try:
        with zipfile.ZipFile(runtime_zip_path) as archive:
            infos = archive.infolist()
            if len(infos) > MAX_ARCHIVE_ENTRIES:
                raise RuntimeBundleError("Too many entries in Java runtime archive")
            if sum(info.file_size for info in infos) > MAX_EXPANDED_BYTES:
                raise RuntimeBundleError("Java runtime archive exceeds the 1 GiB extraction limit")
            seen: set[str] = set()
            for info in infos:
                if info.filename in seen:
                    raise RuntimeBundleError(f"Duplicate archive path: {info.filename!r}")
                seen.add(info.filename)
                location = _safe_member(info.filename)
                mode = (info.external_attr >> 16) & 0xFFFF
                if stat.S_ISLNK(mode):
                    raise RuntimeBundleError(f"Symlink not allowed in runtime archive: {info.filename!r}")
                if location is None:
                    continue
                major, relative = location
                destination = staging_root / f"java-{major}-openjdk" / Path(relative)
                if info.is_dir():
                    destination.mkdir(parents=True, exist_ok=True)
                    continue
                destination.parent.mkdir(parents=True, exist_ok=True)
                with archive.open(info) as source, destination.open("xb") as target:
                    shutil.copyfileobj(source, target, length=CHUNK_SIZE)
                permissions = mode & 0o777
                if permissions:
                    os.chmod(destination, permissions)
    except (zipfile.BadZipFile, OSError, EOFError) as exc:
        raise RuntimeBundleError(f"Cannot extract Java runtimes: {exc}") from exc


def _install_staged_runtimes(staging_root: Path, depends_dir: Path) -> None:
    depends_dir.mkdir(parents=True, exist_ok=True)
    backup = Path(tempfile.mkdtemp(prefix=".zlauncher-jre-backup-", dir=depends_dir.parent))
    old: list[str] = []
    new: list[str] = []
    try:
        for major in RUNTIME_MAJORS:
            name = f"java-{major}-openjdk"
            target = depends_dir / name
            if target.exists() or target.is_symlink():
                os.replace(target, backup / name)
                old.append(name)
            os.replace(staging_root / name, target)
            new.append(name)
        valid, problems = validate_runtime_set(depends_dir)
        if not valid:
            raise RuntimeBundleError("Post-install validation failed: " + "; ".join(problems))
    except Exception:
        for name in reversed(new):
            target = depends_dir / name
            if target.is_dir() and not target.is_symlink():
                shutil.rmtree(target, ignore_errors=True)
            elif target.exists() or target.is_symlink():
                target.unlink(missing_ok=True)
        for name in reversed(old):
            saved = backup / name
            if saved.exists() or saved.is_symlink():
                os.replace(saved, depends_dir / name)
        raise
    finally:
        shutil.rmtree(backup, ignore_errors=True)


def restore_from_debug_artifact(
    artifact_path: Path, depends_dir: Path, expected_sha256: str | None = None
) -> bool:
    if not artifact_path.is_file() or artifact_path.stat().st_size > MAX_ARTIFACT_BYTES:
        raise RuntimeBundleError("Debug artifact is missing or exceeds the 512 MiB safety limit")
    if expected_sha256:
        expected = expected_sha256.removeprefix("sha256:").lower()
        if not re.fullmatch(r"[0-9a-f]{64}", expected):
            raise RuntimeBundleError("Artifact SHA-256 metadata is malformed")
        digest = hashlib.sha256()
        with artifact_path.open("rb") as stream:
            for chunk in iter(lambda: stream.read(CHUNK_SIZE), b""):
                digest.update(chunk)
        if digest.hexdigest() != expected:
            raise RuntimeBundleError("Artifact SHA-256 mismatch")

    depends_dir.parent.mkdir(parents=True, exist_ok=True)
    stage = Path(tempfile.mkdtemp(prefix=".zlauncher-jre-stage-", dir=depends_dir.parent))
    nested = stage / "java_runtimes.zip"
    runtimes = stage / "runtimes"
    runtimes.mkdir()
    try:
        try:
            with zipfile.ZipFile(artifact_path) as debug:
                entries = [item for item in debug.infolist() if item.filename == "java_runtimes.zip"]
                if len(entries) != 1 or entries[0].file_size > MAX_ARTIFACT_BYTES:
                    raise RuntimeBundleError("Debug artifact must contain one valid java_runtimes.zip")
                with debug.open(entries[0]) as source, nested.open("xb") as target:
                    shutil.copyfileobj(source, target, length=CHUNK_SIZE)
        except (zipfile.BadZipFile, OSError, EOFError) as exc:
            raise RuntimeBundleError(f"Cannot read previous build artifact: {exc}") from exc

        _extract_runtime_zip(nested, runtimes)
        valid, problems = validate_runtime_set(runtimes)
        if not valid:
            raise RuntimeBundleError("Archived runtimes are incomplete: " + "; ".join(problems))
        _install_staged_runtimes(runtimes, depends_dir)
        return True
    finally:
        shutil.rmtree(stage, ignore_errors=True)


def _api_json(url: str, token: str) -> dict[str, Any]:
    request = urllib.request.Request(url, headers={
        "Accept": "application/vnd.github+json",
        "Authorization": f"Bearer {token}",
        "X-GitHub-Api-Version": "2022-11-28",
        "User-Agent": "ZLauncher-JRE-Restore/1.0",
    })
    try:
        with urllib.request.urlopen(request, timeout=45) as response:
            payload = json.load(response)
    except (urllib.error.URLError, TimeoutError, json.JSONDecodeError) as exc:
        raise RuntimeBundleError(f"GitHub API request failed: {exc}") from exc
    if not isinstance(payload, dict):
        raise RuntimeBundleError("GitHub API returned an unexpected JSON value")
    return payload


class _NoRedirectHandler(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        # Keep the GitHub bearer token scoped to the GitHub API host.
        return None


def _open_artifact_response(url: str, token: str):
    api_request = urllib.request.Request(url, headers={
        "Accept": "application/vnd.github+json",
        "Authorization": f"Bearer {token}",
        "X-GitHub-Api-Version": "2022-11-28",
        "User-Agent": "ZLauncher-JRE-Restore/1.0",
    })
    opener = urllib.request.build_opener(_NoRedirectHandler())
    try:
        return opener.open(api_request, timeout=90)
    except urllib.error.HTTPError as redirect:
        try:
            if redirect.code not in (301, 302, 303, 307, 308):
                raise
            location = redirect.headers.get("Location")
        finally:
            redirect.close()

        if not location:
            raise RuntimeBundleError("GitHub artifact response did not include a signed download URL")
        parsed = urllib.parse.urlsplit(location)
        host = (parsed.hostname or "").lower()
        if parsed.scheme != "https" or not host.endswith(".blob.core.windows.net"):
            raise RuntimeBundleError("GitHub artifact redirected to an untrusted storage host")

        # The Location URL carries its own short-lived storage signature.
        # Never forward the GitHub bearer token to the blob host.
        signed_request = urllib.request.Request(location, headers={
            "Accept": "application/octet-stream",
            "User-Agent": "ZLauncher-JRE-Restore/1.0",
        })
        return urllib.request.urlopen(signed_request, timeout=90)


def _download_artifact(url: str, token: str, destination: Path) -> None:
    try:
        with _open_artifact_response(url, token) as response, destination.open("xb") as output:
            length = response.headers.get("Content-Length")
            if length and int(length) > MAX_ARTIFACT_BYTES:
                raise RuntimeBundleError("Previous build artifact exceeds the 512 MiB safety limit")
            shutil.copyfileobj(response, output, length=CHUNK_SIZE)
    except RuntimeBundleError:
        destination.unlink(missing_ok=True)
        raise
    except (urllib.error.URLError, TimeoutError, OSError, ValueError) as exc:
        destination.unlink(missing_ok=True)
        raise RuntimeBundleError(f"Cannot download prior build artifact: {exc}") from exc


def restore_latest_successful_artifact(repo: str, api_url: str, token: str, depends_dir: Path) -> str | None:
    candidates = []
    for page in range(1, 6):
        query = urllib.parse.urlencode({"per_page": 100, "page": page})
        payload = _api_json(f"{api_url.rstrip('/')}/repos/{repo}/actions/artifacts?{query}", token)
        artifacts = payload.get("artifacts")
        if not isinstance(artifacts, list):
            raise RuntimeBundleError("GitHub API did not return an artifacts list")
        for artifact in artifacts:
            run = artifact.get("workflow_run") if isinstance(artifact, dict) else None
            if (
                isinstance(artifact, dict)
                and str(artifact.get("name", "")).startswith(DEBUG_ARTIFACT_PREFIX)
                and artifact.get("expired") is not True
                and isinstance(run, dict)
                and run.get("head_branch") == "main"
                and isinstance(artifact.get("archive_download_url"), str)
                and str(artifact.get("digest", "")).startswith("sha256:")
            ):
                candidates.append(artifact)
        if len(artifacts) < 100:
            break

    candidates.sort(key=lambda item: str(item.get("created_at", "")), reverse=True)
    errors = []
    for artifact in candidates[:5]:
        with tempfile.TemporaryDirectory(prefix="zlauncher-jre-artifact-") as temporary:
            downloaded = Path(temporary) / "debug.zip"
            try:
                _download_artifact(artifact["archive_download_url"], token, downloaded)
                restore_from_debug_artifact(downloaded, depends_dir, artifact["digest"])
                print(f"[JRE restore] Reused {artifact['name']}")
                return str(artifact["name"])
            except RuntimeBundleError as exc:
                errors.append(f"{artifact.get('name', 'artifact')}: {exc}")
                print(f"[JRE restore] Skipped unusable artifact: {exc}", file=sys.stderr)
    if errors:
        print("[JRE restore] No previous artifact was accepted: " + " | ".join(errors), file=sys.stderr)
    return None


def _remove_invalid_directories(depends_dir: Path) -> None:
    for major in RUNTIME_MAJORS:
        path = depends_dir / f"java-{major}-openjdk"
        if validate_runtime_directory(path, major) and (path.exists() or path.is_symlink()):
            if path.is_dir() and not path.is_symlink():
                shutil.rmtree(path, ignore_errors=True)
            else:
                path.unlink(missing_ok=True)


def _github_output(values: dict[str, str]) -> None:
    output = os.environ.get("GITHUB_OUTPUT")
    if output:
        with open(output, "a", encoding="utf-8") as stream:
            for key, value in values.items():
                stream.write(f"{key}={value}\n")


def prepare_runtime_cache(depends_dir: Path) -> str:
    valid, problems = validate_runtime_set(depends_dir)
    if valid:
        print("[JRE restore] Cached Java 8/17/21/25 Darwin arm64 runtimes are valid")
        _github_output({"source": "cache", "ready": "true"})
        return "cache"

    _remove_invalid_directories(depends_dir)
    try:
        repo = os.environ.get("GITHUB_REPOSITORY", "")
        token = os.environ.get("GH_TOKEN", "")
        if repo and token:
            restored = restore_latest_successful_artifact(
                repo, os.environ.get("GITHUB_API_URL", "https://api.github.com"), token, depends_dir
            )
            if restored:
                _github_output({"source": "artifact", "ready": "true"})
                return "artifact"
        else:
            print("[JRE restore] GitHub artifact credentials unavailable; retaining Makefile download fallback")
    except (RuntimeBundleError, OSError) as exc:
        print(f"[JRE restore] Previous artifact unavailable; retaining Makefile fallback: {exc}", file=sys.stderr)

    _, remaining = validate_runtime_set(depends_dir)
    _github_output({"source": "download-fallback", "ready": "false"})
    if problems:
        print("[JRE restore] Cache miss: " + "; ".join(problems[:8]), file=sys.stderr)
    print("[JRE restore] Makefile will fetch missing runtimes: " + "; ".join(remaining[:8]))
    return "download-fallback"


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--depends-dir", type=Path, default=Path("Natives/depends"))
    parser.add_argument("--validate-only", action="store_true")
    args = parser.parse_args(argv)
    if args.validate_only:
        valid, problems = validate_runtime_set(args.depends_dir)
        _github_output({"ready": "true" if valid else "false"})
        if valid:
            print("[JRE restore] All four Darwin arm64 Java runtimes are valid")
        else:
            print("[JRE restore] Runtime cache not ready: " + "; ".join(problems), file=sys.stderr)
        return 0

    try:
        source = prepare_runtime_cache(args.depends_dir)
    except (RuntimeBundleError, OSError) as exc:
        print(f"[JRE restore] Non-fatal restore error; Makefile download remains available: {exc}", file=sys.stderr)
        _github_output({"source": "download-fallback", "ready": "false"})
        source = "download-fallback"
    print(f"[JRE restore] source={source}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
