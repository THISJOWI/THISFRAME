# AGENTS.md

Native SwiftUI Jellyfin client for iOS/macOS/tvOS/visionOS. No webviews, no third-party deps except the Google Cast SDK (iOS only). Swift 5.10; deployment targets iOS 17 / macOS 14 / tvOS 17 / visionOS 1 (this machine builds with Xcode 27.2).

## Layout

| Path | Owns |
|---|---|
| `Apps/<platform>/` | Thin app entry point, `Info.plist`, entitlements |
| `Apps/tvOS/TopShelf/` | TV Top Shelf extension (series carousel behind the app on the Apple TV home) |
| `Sources/ThisJellyFixCore` | Domain models, Keychain, logging, subtitle/stream/handoff policies. No UI, no network |
| `Sources/ThisJellyFixNetworking` | Jellyfin API clients, server probe, playback plan, subtitles/OpenSubtitles |
| `Sources/ThisJellyFixDiscovery` | Recommenders, download queue, TMDB, *Arr clients |
| `Sources/ThisJellyFixPlayback` | AVFoundation engine, AirPlay state machine, Now Playing |
| `Sources/ThisJellyFixCast` | Google Cast wrapper (iOS only) |
| `Sources/ThisJellyFixFeature` | All SwiftUI views + `DesignSystem/` (MareaTheme tokens) |
| `Tests/<Module>Tests` | XCTest suites mirroring each module |
| `Docs/` | `specs/`, `plans/`, `COMPATIBILITY.md`; `.superpowers/sdd/` holds plan progress |

Two build systems, both real:

- **SwiftPM** (`Package.swift`) — shared modules only. No `ThisJellyFixCast`, no app targets, no assets. **Only place tests run.**
- **XcodeGen** (`project.yml` → `thisjellyfix.xcodeproj`, committed) — apps, assets, Cast, entitlements, signing, the Top Shelf extension.

## Commands

```bash
swift build                 # macOS host, shared modules
swift test                  # 291 XCTest cases (macOS host)
swift test --filter JellyfinLibraryClientTests   # one suite

xcodegen                    # regenerate the Xcode project after editing project.yml
scripts/iphone.sh           # build + install + launch (iPhone; DEVICE_ID=<UDID> to pick)
scripts/ipad.sh
scripts/mac.sh
scripts/appletv.sh
scripts/visionpro.sh
scripts/apple-app.sh hub    # Device Hub (pairing / selecting a destination)

xcodebuild -project thisjellyfix.xcodeproj -scheme thisjellyfix-iOS build     # also -macOS / -tvOS / -visionOS
```

App `PRODUCT_NAME` is `THISFRAME`, so the built bundle is `THISFRAME.app` (scripts rely on this). The scripts build into `.build/DerivedData` (gitignored). To check a simulator build: `xcrun simctl install <udid> <path>/THISFRAME.app` and `xcrun simctl io <udid> screenshot out.png`.

## Gotchas

- **Host `swift build` does not typecheck iOS/tvOS/visionOS branches.** `#if os(iOS)` / `#else` code is invisible to the host build. After touching platform-conditional code, build the affected scheme (`xcodebuild -scheme thisjellyfix-iOS`) — this has caught real regressions.
- **`swift test` only exercises macOS-host code.** The Xcode project has no test targets; do not assume iOS-only paths are covered.
- **XcodeGen steals `Info.plist` files from sources.** Any `Info.plist` under a target's `sources` path is assigned as that target's `INFOPLIST_FILE`, even inside an excluded folder. The Top Shelf plist is therefore `TopShelf-Info.plist`; otherwise the main app is built with the extension's plist (NSExtension in the app, wrong principal class).
- **tvOS app icon** lives in `App Icon & Top Shelf Image.brandassets`, not an `AppIcon.appiconset` (an iOS-style set does nothing on tvOS). Structure: `*.imagestack/<Layer>.imagestacklayer/Content.imageset/<img>.png`. Each stack needs ≥2 layers, and the last layer must be a fully opaque bitmap or actool errors. The home-screen icon is `App Icon - Small` (actool writes `CFBundleIcons → CFBundlePrimaryIcon`); verify with `actool <catalog> --compile /tmp/out --app-icon "App Icon & Top Shelf Image" --target-device tv --output-partial-info-plist /tmp/out/p.plist`.
- **Top Shelf extension**: `TopShelf-tvOS` must be `type: tv-app-extension` in `project.yml`. As a generic `app-extension` it builds but is never invoked as a top shelf (`_NSExtensionMain` instead of `_TVExtensionMain`, no TVServices). It reads server URL/token/user from the shared Keychain, so it needs the same `keychain-access-groups` entitlement as the app.
- **Keychain error -34018** (`errSecMissingEntitlement`, "Error eliminando de Keychain") means the provisioning profile of the running build does not authorize `keychain-access-groups`. Enable Keychain Sharing with group `com.thisjellyfix` on the App IDs, regenerate profiles, reinstall. It is a signing problem, not app logic.
- **Cast**: Google Cast SDK 4.8.6 is pinned in `project.yml` only. `Package.resolved` is gitignored → the first Xcode build needs network. Uses `GoogleCastStatic`, and the target that *links* it (app + `Cast-iOS`) needs `-ObjC`, else ObjC categories are dropped at link time → runtime "unrecognized selector". Import Cast only via `canImport`; it exists on iOS alone.
- **No CI.** The GitHub workflow was removed (commit `8966db0`). Verify locally before claiming done.
- **Secrets**: tokens live only in Keychain (`KeychainStore`, shared access group `com.thisjellyfix`). Never log them — log via `TJFLog`, which redacts `api_key`/`AccessToken` automatically.
- **visionOS**: `AVPlayer.isExternalPlaybackActive` does not exist there; code is wrapped in `#if !os(visionOS)`. Keep those guards intact.
- **Never hand-edit `thisjellyfix.xcodeproj`** — change `project.yml`, run `xcodegen`, commit the regenerated `project.pbxproj` (it is tracked).
- `build/`, `build-cli/`, `DerivedData/`, `.build/`, `.audit/` are local artifacts — do not commit.

## Conventions

- Module boundaries are hard: `Core` = domain only, `Networking` = Jellyfin API only, `Feature` = SwiftUI only.
- Design tokens live in `Sources/ThisJellyFixFeature/DesignSystem/MareaTheme.swift`; prefer them over hardcoded colors (legacy `Color(red:)`/`Color(.cyan)` still linger outside `DesignSystem`).
- Liquid Glass APIs are used only behind `#available(iOS 26, macOS 26, …)`; keep the pre-26 fallbacks working.
- Add or extend tests in `Tests/<Module>Tests` whenever you touch logic.
- Commits are conventional-ish: `feat(player): ...`, `fix(handoff): ...`. Branches: `feat/`, `fix/`, `docs/` off `main`.
- No new third-party dependencies without prior issue approval (Cast on iOS is the sole exception).
