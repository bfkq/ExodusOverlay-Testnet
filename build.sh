#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$ROOT"
mkdir -p build-output packages
exec > >(tee "$ROOT/build.log") 2>&1

if [[ -z "${THEOS:-}" || ! -d "$THEOS/makefiles" ]]; then
  echo "THEOS must point to a complete Theos checkout." >&2
  exit 1
fi

if [[ ! -x "$THEOS/vendor/dm.pl/dm.pl" || ! -d "$THEOS/vendor/include" || ! -d "$THEOS/vendor/lib" ]]; then
  echo "Theos packaging submodules are missing; initialize the pinned submodules before packaging." >&2
  exit 1
fi

MAKE_BIN="$(command -v gmake || command -v make || true)"
if [[ -z "$MAKE_BIN" ]]; then
  echo "GNU Make is required (install it with Homebrew as 'make')." >&2
  exit 1
fi

echo "== Install and verify pinned JavaScript dependencies =="
npm ci --ignore-scripts --no-audit --no-fund

echo "== Build restricted browser wallet bundle =="
npm run build:web
cp node_modules/ethers/LICENSE.md layout/Library/Frameworks/ExodusOverlay.bundle/ethers.LICENSE.md

echo "== Compile and package rootless tweak =="
"$MAKE_BIN" clean
find packages -maxdepth 1 -type f -name '*.deb' -delete
"$MAKE_BIN" package FINALPACKAGE=1 THEOS_PACKAGE_SCHEME=rootless

shopt -s nullglob
packages_found=(packages/*.deb)
if [[ ${#packages_found[@]} -ne 1 ]]; then
  echo "Expected exactly one .deb, found ${#packages_found[@]}." >&2
  exit 1
fi

cp "${packages_found[0]}" build-output/ExodusOverlay.deb
echo "== Extract and verify package =="
python3 scripts/verify_package.py \
  build-output/ExodusOverlay.deb \
  --output-dir build-output \
  --report build-output/verification.txt

echo "== Build complete =="
echo "Package: $ROOT/build-output/ExodusOverlay.deb"
echo "Mach-O:  $ROOT/build-output/ExodusOverlay.dylib"
