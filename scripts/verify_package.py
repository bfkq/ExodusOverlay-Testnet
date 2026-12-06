#!/usr/bin/env python3
"""Extract and verify the rootless Debian package and its Mach-O payload."""

from __future__ import annotations

import argparse
import hashlib
import json
import re
import plistlib
import shutil
import subprocess
import tempfile
from pathlib import Path


PACKAGE = "com.venice.exodusoverlay.testnet"
ARCH = "iphoneos-arm64"
DYLIB_RELATIVE = Path(
    "var/jb/Library/MobileSubstrate/DynamicLibraries/ExodusOverlay.dylib"
)
FILTER_RELATIVE = Path(
    "var/jb/Library/MobileSubstrate/DynamicLibraries/ExodusOverlay.plist"
)
BUNDLE_RELATIVE = Path("var/jb/Library/Frameworks/ExodusOverlay.bundle")
REQUIRED_RESOURCES = (
    "Info.plist",
    "overlay.html",
    "overlay.css",
    "overlay.js",
    "wallet-runtime.js",
    "ethers.LICENSE.md",
)
ROOT = Path(__file__).resolve().parents[1]
SEPOLIA_RPC = "https://ethereum-sepolia-rpc.publicnode.com"


def command(*args: str) -> str:
    result = subprocess.run(args, check=True, text=True, capture_output=True)
    return result.stdout.strip()


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("package", type=Path)
    parser.add_argument("--output-dir", type=Path, required=True)
    parser.add_argument("--report", type=Path, required=True)
    args = parser.parse_args()

    package = args.package.resolve()
    if not package.is_file() or package.read_bytes()[:8] != b"!<arch>\n":
        raise SystemExit("Input is not a Debian ar archive")

    metadata = {
        key: command("dpkg-deb", "--field", str(package), key)
        for key in ("Package", "Version", "Architecture", "Description")
    }
    if metadata["Package"] != PACKAGE:
        raise SystemExit(f"Unexpected package name: {metadata['Package']}")
    if metadata["Architecture"] != ARCH:
        raise SystemExit(f"Unexpected package architecture: {metadata['Architecture']}")

    args.output_dir.mkdir(parents=True, exist_ok=True)
    checks: list[str] = [
        f"DEB archive: valid ({package.stat().st_size} bytes)",
        f"Package: {metadata['Package']}",
        f"Version: {metadata['Version']}",
        f"Architecture: {metadata['Architecture']}",
    ]

    with tempfile.TemporaryDirectory(prefix="exodusoverlay-package-") as temp:
        root = Path(temp)
        subprocess.run(["dpkg-deb", "--extract", str(package), str(root)], check=True)
        dylib = root / DYLIB_RELATIVE
        filter_plist = root / FILTER_RELATIVE
        bundle = root / BUNDLE_RELATIVE

        if not dylib.is_file() or dylib.stat().st_size < 16_384:
            raise SystemExit("Compiled tweak library is absent or implausibly small")
        file_description = command("file", str(dylib))
        if "Mach-O 64-bit dynamically linked shared library arm64" not in file_description:
            raise SystemExit(f"Unexpected dylib file type: {file_description}")
        architectures = command("lipo", "-archs", str(dylib)).split()
        if architectures != ["arm64"]:
            raise SystemExit(f"Unexpected Mach-O architectures: {architectures}")
        load_header = command("otool", "-hv", str(dylib))
        header_line = next(
            (line for line in load_header.splitlines() if line.lstrip().startswith("MH_MAGIC")),
            "",
        )
        header_fields = header_line.split()
        file_type = header_fields[4] if len(header_fields) > 4 else ""
        if file_type not in {"DYLIB", "MH_DYLIB"}:
            raise SystemExit(f"Mach-O file is not marked as a dynamic library: {file_type or 'unknown'}")
        checks.extend(
            [
                f"Mach-O: {file_description}",
                f"Architectures: {' '.join(architectures)}",
                "Mach-O file type: MH_DYLIB",
            ]
        )

        if not filter_plist.is_file():
            raise SystemExit("Tweak filter plist is missing")
        with filter_plist.open("rb") as handle:
            filter_data = plistlib.load(handle)
        bundles = filter_data.get("Filter", {}).get("Bundles", [])
        if bundles != ["com.exodusmovement.exodus"]:
            raise SystemExit(f"Unexpected tweak process filter: {bundles}")
        checks.append("Tweak filter: com.exodusmovement.exodus")

        for resource in REQUIRED_RESOURCES:
            if not (bundle / resource).is_file():
                raise SystemExit(f"Required resource is missing: {resource}")
        dependency_lock = json.loads((ROOT / "dependencies.lock.json").read_text(encoding="utf-8"))
        expected_bundle_hash = dependency_lock["ethers"]["bundle_sha256"]
        runtime_bundle = (bundle / "wallet-runtime.js").read_bytes()
        actual_bundle_hash = hashlib.sha256(runtime_bundle).hexdigest()
        if actual_bundle_hash != expected_bundle_hash:
            raise SystemExit("Packaged tree-shaken wallet bundle does not match its pinned SHA-256")
        runtime_text = runtime_bundle.decode("utf-8")
        if re.search(r"https?://|wss?://|mainnet|alchemy|infura|publicnode", runtime_text, re.IGNORECASE):
            raise SystemExit("Tree-shaken browser runtime contains a network endpoint or mainnet provider code")
        overlay_html = (bundle / "overlay.html").read_text(encoding="utf-8")
        overlay_js = (bundle / "overlay.js").read_text(encoding="utf-8")
        if "connect-src 'none'" not in overlay_html or re.search(r"https?://|fetch\s*\(|XMLHttpRequest", overlay_js, re.IGNORECASE):
            raise SystemExit("WebView sources permit direct network requests")
        native_source = (ROOT / "Sources/Tweak.m").read_text(encoding="utf-8")
        rpc_urls = re.findall(r"https?://[^\"\s]+", native_source)
        if rpc_urls != [SEPOLIA_RPC]:
            raise SystemExit(f"Unexpected native RPC endpoints: {rpc_urls}")
        if "@\"eth_sendRawTransaction\"" not in native_source:
            raise SystemExit("The authenticated Sepolia broadcast method is missing")
        with (bundle / "Info.plist").open("rb") as handle:
            bundle_info = plistlib.load(handle)
        if bundle_info.get("CFBundlePackageType") != "BNDL":
            raise SystemExit("Resource bundle metadata is invalid")
        checks.append("Resources: HTML, CSS, JavaScript, tree-shaken wallet bundle, and license present")
        checks.append(f"wallet bundle SHA-256: {actual_bundle_hash}")
        checks.append("WebView network: no remote script, fetch API, or provider endpoint")
        checks.append(f"Native RPC endpoint: {SEPOLIA_RPC}")
        checks.append("Resource bundle Info.plist: valid")

        shutil.copy2(dylib, args.output_dir / "ExodusOverlay.dylib")

    report = "\n".join(checks) + "\n"
    args.report.parent.mkdir(parents=True, exist_ok=True)
    args.report.write_text(report, encoding="utf-8")
    print(report, end="")


if __name__ == "__main__":
    main()
