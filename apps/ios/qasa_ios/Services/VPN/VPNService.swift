import Foundation
import NetworkExtension

/// What `VPNService` needs from iOS's VPN profile; faked in tests.
@MainActor
protocol VPNManaging: AnyObject {
    /// Connecting, connected or reasserting.
    var isActive: Bool { get }
    /// Loads Qasa's profile; false when none is installed.
    func load() async -> Bool
    /// Installs or updates the profile. The first save shows iOS's "Add VPN configuration" prompt.
    func save(api: String, onDemand: [VPNOnDemandRuleSpec]?, includeAllNetworks: Bool) async throws
    func start() throws
    func stop()
    func remove() async
    func send(_ message: VPNTunnelMessage) async -> VPNSharedState?
}

/// The app side of Qasa VPN. The QasaTunnel extension owns the session (API calls,
/// WireGuard, monitoring); this installs and drives its profile, sets the kill switch and
/// auto-connect rules, and mirrors the extension's state for the dial.
@Observable
@MainActor
final class VPNService {
    static let shared = VPNService(manager: TunnelManager())

    private(set) var state = VPNSharedState()
    private(set) var isBusy = false
    private(set) var nodes: [VPNNode] = []
    /// The user refused iOS's "Add VPN configuration" prompt.
    private(set) var permissionDenied = false
    private(set) var killSwitch = VPNSettings.killSwitch
    private(set) var autoConnect = VPNSettings.autoConnect
    private(set) var trustedSSIDs = VPNSettings.trustedSSIDs

    private let manager: VPNManaging
    /// `POST /v1/vpn/disconnect` with the app's token; faked in tests.
    private let release: () async -> Void

    init(manager: VPNManaging, release: (() async -> Void)? = nil) {
        self.manager = manager
        self.release = release ?? { await VPNAPI(baseURL: QasaConfig.apiBaseURL).disconnect() }
    }

    // Read by the dial and the Home card.
    var connected: Bool { state.phase != .disconnected }
    var nodeName: String? { state.nodeName }
    var city: String? { state.city }
    var assignedIP: String? { state.assignedIP }
    var selectedNodeId: String? { VPNSettings.nodeId }

    /// The line under the dial, already translated.
    var lastError: String? {
        let locale = L10n.preferredLocale
        if permissionDenied { return L10n.tr("vpn.permissionDenied", locale: locale) }
        if let reason = state.lastError { return L10n.tr(reason.stringKey, locale: locale) }
        if state.warnNoHandshake { return L10n.tr("vpn.noHandshake", locale: locale) }
        return nil
    }

    func connect() async {
        isBusy = true
        defer { isBusy = false }
        permissionDenied = false
        VPNKeychain.adoptToken(VaultKeychainStore.licenseToken)
        VPNSettings.userStopped = false
        do {
            try await saveProfile()
            try manager.start()
        } catch {
            permissionDenied = true
            return
        }
        state.phase = .connecting
        state.lastError = nil
        await refresh()
    }

    func disconnect() async {
        isBusy = true
        defer { isBusy = false }
        VPNSettings.userStopped = true
        if await manager.load() { try? await saveProfile() }
        manager.stop()
        state = VPNSharedState(usage: state.usage)
    }

    /// Region picker: save the choice and, if the tunnel runs, move it now.
    func selectNode(_ id: String?) async {
        VPNSettings.nodeId = id
        guard manager.isActive else { return }
        isBusy = true
        defer { isBusy = false }
        if let s = await manager.send(VPNTunnelMessage(op: .switchNode, nodeId: id)) { state = s }
    }

    func loadNodes() async {
        VPNKeychain.adoptToken(VaultKeychainStore.licenseToken)
        if let list = try? await VPNAPI(baseURL: QasaConfig.apiBaseURL).nodes() { nodes = list }
    }

    /// The extension's state while it runs; otherwise what it last wrote (its error, usage).
    func refresh() async {
        _ = await manager.load()
        if manager.isActive, let s = await manager.send(VPNTunnelMessage(op: .state)) {
            state = s
        } else {
            // A blocked tunnel is a running one; stopped means off, whatever the file says.
            var last = VPNSharedState.load()
            last.phase = .disconnected
            last.warnNoHandshake = false
            state = last
        }
    }

    /// Refreshes every 2 s while a VPN screen is visible (`.task { await vpn.watch() }`).
    func watch() async {
        while !Task.isCancelled {
            await refresh()
            try? await Task.sleep(for: .seconds(2))
        }
    }

    func setKillSwitch(_ on: Bool) async {
        VPNSettings.killSwitch = on
        killSwitch = on
        await resaveIfInstalled()
    }

    func setAutoConnect(_ on: Bool) async {
        VPNSettings.autoConnect = on
        autoConnect = on
        await resaveIfInstalled()
    }

    /// "Trust this network": the current Wi-Fi no longer auto-connects.
    func trustCurrentNetwork() async {
        guard let ssid = await NEHotspotNetwork.fetchCurrent()?.ssid, !ssid.isEmpty else { return }
        await trust(ssid)
    }

    func trust(_ ssid: String) async {
        guard !VPNSettings.trustedSSIDs.contains(ssid) else { return }
        VPNSettings.trustedSSIDs.append(ssid)
        trustedSSIDs = VPNSettings.trustedSSIDs
        await resaveIfInstalled()
    }

    func untrust(_ ssid: String) async {
        VPNSettings.trustedSSIDs.removeAll { $0 == ssid }
        trustedSSIDs = VPNSettings.trustedSSIDs
        await resaveIfInstalled()
    }

    /// Sign-out, unlink, clear device, delete account: tunnel off (the extension releases the
    /// session), profile removed from iOS Settings so a blocked phone gets its internet back,
    /// key, token copy and choices forgotten.
    func forget() async {
        // Release while the token copy still exists; the extension's own release would 401.
        await release()
        if await manager.load() {
            manager.stop()
            await manager.remove()
        }
        VPNKeychain.clear()
        VPNSettings.reset()
        VPNSharedState().save()
        state = VPNSharedState()
        nodes = []
        killSwitch = VPNSettings.killSwitch
        autoConnect = VPNSettings.autoConnect
        trustedSSIDs = []
    }

    // MARK: - Profile

    private func saveProfile() async throws {
        let rules = VPNOnDemand.rules(
            killSwitch: VPNSettings.killSwitch,
            autoConnect: VPNSettings.autoConnect,
            trustedSSIDs: VPNSettings.trustedSSIDs,
            userStopped: VPNSettings.userStopped
        )
        try await manager.save(api: QasaConfig.baseURLString, onDemand: rules, includeAllNetworks: VPNSettings.killSwitch)
    }

    private func resaveIfInstalled() async {
        guard await manager.load() else { return }
        try? await saveProfile()
    }
}

extension VPNBlockReason {
    var stringKey: String {
        switch self {
        case .sessionEnded, .notSignedIn: "vpn.sessionEnded"
        case .noServers: "vpn.noServers"
        case .networkError: "vpn.networkError"
        }
    }
}

/// Qasa's one `NETunnelProviderManager`, shown as "Qasa VPN" in iOS Settings.
@MainActor
final class TunnelManager: VPNManaging {
    private static let extensionBundleId = "alibarznji.qasa.tunnel"
    private var manager: NETunnelProviderManager?

    var isActive: Bool {
        switch manager?.connection.status {
        case .connecting, .connected, .reasserting: true
        default: false
        }
    }

    func load() async -> Bool {
        manager = (try? await NETunnelProviderManager.loadAllFromPreferences())?.first
        return manager != nil
    }

    func save(api: String, onDemand: [VPNOnDemandRuleSpec]?, includeAllNetworks: Bool) async throws {
        let m = manager ?? NETunnelProviderManager()
        let proto = NETunnelProviderProtocol()
        proto.providerBundleIdentifier = Self.extensionBundleId
        proto.serverAddress = "Qasa VPN"
        proto.providerConfiguration = ["api": api]
        // Kill switch: iOS drops traffic while the tunnel is down. Side effect: AirDrop,
        // CarPlay and some Apple services don't work while it is on.
        proto.includeAllNetworks = includeAllNetworks
        m.protocolConfiguration = proto
        m.localizedDescription = "Qasa VPN"
        m.isEnabled = true
        m.onDemandRules = onDemand.map(VPNOnDemand.makeRules)
        m.isOnDemandEnabled = onDemand != nil
        try await m.saveToPreferences()
        // A freshly saved manager has to be loaded again before it can start.
        try await m.loadFromPreferences()
        manager = m
    }

    func start() throws {
        try manager?.connection.startVPNTunnel()
    }

    func stop() {
        manager?.connection.stopVPNTunnel()
    }

    func remove() async {
        try? await manager?.removeFromPreferences()
        manager = nil
    }

    func send(_ message: VPNTunnelMessage) async -> VPNSharedState? {
        guard let session = manager?.connection as? NETunnelProviderSession,
              let data = try? JSONEncoder().encode(message) else { return nil }
        return await withCheckedContinuation { done in
            do {
                try session.sendProviderMessage(data) { reply in
                    done.resume(returning: reply.flatMap { try? JSONDecoder().decode(VPNSharedState.self, from: $0) })
                }
            } catch {
                done.resume(returning: nil)
            }
        }
    }
}
