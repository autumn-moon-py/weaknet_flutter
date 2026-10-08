import Foundation
import NetworkExtension

/// 管理 NETunnelProviderManager：授权、启停、向扩展下发消息。
/// 全部状态变更与回调都在主线程，避免 FlutterResult / eventSink 跨线程访问。
@MainActor
final class TunnelManager {
    static let tunnelBundleId = "com.awu.weaknet.tunnel"
    static let appGroupId = "group.com.awu.weaknet"

    /// 已保存的隧道配置；首次 prepare 成功后填充
    private var manager: NETunnelProviderManager?
    /// 进行中的 prepare，避免连点两次重复 saveToPreferences
    private var prepareTask: Task<NETunnelProviderManager, Error>?

    private var connection: NEVPNConnection? { manager?.connection }

    /// 找回或新建隧道配置；首次调用会触发系统「允许 VPN 配置」授权框。
    func prepare() async throws -> NETunnelProviderManager {
        if let manager { return manager }
        if let prepareTask { return try await prepareTask.value }

        let task = Task { try await self.loadOrCreateManager() }
        prepareTask = task
        do {
            let manager = try await task.value
            self.manager = manager
            prepareTask = nil
            return manager
        } catch {
            prepareTask = nil
            throw error
        }
    }

    /// 启动隧道。
    func start() async throws {
        let manager = try await prepare()
        try manager.connection.startVPNTunnel()
    }

    func stop() {
        connection?.stopVPNTunnel()
    }

    var isRunning: Bool {
        connection?.status == .connected
    }

    /// 向扩展下发一条消息并等待应答。
    /// 扩展未运行、超时或异常一律返回 nil。
    func send(_ payload: String, timeout: TimeInterval = 3) async -> String? {
        guard let session = connection as? NETunnelProviderSession,
              session.status == .connected,
              let request = payload.data(using: .utf8) else {
            return nil
        }

        let gate = ResumeGate()
        do {
            let response: Data? = try await withCheckedThrowingContinuation { continuation in
                // 扩展无响应时 sendProviderMessage 可能既不抛错也不回调，
                // 必须靠超时兜底，否则调用方永久挂起
                DispatchQueue.main.asyncAfter(deadline: .now() + timeout) {
                    if gate.tryAcquire() {
                        continuation.resume(throwing: TunnelError.timeout)
                    }
                }
                do {
                    try session.sendProviderMessage(request) { data in
                        if gate.tryAcquire() {
                            continuation.resume(returning: data)
                        }
                    }
                } catch {
                    if gate.tryAcquire() {
                        continuation.resume(throwing: error)
                    }
                }
            }
            guard let response else { return nil }
            return String(data: response, encoding: .utf8)
        } catch {
            return nil
        }
    }

    /// 轮询等待连接建立。
    func waitUntilConnected(timeout: TimeInterval = 5) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if isRunning { return true }
            try? await Task.sleep(nanoseconds: 200_000_000)
        }
        return isRunning
    }

    private func loadOrCreateManager() async throws -> NETunnelProviderManager {
        let existing = try await NETunnelProviderManager.loadAllFromPreferences()
        if let matched = existing.first(where: {
            ($0.protocolConfiguration as? NETunnelProviderProtocol)?
                .providerBundleIdentifier == Self.tunnelBundleId
        }) {
            return matched
        }

        let manager = NETunnelProviderManager()
        let proto = NETunnelProviderProtocol()
        proto.providerBundleIdentifier = Self.tunnelBundleId
        proto.serverAddress = "WeakNet"
        proto.providerConfiguration = ["appGroup": Self.appGroupId]
        manager.protocolConfiguration = proto
        manager.localizedDescription = "WeakNet"
        manager.isEnabled = true
        try await manager.saveToPreferences()
        try await manager.loadFromPreferences()
        return manager
    }
}

private enum TunnelError: Error {
    case timeout
}

/// 保证 continuation 恰好 resume 一次：超时与扩展回调可能竞态到达。
private final class ResumeGate {
    private let lock = NSLock()
    private var used = false

    func tryAcquire() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if used { return false }
        used = true
        return true
    }
}
