# Free Launch Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Ship Qasa free for everyone, with no VPN and nothing to buy, in a form the App Store and Google Play can accept.

**Architecture:** One server switch (`QASA_PAID_PLANS`, off by default) gives every account the full feature set except the VPN, and refuses new payments. Each app has a matching compile-time constant that opens the features offline too and removes the plan, upgrade and VPN entry points. Paid code stays in the repo; the VPN service and tunnel extension leave the Android and iOS builds.

**Tech Stack:** Rust (axum, sqlx), Swift/SwiftUI, Kotlin/Compose, Tauri + Vue, Astro.

**Spec:** the decisions made with the owner on 2026-12-31, listed here:

1. Everything Qasa does today is free: 5 devices, Wi-Fi sync, breached-password check.
2. No VPN in the store builds. The code is kept.
3. No Wayl, no in-app purchase, no upgrade screens.
4. Bigger Premium features may come in about a year, so the paid code is not deleted.
5. No new features in this launch. The 12 ideas in `TODO.md` section 0c come after it.
6. Support through FIB goes on the website, not in the apps.

## Global Constraints

- Branch `free-launch` starts at `origin/main`, which already contains the iOS VPN (PR #25). Fetch first: a local `main` can be behind.
- Never commit the owner's other local changes: `.claude/`, `.gitignore`, `reference_video.mp4`, `video_skills/`.
- Text changes land in English, Kurdish (ckb) and Arabic together. New ckb and ar text is a draft for a native speaker.
- iOS tests use an existing simulator with `-parallel-testing-enabled NO`; never clone one.
- Colour tokens and IBM Plex Sans Arabic do not change.
- Deploy the server before releasing any app.

## Review Focus

- **First launch with no internet:** no "Premium", lock or upgrade text anywhere (Tasks 2-4).
- **Licence token older than 30 days, offline:** features stay open, and the licence retry does not spin (Tasks 2-4).
- **An older build that still tries to pay:** the server refuses, and no payment row or Wayl link is created (Task 1).
- **A 6th device:** "device limit" with the list of devices, never "Premium required" (Task 1).
- **Android auto-connect left on from testing:** joining public Wi-Fi starts nothing (Task 3).

---

### Task 1: Server switch

**Files:**
- Modify: `server/crates/qasa-core/src/config.rs`, `server/crates/qasa-core/src/entitlements.rs`
- Modify: `server/crates/qasa-api/src/entitlements.rs`, `admin.rs`, `admin_accounts.rs`, `payments.rs`
- Modify: `server/crates/qasa-worker/src/main.rs`
- Test: `server/crates/qasa-core/src/entitlements.rs`, `server/crates/qasa-api/src/router_tests.rs`

**Interfaces:**
- Produces: `AppConfig.paid_plans: bool`, true only when `QASA_PAID_PLANS=true`
- Produces: `Entitlements::everyone() -> Entitlements`: tier `Premium`, 5 devices, breach on, 10 monitors, `vpn: false`. The tier stays `premium` so tokens keep unlocking builds that are already installed.

- [ ] **Step 1: Create the branch.** `git fetch origin && git switch -c free-launch origin/main`.
- [ ] **Step 2: Write the failing tests.** Add `Api::free()` beside `Api::new()`; `new()` sets `paid_plans: true` so every existing test still covers the paid flow. In `free()`:
  - `everyone_gets_everything_but_the_vpn`: a new account's licence has tier `premium`, `device_limit` 5, and entitlements containing `breach` but not `vpn`.
  - `vpn_connect_is_refused_when_free`: `POST /v1/vpn/connect` returns 403.
  - `payments_are_refused_when_free`: `POST /v1/payments/intents` returns 403, and `payments` has no row for the account.
  - `sixth_device_is_a_device_limit`: 5 registrations succeed; the 6th returns `device_limit_exceeded`; `link_check` returns `device_limit_exceeded`, not `premium_required`.
- [ ] **Step 3: Run them.** `cd server && cargo test`. Expected: the new tests fail. Router tests need `QASA_TEST_DATABASE_URL` pointing at a database whose name ends in `_test`.
- [ ] **Step 4: Implement.**
  - `resolve_entitlements` returns `Entitlements::everyone()` when `paid_plans` is off.
  - `require_active_premium` uses `resolve_entitlements`, then its existing tier and feature checks.
  - `create_intent` returns `ApiError::SubscriptionRequired` before touching the database or a gateway. Webhooks stay on, so an old open payment can still settle.
  - The admin list and account page show `everyone()` limits, and no account is labelled lapsed, when `paid_plans` is off.
  - The worker does not start `subscription_expiry_warnings`, `charge_renewals` or `subscription_renew_failed_notices` when it is off.
- [ ] **Step 5: Run `cargo test` again.** Expected: all pass.
- [ ] **Step 6: Commit.** `Server: every feature free unless QASA_PAID_PLANS is on`

### Task 2: iOS

**Files:**
- Create: `apps/ios/qasa_ios/Services/License/LaunchPlan.swift`
- Modify: `Services/License/LicenseManager.swift`, `Services/AppSession.swift`, `Views/Home/HomeView.swift`, `Views/YouView.swift`, `Views/SettingsView.swift`, `Views/LinkedDevicesView.swift`, `Views/AppShellView.swift`, `Services/VPN/VPNService.swift`, `qasa.entitlements` (all under `apps/ios/qasa_ios/`), and `apps/ios/qasa.xcodeproj/project.pbxproj`
- Test: `apps/ios/qasaTests/LaunchPlanTests.swift`

**Interfaces:**
- Produces: `enum LaunchPlan { static let paidPlans = false; static let vpn = false }`

- [ ] **Step 1: Write the failing tests.** With no stored token, `LicenseManager.shared.isPremium` is true and `deviceLimit` is 5. `YouView.toolPages` does not contain `.vpn`. `PremiumRefreshPolicy.nextCheck` with an expired token and a last attempt of now is at least 15 minutes away.
- [ ] **Step 2: Implement.** `isPremium` returns true when `!LaunchPlan.paidPlans`; the default device limit becomes 5. Move the You page's tool list into `static var toolPages: [AppPage]`. When the constants are off, remove:
  - the Home VPN card and the You VPN row
  - the plan label and upgrade button on You
  - the plan badge and Manage Subscription button in Settings
  - the plan pill in Linked Devices
  - in `AppShellView`, `.vpn` and `.premiumUpgrade` open Home
- [ ] **Step 3: Take the VPN out of the build.** Hiding the screens is not enough: Apple reviews the extension and the entitlement.
  - In `apps/ios/qasa.xcodeproj/project.pbxproj`, remove `QasaTunnel.appex` from "Embed Foundation Extensions" and the app target's dependency on `QasaTunnel`. Keep the target and its files.
  - In `apps/ios/qasa_ios/qasa.entitlements`, remove `com.apple.developer.networking.networkextension`, and `com.apple.developer.networking.wifi-info` if only the VPN's trusted networks use it.
  - With `LaunchPlan.vpn` off, `VPNService` makes no NetworkExtension or server call: `refresh()` and `forget()` return at once, except that `forget()` still clears the VPN's keychain copy of the licence token.
  - Note in `apps/ios/TODO.md` how to put all of this back.
- [ ] **Step 4: Test.** `xcodebuild test -project apps/ios/qasa.xcodeproj -scheme <app scheme from xcodebuild -list> -destination 'platform=iOS Simulator,name=<existing device>' -parallel-testing-enabled NO`. Expected: pass. `deletedItemsNeverAppearInReads` is a known failure in full runs (`TODO.md`).
- [ ] **Step 5: Check the build has no VPN.** `codesign -d --entitlements - <built .app>` shows no `networkextension`, and there is no `QasaTunnel.appex` in `PlugIns/`.
- [ ] **Step 6: Commit.** `iOS: free launch, no plans and no VPN`

### Task 3: Android

**Files:**
- Create: `apps/android/app/src/main/java/alibarznji/qasa/license/LaunchPlan.kt`
- Modify: `apps/android/app/src/main/AndroidManifest.xml`
- Modify, under `apps/android/app/src/main/java/alibarznji/qasa/`: `license/LicenseManager.kt`, `screens/AppSession.kt`, `QasaApp.kt`, `screens/home/HomeScreen.kt`, `screens/shell/YouScreen.kt`, `screens/shell/AppShellScreen.kt`, `screens/settings/main/SettingsProfileCard.kt`, `screens/settings/LinkedDevicesScreen.kt`
- Test: `apps/android/app/src/test/java/alibarznji/qasa/license/LaunchPlanTest.kt`

**Interfaces:**
- Produces: `object LaunchPlan { const val PAID_PLANS = false; const val VPN = false }`

- [ ] **Step 1: Write the failing tests.** `LicenseManager.isPremium` is true and `deviceLimit` is 5 with no token; `AppSession.isPremium` starts true, so no locked card flashes at start; `youToolPages()` does not contain `AppPage.Vpn`.
- [ ] **Step 2: Implement.** Same removals as Task 2, and `QasaApp` does not start `VpnAutoConnector`.
- [ ] **Step 3: Take the VPN service out of the app.** The WireGuard library adds it to the manifest, and Google Play reviews any app that declares one. Add inside `<application>`, with `xmlns:tools` on `<manifest>`:

```xml
<!-- No VPN in the free launch; the WireGuard library would add this. -->
<service
    android:name="com.wireguard.android.backend.GoBackend$VpnService"
    tools:node="remove" />
```

- [ ] **Step 4: Test and check the manifest.** `cd apps/android && ./gradlew testDebugUnitTest assembleRelease`, then search the merged release manifest under `app/build/intermediates` for `VpnService` and `BIND_VPN_SERVICE`. Expected: tests pass, no match.
- [ ] **Step 5: Commit.** `Android: free launch, no plans and no VPN service`

### Task 4: Desktop

**Files:**
- Modify: `apps/desktop/src-tauri/src/account/mod.rs`
- Modify, under `apps/desktop/src/`: `nav.ts`, `screens/Home.vue`, `screens/You.vue`, `screens/settings/Settings.vue`, `screens/settings/LinkedDevices.vue`

**Interfaces:**
- Produces: `const PAID_PLANS: bool = false` in `account/mod.rs`; `export const PAID_PLANS = false` in `nav.ts`

- [ ] **Step 1: Change the tests first.** `offline_bootstrap_keeps_working` asserts `is_premium` is true and `device_limit` is 5. `live_account_flow` drops the purchase and expects 5 devices straight after registering.
- [ ] **Step 2: Implement.** `Account::is_premium()` returns true when `!PAID_PLANS`. Remove the plan chip, the upgrade and Manage Subscription buttons, and the VPN card on Home.
- [ ] **Step 3: Test.** `cd apps/desktop && bunx vitest run && cd src-tauri && cargo test`. Expected: pass.
- [ ] **Step 4: Commit.** `Desktop: free launch, no plans and no VPN card`

### Task 5: Website, privacy policy and docs

**Files:**
- Modify, under `apps/landing/src/`: `i18n.ts`, `components/Landing.astro`, `components/ComingSoon.astro`, `privacy.ts`, `terms.ts`
- Modify: `ARCHITECTURE.md` section 4.4, `docs/deploy.md`, `design/README.md`, `apps/extension/store/listing.md`

- [ ] **Step 1: Pricing.** Replace the two plan cards with one: "Free", 0 IQD, with the current free list plus 5 devices, Wi-Fi sync and the breached-password check. Remove the "How do I pay for Premium?" question, the Wayl line, the Premium pill, and "It's part of Premium".
- [ ] **Step 2: Privacy and terms.** Remove the Payments and VPN sections and every price, plan, Wayl and VPN mention that describes the product today. The stores compare the policy with the app.
- [ ] **Step 3: Docs.** Describe `QASA_PAID_PLANS` in `ARCHITECTURE.md` and `docs/deploy.md`, and the hidden plan and VPN surfaces in `design/README.md`.
- [ ] **Step 4: Check.** Build the site (`bun run build` in `apps/landing`), then `grep -rniE 'premium|wayl|vpn|پریمی|بريميوم' apps/landing/dist --include='*.html'`. Expected: no match.
- [ ] **Step 5: Commit.** `Website and docs: Qasa is free`

### Task 6: FIB support on the website

**Blocked until the owner sends** a FIB payment link or QR image that is safe to publish.

- [ ] **Step 1:** Add a "Support Qasa" block above the footer in `Landing.astro`, in three languages: support is optional and unlocks nothing. No link to it from any app.
- [ ] **Step 2: Commit.** `Website: optional support through FIB`

### Task 7: Check, PR, merge

- [ ] **Step 1: On screen.** On each app, in light and dark, English and Arabic: Home, You, Settings, Linked Devices, Wi-Fi sync and breached passwords show no plan, price, lock or VPN. Repeat a first launch with no internet.
- [ ] **Step 2: Push and open the PR** against `main`.
- [ ] **Step 3: Merge** once CI passes and there are no open review findings.

## After the merge (needs the owner)

- Deploy the server (`docs/deploy.md`). Merging does not deploy it.
- Store accounts, listings, screenshots, the Play data safety form and Apple privacy answers.
- Native-speaker review of the Kurdish and Arabic text.
- Switch the landing page from "coming soon" once the store links exist.
