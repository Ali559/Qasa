# iOS VPN tunnel: design

Date: 2026-12-09. Status: draft for the owner's approval (questions answered).

## Why

Qasa sells VPN as a Premium feature. Android runs a real WireGuard tunnel; iOS only shows a
VPN screen that calls the API (`apps/ios/qasa_ios/Services/VPN/VPNService.swift` sends
`client_public_key: nil` and opens no tunnel). Production requires the key, so iOS connect
fails today, and the screen's Kill switch and Auto-connect toggles do nothing. The owner
wants iOS at full parity with Android so VPN can ship (and go on the landing page).

## Goals

Match Android (`apps/android/.../vpn/VPNService.kt`, `VpnAutoConnector.kt`,
`screens/vpn/*`) on iOS 17+:

1. A real WireGuard tunnel through a Qasa node, carrying all IPv4 and IPv6 traffic
   (`::/0` stays in allowed IPs so IPv6 is dropped in the tunnel, not leaked).
2. The keypair is made on the device; only the public key is sent to `POST /v1/vpn/connect`.
3. Dial phases: Disconnected → Connecting (tunnel up, no fresh handshake) → Connected
   (handshake in the last 3 minutes). After 45 s without a handshake, show `vpn.noHandshake`.
4. Server check every 30 s: 401/403 ends the session with `vpn.sessionEnded`; a session the
   server ended is reconnected once automatically, then ends with `vpn.sessionEnded`.
5. Region picker (`GET /v1/vpn/nodes`, auto-select or a node, with load); the choice is
   saved; picking while connected moves the tunnel in place. A saved node that answers 400
   falls back to auto-select once and clears the saved choice.
6. Data meter from `usage` (this month's bytes against the quota, throttled state).
7. Auto-connect on untrusted Wi-Fi, and Kill switch ("Block internet if VPN drops").
8. Sign-out / clear device / delete account: tunnel off, server session released, key and
   region forgotten, VPN configuration removed from iOS Settings.
9. Disconnect: tunnel down first, then `POST /v1/vpn/disconnect` (404 is fine; a failure is
   fine, the server ends the session when handshakes stop).

## Non-goals

- Desktop VPN (decided: after v1). Node-side throttling (server work, separate).
- Running in the Simulator: Network Extension packet tunnels need a real iPhone.
- End-to-end testing now: no node exists yet; the owner accepts testing later on a device
  against a throwaway node.
- Changing the server API. iOS uses the same endpoints and fields as Android.

## Anti-goals

- Showing "Connected" when traffic is not actually going through a node.
- Traffic leaking outside the tunnel while the Kill switch is on.
- The extension holding vault keys or the master password. It needs only the WireGuard
  private key and the license token.

## Constraints

- Team R6H3Y7XP76 (paid). New entitlement `com.apple.developer.networking.networkextension`
  = `packet-tunnel-provider` on the app and the new extension; new bundle id
  `alibarznji.qasa.tunnel`; provisioning profiles need regenerating.
- The extension has a ~50 MB memory limit.
- The Xcode project is a hand-maintained `.pbxproj` (four targets today); the new target is
  added the same way as `QasaCredentialProvider`.
- Shared strings come from `l10n/strings.json`; the `vpn.*` keys Android uses (chooseServer,
  autoSelectSub, serverLoad, noServers, dataThisMonth, dataUsedFmt, throttledFmt,
  noHandshake, networkError, sessionEnded, connecting) already exist and are reused.

## Approaches considered

- **A. WireGuardKit, Xcode builds wireguard-go on every build** (the upstream README's
  External Build System target). Proven, but every build and CI machine needs Go and the
  project gains a fragile build target.
- **B. WireGuardKit, wireguard-go prebuilt once by `make ios-wg`** into a gitignored
  `apps/ios/Frameworks/WireGuardGo.xcframework` (device + simulator slices), the same
  pattern as `make ios-ffi` / `QasaFFI.xcframework`. **Picked by the owner.** Same engine as
  Android (wireguard-go), normal builds don't need Go.
- **C. boringtun through the Rust core.** Reuses QasaFFI, but we would write the packet
  loop ourselves, and iOS would run a different engine from Android. Rejected.

## Design

### Pieces

- **`make ios-wg`** (`apps/ios/scripts/build-wireguard-go.sh` or next to the ffi script):
  clones/pins `wireguard-apple` at a tagged commit, builds `libwg-go.a` for `arm64` device
  and `arm64` simulator with the local Go toolchain, packages them with the
  `WireGuardKitGo` headers and module map as `WireGuardGo.xcframework`. Pinned version in
  the script.
- **WireGuardKit Swift sources** (`WireGuardAdapter`, `TunnelConfiguration`, `PrivateKey`
  etc.) come from the same pinned `wireguard-apple`, either as an SPM dependency with the
  Go product swapped for our xcframework, or vendored under `apps/ios/Vendor/WireGuardKit`
  (license: MIT). Builder's call, whichever builds cleanly without the Go target.
- **New target `QasaTunnel`** (packet tunnel provider extension, embedded in the app):
  `PacketTunnelProvider: NEPacketTunnelProvider` wrapping `WireGuardAdapter`.
- **Shared code** in `SharedAutofill/` (already compiled into app and extensions) or a new
  shared folder: the API models for VPN, a small API client for the four VPN calls, the
  WireGuard key store, and the config builder.
- **App side `VPNService`** rewritten around `NETunnelProviderManager`; `VPNView` gains the
  region sheet and data meter; Kill switch / Auto-connect toggles drive the manager.

### Who talks to the API: the extension

iOS can start the tunnel without the app (on-demand rules for Auto-connect and Kill switch,
or from Settings). So the **extension owns the session**:

- `startTunnel`: read key from the shared keychain (make one if missing), read the saved
  node id from the app group, call `POST /v1/vpn/connect` (with the 400 → auto-select
  fallback), build the `TunnelConfiguration`, start `WireGuardAdapter`, set network
  settings (address /32, DNS from config, include routes from allowed IPs).
- While running: every 2 s read the adapter's runtime config for the last handshake;
  every 30 s `GET /v1/vpn/status` (401/403 → stop with "session ended"; server ended
  session → one reconnect, then stop). Phase, node, IP, usage and last error are written
  to the app group and answered over `handleAppMessage` so the app's dial can poll.
- Switching region: the app sends a message `{switch: nodeId}`; the extension calls
  connect and calls `adapter.update(tunnelConfiguration:)` in place.
- `stopTunnel`: stop the adapter, then `POST /v1/vpn/disconnect` (best effort) only for real
  teardowns (user stop, sign-out, config removed, permanent failure). Transient stops
  (`.noNetworkAvailable`, `.superceded`, sleep) keep the server session; the server ends it
  on its own after 5 minutes without handshakes, and the next start reuses or replaces it.
- The license token (`VaultKeychainStore.licenseToken`, already in the shared keychain
  group `AppGroup.keychainAccessGroup`, stored `WhenUnlockedThisDeviceOnly`) and the
  WireGuard key must be readable by the extension, which gets that group. On-demand starts
  happen while the phone is locked, so (owner decided) the extension reads its **own copy**:
  a `vpnLicenseToken` and the WireGuard private key stored
  `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly` in the shared group. The app writes
  the copy whenever it stores or refreshes the license token, and deletes it on sign-out /
  clear device / delete account. Vault keys keep their current `WhenUnlocked` policy.
- The license token lives 30 days (`LICENSE_TTL` in `qasa-core/src/license.rs`) and only the
  app refreshes it. *Builder's call:* the extension does not refresh it; a 401 is treated as
  a permanent failure (below), and opening the app refreshes it.

The app side only: saves/loads the `NETunnelProviderManager` (one, named "Qasa VPN"),
starts/stops it, sets on-demand rules, polls the extension for state while the VPN screen
or Home card is visible, and loads nodes for the picker. The first start shows iOS's own
"Add VPN configuration" prompt; a refusal shows `vpn.permissionDenied`.

### Kill switch

On: on-demand (`isOnDemandEnabled = true`, one `NEOnDemandRuleConnect`, any interface)
brings the tunnel back up; the protocol's `includeAllNetworks = true` blocks traffic while
it is down. Default on (the existing `@AppStorage` default). Disconnecting by hand while
it's on turns on-demand off (otherwise iOS reconnects immediately); the switch stays on for
next time. Known side effects of `includeAllNetworks`: AirDrop, CarPlay and some Apple
services stop working while it's on; upstream WireGuard doesn't use it, so this is the first
thing to try on a device. Permanent failures (owner decided: keep blocking): 401/403, no nodes, or the second
reconnect failing put the extension in a *blocked* state instead of stopping: it keeps the
tunnel's network settings (all traffic routed in, nothing goes out), stops the adapter's
peer, and records the reason in the app group. This avoids iOS restarting it in a loop.
The app shows the reason on the VPN screen and the Home card with the existing
`vpn.sessionEnded` / `vpn.noServers` text and an action to turn the VPN off (which also
turns on-demand off). Opening the app refreshes the license; if Premium is still active,
connecting again works.
Debug builds: the app reaches the production API (as Android's `make android-phone` does);
a local dev API is only reachable with the VPN off. (`excludeLocalNetworks` only applies
with `includeAllNetworks`, so it is not a general exception.)

### Auto-connect on untrusted Wi-Fi (owner decided: all Wi-Fi except trusted)

iOS on-demand rules match Wi-Fi by SSID, not by security type. So when the switch is on:
on-demand gets an `NEOnDemandRuleIgnore` (or Disconnect) for the trusted SSIDs, then an
`NEOnDemandRuleConnect` for `.wiFi`. The VPN screen gets a "Trust this network" action for
the current Wi-Fi (its SSID read with `NEHotspotNetwork.fetchCurrent()`, which needs the
`com.apple.developer.networking.wifi-info` entitlement and an enabled VPN configuration from
this app) and a small list of trusted networks to remove. The list lives in the app group;
changing it re-saves the manager's rules. Disconnecting by hand turns on-demand off until
the user connects again (iOS would otherwise reconnect at once). With Kill switch also on,
the Kill switch's any-interface rule wins (trusted networks still connect). New strings in
`l10n/strings.json` (en/ar/ckb) for the trust action, the list and its empty state, and the
label change from Android's "public or untrusted" wording where it differs.

### Sign-out / clear device / delete account

Existing erase paths call `VPNService.forget()`: stop tunnel, release session, delete key,
clear saved node, `removeFromPreferences()` on the manager.

### Testing

- Unit tests (qasaTests): config builder (`withPrefix`, allowed IPs, DNS, keepalive) from a
  fixture matching Android's `VPNWireGuardConfig`; phase logic (fresh / stale handshake,
  45 s warning) as a pure function; 400 fallback; status → stop/reconnect decision.
- Build: the app with the extension builds for device and simulator; `design/check.py`
  still passes.
- On device later (owner): connect, see the node's IP at an IP-check site, switch region,
  kill switch on airplane-mode toggle, auto-connect on an open Wi-Fi, sign-out removes the
  profile.

## Owner decisions (2026-12-09)

1. Kill switch on and the session ends for good: keep blocking, explain in the app.
2. Locked phone: a separate VPN copy of the token and key, readable after first unlock.
3. Auto-connect: every Wi-Fi except networks the user marks trusted.
4. Engine: approach B. Full Android parity. Device and node testing come later.

## Left to the builder

- SPM vs vendored WireGuardKit sources.
- File layout of shared code, exact IPC message format, polling details.
- How `make ios-wg` pins and fetches `wireguard-apple`.
