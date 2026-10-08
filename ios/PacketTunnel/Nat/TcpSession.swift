import Darwin
import Foundation

/// TCP 会话三态，与 Kotlin 的 TcpState 一一对应。
enum TcpState {
    case synReceived
    case established
    case closed
}

/// 单条 TCP 会话：持有四元组、状态机与上游 BSD socket。
///
/// 与 Kotlin 的差异：
/// - `AtomicInteger` / `AtomicReference` 用 `NSLock` + 普通值替代（iOS 15 无 `NSLock.withLock`）；
/// - 序号在 Kotlin 是**有符号 Int**，这里用 `UInt32` 承载：递增一律 `&+`，
///   比较一律按无符号语义（调用方负责），溢出回绕数值与 Kotlin 等价；
/// - 上游连接用 BSD socket（非阻塞 connect + poll 实现超时）而非 NIO 的 SocketChannel：
///   保持 Kotlin 的「阻塞 connect + 阻塞读循环」结构；
/// - 实测结论（任务 B2）：iOS 不需要 protect()。隧道持有真正的默认路由 0.0.0.0/0 时，
///   扩展自身的 socket 会自动走物理网卡，故这里不做任何绑定，也不调用 SocketBinder。
final class TcpSession {
    /// connect 超时，防止连接被墙服务器时无限阻塞
    private static let connectTimeoutMs: Int32 = 5000
    /// 读超时（秒）：让 relayUpstream 循环周期性醒来检查 isClosed，避免 close() 无法唤醒阻塞读
    private static let receiveTimeoutSec: Int = 1

    let id: Int64
    let sourceIp: [UInt8]
    let sourcePort: UInt16
    let destIp: [UInt8]
    let destPort: UInt16

    /// 上游写串行队列：同一会话写入上游 socket 的字节顺序必须等于从 TUN 读取的字节顺序，
    /// 故所有写操作（含建连期间缓冲数据在建连后的刷出）都投递到本队列串行执行；
    /// 互斥锁只能保证「不并发」而不保证「有序」，故不再用 NSLock 做写串行化。
    let writeQueue = DispatchQueue(label: "com.awu.weaknet.tcp.write")

    private let lock = NSLock()
    private var _state: TcpState = .synReceived
    private var _lastActivityTime: Double = Date().timeIntervalSince1970 * 1000
    private var _serverSeq: UInt32 = 0
    private var _clientNextSeq: UInt32 = 0
    private var _fd: Int32?
    /// relay 循环是否正在使用 _fd：决定 close() 是直接关闭还是只 shutdown 唤醒
    private var _relayOwnsFd = false

    init(id: Int64, sourceIp: [UInt8], sourcePort: UInt16, destIp: [UInt8], destPort: UInt16) {
        self.id = id
        self.sourceIp = sourceIp
        self.sourcePort = sourcePort
        self.destIp = destIp
        self.destPort = destPort
    }

    var state: TcpState {
        lock.lock()
        defer { lock.unlock() }
        return _state
    }

    var isClosed: Bool { state == .closed }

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

    var serverSeq: UInt32 {
        get {
            lock.lock()
            defer { lock.unlock() }
            return _serverSeq
        }
        set {
            lock.lock()
            defer { lock.unlock() }
            _serverSeq = newValue
        }
    }

    /// Kotlin 的 addAndGetServerSeq：递增必须用 `&+` 保持无符号回绕语义。
    @discardableResult
    func addAndGetServerSeq(_ delta: Int) -> UInt32 {
        lock.lock()
        defer { lock.unlock() }
        _serverSeq = _serverSeq &+ UInt32(truncatingIfNeeded: delta)
        return _serverSeq
    }

    var clientNextSeq: UInt32 {
        get {
            lock.lock()
            defer { lock.unlock() }
            return _clientNextSeq
        }
        set {
            lock.lock()
            defer { lock.unlock() }
            _clientNextSeq = newValue
        }
    }

    /// 上游 socket 的文件描述符；未连接或已关闭时为 nil。
    var channel: Int32? {
        lock.lock()
        defer { lock.unlock() }
        return _fd
    }

    /// 与 Kotlin `TcpSession.key` 逐字符一致（仅作日志）。
    var key: String {
        "\(ByteUtils.ipToString(sourceIp)):\(sourcePort) -> \(ByteUtils.ipToString(destIp)):\(destPort)"
    }

    func isExpired(timeoutMs: Double = 60000) -> Bool {
        Date().timeIntervalSince1970 * 1000 - lastActivityTime > timeoutMs
    }

    // MARK: - 状态迁移

    /// CAS 语义的状态迁移：仅当当前状态等于 from 时才迁移。
    private func transition(from: TcpState, to: TcpState) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if _state == from {
            _state = to
            return true
        }
        return false
    }

    private func setChannel(_ fd: Int32) {
        lock.lock()
        defer { lock.unlock() }
        _fd = fd
    }

    /// relay 循环结束时取走 fd 的所有权（之后 close() 不再直接关闭它）。
    func takeChannelForClose() -> Int32? {
        lock.lock()
        defer { lock.unlock() }
        _relayOwnsFd = false
        let fd = _fd
        _fd = nil
        return fd
    }

    /// 原子地取出 fd 并接管其所有权：供中继线程使用。
    /// 「取 fd」与「置 relayOwns 标志」必须在同一把锁内完成，否则 close() 可能在这两步之间
    /// 以 relayOwns=false 直接关闭并置空 fd，之后 fd 号被内核复用，中继会读写到别的会话。
    /// 返回 nil 表示会话已关闭或 fd 已不可用，调用方应放弃中继。
    func takeFdForRelay() -> Int32? {
        lock.lock()
        defer { lock.unlock() }
        guard let fd = _fd, _state != .closed else { return nil }
        _relayOwnsFd = true
        return fd
    }

    // MARK: - 上游连接

    /// 阻塞式连接上游：非阻塞 connect + poll 实现 5s 超时，成功后恢复阻塞模式。
    func connectBlocking() -> Bool {
        let dstAddr = ByteUtils.ipToString(destIp)
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else {
            NSLog("NL-Tcp SocketChannel.open failed for \(dstAddr):\(destPort)")
            return false
        }
        // 写已关闭的对端时返回 EPIPE 而非触发 SIGPIPE，避免扩展进程被杀
        var one: Int32 = 1
        _ = setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))

        let originalFlags = fcntl(fd, F_GETFL, 0)
        _ = fcntl(fd, F_SETFL, originalFlags | O_NONBLOCK)

        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = destPort.bigEndian
        var sinAddr = in_addr()
        dstAddr.withCString { _ = inet_pton(AF_INET, $0, &sinAddr) }
        addr.sin_addr = sinAddr

        let rc = withUnsafePointer(to: &addr) { ptr -> Int32 in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                Darwin.connect(fd, sa, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        if rc != 0 {
            guard errno == EINPROGRESS else {
                NSLog("NL-Tcp connect failed to \(dstAddr):\(destPort) errno=\(errno)")
                Darwin.close(fd)
                return false
            }
            var pfd = pollfd(fd: fd, events: Int16(POLLOUT), revents: 0)
            let polled = Darwin.poll(&pfd, 1, Self.connectTimeoutMs)
            guard polled > 0 else {
                Darwin.close(fd)
                return false
            }
            var err: Int32 = 0
            var errLen = socklen_t(MemoryLayout<Int32>.size)
            _ = getsockopt(fd, SOL_SOCKET, SO_ERROR, &err, &errLen)
            guard err == 0 else {
                NSLog("NL-Tcp connect failed to \(dstAddr):\(destPort) so_error=\(err)")
                Darwin.close(fd)
                return false
            }
        }
        // 恢复阻塞模式
        _ = fcntl(fd, F_SETFL, originalFlags)

        // 读超时：让 relayUpstream 周期性检查 isClosed
        var tv = timeval(tv_sec: Self.receiveTimeoutSec, tv_usec: 0)
        _ = setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))

        // 先设置 fd，再 CAS 状态——确保 close() 能看到并关闭此 fd
        setChannel(fd)
        if !transition(from: .synReceived, to: .established) {
            // close() 可能已在此之前运行：fd 仍归本会话时显式关闭防泄漏
            if let leftover = takeChannelForClose() {
                Darwin.close(leftover)
            }
            return false
        }
        touch()
        return true
    }

    /// 幂等关闭：只有第一次调用真正执行。
    func close() {
        lock.lock()
        if _state == .closed {
            lock.unlock()
            return
        }
        _state = .closed
        let fd = _fd
        let relayOwns = _relayOwnsFd
        if !relayOwns {
            _fd = nil
        }
        lock.unlock()

        guard let fd else { return }
        // 先 shutdown 唤醒阻塞中的 read；若 relay 正在使用该 fd，由 relay 线程负责 close，
        // 避免此处 close 后 fd 号被复用、relay 误读其他会话的 socket
        _ = shutdown(fd, SHUT_RDWR)
        if !relayOwns {
            Darwin.close(fd)
        }
    }
}
