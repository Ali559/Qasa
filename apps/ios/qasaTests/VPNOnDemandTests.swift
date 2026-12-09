import Foundation
import Testing
@testable import qasa

/// When iOS brings the tunnel up on its own (kill switch, auto-connect on untrusted Wi-Fi).
struct VPNOnDemandTests {
    @Test func allOffMeansNoOnDemand() {
        #expect(VPNOnDemand.rules(killSwitch: false, autoConnect: false, trustedSSIDs: [], userStopped: false) == nil)
    }

    @Test func turningItOffByHandSuspendsOnDemand() {
        #expect(VPNOnDemand.rules(killSwitch: true, autoConnect: true, trustedSSIDs: ["Home"], userStopped: true) == nil)
    }

    @Test func killSwitchConnectsOnEveryNetworkAndIgnoresTrustedOnes() {
        let rules = VPNOnDemand.rules(killSwitch: true, autoConnect: true, trustedSSIDs: ["Home"], userStopped: false)
        #expect(rules == [VPNOnDemandRuleSpec(action: .connect, wifiOnly: false, ssids: [])])
    }

    @Test func autoConnectSkipsTrustedWiFiThenConnectsOnWiFi() {
        let rules = VPNOnDemand.rules(killSwitch: false, autoConnect: true, trustedSSIDs: ["Home"], userStopped: false)
        #expect(rules == [
            VPNOnDemandRuleSpec(action: .ignore, wifiOnly: true, ssids: ["Home"]),
            VPNOnDemandRuleSpec(action: .connect, wifiOnly: true, ssids: []),
        ])
    }

    @Test func autoConnectWithNothingTrustedConnectsOnAnyWiFi() {
        let rules = VPNOnDemand.rules(killSwitch: false, autoConnect: true, trustedSSIDs: [], userStopped: false)
        #expect(rules == [VPNOnDemandRuleSpec(action: .connect, wifiOnly: true, ssids: [])])
    }
}
