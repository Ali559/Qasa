# iOS VPN tunnel Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** A real WireGuard tunnel on iOS at full parity with Android: on-device key, handshake-based phases, region picker, data meter, kill switch, auto-connect on untrusted Wi-Fi.

**Architecture:** A new packet tunnel extension `QasaTunnel` owns the VPN session. It calls the VPN API itself, runs wireguard-go through WireGuardKit's `WireGuardAdapter`, monitors handshakes and the server, and publishes its state to the app group. The app only installs and drives one `NETunnelProviderManager`, sets on-demand rules, and draws the state. wireguard-go is prebuilt by `make ios-wg` into a gitignored xcframework, the same pattern as `make ios-ffi`.

**Tech Stack:** Swift 6 / SwiftUI, NetworkExtension, wireguard-apple (WireGuardKit) at a pinned tag, Go (only for `make ios-wg`), CryptoKit Curve25519 for keys, Swift Testing.

**Spec:** `docs/superpowers/specs/2026-12-09-ios-vpn-tunnel-design.md`

## Global Constraints

- iOS 17.0 deployment target (`IPHONEOS_DEPLOYMENT_TARGET = 17.0`), team `R6H3Y7XP76`.
- New bundle id `alibarznji.qasa.tunnel`; entitlement `com.apple.developer.networking.networkextension = [packet-tunnel-provider]` on app and extension; `com.apple.developer.networking.wifi-info` on the app; the extension gets app group `group.alibarznji.qasa` and keychain group `$(AppIdentifierPrefix)alibarznji.qasa.shared`.
- Endpoints and fields exactly as Android's `ApiModels.kt` (`VPNConnectRequest`, `VPNConnectResponse`, `VPNWireGuardConfig`, `VPNNodeRef`, `VPNNode`, `VPNNodesResponse`, `VPNUsage`, `VPNStatusResponse`, `VPNDisconnectResponse`). No server changes.
- Timings from Android: monitor every 2 s, server check every 30 s, handshake fresh < 3 min, `vpn.noHandshake` after 45 s with no fresh handshake, 1 automatic reconnect.
- Allowed IPs default `["0.0.0.0/0", "::/0"]`, keepalive default 25, client address gets `/32` unless it already has a prefix.
- The extension never reads vault keys. VPN token copy and WireGuard key: `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`. Vault items keep `WhenUnlockedThisDeviceOnly`.
- Kill switch permanent failure = blocked state, never stop (avoids the on-demand restart loop).
- Every user-visible string goes through `l10n/strings.json` (en/ar/ckb) and `python3 l10n/generate.py`; reuse existing `vpn.*` keys.
- `WireGuardGo.xcframework` is gitignored; vendored WireGuardKit sources are committed with their MIT license.
- Design rules: `python3 design/check.py` keeps passing (app sheets, no Cancel).

## Review Focus

1. **Upgrading users already signed in** have a license token but no VPN copy: the app must write the copy at launch, or the first on-demand start fails. Test in Task 4.
2. **Disconnecting by hand with the kill switch on** must not reconnect straight away (on-demand off until the user connects again). Test in Task 4 (rules builder).
3. **Extension started from iOS Settings with no token copy or no key** must go blocked with a reason, not crash or loop. Test in Task 2 (`VPNDecisions.startPrecondition`).
4. **Sign-out / delete account while the tunnel is blocked** must remove the iOS VPN profile so the phone gets internet back. Test in Task 4 (forget sequence on a fake manager).
5. **Trusted network list with kill switch also on**: kill switch's any-interface rule wins. Test in Task 4 (rules builder).

---

### Task 1: `make ios-wg` builds wireguard-go and vendors WireGuardKit

**Files:**
- Create: `apps/ios/scripts/build-wireguard.sh`
- Create: `apps/ios/Vendor/WireGuardKit/` (copied by the script from wireguard-apple `Sources/WireGuardKit`, `Sources/WireGuardKitC`, `Sources/Shared/Model` as needed by `WireGuardAdapter`, plus `COPYING`)
- Modify: `Makefile` (target `ios-wg`, help line), `apps/ios/.gitignore` (`Frameworks/WireGuardGo.xcframework/`)

**Interfaces:**
- Produces: `apps/ios/Frameworks/WireGuardGo.xcframework` with slices `ios-arm64` and `ios-arm64-simulator`, exposing module `WireGuardKitGo` (`wgTurnOn`, `wgTurnOff`, `wgSetConfig`, `wgGetConfig`, `wgBumpSockets`, `wgDisableSomeRoamingForBrokenMobileSemantics`, `wgVersion`, `wgSetLogger`); Swift sources for `WireGuardAdapter`, `TunnelConfiguration`, `InterfaceConfiguration`, `PeerConfiguration`, `PrivateKey`, `PublicKey`, `IPAddressRange`, `Endpoint`, `DNSServer`.

- [ ] **Step 1:** Script pins `WG_APPLE_TAG` (latest wireguard-apple release tag; write it in the script), clones into a temp dir, runs the Go build in `Sources/WireGuardKitGo` for `GOOS=ios GOARCH=arm64` with `-buildmode=c-archive` for the device SDK and the simulator SDK (CGO_CFLAGS with `-isysroot $(xcrun --sdk iphoneos|iphonesimulator --show-sdk-path) -target arm64-apple-ios17.0[-simulator]`), then `xcodebuild -create-xcframework` with `wireguard.h` + a `module.modulemap` (`module WireGuardKitGo { header "wireguard.h" link "wg-go" export * }`). Then it rsyncs the Swift/C sources into `Vendor/WireGuardKit`, replacing `import WireGuardKitGo` usage unchanged.
- [ ] **Step 2:** Run `make ios-wg`. Expected: `built .../WireGuardGo.xcframework`, and `ls apps/ios/Frameworks/WireGuardGo.xcframework` shows both slices.
- [ ] **Step 3:** Commit (script, Makefile, .gitignore, Vendor sources). Message: `iOS VPN: make ios-wg builds wireguard-go; vendor WireGuardKit`.

### Task 2: Shared VPN core (models, logic, keychain, state, API)

**Files:**
- Create folder `apps/ios/SharedVPN/` as a new `PBXFileSystemSynchronizedRootGroup`, member of targets `qasa` and (Task 3) `QasaTunnel`:
  - `VPNModels.swift`: the Codable structs from Global Constraints, field names as JSON (snake_case properties, like the existing `APIModels.swift`), defaults as Android.
  - `VPNLogic.swift`: pure functions in `nonisolated enum VPNLogic`.
  - `VPNKeychain.swift`: VPN token copy + WireGuard key.
  - `VPNSharedState.swift`: app-group JSON.
  - `VPNAPI.swift`: the four calls.
- Delete: the VPN structs in `apps/ios/qasa_ios/Services/Network/APIModels.swift:277-304` (moved).
- Test: `apps/ios/qasaTests/VPNLogicTests.swift`

**Interfaces (Produces):**
```swift
enum VPNPhase: String, Codable { case disconnected, connecting, connected, blocked }
enum VPNBlockReason: String, Codable { case sessionEnded, noServers, notSignedIn, networkError }

nonisolated enum VPNLogic {
    static let handshakeFresh: TimeInterval = 180
    static let noHandshakeWarn: TimeInterval = 45
    static let maxAutoReconnects = 1
    static func withPrefix(_ ip: String) -> String
    /// lastHandshake nil or 0 = never.
    static func phase(lastHandshake: Date?, tunnelUpSince: Date, now: Date) -> (phase: VPNPhase, warnNoHandshake: Bool)
    enum ServerVerdict: Equatable { case keep, reconnect, block(VPNBlockReason) }
    static func verdict(status: Result<VPNStatusResponse, VPNAPIError>, reconnectsLeft: Int) -> ServerVerdict
    static func startPrecondition(token: String?, hasKey: Bool) -> VPNBlockReason?   // nil = may start
}
enum VPNAPIError: Error, Equatable { case unauthorized, forbidden, badRequest, http(Int), network, decoding }

nonisolated enum VPNKeychain {
    static var token: String? { get set }            // AfterFirstUnlockThisDeviceOnly, shared group
    static func privateKey() -> Data                 // 32 bytes, created on first use (CryptoKit Curve25519.KeyAgreement)
    static func publicKeyBase64() -> String
    static func clear()                              // token + key
}

struct VPNSharedState: Codable, Equatable {
    var phase: VPNPhase = .disconnected
    var nodeId: String?; var nodeName: String?; var city: String?; var assignedIP: String?
    var usage: VPNUsage?; var lastError: VPNBlockReason?; var warnNoHandshake = false
    static func load() -> VPNSharedState; func save()   // app group "vpn-state.json"
}
nonisolated enum VPNSettings {                        // app group UserDefaults
    static var nodeId: String? { get set }
    static var trustedSSIDs: [String] { get set }
}

struct VPNAPI {
    var session: URLSession = .shared
    func connect(publicKey: String, nodeId: String?) async throws(VPNAPIError) -> VPNConnectResponse   // 400 with nodeId → clears VPNSettings.nodeId, retries with nil once
    func status() async throws(VPNAPIError) -> VPNStatusResponse
    func nodes() async throws(VPNAPIError) -> [VPNNode]
    func disconnect() async                            // best effort, 404 ignored
}
```
URLs: reuse the paths in `QasaConfig.vpn*URL`; move those four URL constants into `SharedVPN/VPNAPI.swift` (or a `VPNEndpoints` enum there) and point `QasaConfig` at them, since the extension can't see `qasa_ios`.

- [ ] **Step 1: Write the failing tests** in `qasaTests/VPNLogicTests.swift` (Swift Testing, `@testable import qasa`):
  - `withPrefix("10.8.0.2") == "10.8.0.2/32"`, `withPrefix("10.8.0.2/24") == "10.8.0.2/24"`.
  - `phase`: handshake 10 s ago → `.connected, warn false`; no handshake, up 20 s → `.connecting, false`; no handshake, up 50 s → `.connecting, true`; handshake 200 s ago, up 10 min → `.connecting, true`.
  - `verdict`: `.success(connected: true)` → `.keep`; `.failure(.unauthorized)` and `.failure(.forbidden)` → `.block(.sessionEnded)`; `.failure(.network)` → `.keep`; `.success(connected: false)` with 1 left → `.reconnect`, with 0 left → `.block(.sessionEnded)`.
  - `startPrecondition(token: nil, hasKey: true) == .notSignedIn`; `(token: "t", hasKey: true) == nil`.
  - Decoding: a JSON fixture with only `endpoint`, `server_public_key`, `client_ip` decodes to `allowed_ips == ["0.0.0.0/0", "::/0"]`, `persistent_keepalive == 25`, `dns == []`.
  - `VPNKeychain.publicKeyBase64()` decodes to 32 bytes and equals `Curve25519.KeyAgreement.PrivateKey(rawRepresentation: privateKey()).publicKey.rawRepresentation`.
- [ ] **Step 2:** Run `xcodebuild test -project apps/ios/qasa.xcodeproj -scheme qasa -destination 'platform=iOS Simulator,name=iPhone 17 Pro' -only-testing:qasaTests/VPNLogicTests`. Expected: FAIL (types missing).
- [ ] **Step 3:** Implement the files above. Add the `SharedVPN` group to the `qasa` target in `project.pbxproj` like `SharedAutofill` (new `PBXFileSystemSynchronizedRootGroup`, listed in the main group and in the target's `fileSystemSynchronizedGroups`). Update existing call sites of the moved structs (`VPNService.swift`, `VPNView.swift`, `HomeCards.swift`).
- [ ] **Step 4:** Run the same test command. Expected: PASS. Also run the full `qasaTests` and confirm nothing else broke (the known flaky `VaultSyncTests.deletedItemsNeverAppearInReads` excepted).
- [ ] **Step 5:** Commit: `iOS VPN: shared models, logic, keychain and API`.

### Task 3: `QasaTunnel` packet tunnel extension

**Files:**
- Create: `apps/ios/QasaTunnel/PacketTunnelProvider.swift`, `TunnelSession.swift`, `Info.plist`, `QasaTunnel.entitlements`
- Modify: `apps/ios/qasa.xcodeproj/project.pbxproj` (new app-extension target, embedded in `qasa` via the existing "Embed Foundation Extensions" phase; synchronized groups `QasaTunnel`, `SharedVPN`, and `Vendor/WireGuardKit`; links `WireGuardGo.xcframework`, `NetworkExtension.framework`; same build settings shape as `QasaCredentialProvider`)
- Test: `apps/ios/qasaTests/TunnelConfigTests.swift` only if the config conversion is placed in `SharedVPN` (see Step 3); otherwise covered by Task 2's tests.

**Interfaces:**
- Consumes: everything from Task 2; `WireGuardAdapter(with:logHandler:)`, `adapter.start(tunnelConfiguration:)`, `adapter.update(tunnelConfiguration:)`, `adapter.stop`, `adapter.getRuntimeConfiguration` (parse `last_handshake_time_sec`).
- Produces (IPC, app → extension via `sendProviderMessage`, JSON):
  - `{"op":"state"}` → `VPNSharedState` JSON
  - `{"op":"switch","nodeId":String?}` → `VPNSharedState` JSON after the move
- Produces: `NEPacketTunnelProvider` subclass `PacketTunnelProvider` (Info.plist `NSExtensionPrincipalClass = $(PRODUCT_MODULE_NAME).PacketTunnelProvider`, `NSExtensionPointIdentifier = com.apple.networkextension.packet-tunnel`).

- [ ] **Step 1: `TunnelSession` (actor)** owns: connect (precondition → `VPNAPI.connect` → build `TunnelConfiguration` from `VPNWireGuardConfig` + private key: interface address `withPrefix(client_ip)`, DNS, one peer with server key, endpoint, allowed IPs, keepalive), monitor loop (2 s runtime handshake → `VPNLogic.phase`; every 15th tick `VPNAPI.status` → `VPNLogic.verdict`), reconnect (connect again + `adapter.update`), and `block(reason)`: stops the peer by applying a `TunnelConfiguration` with no peers (network settings stay, so all traffic stays routed in and dropped), writes `phase = .blocked, lastError = reason`. Every change saves `VPNSharedState`.
- [ ] **Step 2: `PacketTunnelProvider`**: `startTunnel` runs the session's connect; failure before the adapter starts → still complete start with blocked settings (so on-demand doesn't loop) and blocked state. `stopTunnel(with reason)`: stop adapter; call `VPNAPI.disconnect()` only for `.userInitiated`, `.configurationRemoved`, `.configurationDisabled`, `.providerFailed`; then save `phase = .disconnected`. `handleAppMessage` answers the IPC above. `wake` → `adapter` resumes as upstream does.
- [ ] **Step 3:** Debug builds: no exclusions (spec: debug uses the live API).
- [ ] **Step 4:** Build both slices without signing: `xcodebuild build -project apps/ios/qasa.xcodeproj -scheme qasa -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO` and the same with `-destination 'generic/platform=iOS Simulator'`. Expected: `BUILD SUCCEEDED`, and `qasa.app/PlugIns/QasaTunnel.appex` exists in the build products.
- [ ] **Step 5:** Commit: `iOS VPN: QasaTunnel packet tunnel extension`.

### Task 4: App side `VPNService` on `NETunnelProviderManager`

**Files:**
- Rewrite: `apps/ios/qasa_ios/Services/VPN/VPNService.swift`
- Create: `apps/ios/qasa_ios/Services/VPN/VPNOnDemand.swift` (pure rules builder)
- Modify: `apps/ios/qasa_ios/qasa.entitlements` (network extension + wifi-info), `Services/License/LicenseManager.swift:56,63` (write/clear `VPNKeychain.token` alongside `licenseToken`), `Services/Account/AccountDeletion.swift` `eraseThisDevice` and every other path that sets `licenseToken = nil` (grep for it: sign-out, clear local data) also `await VPNService.shared.forget()`, `Services/AppSession.swift` launch (copy `licenseToken` into `VPNKeychain.token` if missing)
- Test: `apps/ios/qasaTests/VPNOnDemandTests.swift`, `apps/ios/qasaTests/VPNServiceTests.swift`

**Interfaces:**
- Produces:
```swift
struct VPNOnDemandRuleSpec: Equatable { enum Action { case connect, ignore } ; var action: Action; var wifiOnly: Bool; var ssids: [String] }
nonisolated enum VPNOnDemand {
    /// nil = on-demand off. Order matters: first match wins.
    static func rules(killSwitch: Bool, autoConnect: Bool, trustedSSIDs: [String], userStopped: Bool) -> [VPNOnDemandRuleSpec]?
    static func makeRules(_ specs: [VPNOnDemandRuleSpec]) -> [NEOnDemandRule]
}
protocol VPNManaging { func loadOrCreate() async throws; func save(onDemand: [NEOnDemandRule]?, includeAllNetworks: Bool) async throws
    func start() throws; func stop(); func remove() async throws; func send(_ op: [String: String?]) async -> VPNSharedState? }
@Observable @MainActor final class VPNService {
    static let shared: VPNService
    private(set) var state: VPNSharedState; private(set) var isBusy: Bool; private(set) var nodes: [VPNNode]; private(set) var permissionDenied: Bool
    func connect() async; func disconnect() async; func selectNode(_ id: String?) async; func loadNodes() async
    func refresh() async                // polls the extension (or app group when not running)
    func trustCurrentNetwork() async; func untrust(_ ssid: String) async
    func setKillSwitch(_ on: Bool) async; func setAutoConnect(_ on: Bool) async
    func forget() async                 // stop, disconnect API, VPNKeychain.clear(), VPNSettings reset, manager.remove()
}
```
- `rules` truth table (these are the tests):
  - all off → `nil`
  - `userStopped: true` → `nil` regardless of switches
  - kill switch on → `[connect(any)]` (trusted list ignored)
  - auto-connect on, trusted `["Home"]` → `[ignore(wifi, ["Home"]), connect(wifi)]`
  - auto-connect on, no trusted → `[connect(wifi)]`
- `includeAllNetworks` = kill switch.
- `disconnect()` sets `userStopped` (persisted in `VPNSettings`), saves with on-demand off, stops. `connect()` clears it.
- [ ] **Step 1: Write failing tests**: the truth table above; `VPNServiceTests` with a fake `VPNManaging`: `forget()` calls stop then `remove()` and clears `VPNKeychain.token`; launch copy: with `VaultKeychainStore.licenseToken = "t"` and `VPNKeychain.token = nil`, `AppSession`'s copy step sets it to `"t"`; `disconnect()` with kill switch on saves `onDemand == nil`.
- [ ] **Step 2:** Run `-only-testing:qasaTests/VPNOnDemandTests -only-testing:qasaTests/VPNServiceTests`. Expected: FAIL.
- [ ] **Step 3:** Implement. First `start()` triggers iOS's "Add VPN configuration" prompt through `saveToPreferences`; a refusal (`NEVPNError.configurationReadWriteFailed` / permission) sets `permissionDenied` → `vpn.permissionDenied`. `trustCurrentNetwork` uses `NEHotspotNetwork.fetchCurrent()`; no SSID → no-op.
- [ ] **Step 4:** Run tests. Expected: PASS. Rebuild (Task 3 Step 4 commands). Expected: `BUILD SUCCEEDED`.
- [ ] **Step 5:** Commit: `iOS VPN: app drives the tunnel through NETunnelProviderManager`.

### Task 5: VPN screen and Home card at Android parity

**Files:**
- Modify: `apps/ios/qasa_ios/Views/VPNView.swift`, `apps/ios/qasa_ios/Views/Home/HomeCards.swift`
- Create: `apps/ios/qasa_ios/Views/VPN/VPNServerSheet.swift`, `apps/ios/qasa_ios/Views/VPN/VPNTrustedNetworksSheet.swift`
- Modify: `l10n/strings.json` (+ `python3 l10n/generate.py`)

**Interfaces:** Consumes `VPNService` from Task 4. Reference for layout and behaviour: Android `screens/vpn/VPNScreen.kt`, `VpnPanels.kt` (`VpnServerSheet`), `VpnWidgets.kt` (data meter).

- [ ] **Step 1:** Dial uses `state.phase` (`.connecting` → `vpn.connecting`; `.blocked` → error colour with `vpn.sessionEnded` / `vpn.noServers` / `vpn.networkError` and a "Turn off VPN" action calling `disconnect()`). `warnNoHandshake` shows `vpn.noHandshake`.
- [ ] **Step 2:** Server row opens `VPNServerSheet` (app's own sheet per design rule 6a): auto-select row (`vpn.autoSelect`, `vpn.autoSelectSub`), then nodes with city, name and `vpn.serverLoad`; empty → `vpn.noServers`. Selection calls `selectNode`.
- [ ] **Step 3:** Data meter card: `vpn.dataThisMonth`, `vpn.dataUsedFmt` (used / quota GB), `vpn.throttledFmt` when `usage.throttled`.
- [ ] **Step 4:** Kill switch and Auto-connect toggles call `setKillSwitch` / `setAutoConnect` (drop the `@AppStorage` bindings; state lives in `VPNSettings`). Under Auto-connect: "Trust this network" and "Trusted networks" row opening `VPNTrustedNetworksSheet` (list with remove, empty state). New keys: `vpn.trustThisNetwork`, `vpn.trustedNetworks`, `vpn.trustedNetworksEmpty`, `vpn.removeTrusted`, `vpn.turnOff`, `vpn.autoConnectWifiSub` (iOS wording: "Connects on Wi-Fi networks you haven't marked as trusted"), each in en/ar/ckb.
- [ ] **Step 5:** Home card shows the same phase/blocked text.
- [ ] **Step 6:** Run `python3 l10n/generate.py --check` and `python3 design/check.py`. Expected: both exit 0. Build for the simulator and screenshot the VPN screen (light/dark, en/ar) with the extension absent from the simulator; the UI must still render with phase `.disconnected`.
- [ ] **Step 7:** Commit: `iOS VPN: server picker, data meter, trusted networks, blocked state`.

### Task 6: Docs

**Files:** `ARCHITECTURE.md` (§4.12: iOS line replaces "Pending" iOS part; node throttling stays pending), `docs/server-followups-plan.md` (`vpn-tunnel` todo text), `apps/ios/TODO.md` (device checklist from the spec's Testing section, plus `includeAllNetworks` side effects check), `apps/ios/qasa_ios/README.md` (`make ios-wg` after clone).

- [ ] **Step 1:** Edit the four files.
- [ ] **Step 2:** Commit: `iOS VPN: docs`.
