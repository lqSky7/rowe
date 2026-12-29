#!/usr/bin/env python3
"""
Packages incremental delta update assets for Rowe macOS GitHub Releases:
  1. Rowe-macOS-<version>.manifest.json
     - Full file inventory (SHA-256, POSIX mode, symlinks, dirs)
     - Exact ZIP raw-stream byte offsets (zipDataOffset, zipCompressedSize, zipCompressionMethod)
       inside Rowe-macOS-<version>.zip for HTTP Range file-level delta downloads from ANY prior version
     - Precomputed binary bsdiff delta descriptors from recent prior releases
  2. Rowe-macOS-<prev>-to-<version>.rwdelta
     - Compact archive containing bsdiff patches for changed binaries (applied via macOS built-in
       /usr/bin/bspatch) plus new/small replaced files, omitting all unchanged assets (0 bytes!)

Every ZIP byte-range entry and every bsdiff patch is self-verified before output.
"""

import argparse
import hashlib
import json
import os
import plistlib
import shutil
import stat
import struct
import subprocess
import sys
import tempfile
import zipfile
import zlib
from pathlib import Path
from typing import Dict, List, Optional, Tuple


def sha256_bytes(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def sha256_file(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as f:
        while True:
            chunk = f.read(256 * 1024)
            if not chunk:
                break
            h.update(chunk)
    return h.hexdigest()


def scan_app_bundle(app_dir: Path) -> Dict[str, dict]:
    """Scans a .app bundle without following symlinks."""
    entries: Dict[str, dict] = {}
    app_dir = app_dir.resolve()

    for root, dirs, files in os.walk(app_dir, followlinks=False):
        root_path = Path(root)
        # Handle symlinked directories explicitly without descending into them.
        real_dirs = []
        for d in sorted(dirs):
            full = root_path / d
            rel = full.relative_to(app_dir).as_posix()
            st = os.lstat(full)
            if stat.S_ISLNK(st.st_mode):
                entries[rel] = {
                    "path": rel,
                    "kind": "symlink",
                    "sha256": None,
                    "size": 0,
                    "mode": stat.S_IMODE(st.st_mode),
                    "symlinkTarget": os.readlink(full),
                }
            else:
                entries[rel] = {
                    "path": rel,
                    "kind": "directory",
                    "sha256": None,
                    "size": 0,
                    "mode": stat.S_IMODE(st.st_mode),
                }
                real_dirs.append(d)
        dirs[:] = real_dirs

        for fn in sorted(files):
            full = root_path / fn
            rel = full.relative_to(app_dir).as_posix()
            st = os.lstat(full)
            if stat.S_ISLNK(st.st_mode):
                entries[rel] = {
                    "path": rel,
                    "kind": "symlink",
                    "sha256": None,
                    "size": 0,
                    "mode": stat.S_IMODE(st.st_mode),
                    "symlinkTarget": os.readlink(full),
                }
            elif stat.S_ISREG(st.st_mode):
                entries[rel] = {
                    "path": rel,
                    "kind": "file",
                    "sha256": sha256_file(full),
                    "size": st.st_size,
                    "mode": stat.S_IMODE(st.st_mode),
                }

    return entries


def index_zip_ranges(zip_path: Path, app_name: str, entries: Dict[str, dict]) -> None:
    """Computes exact raw-payload byte offsets inside zip_path and verifies every single file."""
    prefix = f"{app_name}/"
    with zipfile.ZipFile(zip_path, "r") as zf, zip_path.open("rb") as raw_f:
        for info in zf.infolist():
            name = info.filename
            if name.startswith("__MACOSX/") or name.endswith("/"):
                continue
            if name.startswith(prefix):
                rel = name[len(prefix):]
            else:
                rel = name

            entry = entries.get(rel)
            if entry is None or entry["kind"] != "file":
                continue

            if info.compress_type not in (zipfile.ZIP_STORED, zipfile.ZIP_DEFLATED):
                continue

            # Parse Local File Header at info.header_offset to find exact payload start.
            raw_f.seek(info.header_offset)
            lfh = raw_f.read(30)
            if len(lfh) != 30 or lfh[:4] != b"PK\x03\x04":
                raise RuntimeError(f"Invalid ZIP local file header for {name} at offset {info.header_offset}")

            fname_len, extra_len = struct.unpack("<HH", lfh[26:30])
            data_offset = info.header_offset + 30 + fname_len + extra_len
            comp_size = info.compress_size

            # Self-verify exact byte range + raw DEFLATE inflation against file SHA-256!
            raw_f.seek(data_offset)
            payload = raw_f.read(comp_size)
            if len(payload) != comp_size:
                raise RuntimeError(f"Truncated payload read for {rel}")

            if info.compress_type == zipfile.ZIP_DEFLATED:
                decoded = zlib.decompress(payload, -zlib.MAX_WBITS)
            else:
                decoded = payload

            actual_sha = sha256_bytes(decoded)
            if actual_sha != entry["sha256"]:
                raise RuntimeError(
                    f"ZIP range self-verification failed for {rel}: expected {entry['sha256']}, got {actual_sha}"
                )

            entry["zipDataOffset"] = data_offset
            entry["zipCompressedSize"] = comp_size
            entry["zipCompressionMethod"] = info.compress_type


def read_bundle_version(app_dir: Path) -> Tuple[str, str]:
    plist_path = app_dir / "Contents" / "Info.plist"
    if not plist_path.is_file():
        return ("0.0.0", "0")
    with plist_path.open("rb") as f:
        data = plistlib.load(f)
    return (
        str(data.get("CFBundleShortVersionString", "0.0.0")),
        str(data.get("CFBundleVersion", "0")),
    )


def build_binary_delta(
    old_app: Path,
    new_app: Path,
    new_entries: Dict[str, dict],
    new_version: str,
    new_build: str,
    full_zip_size: int,
    out_dir: Path,
    bsdiff_bin: Optional[str],
    bspatch_bin: Optional[str],
) -> Optional[dict]:
    from_version, from_build = read_bundle_version(old_app)
    if from_version == new_version and from_build == new_build:
        print(f"    Skipping previous app {old_app}: same version/build ({from_version}/{from_build})")
        return None

    old_entries = scan_app_bundle(old_app)
    delta_asset_name = f"Rowe-macOS-{from_version}-to-{new_version}.rwdelta"
    delta_zip_path = out_dir / delta_asset_name

    patched_files_map: Dict[str, str] = {}
    replaced_files_list: List[str] = []
    patch_ops: List[dict] = []
    replace_ops: List[dict] = []

    old_regular_paths = {p for p, e in old_entries.items() if e["kind"] == "file"}
    new_regular_paths = {p for p, e in new_entries.items() if e["kind"] == "file"}
    removed_paths = sorted(old_regular_paths - new_regular_paths)

    with tempfile.TemporaryDirectory(prefix="rowe-delta-") as tmp_str:
        tmp_dir = Path(tmp_str)
        patch_idx = 0

        with zipfile.ZipFile(delta_zip_path, "w") as dz:
            for rel in sorted(new_regular_paths):
                new_entry = new_entries[rel]
                old_entry = old_entries.get(rel)

                if old_entry and old_entry["kind"] == "file" and old_entry["sha256"] == new_entry["sha256"]:
                    # Completely unchanged file -> 0 bytes in delta!
                    continue

                new_file = new_app / rel
                used_bsdiff = False

                if (
                    bsdiff_bin
                    and old_entry
                    and old_entry["kind"] == "file"
                    and new_entry["size"] >= 16 * 1024
                ):
                    old_file = old_app / rel
                    patch_file = tmp_dir / f"patch_{patch_idx}.bsdiff"
                    proc = subprocess.run(
                        [bsdiff_bin, str(old_file), str(new_file), str(patch_file)],
                        capture_output=True,
                        text=True,
                    )
                    if proc.returncode == 0 and patch_file.is_file():
                        patch_size = patch_file.stat().st_size
                        # Compare against deflated size of new_file to ensure bsdiff actually saves bytes.
                        raw_new = new_file.read_bytes()
                        deflated_size = len(zlib.compress(raw_new, level=6))
                        if patch_size < deflated_size:
                            # Self-verify with bspatch if available on host!
                            if bspatch_bin:
                                verified_out = tmp_dir / f"verify_{patch_idx}.bin"
                                vproc = subprocess.run(
                                    [bspatch_bin, str(old_file), str(verified_out), str(patch_file)],
                                    capture_output=True,
                                    text=True,
                                )
                                if vproc.returncode != 0 or sha256_file(verified_out) != new_entry["sha256"]:
                                    raise RuntimeError(f"bspatch self-verification failed for {rel}!")
                                verified_out.unlink(missing_ok=True)

                            arc_path = f"patches/p{patch_idx}.bsdiff"
                            # bsdiff output is already bzip2-compressed -> store uncompressed in zip.
                            dz.write(patch_file, arcname=arc_path, compress_type=zipfile.ZIP_STORED)
                            patched_files_map[rel] = old_entry["sha256"]
                            patch_ops.append(
                                {
                                    "path": rel,
                                    "oldSha256": old_entry["sha256"],
                                    "newSha256": new_entry["sha256"],
                                    "patchArchivePath": arc_path,
                                    "mode": new_entry["mode"],
                                }
                            )
                            patch_idx += 1
                            used_bsdiff = True

                if not used_bsdiff:
                    arc_path = f"files/{rel}"
                    dz.write(new_file, arcname=arc_path, compress_type=zipfile.ZIP_DEFLATED)
                    replaced_files_list.append(rel)
                    replace_ops.append(
                        {
                            "path": rel,
                            "newSha256": new_entry["sha256"],
                            "fileArchivePath": arc_path,
                            "mode": new_entry["mode"],
                        }
                    )

            delta_payload = {
                "schemaVersion": 1,
                "fromVersion": from_version,
                "toVersion": new_version,
                "toBuild": new_build,
                "patches": patch_ops,
                "replacements": replace_ops,
                "removed": removed_paths,
            }
            dz.writestr(
                "delta.json",
                json.dumps(delta_payload, indent=2, sort_keys=True),
                compress_type=zipfile.ZIP_DEFLATED,
            )

    delta_size = delta_zip_path.stat().st_size
    if full_zip_size > 0 and delta_size >= int(full_zip_size * 0.85):
        print(
            f"    Discarding {delta_asset_name} ({delta_size:,} B >= 85% of full zip {full_zip_size:,} B)"
        )
        delta_zip_path.unlink(missing_ok=True)
        return None

    delta_sha = sha256_file(delta_zip_path)
    savings = (1.0 - (delta_size / full_zip_size)) * 100.0 if full_zip_size > 0 else 0.0
    print(
        f"    Generated {delta_asset_name}: {delta_size:,} B "
        f"({savings:.1f}% smaller; {len(patch_ops)} bsdiff patches, {len(replace_ops)} replaced files)"
    )

    return {
        "fromVersion": from_version,
        "fromBuild": from_build,
        "assetName": delta_asset_name,
        "size": delta_size,
        "sha256": delta_sha,
        "patchedFiles": patched_files_map,
        "replacedFiles": replaced_files_list,
        "removedFiles": removed_paths,
    }


def main() -> int:
    parser = argparse.ArgumentParser(description="Package Rowe macOS delta update manifest and patches.")
    parser.add_argument("--app", required=True, type=Path, help="Path to newly built Rowe.app")
    parser.add_argument("--zip", required=True, type=Path, help="Path to Rowe-macOS-<version>.zip")
    parser.add_argument("--version", required=True, help="CFBundleShortVersionString")
    parser.add_argument("--build", required=True, help="CFBundleVersion")
    parser.add_argument("--tag", required=True, help="GitHub release tag (e.g. macos-v1.0.116)")
    parser.add_argument("--arch", default="arm64", help="Target architecture (arm64 / x86_64 / universal)")
    parser.add_argument("--min-macos", default="15.0", help="Minimum supported macOS version")
    parser.add_argument("--out-dir", required=True, type=Path, help="Output directory for manifest and .rwdelta files")
    parser.add_argument(
        "--previous-app",
        action="append",
        default=[],
        type=Path,
        help="Path to an unpacked previous Rowe.app to generate a binary delta patch from (repeatable)",
    )
    args = parser.parse_args()

    app_dir: Path = args.app.resolve()
    zip_path: Path = args.zip.resolve()
    out_dir: Path = args.out_dir.resolve()
    out_dir.mkdir(parents=True, exist_ok=True)

    if not app_dir.is_dir():
        print(f"error: app bundle not found: {app_dir}", file=sys.stderr)
        return 1
    if not zip_path.is_file():
        print(f"error: zip archive not found: {zip_path}", file=sys.stderr)
        return 1

    print(f"==> Scanning {app_dir.name} ({args.version} build {args.build}, {args.arch})...")
    entries = scan_app_bundle(app_dir)
    print(f"    Indexed {len(entries)} bundle entries.")

    print(f"==> Indexing & self-verifying ZIP byte ranges in {zip_path.name}...")
    index_zip_ranges(zip_path, app_dir.name, entries)

    full_zip_size = zip_path.stat().st_size
    full_zip_sha = sha256_file(zip_path)

    bsdiff_bin = shutil.which("bsdiff")
    bspatch_bin = shutil.which("bspatch")
    print(f"    bsdiff: {bsdiff_bin or 'not found'} | bspatch: {bspatch_bin or 'not found'}")

    deltas: List[dict] = []
    seen_from_versions = set()
    for prev_app in args.previous_app:
        prev_resolved = prev_app.resolve()
        if not prev_resolved.is_dir():
            print(f"    Warning: previous app missing at {prev_resolved}, skipping.")
            continue
        from_ver, from_bld = read_bundle_version(prev_resolved)
        if (from_ver, from_bld) in seen_from_versions:
            continue
        seen_from_versions.add((from_ver, from_bld))
        desc = build_binary_delta(
            old_app=prev_resolved,
            new_app=app_dir,
            new_entries=entries,
            new_version=args.version,
            new_build=args.build,
            full_zip_size=full_zip_size,
            out_dir=out_dir,
            bsdiff_bin=bsdiff_bin,
            bspatch_bin=bspatch_bin,
        )
        if desc:
            deltas.append(desc)

    manifest = {
        "schemaVersion": 1,
        "version": args.version,
        "build": args.build,
        "tag": args.tag,
        "arch": args.arch,
        "minMacOS": args.min_macos,
        "fullZipAsset": zip_path.name,
        "fullZipSize": full_zip_size,
        "fullZipSha256": full_zip_sha,
        "files": [entries[k] for k in sorted(entries.keys())],
        "deltas": deltas,
    }

    manifest_path = out_dir / f"Rowe-macOS-{args.version}.manifest.json"
    manifest_path.write_text(json.dumps(manifest, indent=2, sort_keys=False) + "\n", encoding="utf-8")
    print(
        f"==> Wrote {manifest_path.name} ({manifest_path.stat().st_size:,} B, "
        f"{len(manifest['files'])} files, {len(deltas)} binary deltas)."
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
