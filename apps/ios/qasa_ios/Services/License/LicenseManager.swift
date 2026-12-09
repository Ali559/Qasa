import Foundation
import Observation

struct ParsedLicense {
    let accountId: String
    let deviceId: String
    let tier: String
    let deviceLimit: Int
    let expiresAt: Date
    let entitlements: [String]

    var isPremium: Bool {
        tier.lowercased() == "premium" && expiresAt > Date()
    }
}

@Observable
final class LicenseManager {
    static let shared = LicenseManager()

    private(set) var parsed: ParsedLicense?
    private(set) var lastError: String?
    /// When `refresh()` last ran, successful or not. Throttles the foreground re-sync and
    /// marks scheduled expiry checks as handled (see `PremiumRefreshPolicy`).
    @ObservationIgnored private(set) var lastRefreshAttempt: Date?

    var isPremium: Bool {
        #if DEBUG
        // Marketing screenshots (apps/landing/SCREENSHOTS.md): Premium screens without a
        // server-signed licence. Never compiled into a release build.
        if ProcessInfo.processInfo.arguments.contains("-screenshotPremium") { return true }
        #endif
        return parsed?.isPremium ?? false
    }
    var deviceLimit: Int { parsed?.deviceLimit ?? 1 }
    var tierLabel: String { parsed?.tier.capitalized ?? "Free" }

    private init() {
        // Users signed in before the VPN tunnel shipped get the extension's copy here.
        VPNKeychain.adoptToken(VaultKeychainStore.licenseToken)
        if let token = VaultKeychainStore.licenseToken {
            // Signature-verified. An unverified token is treated as absent, so a forged
            // or expired one cannot grant premium.
            parsed = LicenseTokenVerifier.parse(token)
        }
    }

    /// Returns false when the token could not be verified, in which case nothing is
    /// stored and the previously verified license (if any) stays in effect.
    @discardableResult
    func applyToken(_ token: String) -> Bool {
        guard let verified = LicenseTokenVerifier.parse(token) else {
            // Do not store a token we cannot verify — a bad token must not replace a
            // good one, and must not become the persisted source of truth.
            lastError = "license_token_rejected"
            return false
        }
        VaultKeychainStore.licenseToken = token
        VPNKeychain.adoptToken(token)
        parsed = verified
        lastError = nil
        return true
    }

    /// Every sign-out / unlink / erase path comes through here, so the VPN goes with it.
    func clear() {
        VaultKeychainStore.licenseToken = nil
        // forget() releases the server session with the VPN token copy, then clears it.
        Task { await VPNService.shared.forget() }
        parsed = nil
        lastError = nil
        lastRefreshAttempt = nil
    }

    /// Ensures a verifying key is available, then re-parses any stored token.
    ///
    /// Must run before `applyToken` is trusted, and before the UI reads `isPremium`,
    /// because verification fails closed without a key.
    @discardableResult
    func bootstrapVerifyingKey() async -> Bool {
        let hadKey = LicenseTokenVerifier.cachedVerifyingKey != nil
        let ok = await LicenseTokenVerifier.refreshVerifyingKey()
        if let token = VaultKeychainStore.licenseToken {
            parsed = LicenseTokenVerifier.parse(token)
        }
        return ok || hadKey
    }

    @discardableResult
    func refresh() async -> Bool {
        lastRefreshAttempt = Date()
        guard VaultKeychainStore.licenseToken != nil else { return false }

        // A refresh that ran while the verifying key was unavailable would decode a
        // perfectly valid new token, reject it as unverifiable, and leave the user
        // paying for premium that never unlocks. Make sure the key exists first.
        if LicenseTokenVerifier.cachedVerifyingKey == nil {
            _ = await LicenseTokenVerifier.refreshVerifyingKey()
        }

        do {
            let response: LicenseRefreshResponse = try await QasaAPIClient.shared.request(
                QasaConfig.licenseRefreshURL,
                method: "GET",
                authorized: true
            )
            if applyToken(response.license_token) { return true }
            // A second key attempt covers a key rotated between bootstrap and now.
            _ = await LicenseTokenVerifier.refreshVerifyingKey()
            return applyToken(response.license_token)
        } catch {
            lastError = L10n.message(for: error)
            return false
        }
    }
}
