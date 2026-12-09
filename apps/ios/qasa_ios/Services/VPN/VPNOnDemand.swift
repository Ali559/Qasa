import NetworkExtension

/// One on-demand rule, kept as plain data so the rule table is unit tested.
nonisolated struct VPNOnDemandRuleSpec: Equatable, Sendable {
    enum Action: Sendable { case connect, ignore }
    var action: Action
    var wifiOnly: Bool
    var ssids: [String]
}

/// When iOS brings the tunnel up by itself. First matching rule wins.
nonisolated enum VPNOnDemand {
    /// nil = on-demand off.
    static func rules(killSwitch: Bool, autoConnect: Bool, trustedSSIDs: [String], userStopped: Bool) -> [VPNOnDemandRuleSpec]? {
        // Turned off by hand: otherwise iOS would reconnect at once.
        if userStopped { return nil }
        // "Block internet if VPN drops": everywhere, trusted networks included.
        if killSwitch { return [.init(action: .connect, wifiOnly: false, ssids: [])] }
        guard autoConnect else { return nil }
        // iOS can't tell open Wi-Fi from secured, so: every Wi-Fi except the ones the user trusts.
        var rules: [VPNOnDemandRuleSpec] = []
        if !trustedSSIDs.isEmpty { rules.append(.init(action: .ignore, wifiOnly: true, ssids: trustedSSIDs)) }
        rules.append(.init(action: .connect, wifiOnly: true, ssids: []))
        return rules
    }

    static func makeRules(_ specs: [VPNOnDemandRuleSpec]) -> [NEOnDemandRule] {
        specs.map { spec in
            let rule: NEOnDemandRule = spec.action == .connect ? NEOnDemandRuleConnect() : NEOnDemandRuleIgnore()
            rule.interfaceTypeMatch = spec.wifiOnly ? .wiFi : .any
            if !spec.ssids.isEmpty { rule.ssidMatch = spec.ssids }
            return rule
        }
    }
}
