import SwiftUI

struct VPNView: View {
    var onOpenMenu: (() -> Void)? = nil
    var onUpgrade: () -> Void = {}

    @Environment(AppSession.self) private var session
    private var vpn = VPNService.shared

    @State private var showServers = false
    @State private var showTrusted = false

    private var locale: Locale { AppLanguage.current.locale }

    var body: some View {
        @Bindable var vpn = vpn
        VStack(spacing: 0) {
            AppMenuHeader(title: L10n.tr("nav.vpn", locale: locale), onMenu: onOpenMenu)

            if !session.isPremium {
                premiumGate
            } else {
                premiumContent(vpn: vpn)
            }
        }
        .background(Theme.chrome.ignoresSafeArea())
        .task {
            guard session.isPremium else { return }
            await vpn.loadNodes()
            await vpn.watch()
        }
        .qasaPickerSheet(
            isPresented: $showServers,
            title: L10n.tr("vpn.chooseServer", locale: locale),
            selection: Binding(get: { vpn.selectedNodeId }, set: { id in Task { await vpn.selectNode(id) } }),
            options: { serverOptions }
        )
        .qasaActionSheet(isPresented: $showTrusted, title: L10n.tr("vpn.trustedNetworks", locale: locale)) {
            vpn.trustedSSIDs.map { ssid in
                SheetAction(icon: .delete, title: ssid, destructive: true) { Task { await vpn.untrust(ssid) } }
            }
        }
    }

    private var premiumGate: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(L10n.tr("settings.requiresPremium", locale: locale))
                .font(.qasa(14))
                .foregroundColor(Theme.textSecondary)
            PrimaryButton(title: L10n.tr("settings.upgradePremium", locale: locale), icon: .favorite) {
                onUpgrade()
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, Theme.screenPadding)
        .padding(.top, QasaTokens.Space.pageTop)
        .padding(.bottom, Theme.screenPadding)
    }

    private func premiumContent(vpn: VPNService) -> some View {
        ScrollView {
            VStack(spacing: 32) {
                VStack(spacing: 16) {
                    Text(L10n.tr("vpn.brand", locale: locale))
                        .font(.qasa(28, weight: .heavy))
                        .foregroundColor(Theme.textPrimary)

                    Button { showServers = true } label: {
                        HStack(spacing: 12) {
                            QasaIconImage(.location, size: 16)
                                .foregroundColor(Theme.cyan)
                            Text(serverLabel)
                                .font(.qasa(16))
                                .foregroundColor(Theme.textPrimary)
                                .lineLimit(1)
                        }
                        .padding(.horizontal, 25)
                        .padding(.vertical, 9)
                        .background(Theme.cardBackground)
                        .clipShape(Capsule())
                        .overlay(Capsule().stroke(Theme.stroke, lineWidth: 1))
                    }
                    .buttonStyle(PressableStyle())
                    .accessibilityLabel(L10n.tr("vpn.chooseServer", locale: locale))
                }

                powerDial(vpn: vpn)

                if let error = vpn.lastError {
                    Text(error)
                        .font(.qasa(13))
                        .foregroundColor(Theme.danger)
                        .multilineTextAlignment(.center)
                }
                if vpn.state.phase == .blocked {
                    PrimaryButton(title: L10n.tr("vpn.turnOff", locale: locale), kind: .secondary) {
                        Task { await vpn.disconnect() }
                    }
                }

                metricCard(
                    icon: .login,
                    label: L10n.tr("vpn.virtualIP", locale: locale),
                    value: vpn.assignedIP ?? "—",
                    highlighted: false
                )
                metricCard(
                    icon: .shieldLock,
                    label: L10n.tr("vpn.encryption", locale: locale),
                    value: "WireGuard",
                    highlighted: true
                )

                if let usage = vpn.state.usage, (usage.quota_bytes ?? 0) > 0 {
                    dataCard(usage)
                }

                securityFeaturesCard
            }
            .padding(.horizontal, Theme.screenPadding)
            .padding(.top, QasaTokens.Space.pageTop)
            .padding(.bottom, Theme.screenPadding + 40)
        }
    }

    private func powerDial(vpn: VPNService) -> some View {
        VStack(spacing: 0) {
            Button {
                Task {
                    if vpn.connected {
                        await vpn.disconnect()
                    } else {
                        await vpn.connect()
                    }
                }
            } label: {
                ZStack {
                    Circle()
                        .stroke(Theme.cyan.opacity(0.3), lineWidth: 1)
                        .frame(width: 160, height: 160)
                    Circle()
                        .stroke((dialColor ?? Theme.stroke).opacity(0.5), lineWidth: 1)
                        .frame(width: 140, height: 140)
                    Circle()
                        .fill(Theme.cardBackground)
                        .frame(width: 128, height: 128)
                        .overlay(
                            Circle().stroke(dialColor ?? Theme.stroke, lineWidth: 2)
                        )
                        .shadow(color: (dialColor ?? .clear).opacity(0.4), radius: 20)
                    if vpn.isBusy {
                        ProgressView()
                    } else {
                        QasaIconImage(.power, size: 36)
                            .foregroundColor(dialColor ?? Theme.textSecondary)
                    }
                }
            }
            .buttonStyle(PressableStyle())
            .disabled(vpn.isBusy)

            VStack(spacing: 8) {
                Text(L10n.tr(phaseKey, locale: locale))
                    .font(.qasa(20, weight: .semibold))
                    .foregroundColor(phaseTextColor)
            }
            .padding(.top, 32)
        }
        .padding(.vertical, 12)
    }

    private var securityFeaturesCard: some View {
        CardContainer(background: Theme.cardMuted) {
            VStack(alignment: .leading, spacing: 16) {
                Text(L10n.tr("vpn.securityFeatures", locale: locale))
                    .font(.qasa(20, weight: .semibold))
                    .foregroundColor(Theme.textPrimary)
                    .padding(.bottom, 8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .overlay(alignment: .bottom) {
                        Rectangle().fill(Theme.stroke).frame(height: 1)
                    }

                ToggleRow(
                    icon: .privacy,
                    iconColor: Theme.danger,
                    title: L10n.tr("vpn.killSwitch", locale: locale),
                    subtitle: L10n.tr("vpn.killSwitchSub", locale: locale),
                    isOn: Binding(get: { vpn.killSwitch }, set: { on in Task { await vpn.setKillSwitch(on) } }),
                    iconBackground: Theme.dangerBackground.opacity(0.35)
                )

                ToggleRow(
                    icon: .sync,
                    iconColor: Theme.cyan,
                    title: L10n.tr("vpn.autoConnect", locale: locale),
                    subtitle: L10n.tr("vpn.autoConnectWifiSub", locale: locale),
                    isOn: Binding(get: { vpn.autoConnect }, set: { on in Task { await vpn.setAutoConnect(on) } }),
                    iconBackground: Theme.cyan.opacity(0.12)
                )

                if vpn.autoConnect {
                    Button { Task { await vpn.trustCurrentNetwork() } } label: {
                        SettingsRow(
                            icon: .wifi,
                            title: L10n.tr("vpn.trustThisNetwork", locale: locale),
                            subtitle: L10n.tr("vpn.trustThisNetworkSub", locale: locale)
                        ) { EmptyView() }
                    }
                    .buttonStyle(.qasaRow)

                    if !vpn.trustedSSIDs.isEmpty {
                        Button { showTrusted = true } label: {
                            SettingsRow(icon: .check, title: L10n.tr("vpn.trustedNetworks", locale: locale)) {
                                RowValue(text: vpn.trustedSSIDs.count.formatted(.number.locale(locale)))
                                RowChevron()
                            }
                        }
                        .buttonStyle(.qasaRow)
                    }
                }
            }
        }
    }

    private var dialColor: Color? {
        switch vpn.state.phase {
        case .connected: Theme.accent
        case .connecting: Theme.cyan
        case .blocked: Theme.danger
        case .disconnected: nil
        }
    }

    private var phaseKey: String {
        switch vpn.state.phase {
        case .connected: "vpn.connected"
        case .connecting: "vpn.connecting"
        case .blocked: "vpn.blocked"
        case .disconnected: "vpn.disconnected"
        }
    }

    private var phaseTextColor: Color {
        switch vpn.state.phase {
        case .connected: Theme.success
        case .blocked: Theme.danger
        default: Theme.textSecondary
        }
    }

    /// Auto-select, then every node the API offers with its load (like Android's sheet).
    private var serverOptions: [PickerOption<String?>] {
        let load = L10n.tr("vpn.serverLoad", locale: locale)
        return [PickerOption(value: nil, label: L10n.tr("vpn.autoSelect", locale: locale))]
            + vpn.nodes.map { node in
                let pct = (Double(node.load_pct ?? 0) / 100).formatted(.percent.locale(locale))
                return PickerOption(value: node.id, label: "\(node.city) — \(node.name) · \(load) \(pct)")
            }
    }

    /// This month's data against the quota, and the throttle notice once it is used up.
    private func dataCard(_ usage: VPNUsage) -> some View {
        let used = usage.bytes_used ?? 0
        let quota = max(usage.quota_bytes ?? 1, 1)
        let fraction = min(max(Double(used) / Double(quota), 0), 1)
        let throttled = usage.throttled == true
        return CardContainer {
            VStack(alignment: .leading, spacing: 10) {
                SectionLabel(text: L10n.tr("vpn.dataThisMonth", locale: locale))
                Text(String(format: L10n.tr("vpn.dataUsedFmt", locale: locale), formatBytes(used), formatBytes(quota)))
                    .font(.kasoMono(16, weight: .regular))
                    .foregroundColor(Theme.textPrimary)
                ProgressView(value: fraction)
                    .tint(throttled || fraction >= 0.8 ? Theme.danger : Theme.accent)
                if throttled {
                    Text(String(format: L10n.tr("vpn.throttledFmt", locale: locale), usage.throttle_mbps ?? 5))
                        .font(.qasa(13))
                        .foregroundColor(Theme.danger)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// Binary units, matching the server's `gb_to_bytes` (1 GB = 1024³ bytes), as Android.
    private func formatBytes(_ bytes: Int64) -> String {
        let gb = Double(bytes) / 1_073_741_824
        return gb >= 1
            ? "\(gb.formatted(.number.precision(.fractionLength(1)).locale(locale))) GB"
            : "\((Double(bytes) / 1_048_576).formatted(.number.precision(.fractionLength(0)).locale(locale))) MB"
    }

    private var serverLabel: String {
        if let city = vpn.city, let node = vpn.nodeName {
            return "\(city) — \(node)"
        }
        return L10n.tr("vpn.autoSelect", locale: locale)
    }

    private func metricCard(icon: QasaIcon, label: String, value: String, highlighted: Bool) -> some View {
        VStack(spacing: 8) {
            QasaIconImage(icon, size: 16)
                .foregroundColor(Theme.accent)
            Text(label)
                .font(.qasa(12, weight: .semibold))
                .foregroundColor(Theme.textSecondary)
            Text(value)
                .font(.kasoMono(16, weight: .regular))
                .foregroundColor(Theme.textPrimary)
        }
        .frame(maxWidth: .infinity)
        .padding(17)
        .background(Theme.cardBackground)
        .clipShape(RoundedRectangle(cornerRadius: Theme.cornerRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.cornerRadius, style: .continuous)
                .stroke(highlighted ? Theme.accent : Theme.stroke, lineWidth: highlighted ? 1.5 : 1)
        )
    }
}

#Preview {
    VPNView()
        .environment(AppSession())
}
