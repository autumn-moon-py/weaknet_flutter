import Foundation

/// 上游数据读取器：轮询所有 UDP 会话读取上游响应。
/// 对应 Kotlin 的 engine/UpstreamReader.kt，只处理 UDP（TCP 由每条连接自己的 relay 循环读取）。
///
/// Kotlin 的轮询循环位于 VpnThread.udpJob（delay(15)）；iOS 没有等价的编排线程，
/// 故这里用 DispatchSourceTimer 承担该循环，节奏同为 15ms。
final class UpstreamReader {
    private static let pollIntervalMs = 15
    /// 复用同一个 buffer，避免每次轮询分配内存（对应 Kotlin 的 readBuffer）
    private static let bufferSize = 16384

    private let udpSessionManager: UdpSessionManager
    /// 弱引用避免与 PacketProcessor 形成循环引用（PacketProcessor 持有本对象）
    private weak var packetProcessor: PacketProcessor?

    private let stateLock = NSLock()
    private var _running = false
    private var pollTimer: DispatchSourceTimer?
    private let pollQueue = DispatchQueue(label: "com.awu.weaknet.upstream")

    private var readBuffer = [UInt8](repeating: 0, count: UpstreamReader.bufferSize)

    init(udpSessionManager: UdpSessionManager, packetProcessor: PacketProcessor) {
        self.udpSessionManager = udpSessionManager
        self.packetProcessor = packetProcessor
    }

    var running: Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        return _running
    }

    func poll() {
        guard running else { return }

        // 只轮询 UDP，TCP 由 per-connection 的 relay 循环各自阻塞读取
        for session in udpSessionManager.allSessions() {
            let bytesRead = session.read(into: &readBuffer)
            if bytesRead > 0 {
                let data = Array(readBuffer[0..<bytesRead])
                packetProcessor?.handleUdpResponse(session: session, data: data, length: bytesRead)
                session.touch()
            } else if bytesRead < 0 {
                // 读取失败说明 socket 已关闭或不可用，移除会话防止持续报错
                udpSessionManager.removeSession(
                    srcIp: ByteUtils.ipToString(session.sourceIp), srcPort: session.sourcePort,
                    dstIp: ByteUtils.ipToString(session.destIp), dstPort: session.destPort
                )
            }
        }
    }

    func start() {
        stateLock.lock()
        if _running {
            stateLock.unlock()
            return
        }
        _running = true
        stateLock.unlock()

        let timer = DispatchSource.makeTimerSource(queue: pollQueue)
        timer.schedule(deadline: .now(), repeating: .milliseconds(Self.pollIntervalMs))
        timer.setEventHandler { [weak self] in
            self?.poll()
        }
        timer.resume()

        stateLock.lock()
        pollTimer = timer
        stateLock.unlock()
    }

    func stop() {
        stateLock.lock()
        _running = false
        let timer = pollTimer
        pollTimer = nil
        stateLock.unlock()
        timer?.cancel()
    }
}
