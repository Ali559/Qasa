import Foundation

/// What the tunnel extension publishes for the app's dial: written to the app group on
/// every change, and returned for the `state` message.
nonisolated struct VPNSharedState: Codable, Equatable, Sendable {
    var phase: VPNPhase = .disconnected
    var nodeId: String?
    var nodeName: String?
    var city: String?
    var assignedIP: String?
    var usage: VPNUsage?
    var lastError: VPNBlockReason?
    var warnNoHandshake = false

    private static var url: URL? {
        AppGroup.containerURL?.appendingPathComponent("vpn-state.json", isDirectory: false)
    }

    static func load() -> VPNSharedState {
        guard let url, let data = try? Data(contentsOf: url),
              let state = try? JSONDecoder().decode(VPNSharedState.self, from: data) else { return .init() }
        return state
    }

    func save() {
        guard let url = Self.url, let data = try? JSONEncoder().encode(self) else { return }
        try? data.write(to: url, options: .atomic)
    }
}

/// App → tunnel message (`NETunnelProviderSession.sendProviderMessage`); answered with
/// `VPNSharedState` JSON.
nonisolated struct VPNTunnelMessage: Codable, Sendable {
    enum Op: String, Codable, Sendable { case state, switchNode = "switch" }
    var op: Op
    var nodeId: String? = nil
}

/// VPN choices both sides read (app group defaults).
nonisolated enum VPNSettings {
    private static var defaults: UserDefaults { UserDefaults(suiteName: AppGroup.identifier) ?? .standard }

    /// The region picked in the server sheet; nil = auto-select.
    static var nodeId: String? {
        get { defaults.string(forKey: "vpn.nodeId") }
        set { defaults.set(newValue, forKey: "vpn.nodeId") }
    }

    static var trustedSSIDs: [String] {
        get { defaults.stringArray(forKey: "vpn.trustedSSIDs") ?? [] }
        set { defaults.set(newValue, forKey: "vpn.trustedSSIDs") }
    }

    /// "Block internet if VPN drops"; on by default.
    static var killSwitch: Bool {
        get { defaults.object(forKey: "vpn.killSwitch") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "vpn.killSwitch") }
    }

    static var autoConnect: Bool {
        get { defaults.bool(forKey: "vpn.autoConnect") }
        set { defaults.set(newValue, forKey: "vpn.autoConnect") }
    }

    /// The user turned the VPN off by hand; on-demand stays off until they connect again.
    static var userStopped: Bool {
        get { defaults.bool(forKey: "vpn.userStopped") }
        set { defaults.set(newValue, forKey: "vpn.userStopped") }
    }

    static func reset() {
        for key in ["vpn.nodeId", "vpn.trustedSSIDs", "vpn.killSwitch", "vpn.autoConnect", "vpn.userStopped"] {
            defaults.removeObject(forKey: key)
        }
    }
}
