import CryptoKit
import Foundation
import Network
import WireGuardKit
import os

/// The device side of a Qasa VPN session, run inside the packet tunnel extension: asks the
/// API for a session, runs it through wireguard-go, watches handshakes and the server, and
/// publishes `VPNSharedState` for the app. Same rules as Android's `VPNService`.
actor TunnelSession {
    private let adapter: WireGuardAdapter
    private let api: VPNAPI
    private var state = VPNSharedState.load()
    private var monitor: Task<Void, Never>?
    private var tunnelUpSince = Date()
    private var reconnectsLeft = VPNLogic.maxAutoReconnects
    private var adapterRunning = false
    /// Set by `stop()`: work still awaiting (a connect, a retry) must not touch the tunnel after.
    private var stopped = false
    private var retry: Task<Void, Never>?

    init(adapter: WireGuardAdapter, api: VPNAPI) {
        self.adapter = adapter
        self.api = api
    }

    /// Brings the tunnel up. Throws only when the start should fail (no on-demand rule that
    /// would restart it); otherwise a failure leaves a blocked tunnel running.
    func start() async throws {
        if let reason = VPNLogic.startPrecondition(token: VPNKeychain.token, hasKey: true) {
            try await fail(reason)
            return
        }
        do {
            try await connect(nodeId: VPNSettings.nodeId)
        } catch let error as VPNAPIError {
            try await fail(VPNLogic.reason(for: error))
        }
    }

    /// Region picker: move the running tunnel to another node in place.
    func switchNode(_ nodeId: String?) async -> VPNSharedState {
        VPNSettings.nodeId = nodeId
        do {
            try await connect(nodeId: nodeId)
        } catch let error as VPNAPIError {
            try? await fail(VPNLogic.reason(for: error))
        } catch {
            try? await fail(.networkError)
        }
        return state
    }

    func currentState() -> VPNSharedState { state }

    /// `release`: the user turned it off or the profile went away, so tell the server.
    /// Transient stops keep the session; the server drops it after 5 minutes without handshakes.
    func stop(release: Bool) async {
        stopped = true
        monitor?.cancel()
        monitor = nil
        retry?.cancel()
        retry = nil
        if adapterRunning {
            await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
                adapter.stop { _ in done.resume() }
            }
            adapterRunning = false
        }
        if release { await api.disconnect() }
        state = VPNSharedState(usage: state.usage)
        state.save()
    }

    // MARK: - Connect

    private func connect(nodeId: String?) async throws {
        let response = try await api.connect(publicKey: VPNKeychain.publicKeyBase64(), nodeId: nodeId)
        guard !stopped else { throw CancellationError() }
        guard let cfg = response.config, let tunnel = Self.tunnelConfiguration(cfg) else {
            throw VPNAPIError.decoding
        }
        try await apply(tunnel)
        tunnelUpSince = Date()
        reconnectsLeft = VPNLogic.maxAutoReconnects
        state.phase = .connecting
        state.nodeId = response.node?.id
        state.nodeName = response.node?.name
        state.city = response.node?.city
        state.assignedIP = cfg.client_ip
        state.lastError = nil
        state.warnNoHandshake = false
        if let usage = response.usage { state.usage = usage }
        state.save()
        startMonitor()
    }

    /// Starts the adapter, or reconfigures it in place when it already runs.
    private func apply(_ tunnel: TunnelConfiguration) async throws {
        guard !stopped else { throw CancellationError() }
        let running = adapterRunning
        let error: WireGuardAdapterError? = await withCheckedContinuation { done in
            if running {
                adapter.update(tunnelConfiguration: tunnel) { done.resume(returning: $0) }
            } else {
                adapter.start(tunnelConfiguration: tunnel) { done.resume(returning: $0) }
            }
        }
        if let error {
            Logger.tunnel.error("adapter: \(String(describing: error), privacy: .public)")
            throw VPNAPIError.network
        }
        adapterRunning = true
    }

    // MARK: - Failure

    private func fail(_ reason: VPNBlockReason) async throws {
        guard !stopped else { return }
        guard VPNLogic.blocksOnFailure(killSwitch: VPNSettings.killSwitch, autoConnect: VPNSettings.autoConnect) else {
            state = VPNSharedState(usage: state.usage, lastError: reason)
            state.save()
            throw TunnelStartError(reason: reason)
        }
        await block(reason)
    }

    /// Holds every route in the tunnel with a peer nobody answers for, so nothing leaks and
    /// iOS doesn't restart the tunnel in a loop. The app explains and offers "Turn off VPN".
    private func block(_ reason: VPNBlockReason) async {
        monitor?.cancel()
        monitor = nil
        try? await apply(Self.blockedConfiguration())
        guard !stopped else { return }
        state = VPNSharedState(phase: .blocked, usage: state.usage, lastError: reason)
        state.save()
        // Offline, a 5xx, or a phone not unlocked since boot: keep trying behind the block.
        if !VPNLogic.isPermanent(reason) { startRetry() }
    }

    private func startRetry() {
        guard retry == nil else { return }
        retry = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: VPNLogic.retryInterval)
                guard !Task.isCancelled, let self else { return }
                if await self.retryOnce() { return }
            }
        }
    }

    /// True when the retrying should stop (connected, stopped, or a final failure).
    private func retryOnce() async -> Bool {
        guard !stopped, state.phase == .blocked else { return true }
        guard VPNLogic.startPrecondition(token: VPNKeychain.token, hasKey: true) == nil else { return false }
        do {
            try await connect(nodeId: VPNSettings.nodeId)
            retry = nil
            return true
        } catch let error as VPNAPIError {
            let reason = VPNLogic.reason(for: error)
            if stopped { return true }
            state.lastError = reason
            state.save()
            if VPNLogic.isPermanent(reason) { retry = nil; return true }
            return false
        } catch {
            return stopped
        }
    }

    // MARK: - Monitor

    private func startMonitor() {
        monitor?.cancel()
        monitor = Task { [weak self] in
            var tick = 0
            while !Task.isCancelled {
                try? await Task.sleep(for: VPNLogic.monitorInterval)
                guard !Task.isCancelled, let self else { return }
                tick += 1
                await self.readLocalStats()
                if tick % VPNLogic.serverCheckTicks == 0, await !self.checkServer() { return }
            }
        }
    }

    private func readLocalStats() async {
        let uapi: String? = await withCheckedContinuation { done in
            adapter.getRuntimeConfiguration { done.resume(returning: $0) }
        }
        let handshake = uapi.flatMap(VPNLogic.lastHandshake(fromUAPI:))
        guard !stopped, state.phase != .blocked else { return }
        let r = VPNLogic.phase(lastHandshake: handshake, tunnelUpSince: tunnelUpSince, now: Date())
        if r.phase == .connected { reconnectsLeft = VPNLogic.maxAutoReconnects }
        if state.phase != r.phase || state.warnNoHandshake != r.warnNoHandshake {
            state.phase = r.phase
            state.warnNoHandshake = r.warnNoHandshake
            state.save()
        }
    }

    /// Returns false when the monitor should stop.
    private func checkServer() async -> Bool {
        let result: Result<VPNStatusResponse, VPNAPIError>
        do { result = .success(try await api.status()) } catch { result = .failure(error) }
        if case .success(let s) = result, let usage = s.usage {
            state.usage = usage
            state.save()
        }
        switch VPNLogic.verdict(status: result, reconnectsLeft: reconnectsLeft) {
        case .keep:
            return true
        case .reconnect:
            reconnectsLeft -= 1
            do {
                try await connect(nodeId: VPNSettings.nodeId)
            } catch let error as VPNAPIError {
                await block(VPNLogic.reason(for: error))
            } catch {
                await block(.networkError)
            }
            return false // connect started a new monitor, or we are blocked
        case .block(let reason):
            await block(reason)
            return false
        }
    }

    // MARK: - Configurations

    static func tunnelConfiguration(_ cfg: VPNWireGuardConfig) -> TunnelConfiguration? {
        guard let privateKey = PrivateKey(rawValue: VPNKeychain.privateKey()),
              let serverKey = PublicKey(base64Key: cfg.server_public_key),
              let address = IPAddressRange(from: VPNLogic.withPrefix(cfg.client_ip)),
              let endpoint = Endpoint(from: cfg.endpoint) else { return nil }
        var iface = InterfaceConfiguration(privateKey: privateKey)
        iface.addresses = [address]
        iface.dns = cfg.dns.compactMap(DNSServer.init(from:))
        var peer = PeerConfiguration(publicKey: serverKey)
        peer.endpoint = endpoint
        // `::/0` stays in on purpose: IPv6 is routed into the tunnel and dropped, not leaked.
        peer.allowedIPs = cfg.allowed_ips.compactMap(IPAddressRange.init(from:))
        peer.persistentKeepAlive = UInt16(clamping: cfg.persistent_keepalive)
        return TunnelConfiguration(name: "Qasa VPN", interface: iface, peers: [peer])
    }

    /// All routes into the tunnel, sent to a throwaway key at a discard address: dropped.
    static func blockedConfiguration() -> TunnelConfiguration {
        var iface = InterfaceConfiguration(privateKey: PrivateKey())
        iface.addresses = [IPAddressRange(from: "10.255.255.254/32")!]
        iface.dns = [DNSServer(from: "10.255.255.254")!]
        var peer = PeerConfiguration(publicKey: PrivateKey().publicKey)
        peer.endpoint = Endpoint(from: "127.0.0.1:9")
        peer.allowedIPs = ["0.0.0.0/0", "::/0"].compactMap(IPAddressRange.init(from:))
        return TunnelConfiguration(name: "Qasa VPN", interface: iface, peers: [peer])
    }
}

struct TunnelStartError: LocalizedError {
    let reason: VPNBlockReason
    var errorDescription: String? { reason.rawValue }
}

extension Logger {
    nonisolated static let tunnel = Logger(subsystem: "alibarznji.qasa.tunnel", category: "tunnel")
}
