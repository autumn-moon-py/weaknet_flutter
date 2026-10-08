import Foundation

/// TCP 会话表：按四元组管理所有活跃会话。
/// Kotlin 的 ConcurrentHashMap → NSLock + Dictionary；buildKey 格式逐字符一致。
final class TcpSessionManager {
    private let lock = NSLock()
    private var sessions: [String: TcpSession] = [:]
    private var idGen: Int64 = 0

    func getSession(srcIp: String, srcPort: UInt16, dstIp: String, dstPort: UInt16) -> TcpSession? {
        lock.lock()
        defer { lock.unlock() }
        return sessions[buildKey(srcIp: srcIp, srcPort: srcPort, dstIp: dstIp, dstPort: dstPort)]
    }

    func createSession(
        sourceIp: [UInt8],
        sourcePort: UInt16,
        destIp: [UInt8],
        destPort: UInt16,
        clientSeq: UInt32
    ) -> TcpSession {
        let key = buildKey(
            srcIp: ByteUtils.ipToString(sourceIp), srcPort: sourcePort,
            dstIp: ByteUtils.ipToString(destIp), dstPort: destPort
        )
        lock.lock()
        defer { lock.unlock() }
        // 同一四元组已有残留会话先关闭，避免状态机混乱
        sessions.removeValue(forKey: key)?.close()
        idGen += 1
        let session = TcpSession(
            id: idGen,
            sourceIp: sourceIp, sourcePort: sourcePort,
            destIp: destIp, destPort: destPort
        )
        // clientSeq 来自网络字节，回绕必须用 &+
        session.clientNextSeq = clientSeq &+ 1
        sessions[key] = session
        return session
    }

    func removeSession(_ session: TcpSession) {
        lock.lock()
        defer { lock.unlock() }
        session.close()
        let key = buildKey(
            srcIp: ByteUtils.ipToString(session.sourceIp), srcPort: session.sourcePort,
            dstIp: ByteUtils.ipToString(session.destIp), dstPort: session.destPort
        )
        sessions.removeValue(forKey: key)
    }

    func cleanupExpired() {
        let now = Date().timeIntervalSince1970 * 1000
        lock.lock()
        defer { lock.unlock() }
        for (key, session) in sessions where now - session.lastActivityTime > 60000 {
            session.close()
            sessions.removeValue(forKey: key)
        }
    }

    func allSessions() -> [TcpSession] {
        lock.lock()
        defer { lock.unlock() }
        return Array(sessions.values)
    }

    var activeCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return sessions.count
    }

    /// 与 Kotlin TcpSessionManager.buildKey 逐字符一致（无空格）。
    private func buildKey(srcIp: String, srcPort: UInt16, dstIp: String, dstPort: UInt16) -> String {
        "\(srcIp):\(srcPort)->\(dstIp):\(dstPort)"
    }
}
