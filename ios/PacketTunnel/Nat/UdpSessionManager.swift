import Darwin
import Foundation

/// UDP 会话管理器：按四元组管理 UDP 会话，配合 UpstreamReader 轮询读取响应。
/// 对应 Kotlin 的 nat/UdpSessionManager.kt。
///
/// 与 Kotlin 的差异：
/// - Kotlin 用 NIO 的 DatagramChannel（非阻塞 + connect）；这里用 BSD UDP socket：
///   socket(AF_INET, SOCK_DGRAM, 0) + O_NONBLOCK + connect，语义等价，不使用 NWConnection；
/// - Kotlin 在创建会话时调用 vpnService.protect()；实测结论（任务 B2）iOS 不需要任何绑定：
///   隧道持有真正的默认路由 0.0.0.0/0 时，扩展自身的 socket 会自动走物理网卡，
///   故这里不做绑定，也不调用 SocketBinder；
/// - key 与回写包头都使用 app 的原始源端口，真实 socket 的本地端口由内核分配（与 Kotlin 一致）。
final class UdpSessionManager {

    /// 单条 UDP 会话：持有上游 UDP socket 与四元组。
    ///
    /// fd 生命周期沿用 B3 的原子取用模式：所有 socket 操作都在同一把锁内完成
    /// 「取 fd + 使用」，close() 先在同一把锁内置空 fd、再在锁外关闭，
    /// 因此 fd 号在被关闭前不会释放给内核复用，读取方也不会拿到已关闭的 fd 去读别的会话。
    final class UdpSession {
        let sourceIp: [UInt8]
        let sourcePort: UInt16
        let destIp: [UInt8]
        let destPort: UInt16

        private let lock = NSLock()
        private var _fd: Int32?
        private var _closed = false
        private var _lastActivityTime: Double = Date().timeIntervalSince1970 * 1000

        init(fd: Int32, sourceIp: [UInt8], sourcePort: UInt16, destIp: [UInt8], destPort: UInt16) {
            self._fd = fd
            self.sourceIp = sourceIp
            self.sourcePort = sourcePort
            self.destIp = destIp
            self.destPort = destPort
        }

        var isClosed: Bool {
            lock.lock()
            defer { lock.unlock() }
            return _closed
        }

        var lastActivityTime: Double {
            get {
                lock.lock()
                defer { lock.unlock() }
                return _lastActivityTime
            }
            set {
                lock.lock()
                defer { lock.unlock() }
                _lastActivityTime = newValue
            }
        }

        func touch() {
            lastActivityTime = Date().timeIntervalSince1970 * 1000
        }

        /// 非阻塞读取上游数据报。返回值与 Kotlin 非阻塞 DatagramChannel.read 对齐：
        /// >0 读到的字节数；0 暂无数据可读（EAGAIN）；-1 会话已关闭或读失败。
        func read(into buffer: inout [UInt8]) -> Int {
            lock.lock()
            defer { lock.unlock() }
            guard let fd = _fd, !_closed else { return -1 }
            let n = buffer.withUnsafeMutableBytes { raw -> Int in
                Darwin.recv(fd, raw.baseAddress, raw.count, 0)
            }
            if n < 0 {
                let err = errno
                // 无数据可读等价于 Kotlin 非阻塞 read 返回 0
                if err == EAGAIN || err == EWOULDBLOCK || err == EINTR { return 0 }
                return -1
            }
            return n
        }

        /// 向上游发送一个数据报；返回是否全部发出。
        func write(_ payload: [UInt8]) -> Bool {
            lock.lock()
            defer { lock.unlock() }
            guard let fd = _fd, !_closed else { return false }
            let n = payload.withUnsafeBytes { raw -> Int in
                Darwin.send(fd, raw.baseAddress, payload.count, 0)
            }
            return n == payload.count
        }

        /// 幂等关闭：先置空 fd 再关闭，调用方不应再使用本会话。
        func close() {
            lock.lock()
            if _closed {
                lock.unlock()
                return
            }
            _closed = true
            let fd = _fd
            _fd = nil
            lock.unlock()
            if let fd {
                Darwin.close(fd)
            }
        }
    }

    private let lock = NSLock()
    private var sessions: [String: UdpSession] = [:]
    /// 空闲超时：与 Kotlin 一致，30000ms
    private let timeoutMs: Double = 30000

    /// 取用或新建会话；同一四元组只创建一个 socket（等价于 Kotlin 的双检锁）。
    func getOrCreateSession(
        srcIp: [UInt8], srcPort: UInt16,
        dstIp: [UInt8], dstPort: UInt16
    ) -> UdpSession? {
        let srcIpStr = ByteUtils.ipToString(srcIp)
        let dstIpStr = ByteUtils.ipToString(dstIp)
        let key = buildKey(srcIp: srcIpStr, srcPort: srcPort, dstIp: dstIpStr, dstPort: dstPort)

        lock.lock()
        defer { lock.unlock() }

        if let existing = sessions[key] {
            existing.touch()
            return existing
        }

        let fd = socket(AF_INET, SOCK_DGRAM, 0)
        guard fd >= 0 else { return nil }

        // 非阻塞：UpstreamReader 统一轮询，连接与读写都不能阻塞
        let flags = fcntl(fd, F_GETFL, 0)
        if flags < 0 || fcntl(fd, F_SETFL, flags | O_NONBLOCK) < 0 {
            Darwin.close(fd)
            return nil
        }

        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = dstPort.bigEndian
        var sinAddr = in_addr()
        dstIpStr.withCString { _ = inet_pton(AF_INET, $0, &sinAddr) }
        addr.sin_addr = sinAddr

        let rc = withUnsafePointer(to: &addr) { ptr -> Int32 in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                Darwin.connect(fd, sa, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard rc == 0 else {
            // 创建失败必须回滚关闭 socket，避免 fd 泄漏
            Darwin.close(fd)
            return nil
        }

        let session = UdpSession(
            fd: fd, sourceIp: srcIp, sourcePort: srcPort, destIp: dstIp, destPort: dstPort
        )
        sessions[key] = session
        return session
    }

    func removeSession(srcIp: String, srcPort: UInt16, dstIp: String, dstPort: UInt16) {
        let key = buildKey(srcIp: srcIp, srcPort: srcPort, dstIp: dstIp, dstPort: dstPort)
        lock.lock()
        let session = sessions.removeValue(forKey: key)
        lock.unlock()
        session?.close()
    }

    func cleanupExpired() {
        let now = Date().timeIntervalSince1970 * 1000
        lock.lock()
        defer { lock.unlock() }
        for (key, session) in sessions where now - session.lastActivityTime > timeoutMs {
            session.close()
            sessions.removeValue(forKey: key)
        }
    }

    func allSessions() -> [UdpSession] {
        lock.lock()
        defer { lock.unlock() }
        return Array(sessions.values)
    }

    var activeCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return sessions.count
    }

    /// 关停时释放全部会话。
    func closeAll() {
        lock.lock()
        let all = Array(sessions.values)
        sessions.removeAll()
        lock.unlock()
        all.forEach { $0.close() }
    }

    /// 与 Kotlin UdpSessionManager.buildKey 逐字符一致（无空格）。
    private func buildKey(srcIp: String, srcPort: UInt16, dstIp: String, dstPort: UInt16) -> String {
        "\(srcIp):\(srcPort)->\(dstIp):\(dstPort)"
    }
}
