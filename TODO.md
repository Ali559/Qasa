# Design parity across every app

Added 2026-11-11. **The iOS app is the reference design.** Android, the desktop app and the
browser extension follow it as closely as their platforms allow: same sizes, radii, spacing,
fonts, weights, colors, animation timings and component shapes, down to the pixel. No
shortcuts: when an app differs from iOS, the other app changes.

The rules are in [`design/README.md`](design/README.md). Per-app open items stay in
`apps/<app>/TODO.md`; this file is for work that spans apps.

**Every item below is a shared rule** for iOS, Android, the desktop app and the browser
extension (where it applies). No app makes a design rule of its own: a rule goes into
`design/README.md` (and its values into `design/tokens.json`) first, then into every app.
Any change to what a screen looks like also updates the landing page's app mockups
(`apps/landing`).

## 0. Next (added 2026-11-12)

- [x] **Icons: one Solar Linear library for every app** (2026-11-12, branch `solar-icons`).
      `assets/icons` → every app (`generate.py`, checked in CI); SF Symbols, Material and
      Lucide are gone. Active navigation tabs show the filled glyph. Fingerprint and Wi-Fi
      come from Tabler at Solar's line weight. Credit under About on the You screen.

### How each phase runs

1. Write the rule into `design/README.md` (and any values into `design/tokens.json` /
   `assets/icons/icons.json`) first.
2. Build it on iOS, then Android, the desktop and the extension: one branch and one PR per
   phase, so no app is ever ahead of the others.
3. Check it on screen on every app (light and dark, English and Arabic), and update the
   landing page mockup of any screen that changed.

### Phase 1: Small fixes (one PR)

- [x] **No Cancel when adding or renaming a folder.** (2026-11-12, branch `phase-1-small-fixes`:
      the shared one-field prompt sheet on iOS, Android and the desktop; also the 2FA setup key.) The folder sheet uses the shared sheet
      header and closes by dragging down (Esc / click outside on the desktop); its own action
      (Create / Save) stays as the bottom button. Check every one-field prompt sheet for the
      same Cancel.
- [x] **You → Tools: dividers between rows** (Android was the one missing them; it now uses
      `SettingsSection` like iOS), the same `RowDivider` inset as Settings →
      Security, on every app.
- [x] **The Notifications page always says "Notifications"** (the Alerts tab header) in its header, never "Breached
      passwords". The Premium prompt for breached passwords inside it stays.
- [x] **Icons follow-up:** (personal info `identity`, Auto-backup `backup-schedule`, row options
      `more-vertical`, plus `image`, `extension`, `open-app`; Delete account was already the same) walk the apps side by side and make the same thing use the same
      icon everywhere. Known: the desktop's "Delete account" (`device-remove`) and add-item
      "Personal info" (`person`); Auto-backup and Restore both show `history`. Add the icons the
      desktop asked for (puzzle for the browser extension, an "open app" window, an image for
      "scan a QR from a picture", a vertical ellipsis) to `assets/icons/icons.json`.

Done when: all four apps show the same thing for each, in light and dark, LTR and RTL.
Still open: the on-screen check on each app, and re-taking the landing `alerts-*` screenshots
(the header now says "Notifications"; Phase 7 re-takes them all).

### Phase 2: Colours (one PR)

- [x] **Dark mode background.** (2026-11-12: candidate A, neutral ash #1C1D1F / cards #26272A.) Today the dark background (#17111D) is too close to the purple
      accent. Make it a dark ash grey, in the spirit of WhatsApp's dark text-field background,
      clearly apart from the accent (#B67FDB). Adjust the cards, strokes and chrome that sit on it
      so the steps between them stay visible. Keep the Home screen's warm/calm blend. Only
      `design/tokens.json` changes, then `design/generate.py`. Show 2–3 candidate greys as a
      preview before choosing.
- [x] **Item colours.** (2026-11-12: `note*` / `note*Tile` tokens; tile, hero and picker on iOS,
      Android and the desktop. The extension shows no notes or cards.) Picking a colour on an item does nothing today. Each of the six note
      colours gets a light and a dark value in `tokens.json`. The item's tile (vault list and
      detail hero) and its accent use the chosen colour on every app. The picker shows the
      selected colour clearly in both themes.

Done when: dark mode reads as grey with purple accents on all four apps, and a coloured item
looks the same everywhere.

### Phase 3: The app's own menus (one PR)

- [x] **Item options (⋯) and every dropdown use the app's own sheet**, not the system menu
      (2026-11-12: `OwnSheets.swift`, `QasaOwnSheets.kt`, `ActionSheet.vue` / `PickerSheet.vue`;
      design/README.md rule 6a). Original list:
      - An action sheet component on each app: the shared sheet header, settings-style rows with
        icon, label and destructive red, and no Cancel.
      - A picker sheet for dropdowns (type, country, collection, phone): rows with a check on the
        current choice and search for long lists (countries).
      - Replace every system `Menu` / `DropdownMenu` / `<select>` on all apps.
      - This also fixes the oversized icons that iOS system menus draw.

Done when: no screen in any app opens a system menu, except the system share sheet and the
file pickers.

### Phase 4: Protected items (one PR)

- [x] **The unlock sheet only.** (2026-11-12, rule 6b: `ProtectedUnlockSheet` on every app) Opening a protected item first shows a plain cover with the main
      password / biometric sheet; the item is never drawn behind it. If the user cancels, they
      go back to the list.
- [x] **Hidden values.** (`ProtectedItemGate` on every app, with unit tests) Once open, every value of a protected item is masked like a password,
      each with the eye button (crossed / uncrossed). Copy works without revealing. Values hide
      again when the user leaves the item or the app.

Done when: on all apps a protected item's contents never show without the unlock and a tap on
the eye. Add a test for each app's gate.

### Phase 5: Suggest a strong password at sign-up (one PR per platform; very important)

- [x] **Audit what exists.** (2026-11-12: `docs/strong-password-signup.md`)
      - The extension's `detect.ts` already tells sign-up and change-password forms from
        logins.
      - Android's autofill service knows `newPassword` fields and can save.
      - iOS has the AutoFill "insert text" entry point (`prepareInterfaceForUserChoosingTextToInsert`).

      Write down, per platform, what the user sees today on a sign-up form.
- [x] **Browser extension:** on a sign-up or change-password form, the in-page menu offers
      "Use a strong password". It fills both password fields with a password from the shared
      generator, and once the form is submitted it offers to save a new login (site, username,
      password).
- [x] **Android:** for a `newPassword` field, the autofill service returns a "Generate strong
      password" dataset. Choosing it fills the generated password, and `onSaveRequest` saves the
      login.
- [x] **iOS:** find what AutoFill allows a third-party provider on iOS 17 and 18+ (text
      insertion of a generated password, the save prompt). Ship the best that's allowed, and
      write down any limit Apple imposes.
- [x] **Desktop:** covered through the extension (accepting a save reloads the list); make sure a login saved from the extension
      shows up in the app straight away.

Done when: signing up on a test site (and a test app on each phone) offers a strong password in
one or two taps and ends with the login saved.

### Phase 6: First launch (preview first, then one PR)

- [x] **Previews.** 2–3 directions for the welcome flow, animated, in the app's design and in
      English and Arabic. The owner picks one before anything is built. (2026-11-12: three
      directions in `design/previews/first-launch.html`; the owner picked B "Live demo".
      Rule 6d in `design/README.md`.)
- [x] **Screen 1: language only.** Remove the theme picker; the app follows the system theme
      until changed in Settings.
- [x] **Carousel.** After "Get started": at most 5 screens about the free features, in the
      chosen language, with a sleek animated design (respecting reduce motion).
- [x] **Last screen.** "Let's get started" and a name field with a short, cheeky prompt
      (something like "What should we call you?"). The name is stored on the device and used in
      greetings.
- [x] Same flow, copy and timings on iOS, Android and the desktop; new strings in
      `l10n/strings.json` (en/ar/ckb).

Done when: a fresh install on every app goes language → carousel → name → create vault, in all
three languages.

### Phase 7: Wrap-up

- [x] **Landing page.** Re-take every app screenshot and mockup on `apps/landing` from the
      updated apps (icons, fields, colours, dark mode, onboarding), in all three languages.
      (2026-11-12: all 18 iOS shots in `apps/landing/public/screens/` re-taken.)
- [x] **Side-by-side audit.** Section 3 below, with screenshots kept in `design/parity/`.
      (2026-11-12: 3 × 64 shots, findings and open decisions in `design/parity/NOTES.md`,
      browsable in `design/parity/index.html`.)

## 0b. Next (added 2026-11-15)

Reported from the Android app (Sorani). Each phase is one step, done one at a time, and runs as
in "How each phase runs" above: on iOS, Android, the desktop and the extension wherever it
applies. Phases marked **preview first** get 2–3 options in `design/previews/` and the owner
picks one before anything is built.

### Phase 1: Generator strength bar says "Weak"

- [x] **The left label under the strength bar says "Weak" (لاواز), not "Strength" (هێز).**
      (2026-11-16, branch `phase-1-weak-label`: the existing `gen.weak` string on iOS, Android
      and the desktop; the extension has no generator.) The other end keeps showing the
      current rating ("Strong" / "Very strong").

### Phase 2: Bigger icons and a new add button (preview first)

- [x] (2026-11-16, branch `phase-2-icons`: the owner picked option B with the regular plus in
      `design/previews/icon-sizes.html`; rule 8 in `design/README.md`, `size.*Glyph` tokens,
      the custom `add-plain` icon, on iOS, Android, the desktop and the extension popup.)
      Icons are too small overall, the add (+) button's most of all. Give the FAB a different,
      larger glyph (a plain plus, not the small circled plus) and a fully circular background.

### Phase 3: Circular icon backgrounds (preview first)

- [x] (2026-11-16, branch `phase-3-round-icons`: the owner picked B, circles, in
      `design/previews/round-icons.html`; rule 8 in `design/README.md`, `radius.iconBadge`
      removed, on iOS, Android, the desktop and the extension.) Every icon with a background (tiles, item avatars, FAB…) gets a fully round background.
      Not icons with no or a transparent background (navigation tabs, row icons). Unsure how
      it looks inside non-circular cards, so preview it on real screens (vault list, item
      detail, home, settings) in light and dark first.

### Phase 4: Validation messages under their own field

- [x] (2026-11-16, branch `phase-4-field-errors`: the shared field row on iOS, Android and
      the desktop shows its own message under its value, `space.rowErrorGap` 2; the groups
      no longer list messages; rule 4 in `design/README.md`. The extension has no forms.)
      Today a bad email shows its error at the bottom of the form ("Email: write an email
      like name@example.com"), far from the field. Each message goes directly under the field
      it belongs to, in every form (item editor, sign-up, settings) on every app.

### Phase 5: Less space under page headers

- [x] (2026-11-16, branch `phase-5-header-gap`: `space.pageTop` (8) under every page header
      and the sign-in brand header, on iOS, Android and the desktop; was 16–28 per page.
      Rule 4 in `design/README.md`. Sheets keep their own spacing; Home has no page header.)
      On the vault page there's a large gap between the title ("Your passwords") and the
      search field. Move every page's content up so the gap isn't noticeable; one
      header-to-content value in `design/tokens.json` for all pages.

### Phase 6: Protected secure note asks to unlock twice

- [x] (2026-11-16, branch `phase-6-protected-back`: Android only. The item screen relocked on
      its back-stack entry's ON_STOP, which a pop also sends, so leaving by the header button
      showed the locked cover for ~0.4 s and, with biometrics on, raised the prompt again. It
      now relocks on the activity's ON_STOP (the app going to the background), as iOS does
      with `scenePhase` and the desktop with `visibilitychange`. Checked on the emulator:
      old build shows the locked cover on the way out, new build doesn't, and backgrounding
      still relocks. Also: Android's add buttons now have a screen-reader label.)
      Opening it asks for the main password or biometrics (correct). Leaving with the header
      back button asks *again*; leaving with the system back gesture doesn't. The back button
      must just leave, like the gesture. Check every protected item type on every app.

### Phase 7: Logins show the site's or app's own icon (preview first for the fallback)

- [x] (2026-11-16, branch `phase-7-site-icons`: the owner picked the calm letter (C) and
      "only from the site itself" in `design/previews/site-icons.html`. Spec and shared test
      cases: `docs/site-icons.md`, `docs/site-icons-vectors.json`. Bundled marks
      (`assets/site-icons`) removed. Per-device cache encrypted with the vault key, not
      synced (an older app would drop a synced field on re-save). Settings → Website icons,
      on by default. Privacy policy has a "Website icons" section (ckb/ar need native review).
      Checked on the Android emulator: GitHub's icon fetched and shown, letter when off.
      Not yet seen running on iOS or the desktop.)
      When a login is added from a website or app, fetch its favicon / app icon and use it as
      the item's logo. Remove the hard-coded logos (Google etc.); every logo comes
      dynamically. If there's no favicon or it can't be reached, fall back to the first
      letter or a key icon; preview both. (Mind the privacy side: which service fetches
      icons, and whether it learns which sites a user has.)

### Phase 8: Autofill must be bullet-proof (investigate first)

- [x] **Reported: the suggested strong password didn't fill.** Reproduce and find the cause.
      (2026-11-16) Reproduced on Android: a confirm field without a hint (`password_repeat`)
      was read as a current password, so only the first field filled. The same class of bug
      on iOS 18–26.1 (a new password for each field) and in the extension. See
      `docs/autofill-hardening.md`.
- [x] **Then harden every autofill path** we support, on every OS version we support:
      - sign-up forms (suggest a strong password, fill both fields, save the login),
      - login forms,
      - every other autofill type (cards, identities, 2FA codes, the extension's in-page menu).

      It has to work every time, not most of the time. Write down the test matrix (OS
      versions × form types × browsers/apps) and run it on each platform.
      (2026-11-16) Rules R1–R6 and the matrix in `docs/autofill-hardening.md`; forms A–H
      in `docs/autofill-test-pages/signup.html` run as tests on every platform. Still needs a
      real device: iOS 26.2 generate/save, iOS 18 text insertion, Face ID in the extension.

### Phase 9: Unlock without the login page (preview first)

- [x] A returning user shouldn't see the login screen, only the biometric prompt or
      main-password sheet, the same way protected items work (rule 6b), over the app's
      splash screen. Preview this before deciding.
      (2026-11-16) Option B "prompt first, sheet on cancel" (`previews/unlock-splash.html`),
      design rule 6d. Built on iOS, Android and the desktop; the system launch screens on
      iOS and Android 12+ show the same icon in the same place. Seen on the iOS simulator,
      the Android emulator and the desktop UI in a browser. Not tried: the automatic Face ID
      / fingerprint / Touch ID / Hello prompt on real hardware.

### Phase 9b: Autofill follow-ups (from Phase 8)

- [x] **Android save offer:** a picked strong password is only caught when Android contacts
      Qasa's autofill service again before the next unlock. Catch it reliably, and show the
      "Save the password you created for <site>?" wording instead of the plain new-login form.
      (2026-11-16) The pick goes through a no-UI activity that records it at once; the
      unlock shows a Save / Not now sheet. Unit tested; not yet seen on a device (the
      emulator's fill requests time out).
- [x] **Extension:** card and profile fills still close the menu when they fail (apply R5),
      and rows in the in-page menu can't be picked with the keyboard yet.
      (2026-11-16) Both done: "Couldn't fill" keeps the menu; arrows, Enter, Esc and Tab
      work from the field (trusted keys only). Firefox e2e not run.
- [x] **iOS:** the Face ID text in the AutoFill sheet is English only, and the app's own
      Face ID text isn't translated either.
      (2026-11-16) `ios.faceIdUsage*` keys, generated into each target's `InfoPlist.xcstrings`.

### Phase 10: Payment options on the upgrade page

- [x] The upgrade page lists Visa / Mastercard, FIB, FastPay and Super Qi, each with its own
      brand logo. All of them still go through Wayl; the user just sees the method they know.
      (2026-11-16) Four rows on iOS, Android and the desktop, card first; every row sends
      gateway `wayl`. Visa and Mastercard sit in two white circles side by side; the
      wallets show their app icons. A line under the list says Wayl processes every method,
      and the hint under Pay now says it opens Wayl's payment page. Seen on the iOS
      simulator and the desktop UI; Android builds but wasn't seen on screen.

### Phase 11: Vault list (chosen 2026-11-17, option C in `design/previews/vault-list.html`)

- [x] Rows tighter: 10 / 14 padding and a 44 tile (`design/README.md` rule 6e).
- [x] Each section (Suggested, Most recent, every letter) is one card with dividers.
- [x] No grey fill when a nav button is pressed or hovered (rule 8).
- [x] Site icons shaped for their circle once, when cached (`docs/site-icons.md` step 7).
      (2026-11-17) Done on iOS, Android, the desktop and the extension; the same grouped card
      is used for collections, password health and breached lists. Icons are bleed, edge or
      glyph (test images in `docs/site-icon-shapes`); only a glyph gets the ring; old cache
      entries are reshaped on the device. Seen on the iOS simulator (Kurdish), the Android
      emulator with real sites, and the desktop UI. iOS 26's own tab bar still draws its
      grey pill behind the selected tab (system glass, not a press fill).

### Phase 12: Sign-up detection and split fills (2026-11-18)

Reported: signing up in the Dozarawa app (full name, username, email, password, button
"Continue") offered nothing; signing in filled only the username, the password needed a
second tap. Research on Bitwarden, KeePassDX, Keyguard and Proton Pass: the app reports
one field at a time (Flutter without an autofill group). Rules in
`docs/autofill-hardening.md` R1, R4, R7, R8.

- [x] R1: full name, or username + email, or sign-up button text make one password new.
- [x] R7: a password field never shows nothing (strong password when nothing matches).
- [x] R8 (Android): the login just picked comes first, without unlocking again, for 2 minutes.
- [x] R4 (Android 12+): a username screen and a password screen save as one login.
      (2026-11-18) Android and the extension; iOS needed nothing (the system builds its
      list). A Flutter test app shaped like Dozarawa (`docs/autofill-test-pages/flutter-app`)
      shows the fix on the emulator: sign-up offers a strong password, a split sign-in
      fills the password in one more tap. The two-screen save and native button text are
      unit tested only; not yet tried in the real Dozarawa app.

## 0c. New features (added 2026-12-31)

Qasa goes free, with no Premium for now. These are free for everyone, in this order.
Each runs like the phases in section 0.

- [ ] **1. Document expiry reminders.** Notify before a passport, ID card or driving licence
      expires. The expiry dates are already stored; schedule the reminders on the device, so
      they work offline and the server never sees a date.
- [ ] **2. Passkeys.** Create, save and sign in with passkeys. Nothing exists yet.
- [ ] **3. Emergency access.** A printable recovery sheet or a trusted family member, for
      someone who forgets their master password. Needs a security design first.
- [ ] **4. Secure sharing.** Send one item (a Wi-Fi or Netflix password) to someone else,
      encrypted, without the server being able to read it. Needs a security design first.
- [ ] **5. Document photos.** Encrypted scans of an ID beside its details. Decide a size limit
      first: photos make backups and Wi-Fi sync larger.

Small and useful:

- [ ] **6. Password history.** See a login's old passwords, in case a change goes wrong.
- [ ] **7. Recently deleted.** Restore deleted items for 30 days.
- [ ] **8. Wi-Fi item with a QR code.** Save a Wi-Fi network; guests scan its code to connect.
- [ ] **9. Easy-to-remember passwords.** Several random words instead of random characters, in
      English, Kurdish or Arabic. Needs a word list per language, and a check that sites and
      keyboards accept the Kurdish and Arabic ones.

Bigger, and good for getting attention:

- [ ] **10. Scan an ID or bank card.** The camera fills in the details, on the device only.
      Goes with the expiry reminders (1).
- [ ] **11. Security checkup.** One weekly task, such as "Change these 2 reused passwords",
      built on the password health screen.
- [ ] **12. "I've been hacked" guide.** Steps in Kurdish and Arabic for recovering Facebook,
      Instagram, WhatsApp or Telegram.

## 1. One shared design spec

- [x] **Spec from iOS** (2026-11-11): `design/tokens.json` holds every color, radius, size,
      gap, text style (IBM Plex Sans Arabic, line height 1.5 × size), timing, spring and
      shadow, read out of the iOS code.
- [x] **Generated into each app**: `python3 design/generate.py` writes `QasaTokens.swift` +
      `ThemePalette+Tokens.swift` (iOS), `QasaTokens.kt` (Android) and `tokens.css` (desktop
      and extension). Every app's theme layer reads them, iOS included. CI fails when a
      generated file is stale (`--check`).
- [x] **Rule checks**: `python3 design/check.py` (in CI) fails on a sheet Cancel/Done
      button, a hard-coded sheet radius, raw system error text, or a language read that
      bypasses the app setting (iOS).
- [ ] **Extend `design/check.py` to Android and the desktop** (raw `N.dp` / `N.sp` /
      `tween(N)` in `screens/`, raw px radii and font sizes in `.vue` styles).
- [ ] **Tokens still missing** (screens use raw values meanwhile): body 14/400, card titles
      16/600, hero titles 22/700, auth titles 28/700, card padding (17, iOS also uses 16/20/21:
      settle on one), FAB 56, home tile 40 r12, header button 44 r14, stepper 94×32 r8,
      segmented control 32 (r9/7), selection mark 20/22, tile radius 12, onDanger white.
- [ ] **iOS views still write raw sizes** (`.font(.qasa(13))`, paddings) instead of named
      styles. They are the reference, so the values are right, but moving them onto
      `QasaTokens.Typography` / `Space` is what keeps the other apps from drifting again.

## 2. Reported mismatches

- [x] **Notes field in the item editor**: Android and the desktop now use the iOS notes box
      (min height 112, grows, same fill, stroke and radius as a field), for every item type,
      create and edit, plus the cancel-subscription reason.
- [x] **Input and button corners**: smaller, 10 on every field and full-width button in
      every app (`radius.control`; it was 14 on iOS, 20 on Android).
- [x] **Bottom sheets**: one header everywhere: grabber 36×5, title 17 semibold centered
      20 from the top, 16 to the content, radius 28, no Cancel / Close / Done / ✕ / Skip.
      A sheet closes by dragging down (Esc or click outside on the desktop). Full-screen
      pages that can't be dragged (restore during setup) get a back button instead.
      Confirmation sheets keep their confirm + cancel buttons.
- [x] **Fonts**: every text style carries IBM Plex Sans Arabic and its weight on Android,
      the desktop, the popup and the in-page menu; line height 1.5 everywhere. Secrets stay
      in the system monospace, as on iOS.
- [ ] **(Item 4 of the original list was cut off at "there": fill in what it was.)**

## 3. Side-by-side audit

- [x] **Look at the result.** (2026-11-12: done, `design/parity/`; what's left to decide is
      in its `NOTES.md`.) Nothing past the welcome screens was checked by eye:
      the iOS simulator stalled under load, no Android emulator was running, and the
      desktop was only opened at its welcome screen. Walk every screen and sheet on all
      apps in light and dark, English, Arabic and Sorani, and keep screenshots in
      `design/parity/`.
- [ ] **Screens not yet compared line by line**: Android item detail, home, password health
      and generator bodies (only their shared parts changed); Android IconButtons with
      ripple in detail rows, TOTP row, collections and email rows.
- [ ] **Known platform differences, to decide**: iOS system Switch / Stepper / menu Picker
      vs Android M3 Switch, a hand-made stepper and a DropdownMenu; iOS shrinks long button
      labels to 0.8, Android doesn't; Android toast sits 88 above the bottom (iOS 76) because
      its tab bar is taller; the desktop health gauge counts up with a JS ease.
- [ ] **Keep it matched.** Any new screen or component lands on all apps with spec values;
      a UI change to one app is not done until the others match.

## 4. Language switching

- [x] **iOS password health in the wrong language** (fixed 2026-11-11): more than 200 lookups on
      password health, breach monitor, the item editor and detail, 2FA, rotate password and
      collections read the language straight from `UserDefaults`, which SwiftUI doesn't
      observe and which could disagree with Settings. They now read `AppPreferences`, like
      the rest of the app. Unit tests: `qasaTests/LanguageSwitchTests.swift`.
- [x] **Error messages**: iOS showed system and server errors in the device's language or
      in English ("Payment failed.", vault errors). They now go through `L10n.message(for:)`
      with new `error.generic`, `error.network` and `sub.notFound` strings.
- [x] **Android**: the autofill "Search Qasa" labels and VPN errors used the device language;
      numbers on health score, 2FA countdown and VPN load now use the app's locale.
- [x] **Desktop and extension**: the premium screens fell back to built-in English; the
      in-page menu kept the language the page loaded with. Both fixed.
- [ ] **Desktop**: native file-dialog filter names are English (`src-tauri/src/backup.rs:345`
      "Qasa backup", `src-tauri/src/vault/tools.rs` "Image", "CSV"); collections and vault
      sort with the system locale (`vault/session.ts`, `localeCompare` /
      `Intl.Collator(undefined)`).
- [ ] **Android** applies a language change by recreating the activity: immediate, but it
      drops open menus and scroll position. iOS keeps them.
- [ ] **Try a language switch by hand** on each app: change it in Settings and walk every
      screen, sheet, alert, toast, empty state and autofill UI.

## Also found

- [ ] `qasaTests/VaultSyncTests.swift` `deletedItemsNeverAppearInReads` fails in the full
      iOS run but passes alone: suites share `VaultRepository.shared` in parallel. Serialize
      those suites or give each its own repository.
