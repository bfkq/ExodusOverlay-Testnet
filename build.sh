#!/usr/bin/env bash
set -euo pipefail

if [[ -z "${THEOS:-}" || ! -d "$THEOS" ]]; then
  echo "THEOS is not set. Install Theos and set THEOS to its directory first." >&2
  exit 1
fi

mkdir -p layout/Library/Frameworks/ExodusOverlay.bundle
curl -fL --retry 3 --retry-delay 2 \
  https://cdn.jsdelivr.net/npm/ethers@6.15.0/dist/ethers.umd.min.js \
  -o layout/Library/Frameworks/ExodusOverlay.bundle/ethers.umd.min.js

MAKE_BIN="$(command -v gmake || command -v make)"
"$MAKE_BIN" clean
"$MAKE_BIN" package FINALPACKAGE=1

echo
echo "Build output: $(ls -1t packages/*.deb | head -n 1)"
echo "This is an IPA-injection payload, not an installable jailbreak package for a stock iPhone."
