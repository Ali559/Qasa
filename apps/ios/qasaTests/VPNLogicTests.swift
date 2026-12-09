import CryptoKit
import Foundation
import Testing
@testable import qasa

/// The tunnel's decisions (same rules and timings as Android's `VPNService`).
struct VPNLogicTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func clientAddressGetsSlash32UnlessItHasAPrefix() {
        #expect(VPNLogic.withPrefix("10.8.0.2") == "10.8.0.2/32")
        #expect(VPNLogic.withPrefix("10.8.0.2/24") == "10.8.0.2/24")
    }

    @Test func freshHandshakeIsConnected() {
        let r = VPNLogic.phase(lastHandshake: now - 10, tunnelUpSince: now - 600, now: now)
        #expect(r.phase == .connected)
        #expect(r.warnNoHandshake == false)
    }

    @Test func noHandshakeYetIsConnectingWithoutWarningForTheFirst45s() {
        let r = VPNLogic.phase(lastHandshake: nil, tunnelUpSince: now - 20, now: now)
        #expect(r.phase == .connecting)
        #expect(r.warnNoHandshake == false)
    }

    @Test func noHandshakeAfter45sWarns() {
        let r = VPNLogic.phase(lastHandshake: nil, tunnelUpSince: now - 50, now: now)
        #expect(r.phase == .connecting)
        #expect(r.warnNoHandshake == true)
    }

    @Test func staleHandshakeFallsBackToConnectingAndWarns() {
        let r = VPNLogic.phase(lastHandshake: now - 200, tunnelUpSince: now - 600, now: now)
        #expect(r.phase == .connecting)
        #expect(r.warnNoHandshake == true)
    }

    @Test func serverVerdicts() {
        let live = VPNStatusResponse(connected: true)
        let gone = VPNStatusResponse(connected: false)
        #expect(VPNLogic.verdict(status: .success(live), reconnectsLeft: 1) == .keep)
        #expect(VPNLogic.verdict(status: .failure(.unauthorized), reconnectsLeft: 1) == .block(.sessionEnded))
        #expect(VPNLogic.verdict(status: .failure(.forbidden), reconnectsLeft: 1) == .block(.sessionEnded))
        #expect(VPNLogic.verdict(status: .failure(.network), reconnectsLeft: 1) == .keep)
        #expect(VPNLogic.verdict(status: .success(gone), reconnectsLeft: 1) == .reconnect)
        #expect(VPNLogic.verdict(status: .success(gone), reconnectsLeft: 0) == .block(.sessionEnded))
    }

    @Test func startNeedsAToken() {
        #expect(VPNLogic.startPrecondition(token: nil, hasKey: true) == .notSignedIn)
        #expect(VPNLogic.startPrecondition(token: "", hasKey: true) == .notSignedIn)
        #expect(VPNLogic.startPrecondition(token: "t", hasKey: true) == nil)
    }

    @Test func configDefaultsMatchAndroid() throws {
        let json = #"{"endpoint":"1.2.3.4:51820","server_public_key":"abc=","client_ip":"10.8.0.2"}"#
        let cfg = try JSONDecoder().decode(VPNWireGuardConfig.self, from: Data(json.utf8))
        #expect(cfg.allowed_ips == ["0.0.0.0/0", "::/0"])
        #expect(cfg.persistent_keepalive == 25)
        #expect(cfg.dns == [])
    }

    @Test func connectResponseCarriesNodeAndUsage() throws {
        let json = #"""
        {"config":{"endpoint":"1.2.3.4:51820","server_public_key":"abc=","client_ip":"10.8.0.2"},
         "node":{"id":"n1","name":"fra-1","city":"Frankfurt"},
         "usage":{"bytes_used":5,"quota_bytes":10,"quota_gb":100,"throttled":false}}
        """#
        let r = try JSONDecoder().decode(VPNConnectResponse.self, from: Data(json.utf8))
        #expect(r.node?.city == "Frankfurt")
        #expect(r.usage?.quota_gb == 100)
    }

    @Test func keypairIsWireGuardCompatible() throws {
        VPNKeychain.clear()
        defer { VPNKeychain.clear() }
        let raw = VPNKeychain.privateKey()
        #expect(raw.count == 32)
        #expect(VPNKeychain.privateKey() == raw) // stable once made
        let expected = try Curve25519.KeyAgreement.PrivateKey(rawRepresentation: raw).publicKey.rawRepresentation
        #expect(Data(base64Encoded: VPNKeychain.publicKeyBase64()) == expected)
    }

    @Test func tokenCopyRoundTrips() {
        VPNKeychain.clear()
        defer { VPNKeychain.clear() }
        #expect(VPNKeychain.token == nil)
        VPNKeychain.token = "tok"
        #expect(VPNKeychain.token == "tok")
        VPNKeychain.token = nil
        #expect(VPNKeychain.token == nil)
    }

    @Test func sharedStateRoundTrips() throws {
        var s = VPNSharedState()
        s.phase = .blocked
        s.lastError = .noServers
        s.nodeName = "fra-1"
        let back = try JSONDecoder().decode(VPNSharedState.self, from: JSONEncoder().encode(s))
        #expect(back == s)
    }

    @Test func lastHandshakeIsTheNewestPeerHandshakeInTheUAPIDump() {
        let uapi = """
        private_key=aa
        public_key=bb
        last_handshake_time_sec=0
        last_handshake_time_nsec=0
        public_key=cc
        last_handshake_time_sec=1800000000
        last_handshake_time_nsec=5
        """
        #expect(VPNLogic.lastHandshake(fromUAPI: uapi) == Date(timeIntervalSince1970: 1_800_000_000))
        #expect(VPNLogic.lastHandshake(fromUAPI: "last_handshake_time_sec=0\n") == nil)
        #expect(VPNLogic.lastHandshake(fromUAPI: "") == nil)
    }

    @Test func permanentFailureBlocksOnlyWhenOnDemandCouldRestartTheTunnel() {
        #expect(VPNLogic.blocksOnFailure(killSwitch: true, autoConnect: false))
        #expect(VPNLogic.blocksOnFailure(killSwitch: false, autoConnect: true))
        #expect(!VPNLogic.blocksOnFailure(killSwitch: false, autoConnect: false))
    }
}
