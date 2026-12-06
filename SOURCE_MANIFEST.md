# Source manifest

- `Sources/Tweak.m` — Objective-C runtime hook, in-app overlay window, gesture recognizer, Keychain bridge, and device authentication.
- `layout/Library/Frameworks/ExodusOverlay.bundle/overlay.html` — overlay markup.
- `layout/Library/Frameworks/ExodusOverlay.bundle/overlay.css` — overlay styling.
- `layout/Library/Frameworks/ExodusOverlay.bundle/overlay.js` — Sepolia wallet creation, balance refresh, review flow, and testnet transaction logic.
- `layout/Library/Frameworks/ExodusOverlay.bundle/Info.plist` — resource bundle metadata.
- `ExodusOverlay.plist` — target bundle filter.
- `Makefile`, `control`, and `build.sh` — Theos package configuration.
- `.github/workflows/build.yml` — reproducible Xcode 27 build and package verification workflow.

`ethers.umd.min.js` is retrieved at build time from the pinned ethers.js 6.15.0 CDN distribution.
