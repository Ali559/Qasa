import Foundation
import NetworkExtension
import WireGuardKit
import os

/// Qasa VPN's packet tunnel. The session (API calls, WireGuard, monitoring) lives in
/// `TunnelSession`; this class only maps iOS's lifecycle and the app's messages onto it.
nonisolated final class PacketTunnelProvider: NEPacketTunnelProvider {
    private var session: TunnelSession?

    override func startTunnel(options: [String: NSObject]?, completionHandler: @escaping (Error?) -> Void) {
        let raw = (protocolConfiguration as? NETunnelProviderProtocol)?.providerConfiguration?["api"] as? String
        guard let raw, let base = URL(string: raw) else {
            completionHandler(TunnelStartError(reason: .notSignedIn))
            return
        }
        let adapter = WireGuardAdapter(with: self) { level, message in
            Logger.tunnel.log(level: level == .error ? .error : .debug, "\(message, privacy: .public)")
        }
        let session = TunnelSession(adapter: adapter, api: VPNAPI(baseURL: base))
        self.session = session
        Task {
            do {
                try await session.start()
                completionHandler(nil)
            } catch {
                completionHandler(error)
            }
        }
    }

    override func stopTunnel(with reason: NEProviderStopReason, completionHandler: @escaping () -> Void) {
        let release: Bool = switch reason {
        case .userInitiated, .configurationRemoved, .configurationDisabled, .providerFailed,
             .authenticationCanceled, .userLogout:
            true
        default:
            false
        }
        guard let session else { return completionHandler() }
        Task {
            await session.stop(release: release)
            completionHandler()
        }
    }

    /// `{"op":"state"}` or `{"op":"switch","nodeId":…}`; answers `VPNSharedState` JSON.
    override func handleAppMessage(_ messageData: Data, completionHandler: ((Data?) -> Void)?) {
        guard let session,
              let message = try? JSONDecoder().decode(VPNTunnelMessage.self, from: messageData) else {
            completionHandler?(nil)
            return
        }
        Task {
            let state: VPNSharedState = switch message.op {
            case .switchNode: await session.switchNode(message.nodeId)
            case .state: await session.currentState()
            }
            completionHandler?(try? JSONEncoder().encode(state))
        }
    }
}
