# Exodus Sepolia Test Wallet Overlay

An experimental, rootless iOS tweak that adds a separate disposable Sepolia test wallet to the Exodus app process. It is filtered to `com.exodusmovement.exodus`; it does not connect to, read, or modify Exodus wallet data.

Use it only with an IPA you own or are authorized to modify. This source does not decrypt apps, defeat DRM, bypass signature checks, or grant entitlements. An IPA that is encrypted, protected, incompatible, or not authorized for modification is not made patchable by this project.

## Project contents

- `Sources/Tweak.m` — two-finger long-press hook, overlay window, WebKit bridge, Keychain storage, local authentication, and fixed-endpoint Sepolia RPC client.
- `layout/Library/Frameworks/ExodusOverlay.bundle/` — overlay HTML, CSS, JavaScript, and resource-bundle metadata.
- `ExodusOverlay.plist` — tweak filter for the Exodus bundle identifier.
- `Makefile`, `control`, and `build.sh` — rootless Theos build and Debian package configuration.
- `.github/workflows/build.yml` — pinned macOS CI build, package extraction checks, Mach-O checks, and artifact upload.
- `package.json` and `package-lock.json` — exact ethers.js and esbuild versions plus npm integrity hashes for the full dependency tree.
- `Sources/wallet-entry.js` — tree-shaken wallet/transaction primitives exposed to the overlay.
- `dependencies.lock.json` — pinned Theos revision and wallet bundle hash.
- `scripts/verify_package.py` — Debian metadata, payload, resource, filter, and binary verification.

The build installs exact npm versions with `npm ci`, then tree-shakes only the wallet, transaction, and unit-conversion APIs used by the overlay. The package verifier checks the resulting bundle hash and rejects remote RPC/provider endpoints in the WebView bundle. The browser never loads remote JavaScript; its only RPC endpoint is the fixed Sepolia endpoint in native code.

## Wallet behavior and limits

- Generates a fresh disposable BIP-39 wallet locally on first use. There is no seed or private-key import UI and no phrase display or export.
- Stores the generated phrase in a device-only Keychain item protected by user presence. The operating system uses Face ID or device passcode according to availability. If authentication or Keychain access fails, the wallet stays locked.
- Derives ten account indices from the generated wallet, and exposes only Ethereum Sepolia, chain ID `11155111` (`0xaa36a7`).
- Allows address copy, balance refresh, recipient and amount entry, MAX, gas estimation, transaction review, device authentication, local signing, and Sepolia broadcast.
- Sends read-only JSON-RPC calls through native code to `https://ethereum-sepolia-rpc.publicnode.com`. The RPC bridge accepts only chain ID, balance, gas price, gas estimate, and pending nonce methods.
- After the user confirms the review and authenticates, sends the fully signed public transaction to that Sepolia RPC endpoint for broadcast. A blockchain broadcast necessarily contains the signed transaction envelope. The private key and mnemonic are not included in any request. The endpoint can observe public transaction fields and the device network address.
- Holds the unlocked phrase and derived wallet only in the WebView's active memory and drops their JavaScript references when the overlay closes or the app backgrounds. Memory clearing is best effort; the Keychain copy remains device-only.
- Never queries Exodus Keychain items, databases, memory, wallet APIs, or credentials. It uses a unique Keychain service/account and performs an exact-match query for that item only.
- Has no mainnet endpoint, mainnet selector, token contract path, analytics, telemetry, or third-party script loading.

The local Keychain access control and device authentication use Apple's documented device-only and user-presence controls: [Keychain item accessibility](https://developer.apple.com/documentation/security/restricting-keychain-item-accessibility) and [Local Authentication](https://developer.apple.com/documentation/localauthentication/lacontext). The rootless package scheme follows [Theos rootless build guidance](https://theos.dev/docs/rootless).

This is an experimental test wallet, not an audited wallet product. Use test ETH only.

## Build a genuine `.deb`

### GitHub Actions (Windows-friendly)

The build workflow runs on GitHub's `macos-26` hosted runner and uses the installed Apple SDK plus pinned Theos, ethers.js, and esbuild dependencies. Current hosted runner images and their Xcode contents are listed in the [GitHub runner-images project](https://github.com/actions/runner-images).

1. Open the repository's **Actions** tab.
2. Select **Build Exodus Sepolia overlay** and choose **Run workflow**. Pushes to `main` and pull requests also run the workflow.
3. Wait for **Compile and verify rootless package** to finish successfully.
4. Open that run and download `ExodusOverlay-Sepolia-<commit-sha>` from **Artifacts**.
5. The artifact contains `ExodusOverlay.deb`, `ExodusOverlay.dylib`, `verification.txt`, and `build.log`. GitHub retains it for 30 days.

The workflow checks out source, installs GNU Make/ldid/dpkg, records Xcode and the iPhoneOS SDK versions, checks out Theos at the commit in `dependencies.lock.json`, installs and verifies the npm lockfile, builds the tree-shaken browser runtime, compiles and packages the tweak, extracts the `.deb`, verifies package metadata and required resources, checks that the library is a real arm64 Mach-O `MH_DYLIB`, and uploads the outputs and logs.

### Local macOS build

Install Xcode command-line tools, Homebrew, GNU Make, Node.js 22 or newer with npm, `ldid`, `dpkg`, and `xz`. Install Theos at the commit pinned in `dependencies.lock.json`, then run:

```sh
git clone https://github.com/theos/theos.git "$HOME/theos"
git -C "$HOME/theos" checkout --detach 8167f59de02fd32cf45b16bfcb1330dfa5c9974c
export THEOS="$HOME/theos"
bash build.sh
```

The verified outputs are written to `build-output/`. The standard `packages/` directory also contains Theos's package output. WSL is not a supported iOS build host because it does not include Apple's iPhoneOS SDK; use the macOS workflow if a Mac is unavailable.

## Use the `.deb` with ESign

Building, injecting, signing, and installing are separate operations. A `.deb` is a Debian package; it is not itself an IPA and cannot be installed as a normal iPhone app.

1. Download the `.deb` from a successful GitHub Actions artifact and open it in ESign's file browser so ESign can import it as a tweak.
2. Import an unencrypted, compatible IPA that you own or are authorized to modify. Keep its bundle identifier exactly `com.exodusmovement.exodus`; the tweak filter is limited to that identifier.
3. Open the IPA's signing/injection screen, enable tweak injection, and add `ExodusOverlay.deb`. ESign versions use different labels; select the `.deb` as an injected tweak, not as a standalone app.
4. Before signing, ensure the injected result places both `ExodusOverlay.dylib` and `ExodusOverlay.bundle` inside the target app, with the bundle at `Frameworks/ExodusOverlay.bundle`. The package's rootless `var/jb/` prefix must be mapped by the injector to the app's `Frameworks` and dynamic-library locations. If ESign's injection report or the resulting IPA does not show both payloads and the dylib load entry, stop; installing only the `.deb` or only the `.dylib` will not work.
5. Add `NSFaceIDUsageDescription` to the host app's `Info.plist` before signing. Use a clear string such as `Unlock the disposable Sepolia test wallet`. If the ESign version cannot edit that key, modify the authorized IPA with a compatible plist editor before importing it into ESign.
6. Select your own valid certificate and provisioning profile, sign the modified IPA, and review ESign's signing report. Do not add entitlements your profile does not grant. Signing does not decrypt an encrypted executable or override app restrictions.
7. Install the signed IPA from ESign as a separate step. Trust the signing profile and enable Developer Mode if iOS requests it. Launch the app and hold two fingers on screen for about 0.45 seconds to open or close the overlay.
8. On the first open, the wallet is generated locally. Fund it only with Sepolia test ETH. Check the recipient, amount, fee estimate, and total on the review screen; canceling or failing device authentication leaves the transaction unsent.

ESign supports `.deb` tweak injection in versions that provide that feature, but injector behavior and menus vary. A compatible IPA, successful injection report, and working signed install have not been verified on your particular ESign version or iPhone. A package build alone does not prove an IPA is patchable.

## Troubleshooting

| Symptom | Check |
| --- | --- |
| Workflow fails before compilation | Read the failed Actions step and attached `build.log`; check current macOS runner availability and the pinned Theos checkout. |
| npm install or wallet bundle verification fails | Do not package the output; check `package-lock.json`, the pinned versions, and the bundle SHA-256 in `dependencies.lock.json`. |
| ESign rejects the `.deb` | Confirm the artifact completed all package checks and that ESign's tweak importer supports rootless `iphoneos-arm64` packages. |
| App opens without the overlay | Confirm the host bundle ID is exact, the injection report lists the dylib and bundle, and the host executable has a load entry for the dylib. |
| App crashes immediately | Remove the injected tweak, inspect ESign's signing report and device crash log, then verify that the IPA is compatible and its profile supports its declared capabilities. |
| Overlay opens but its contents are blank | Confirm `Frameworks/ExodusOverlay.bundle` and its `Info.plist`, HTML, CSS, `overlay.js`, and generated `wallet-runtime.js` are present. |
| Authentication is unavailable | Set a device passcode/biometric and add `NSFaceIDUsageDescription` before signing. Authentication failure is intentionally closed. |
| Balance or fee cannot load | Check connectivity and Sepolia RPC availability. Confirm `eth_chainId` returns `0xaa36a7`; no other chain is accepted. |
| Transaction is rejected or pending | Check Sepolia test-ETH balance and fee, then inspect the transaction on a Sepolia explorer. Do not retry until its status is known. |

## Build status

The source and workflow are configured for a real rootless build. Build success, artifact links, and verification results must be taken from a completed GitHub Actions run; no prebuilt or placeholder binary is checked in.
