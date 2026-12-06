# Source manifest

- `Sources/Tweak.m` — Objective-C tweak entry point, app-window gesture, overlay window, local WKWebView, constrained JavaScript bridge, device-only Keychain, user authentication, fixed Sepolia RPC client, and authorized broadcast operation.
- `layout/Library/Frameworks/ExodusOverlay.bundle/Info.plist` — resource-bundle metadata.
- `layout/Library/Frameworks/ExodusOverlay.bundle/overlay.html` — accessible wallet panel and transaction review markup with a restrictive content security policy.
- `layout/Library/Frameworks/ExodusOverlay.bundle/overlay.css` — responsive dark wallet panel, motion, loading states, and drag behavior styling.
- `layout/Library/Frameworks/ExodusOverlay.bundle/overlay.js` — local wallet generation and derivation, account selection, balance and fee requests, review, authentication-gated signing, and Sepolia transaction flow.
- `layout/Library/Frameworks/ExodusOverlay.bundle/wallet-runtime.js` — build-generated, tree-shaken ethers wallet runtime; its exact SHA-256 is checked after package extraction.
- `Sources/wallet-entry.js` — tree-shaken ethers wallet and transaction APIs exported to the local page.
- `package.json`, `package-lock.json`, and `dependencies.lock.json` — exact JavaScript dependency graph, pinned Theos revision, and compiled wallet-bundle hash.
- `ExodusOverlay.plist` — target bundle filter for `com.exodusmovement.exodus`.
- `Makefile`, `control`, and `build.sh` — rootless iOS arm64 Theos build and Debian package configuration.
- `.github/workflows/build.yml` — macOS hosted build, extraction and binary verification, and artifact upload.
- `scripts/verify_package.py` — `.deb`, control metadata, architecture, Mach-O, resource, wallet-bundle, and filter verification.
