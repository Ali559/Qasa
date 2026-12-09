import CryptoKit
import Foundation
import Testing
@testable import qasa

/// Records what `VPNService` asks iOS to do with the VPN profile.
@MainActor
final class FakeVPNManager: VPNManaging {
    var installed = false
    var active = false
    var calls: [String] = []
    var savedRules: [VPNOnDemandRuleSpec]?? = .none
    var savedIncludeAll: Bool?
    var saveError: Error?
    var reply = VPNSharedState()

    var isActive: Bool { active }
    func load() async -> Bool { calls.append("load"); return installed }
    func save(api: String, onDemand: [VPNOnDemandRuleSpec]?, includeAllNetworks: Bool) async throws {
        calls.append("save")
        if let saveError { throw saveError }
        installed = true
        savedRules = .some(onDemand)
        savedIncludeAll = includeAllNetworks
    }
    func start() throws { calls.append("start"); active = true }
    func stop() { calls.append("stop"); active = false }
    func remove() async { calls.append("remove"); installed = false }
    func send(_ message: VPNTunnelMessage) async -> VPNSharedState? { calls.append("send:\(message.op.rawValue)"); return reply }
}

@MainActor
@Suite(.serialized)
struct VPNServiceTests {
    init() {
        VPNSettings.reset()
        VPNKeychain.clear()
    }

    @Test func connectInstallsTheProfileWithKillSwitchRulesThenStarts() async {
        let fake = FakeVPNManager()
        let vpn = VPNService(manager: fake)
        await vpn.connect()
        let save = fake.calls.firstIndex(of: "save"), start = fake.calls.firstIndex(of: "start")
        #expect(save != nil && start != nil && save! < start!)
        #expect(fake.savedIncludeAll == true) // kill switch is on by default
        #expect(fake.savedRules == .some([VPNOnDemandRuleSpec(action: .connect, wifiOnly: false, ssids: [])]))
        #expect(VPNSettings.userStopped == false)
    }

    @Test func refusedProfileShowsPermissionDenied() async {
        let fake = FakeVPNManager()
        fake.saveError = NSError(domain: "NEVPNErrorDomain", code: 5)
        let vpn = VPNService(manager: fake)
        await vpn.connect()
        #expect(vpn.permissionDenied)
        #expect(!fake.calls.contains("start"))
    }

    @Test func disconnectingByHandWithKillSwitchOnTurnsOnDemandOff() async {
        let fake = FakeVPNManager()
        let vpn = VPNService(manager: fake)
        await vpn.connect()
        await vpn.disconnect()
        #expect(fake.savedRules == .some(nil))
        #expect(fake.calls.last == "stop")
        #expect(VPNSettings.userStopped)
        #expect(vpn.state.phase == .disconnected)
    }

    @Test func forgetStopsRemovesTheProfileAndClearsTheVPNSecrets() async {
        let fake = FakeVPNManager()
        fake.installed = true
        fake.active = true
        VPNKeychain.token = "t"
        VPNSettings.nodeId = "n1"
        let vpn = VPNService(manager: fake)
        await vpn.forget()
        #expect(fake.calls.contains("stop"))
        #expect(fake.calls.last == "remove")
        #expect(VPNKeychain.token == nil)
        #expect(VPNSettings.nodeId == nil)
    }

    @Test func trustedNetworkChangesResaveTheRules() async {
        let fake = FakeVPNManager()
        fake.installed = true
        VPNSettings.killSwitch = false
        let vpn = VPNService(manager: fake)
        await vpn.setAutoConnect(true)
        await vpn.trust("Cafe")
        #expect(VPNSettings.trustedSSIDs == ["Cafe"])
        #expect(fake.savedRules == .some([
            VPNOnDemandRuleSpec(action: .ignore, wifiOnly: true, ssids: ["Cafe"]),
            VPNOnDemandRuleSpec(action: .connect, wifiOnly: true, ssids: []),
        ]))
        await vpn.untrust("Cafe")
        #expect(VPNSettings.trustedSSIDs.isEmpty)
    }

    @Test func runningTunnelStateComesFromTheExtension() async {
        let fake = FakeVPNManager()
        fake.installed = true
        fake.active = true
        fake.reply = VPNSharedState(phase: .connected, nodeName: "fra-1", city: "Frankfurt")
        let vpn = VPNService(manager: fake)
        await vpn.refresh()
        #expect(vpn.state.phase == .connected)
        #expect(vpn.connected)
        #expect(vpn.city == "Frankfurt")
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

    @Test func forgetReleasesTheServerSessionWhileTheTokenIsStillThere() async {
        let fake = FakeVPNManager()
        fake.installed = true
        fake.active = true
        VPNKeychain.token = "t"
        var tokenAtRelease: String?
        var releasedBeforeStop = false
        let vpn = VPNService(manager: fake, release: {
            tokenAtRelease = VPNKeychain.token
            releasedBeforeStop = !fake.calls.contains("stop")
        })
        await vpn.forget()
        #expect(tokenAtRelease == "t")
        #expect(releasedBeforeStop)
        #expect(VPNKeychain.token == nil)
    }

    @Test func aStoppedTunnelNeverShowsBlocked() async {
        let fake = FakeVPNManager()
        fake.installed = true
        fake.active = false
        VPNSharedState(phase: .blocked, lastError: .noServers).save()
        defer { VPNSharedState().save() }
        let vpn = VPNService(manager: fake)
        await vpn.refresh()
        #expect(vpn.state.phase == .disconnected)
    }

    // Keychain tests live in this serialized suite: the VPN keychain is shared state.
    @Test func signedInUsersGetTheLockedPhoneTokenCopy() {
        VPNKeychain.token = nil
        VPNKeychain.adoptToken("t")
        #expect(VPNKeychain.token == "t")
        VPNKeychain.adoptToken(nil) // a locked-phone read returns nil: keep the copy
        #expect(VPNKeychain.token == "t")
        VPNKeychain.adoptToken("t2")
        #expect(VPNKeychain.token == "t2")
    }
}
