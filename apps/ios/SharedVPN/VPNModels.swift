import Foundation

// The VPN API's JSON, field for field as Android's `ApiModels.kt`. Shared by the app and
// the QasaTunnel extension.

nonisolated struct VPNConnectRequest: Encodable, Sendable {
    let client_public_key: String
    /// A node from `GET /v1/vpn/nodes`; nil lets the server pick the least loaded one.
    let node_id: String?
}

nonisolated struct VPNConnectResponse: Decodable, Sendable {
    var config: VPNWireGuardConfig? = nil
    var node: VPNNodeRef? = nil
    var reused: Bool? = nil
    var usage: VPNUsage? = nil
}

/// `qasa_vpn::WireGuardConfig`: everything the device needs to bring the tunnel up.
nonisolated struct VPNWireGuardConfig: Decodable, Equatable, Sendable {
    var session_id: String?
    /// `host:port` of the node.
    var endpoint: String
    var server_public_key: String
    var client_public_key: String?
    /// Bare IPv4 address inside the node's pool; the interface uses it as a /32.
    var client_ip: String
    var dns: [String]
    var allowed_ips: [String]
    var persistent_keepalive: Int

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        session_id = try c.decodeIfPresent(String.self, forKey: .session_id)
        endpoint = try c.decode(String.self, forKey: .endpoint)
        server_public_key = try c.decode(String.self, forKey: .server_public_key)
        client_public_key = try c.decodeIfPresent(String.self, forKey: .client_public_key)
        client_ip = try c.decode(String.self, forKey: .client_ip)
        dns = try c.decodeIfPresent([String].self, forKey: .dns) ?? []
        allowed_ips = try c.decodeIfPresent([String].self, forKey: .allowed_ips) ?? ["0.0.0.0/0", "::/0"]
        persistent_keepalive = try c.decodeIfPresent(Int.self, forKey: .persistent_keepalive) ?? 25
    }

    private enum CodingKeys: String, CodingKey {
        case session_id, endpoint, server_public_key, client_public_key, client_ip, dns, allowed_ips,
             persistent_keepalive
    }
}

nonisolated struct VPNNodeRef: Codable, Equatable, Sendable {
    let id: String
    let name: String
    let city: String
}

/// A row of `GET /v1/vpn/nodes`: online and under 80% load.
nonisolated struct VPNNode: Decodable, Identifiable, Equatable, Sendable {
    let id: String
    let name: String
    let city: String
    var load_pct: Int? = nil
}

nonisolated struct VPNNodesResponse: Decodable, Sendable {
    var nodes: [VPNNode]? = nil
}

/// Monthly data against the plan's quota; past it the node limits speed to `throttle_mbps`.
nonisolated struct VPNUsage: Codable, Equatable, Sendable {
    var bytes_used: Int64? = nil
    var quota_bytes: Int64? = nil
    var quota_gb: Int? = nil
    var throttled: Bool? = nil
    var throttle_mbps: Int? = nil
    var period_start: String? = nil
}

nonisolated struct VPNStatusResponse: Decodable, Sendable {
    /// A session exists on the server.
    let connected: Bool
    var session_id: String? = nil
    var node: String? = nil
    var node_id: String? = nil
    var city: String? = nil
    var assigned_ip: String? = nil
    var connected_at: String? = nil
    var last_handshake_at: String? = nil
    /// The node saw a WireGuard handshake in the last 3 minutes.
    var tunnel_up: Bool? = nil
    var usage: VPNUsage? = nil
}
