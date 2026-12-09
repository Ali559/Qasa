import Foundation

/// The four VPN calls, usable from the tunnel extension (which can't see `QasaAPIClient`).
/// Authorised with the VPN copy of the license token (`VPNKeychain.token`).
nonisolated struct VPNAPI: Sendable {
    let baseURL: URL
    var session: URLSession = .shared

    static func connectURL(_ base: URL) -> URL { base.appending(path: "/v1/vpn/connect") }
    static func statusURL(_ base: URL) -> URL { base.appending(path: "/v1/vpn/status") }
    static func disconnectURL(_ base: URL) -> URL { base.appending(path: "/v1/vpn/disconnect") }
    static func nodesURL(_ base: URL) -> URL { base.appending(path: "/v1/vpn/nodes") }

    /// A saved node that went away (offline, full, retired) answers 400: forget it and let
    /// the server pick, once.
    func connect(publicKey: String, nodeId: String?) async throws(VPNAPIError) -> VPNConnectResponse {
        do {
            return try await send(Self.connectURL(baseURL), body: VPNConnectRequest(client_public_key: publicKey, node_id: nodeId))
        } catch .badRequest where nodeId != nil {
            VPNSettings.nodeId = nil
            return try await send(Self.connectURL(baseURL), body: VPNConnectRequest(client_public_key: publicKey, node_id: nil))
        }
    }

    func status() async throws(VPNAPIError) -> VPNStatusResponse {
        try await send(Self.statusURL(baseURL), body: Optional<String>.none)
    }

    func nodes() async throws(VPNAPIError) -> [VPNNode] {
        let r: VPNNodesResponse = try await send(Self.nodesURL(baseURL), body: Optional<String>.none)
        return r.nodes ?? []
    }

    /// Best effort: if it fails the server ends the session once handshakes stop.
    func disconnect() async {
        let _: Data? = try? await raw(Self.disconnectURL(baseURL), body: Data("{}".utf8))
    }

    private func send<T: Decodable, B: Encodable>(_ url: URL, body: B?) async throws(VPNAPIError) -> T {
        let data: Data?
        if let body {
            guard let encoded = try? JSONEncoder().encode(body) else { throw .decoding }
            data = try await raw(url, body: encoded)
        } else {
            data = try await raw(url, body: nil)
        }
        guard let data, let value = try? JSONDecoder().decode(T.self, from: data) else { throw .decoding }
        return value
    }

    private func raw(_ url: URL, body: Data?) async throws(VPNAPIError) -> Data? {
        var request = URLRequest(url: url, timeoutInterval: 20)
        request.httpMethod = body == nil ? "GET" : "POST"
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = body
        }
        if let token = VPNKeychain.token {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        let result: (Data, URLResponse)
        do { result = try await session.data(for: request) } catch { throw .network }
        guard let http = result.1 as? HTTPURLResponse else { throw .network }
        switch http.statusCode {
        case 200...299: return result.0
        case 401: throw .unauthorized
        case 403: throw .forbidden
        case 400: throw .badRequest
        case 404 where url == Self.disconnectURL(baseURL): return nil
        default: throw .http(http.statusCode)
        }
    }
}
