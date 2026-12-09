import Foundation

/// What the dial shows. `blocked`: the kill switch holds traffic after a permanent failure.
nonisolated enum VPNPhase: String, Codable, Sendable { case disconnected, connecting, connected, blocked }

/// Why the tunnel is blocked or why the last start failed. Each maps to a `vpn.*` string.
nonisolated enum VPNBlockReason: String, Codable, Sendable { case sessionEnded, noServers, notSignedIn, networkError }

nonisolated enum VPNAPIError: Error, Equatable, Sendable {
    case unauthorized, forbidden, badRequest, http(Int), network, decoding
}

/// The tunnel's decisions, kept pure so they are unit tested. Timings match Android.
nonisolated enum VPNLogic {
    /// Same window the server uses for `tunnel_up`.
    static let handshakeFresh: TimeInterval = 180
    static let noHandshakeWarn: TimeInterval = 45
    static let maxAutoReconnects = 1
    static let monitorInterval: Duration = .seconds(2)
    /// Server check every 30 s.
    static let serverCheckTicks = 15
    /// How often a blocked tunnel retries after a temporary failure.
    static let retryInterval: Duration = .seconds(15)

    /// The server sends a bare address; tolerate one that already has a prefix.
    static func withPrefix(_ ip: String) -> String { ip.contains("/") ? ip : "\(ip)/32" }

    static func phase(lastHandshake: Date?, tunnelUpSince: Date, now: Date) -> (phase: VPNPhase, warnNoHandshake: Bool) {
        if let lastHandshake, now.timeIntervalSince(lastHandshake) < handshakeFresh {
            return (.connected, false)
        }
        let since = max(tunnelUpSince, lastHandshake ?? .distantPast)
        return (.connecting, now.timeIntervalSince(since) > noHandshakeWarn)
    }

    enum ServerVerdict: Equatable, Sendable { case keep, reconnect, block(VPNBlockReason) }

    static func verdict(status: Result<VPNStatusResponse, VPNAPIError>, reconnectsLeft: Int) -> ServerVerdict {
        switch status {
        case .failure(.unauthorized), .failure(.forbidden):
            return .block(.sessionEnded) // Premium lapsed, device unlinked or token expired.
        case .failure:
            return .keep // Offline or the tunnel not passing traffic yet; local stats still apply.
        case .success(let s) where s.connected:
            return .keep
        case .success:
            // The server ended the session; try once so a brief outage doesn't leave the user exposed.
            return reconnectsLeft > 0 ? .reconnect : .block(.sessionEnded)
        }
    }

    static func startPrecondition(token: String?, hasKey: Bool) -> VPNBlockReason? {
        guard let token, !token.isEmpty, hasKey else { return .notSignedIn }
        return nil
    }

    /// The newest peer handshake in wireguard-go's UAPI dump (`last_handshake_time_sec=`); 0 = never.
    static func lastHandshake(fromUAPI uapi: String) -> Date? {
        let newest = uapi.split(separator: "\n")
            .compactMap { line -> Int? in
                guard line.hasPrefix("last_handshake_time_sec=") else { return nil }
                return Int(line.dropFirst("last_handshake_time_sec=".count))
            }
            .max() ?? 0
        return newest > 0 ? Date(timeIntervalSince1970: TimeInterval(newest)) : nil
    }

    /// On a permanent failure, stopping would let iOS's on-demand rules restart the tunnel in
    /// a loop; while any rule is on, hold a blocked tunnel instead (owner decision: keep blocking).
    static func blocksOnFailure(killSwitch: Bool, autoConnect: Bool) -> Bool { killSwitch || autoConnect }

    /// Final failures hold the blocked tunnel until the user acts; the rest retry.
    static func isPermanent(_ reason: VPNBlockReason) -> Bool {
        reason == .sessionEnded || reason == .noServers
    }

    /// Maps a failed connect to what the user is told.
    static func reason(for error: VPNAPIError) -> VPNBlockReason {
        switch error {
        case .unauthorized, .forbidden: .sessionEnded
        case .badRequest: .noServers
        case .network: .networkError
        case .http, .decoding: .networkError
        }
    }
}
