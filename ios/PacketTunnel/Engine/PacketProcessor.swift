import Darwin
import Foundation

/// 数据包处理核心——用户态 TCP/UDP 代理（对应 Kotlin PacketProcessor）。
///
/// 分片重组在最前接入；TCP 走伪造 SYN-ACK + socket 中继，UDP 经 UdpSessionManager
/// 转发、DNS 走独立通道，ICMP 构造 echo reply。
/// 延迟施加（任务 C2）、操控管线（任务 C1）、闪断（任务 C5）在调用点处以
/// 显式注释标出，保持结构可插入。
///
/// 线程模型（对应 Kotlin 的线程池）：
/// - 上游 TCP 写 → 每会话一条串行队列（TcpSession.writeQueue），保证同一会话字节流有序；
///   跨会话仍并发。原来共用的 4 宽 OperationQueue 只有互斥、不保证顺序，会乱序写坏字节流。
/// - connectExecutor（CachedThreadPool）→ 并发队列，每个连接生命周期独占一个任务
/// - udpExecutor（CachedThreadPool）→ 并发队列；dnsExecutor/icmpExecutor（单线程）→ 串行队列
/// - UDP 上游轮询 → UpstreamReader（15ms 定时器）
/// - 空闲会话清理 → DispatchSourceTimer，每 10s 一次
/// - 写 TUN 的互斥 → NSLock
final class PacketProcessor {
    private static let maxPendingPerSession = 1024 * 1024 // 1 MB
    /// 1460 = MTU(1500) - IP 头(20) - TCP 头(20)：单次读取不超过一个 MTU 包
    private static let maxReadSize = TunnelSettings.mtu - 40
    /// 空闲会话清理间隔（秒）：与 Android VpnThread.cleanupJob 的 10s 对齐
    private static let cleanupIntervalSec = 10

    private let tcpSessionManager: TcpSessionManager
    private let udpSessionManager: UdpSessionManager
    private let tunnelOutput: PacketFlowChannel

    /// IP 分片重组器：大 UDP 报文被内核分片后逐片到达 TUN，需重组后才能提取完整载荷
    private let fragmentReassembler = IpFragmentReassembler()

    private let tunLock = NSLock()
    private let pendingLock = NSLock()
    private let statsLock = NSLock()
    private let pipelineLock = NSLock()

    /// 操纵管线：可由 setCondition 指令在运行中整体替换，即时生效
    private var _pipeline: ManipulationPipeline

    /// 当前操纵管线快照（加锁读取，避免替换时的竞态）
    private var pipeline: ManipulationPipeline {
        pipelineLock.lock()
        defer { pipelineLock.unlock() }
        return _pipeline
    }

    private let connectQueue = DispatchQueue(label: "com.awu.weaknet.connect", attributes: .concurrent)
    /// 对应 Kotlin 的 udpExecutor（CachedThreadPool）：按需并发，避免 per-packet delay 占满线程
    private let udpQueue = DispatchQueue(label: "com.awu.weaknet.udp", attributes: .concurrent)
    /// 对应 Kotlin 的 dnsExecutor（单线程）：保证 DNS 及时处理，不被其他流量占满
    private let dnsQueue = DispatchQueue(label: "com.awu.weaknet.dns")
    /// 对应 Kotlin 的 icmpExecutor（单线程）：不被 UDP 流量阻塞，保证 ping 延迟准确
    private let icmpQueue = DispatchQueue(label: "com.awu.weaknet.icmp")

    /// UDP 上游读取器：15ms 轮询所有 UDP 会话读取响应
    private lazy var upstreamReader = UpstreamReader(
        udpSessionManager: udpSessionManager,
        packetProcessor: self
    )

    /// DNS 故障类型与劫持 IP 由 pipeline 提供，运行中随 setCondition 一起变化。

    private let cleanupQueue = DispatchQueue(label: "com.awu.weaknet.cleanup")
    private var cleanupTimer: DispatchSourceTimer?

    /// 闪断调度器与 50ms tick 定时器（对应 Android VpnThread.disconnectJob）。
    /// 由 updatePipeline 在条件下发时按需重建；读写用独立锁保护，避免与包处理线程竞态。
    private let disconnectQueue = DispatchQueue(label: "com.awu.weaknet.disconnect")
    private let disconnectLock = NSLock()
    private var _disconnectScheduler: DisconnectScheduler?
    private var _disconnectTimer: DispatchSourceTimer?

    private var disconnectScheduler: DisconnectScheduler? {
        disconnectLock.lock()
        defer { disconnectLock.unlock() }
        return _disconnectScheduler
    }

    /// SYN-ACK 已发出但真实连接尚未建立期间缓存的应用数据，连接成功后一次性写入
    private var pendingData: [Int64: [UInt8]] = [:]

    private var totalBytesSent: Int64 = 0
    private var totalBytesReceived: Int64 = 0
    private var totalPacketsSent: Int64 = 0
    private var totalPacketsReceived: Int64 = 0

    /// 速率采样基准（对应 Android VpnThread 的 lastSpeedCalcTime / lastBytesSent）
    private var lastSpeedCalcTimeMs: Double = Date().timeIntervalSince1970 * 1000
    private var lastBytesSent: Int64 = 0
    private var lastBytesReceived: Int64 = 0

    init(
        tcpSessionManager: TcpSessionManager,
        udpSessionManager: UdpSessionManager,
        tunnelOutput: PacketFlowChannel,
        pipeline: ManipulationPipeline
    ) {
        self.tcpSessionManager = tcpSessionManager
        self.udpSessionManager = udpSessionManager
        self.tunnelOutput = tunnelOutput
        self._pipeline = pipeline
        startCleanupTimer()
    }

    /// 运行中替换操纵管线（setCondition 指令），下一包即生效，不重启隧道。
    func updatePipeline(_ newPipeline: ManipulationPipeline) {
        pipelineLock.lock()
        _pipeline = newPipeline
        pipelineLock.unlock()
        // 闪断配置随管线一起变化：按需启动/重建/停止 50ms tick 定时器
        applyDisconnectConfig()
    }

    /// 由 PacketTunnelProvider 在隧道建立后调用，启动 UDP 上游轮询。
    func start() {
        upstreamReader.start()
        applyDisconnectConfig()
    }

    // MARK: - 入口

    func processPacket(_ data: [UInt8]) {
        // 先尝试重组 IP 分片；非分片包直接返回原数据，分片未齐返回 nil
        guard let reassembled = fragmentReassembler.process(data, length: data.count) else { return }
        guard let packet = IpPacket.parse(reassembled) else { return }
        let ip = packet.ipHeader
        if isDisconnected { return }
        if TunnelState.shared.isPaused { return }

        if ip.isTcp {
            handleTcp(packet)
        } else if ip.isUdp {
            handleUdp(packet)
        } else if ip.protocol == IpHeader.protocolIcmp {
            handleIcmp(packet)
        }
    }

    /// 闪断判定：读 DisconnectScheduler 的当前状态（对应 Kotlin 的 isDisconnected）。
    /// 未启用闪断时调度器为 nil，恒为 false。
    private var isDisconnected: Bool { disconnectScheduler?.isDisconnected ?? false }

    /// 延迟施加点（任务 C2）：各协议方向各有独立调用点。
    /// 当前为占位实现，恒不延迟；C2 在此计算 delay + jitter 并 sleep。
    private enum DelayPoint {
        case udpOutgoing
        case udpIncoming
        case dnsQuery
        case dnsResponse
        case icmp
    }

    /// 返回该延迟点应施加的延迟毫秒数：基础延迟 ± 抖动，下限 0。
    /// 与 Android 一致，基础延迟为 0 时这些点不施加抖动。
    private func delayMsFor(_ point: DelayPoint) -> Int {
        _ = point
        let pipeline = self.pipeline
        let base = pipeline.delayMs
        if base <= 0 { return 0 }
        let jitter = pipeline.calculateJitter(jitterMs: pipeline.jitterMs)
        return max(0, base + jitter)
    }

    /// 在调用线程内按延迟点 sleep，对应 Kotlin 各方向的 Thread.sleep。
    /// 本方法只在各自的专用队列（UDP/DNS/ICMP/connect）上调用，绝不阻塞 packetFlow 读回调。
    private func applyDelay(_ point: DelayPoint) {
        let delayMs = delayMsFor(point)
        if delayMs > 0 {
            Thread.sleep(forTimeInterval: Double(delayMs) / 1000)
        }
    }

    /// SYN-ACK 握手延迟（毫秒）：每个 TCP 连接只加一次。
    /// 与 Android 一致，此处即使基础延迟为 0 也参与抖动计算。
    private var synHandshakeDelayMs: Int {
        let pipeline = self.pipeline
        let jitter = pipeline.calculateJitter(jitterMs: pipeline.jitterMs)
        return max(0, pipeline.delayMs + jitter)
    }

    // MARK: - TCP

    private func handleTcp(_ packet: IpPacket) {
        let ip = packet.ipHeader
        guard let tcp = packet.tcpHeader else { return }

        // ---- SYN：新连接 ----
        if tcp.isSyn && !tcp.isAck {
            let existing = tcpSessionManager.getSession(
                srcIp: ip.sourceAddressString, srcPort: tcp.sourcePort,
                dstIp: ip.destinationAddressString, dstPort: tcp.destinationPort
            )
            // 同一四元组已有未关闭会话，丢弃重复 SYN
            if let existing, !existing.isClosed { return }

            let session = tcpSessionManager.createSession(
                sourceIp: ip.sourceAddress, sourcePort: tcp.sourcePort,
                destIp: ip.destinationAddress, destPort: tcp.destinationPort,
                clientSeq: tcp.sequenceNumber
            )
            // 随机初始 seq，模拟真实服务器的初始序列号
            session.serverSeq = UInt32.random(in: 100_000..<UInt32(Int32.max))

            // 必须在后台任务处理：先给 app 发 SYN-ACK 让它认为连接已建立，再阻塞等待真实服务器
            connectQueue.async { [weak self] in
                guard let self else { return }
                // 延迟施加点（任务 C2）：SYN-ACK 也要经过延迟，模拟真实网络握手往返
                let synDelay = self.synHandshakeDelayMs
                if synDelay > 0 {
                    Thread.sleep(forTimeInterval: Double(synDelay) / 1000)
                }
                self.sendSynAck(session, ip: ip, tcp: tcp)

                if session.connectBlocking() {
                    // 真实连接建立成功：把握手期间 app 已发来的数据投递到会话写队列按序刷出，
                    // 与后续数据段写入走同一条串行路径，避免刷出与后到数据乱序交错。
                    self.submitOutgoing(session) { [weak self] in
                        self?.flushPending(session)
                    }
                    // 循环读取上游响应，阻塞直到连接关闭
                    self.relayUpstream(session)
                } else {
                    _ = self.removePending(session.id)
                    self.sendRstToSession(session)
                    self.tcpSessionManager.removeSession(session)
                }
            }
            return
        }

        // 查找已建立的会话
        guard let session = tcpSessionManager.getSession(
            srcIp: ip.sourceAddressString, srcPort: tcp.sourcePort,
            dstIp: ip.destinationAddressString, dstPort: tcp.destinationPort
        ), !session.isClosed else {
            // 找不到会话或已关闭，发 RST 让 app 端立即断开
            sendRst(ip: ip, tcp: tcp)
            return
        }

        session.touch()

        // RST 直接清理会话，不进操控管线
        if tcp.isRst {
            tcpSessionManager.removeSession(session)
            return
        }

        // FIN 不走操控管线；整体移入该会话写队列，保证 payload 顺序与 close 时序
        if tcp.isFin {
            let finPayloadSize = max(ip.totalLength - ip.headerLength - tcp.headerLength, 0)
            let finPayload: [UInt8]? = finPayloadSize > 0 ? packet.payload : nil
            let sessionKey = buildSessionKey(packet)
            submitOutgoing(session) { [weak self] in
                guard let self else { return }
                // 写 FIN payload
                if let finPayload, !finPayload.isEmpty {
                    if !session.isClosed, let fd = session.channel {
                        // 先按序刷出缓冲的数据，再写 FIN payload，保证字节流顺序
                        self.flushPending(session)
                        if !session.isClosed {
                            _ = self.writeAll(fd, finPayload)
                        }
                    } else if !session.isClosed {
                        self.appendPending(session.id, finPayload)
                    }
                }
                session.clientNextSeq = tcp.sequenceNumber
                    &+ UInt32(truncatingIfNeeded: finPayloadSize) &+ 1
                self.flushPipelineForSession(sessionKey)
                // 先 close 停止 relayUpstream，避免 serverSeq 竞争
                session.close()
                // 会话已关闭：丢弃排队中的待写数据，避免 fd 关闭后仍写入或字典泄漏
                _ = self.removePending(session.id)
                self.sendFinAck(session, ip: ip, tcp: tcp)
                self.tcpSessionManager.removeSession(session)
            }
            return
        }

        let payloadSize = max(ip.totalLength - ip.headerLength - tcp.headerLength, 0)

        // 纯 ACK（无数据）直接丢弃——控制包不走操控管线
        if payloadSize <= 0 { return }

        // ---- 数据包 ----
        // 重传检测：无符号回绕比较，防止 seq 回绕时误判
        let newSeqEnd = tcp.sequenceNumber &+ UInt32(truncatingIfNeeded: payloadSize)
        if newSeqEnd <= session.clientNextSeq {
            return
        }

        // TCP 丢包模拟：在 ACK 之前决定——被「丢」的包不回 ACK，让 app TCP 自然重传
        let tcpLost = pipeline.shouldDropTcpOutgoing()

        if !tcpLost {
            session.clientNextSeq = newSeqEnd
            sendAck(session, ackNum: newSeqEnd, ip: ip, tcp: tcp)
        }

        submitOutgoing(session) { [weak self] in
            guard let self else { return }
            if tcpLost || session.isClosed { return }

            // 出方向操控（节流等）：在会话写队列上执行，不在读回调线程 sleep
            let manipulated = self.pipeline.processOutgoing(packet)
            if manipulated.isEmpty { return }

            self.addSentStats(
                bytes: manipulated.reduce(0) { $0 + $1.payload.count },
                packets: manipulated.count
            )

            // TCP 是流协议：重复包的数据不能重复写入上游
            var wroteData = false
            for p in manipulated {
                if session.isClosed { break }
                let dataToSend = p.payload
                if dataToSend.isEmpty { continue }

                if !session.isClosed, let fd = session.channel {
                    if !wroteData {
                        // 先按序刷出建连期间缓冲的数据，再写当前段，确保字节流顺序
                        self.flushPending(session)
                        if session.isClosed { break }
                        _ = self.writeAll(fd, dataToSend)
                    }
                    wroteData = true
                } else if !wroteData {
                    self.appendPending(session.id, dataToSend)
                }
            }
        }
    }

    private func relayUpstream(_ session: TcpSession) {
        // 原子取 fd 并接管所有权：取不到说明会话已被 close()，直接放弃中继
        guard let fd = session.takeFdForRelay() else { return }
        var buffer = [UInt8](repeating: 0, count: Self.maxReadSize)

        defer {
            if !session.isClosed {
                sendFinToApp(session)
                tcpSessionManager.removeSession(session)
            }
            if let leftover = session.takeChannelForClose() {
                Darwin.close(leftover)
            }
        }

        while !session.isClosed {
            let capacity = buffer.count
            let bytesRead = buffer.withUnsafeMutableBytes { raw -> Int in
                Darwin.read(fd, raw.baseAddress, capacity)
            }
            if bytesRead < 0 {
                let err = errno
                // 读超时 / 被信号打断：回到循环顶检查 isClosed
                if err == EAGAIN || err == EWOULDBLOCK || err == EINTR { continue }
                break
            }
            if bytesRead == 0 { break } // 对端关闭

            let data = Array(buffer[0..<bytesRead])

            if isDisconnected { continue }
            if TunnelState.shared.isPaused { continue }

            let responsePacket = buildTcpDataPacket(session, data: data, length: bytesRead)
            // 入方向操控（节流等）：在 relay 线程上执行，TCP 数据流不加延迟
            let manipulated = pipeline.processIncoming(responsePacket)
            if !manipulated.isEmpty {
                addReceivedStats(bytes: bytesRead, packets: 1)
            }
            for p in manipulated {
                if session.isClosed { break }
                writeToTun(p.rawBytes)
            }

            // 按实际字节数递增而非按包递增：seq 是字节流偏移量
            session.addAndGetServerSeq(bytesRead)
            session.touch()
        }
    }

    // MARK: - UDP / DNS

    private func handleUdp(_ packet: IpPacket) {
        let ip = packet.ipHeader
        guard let udp = packet.udpHeader else { return }

        if isDisconnected { return }
        if TunnelState.shared.isPaused { return }

        // DNS 判定：目的端口 53
        let isDns = udp.destinationPort == 53

        guard let session = udpSessionManager.getOrCreateSession(
            srcIp: ip.sourceAddress, srcPort: udp.sourcePort,
            dstIp: ip.destinationAddress, dstPort: udp.destinationPort
        ) else { return }

        if isDns && pipeline.dnsFaultType != .none {
            if handleDnsFault(query: packet.payload, session: session) { return }
        }

        // DNS 查询：独立串行通道 + 延迟/丢包，跳过节流/重排等管线
        if isDns {
            // 与 Android 一致：DNS 丢包用基础丢包率做独立随机判定
            if pipeline.packetLossPercent > 0,
               Int.random(in: 0..<100) < pipeline.packetLossPercent { return }
            dnsQueue.async { [weak self] in
                guard let self else { return }
                self.applyDelay(.dnsQuery)
                let payload = packet.payload
                if session.write(payload) {
                    self.addSentStats(bytes: payload.count, packets: 1)
                }
            }
            return
        }

        // 非 DNS 的 UDP 走操控管线
        udpQueue.async { [weak self] in
            guard let self else { return }
            // 出方向操控（节流等）：在 udp 队列上执行
            let manipulated = self.pipeline.processOutgoing(packet)
            if manipulated.isEmpty { return }
            self.addSentStats(
                bytes: manipulated.reduce(0) { $0 + $1.payload.count },
                packets: manipulated.count
            )
            self.applyDelay(.udpOutgoing)
            for p in manipulated {
                session.write(p.payload)
            }
        }
    }

    /// UDP 入方向：由 UpstreamReader 读到上游数据后回调。
    /// DNS 响应跳过节流/重排/重复/篡改，只做 delay + loss（Android 注释明确）。
    func handleUdpResponse(session: UdpSessionManager.UdpSession, data: [UInt8], length: Int) {
        if length <= 0 { return }
        if isDisconnected { return }
        if TunnelState.shared.isPaused { return }

        let isDns = session.destPort == 53
        let responsePacket = buildUdpResponsePacket(session, data: data, length: length)

        if isDns {
            // 与 Android 一致：DNS 丢包用基础丢包率做独立随机判定
            if pipeline.packetLossPercent > 0,
               Int.random(in: 0..<100) < pipeline.packetLossPercent { return }
            dnsQueue.async { [weak self] in
                guard let self else { return }
                self.applyDelay(.dnsResponse)
                self.writeToTunFragmented(responsePacket.rawBytes)
                self.addReceivedStats(bytes: length, packets: 1)
            }
            return
        }

        // 非 DNS 的 UDP 响应走操控管线
        udpQueue.async { [weak self] in
            guard let self else { return }
            // 入方向操控（节流等）：在 udp 队列上执行
            let manipulated = self.pipeline.processIncoming(responsePacket)
            if !manipulated.isEmpty {
                self.addReceivedStats(bytes: length, packets: 1)
            }
            self.applyDelay(.udpIncoming)
            for p in manipulated {
                self.writeToTunFragmented(p.rawBytes)
            }
        }
    }

    /// DNS 故障拦截：根据 dnsFaultType 构造伪造响应或直接丢弃。
    /// 返回 true 表示已处理（不应继续转发），false 表示放行。
    private func handleDnsFault(query: [UInt8], session: UdpSessionManager.UdpSession) -> Bool {
        let pipeline = self.pipeline
        let faultType = pipeline.dnsFaultType
        // 正常情况（NONE）放行：由普通 UDP 会话转发到真实 DNS，不拦截
        if faultType == .none { return false }
        // TIMEOUT：丢弃查询，让 app 等待超时
        if faultType == .timeout {
            return true
        }

        let dnsResponse: [UInt8]?
        switch faultType {
        case .failure:
            dnsResponse = DnsResponder.buildErrorResponse(query, rcode: DnsResponder.rcodeServfail)
        case .hijack:
            dnsResponse = DnsResponder.buildHijackResponse(query, hijackIp: pipeline.dnsHijackIp)
        default:
            dnsResponse = nil
        }

        if let dnsResponse {
            let responsePacket = buildUdpResponsePacket(
                session, data: dnsResponse, length: dnsResponse.count
            )
            udpQueue.async { [weak self] in
                self?.writeToTunFragmented(responsePacket.rawBytes)
            }
        }
        return true
    }

    // MARK: - ICMP (ping) 回复

    /// 不转发真实 ICMP——改为构造 fake echo reply 回写。
    private func handleIcmp(_ packet: IpPacket) {
        let ip = packet.ipHeader
        let icmpData = packet.payload
        if icmpData.count < 8 { return }

        if isDisconnected { return }
        if TunnelState.shared.isPaused { return }

        // 只处理 echo request (type=8)
        if icmpData[0] != 8 { return }

        // ICMP 丢包率：ping 测试中最直观的弱网体验指标（与 Android 一致，用基础丢包率随机判定）
        if pipeline.packetLossPercent > 0,
           Int.random(in: 0..<100) < pipeline.packetLossPercent { return }

        let srcIp = ip.sourceAddress
        let dstIp = ip.destinationAddress

        icmpQueue.async { [weak self] in
            guard let self else { return }
            self.applyDelay(.icmp)

            // 直接复用请求数据构造 echo reply，只改 type/code 并重算校验和
            var reply = icmpData
            reply[0] = 0 // type: echo reply
            reply[1] = 0 // code: 0
            reply[2] = 0
            reply[3] = 0
            let checksum = ByteUtils.computeChecksum(reply, 0, reply.count)
            reply[2] = UInt8((checksum >> 8) & 0xFF)
            reply[3] = UInt8(checksum & 0xFF)

            // 源/目的 IP 互换——告诉 app 这个 reply 来自它 ping 的目标
            let totalLen = 20 + reply.count
            var replyPacket = [UInt8](repeating: 0, count: totalLen)
            self.writeIpHeader(
                &replyPacket, srcIp: dstIp, dstIp: srcIp, protocol: 1, totalLength: totalLen
            )
            replyPacket.replaceSubrange(20..<totalLen, with: reply)

            self.writeToTun(replyPacket)
            // ICMP 无需精确统计，写入后计数即可
            self.addReceivedStats(bytes: totalLen, packets: 1)
        }
    }

    // MARK: - 构包

    private func writeIpHeader(
        _ pkt: inout [UInt8], srcIp: [UInt8], dstIp: [UInt8], protocol: UInt8, totalLength: Int
    ) {
        pkt[0] = 0x45
        pkt[1] = 0
        pkt.replaceSubrange(2..<4, with: ByteUtils.shortToBytes(UInt16(totalLength)))
        pkt.replaceSubrange(4..<6, with: ByteUtils.shortToBytes(UInt16.random(in: 0...0xFFFE)))
        pkt.replaceSubrange(6..<8, with: ByteUtils.shortToBytes(0x4000)) // DF
        pkt[8] = 64 // TTL
        pkt[9] = `protocol`
        pkt[10] = 0
        pkt[11] = 0
        pkt.replaceSubrange(12..<16, with: srcIp)
        pkt.replaceSubrange(16..<20, with: dstIp)
        ByteUtils.updateChecksum(&pkt, checksumOffset: 10, dataOffset: 0, dataLength: 20)
    }

    /// TCP/UDP 伪首部校验和：Kotlin 的 ByteUtils 里没有此函数，算法在 PacketProcessor 内手搓，此处照抄。
    private func updateTcpChecksum(_ pkt: inout [UInt8], tcpOffset: Int, tcpLength: Int) {
        pkt[tcpOffset + 16] = 0
        pkt[tcpOffset + 17] = 0

        var pseudo = [UInt8](repeating: 0, count: 12)
        pseudo.replaceSubrange(0..<4, with: pkt[12..<16])  // src IP
        pseudo.replaceSubrange(4..<8, with: pkt[16..<20])  // dst IP
        pseudo[9] = 6                                       // TCP
        pseudo[10] = UInt8((tcpLength >> 8) & 0xFF)
        pseudo[11] = UInt8(tcpLength & 0xFF)

        var combined = pseudo
        combined.append(contentsOf: pkt[tcpOffset..<(tcpOffset + tcpLength)])

        let checksum = ByteUtils.computeChecksum(combined, 0, combined.count)
        pkt[tcpOffset + 16] = UInt8((checksum >> 8) & 0xFF)
        pkt[tcpOffset + 17] = UInt8(checksum & 0xFF)
    }

    private func sendSynAck(_ session: TcpSession, ip: IpHeader, tcp: TcpHeader) {
        // TCP options: MSS(4) + NOP(1) + WSOPT(3) + NOP(1) + EOL(1) → dataOffset = 32/4 = 8
        let tcpHeaderLen = 32
        var pkt = [UInt8](repeating: 0, count: 20 + tcpHeaderLen)
        writeIpHeader(&pkt, srcIp: ip.destinationAddress, dstIp: ip.sourceAddress, protocol: 6, totalLength: 20 + tcpHeaderLen)

        let off = 20
        pkt.replaceSubrange(off..<off + 2, with: ByteUtils.shortToBytes(tcp.destinationPort))
        pkt.replaceSubrange(off + 2..<off + 4, with: ByteUtils.shortToBytes(tcp.sourcePort))
        pkt.replaceSubrange(off + 4..<off + 8, with: ByteUtils.intToBytes(session.serverSeq))
        pkt.replaceSubrange(off + 8..<off + 12, with: ByteUtils.intToBytes(session.clientNextSeq))
        pkt[off + 12] = UInt8((tcpHeaderLen / 4) << 4)
        pkt[off + 13] = UInt8(TcpHeader.flagSyn | TcpHeader.flagAck)
        pkt.replaceSubrange(off + 14..<off + 16, with: ByteUtils.shortToBytes(65535))

        let optOff = off + 20
        pkt[optOff] = 2
        pkt[optOff + 1] = 4
        pkt[optOff + 2] = 0x05
        pkt[optOff + 3] = 0xB4 // MSS = 1460
        pkt[optOff + 4] = 1 // NOP
        pkt[optOff + 5] = 3
        pkt[optOff + 6] = 3 // WSOPT
        pkt[optOff + 7] = 4 // window scale = 4
        pkt[optOff + 8] = 1 // NOP
        pkt[optOff + 9] = 0 // EOL

        // SYN 占用 1 个 seq 号（RFC 793）
        session.addAndGetServerSeq(1)
        updateTcpChecksum(&pkt, tcpOffset: off, tcpLength: tcpHeaderLen)
        writeToTun(pkt)
    }

    private func sendAck(_ session: TcpSession, ackNum: UInt32, ip: IpHeader, tcp: TcpHeader) {
        var pkt = [UInt8](repeating: 0, count: 40)
        writeIpHeader(&pkt, srcIp: ip.destinationAddress, dstIp: ip.sourceAddress, protocol: 6, totalLength: 40)
        let off = 20
        pkt.replaceSubrange(off..<off + 2, with: ByteUtils.shortToBytes(tcp.destinationPort))
        pkt.replaceSubrange(off + 2..<off + 4, with: ByteUtils.shortToBytes(tcp.sourcePort))
        pkt.replaceSubrange(off + 4..<off + 8, with: ByteUtils.intToBytes(session.serverSeq))
        pkt.replaceSubrange(off + 8..<off + 12, with: ByteUtils.intToBytes(ackNum))
        pkt[off + 12] = UInt8(5 << 4)
        pkt[off + 13] = UInt8(TcpHeader.flagAck)
        pkt.replaceSubrange(off + 14..<off + 16, with: ByteUtils.shortToBytes(65535))
        updateTcpChecksum(&pkt, tcpOffset: off, tcpLength: 20)
        writeToTun(pkt)
    }

    private func sendFinAck(_ session: TcpSession, ip: IpHeader, tcp: TcpHeader) {
        var pkt = [UInt8](repeating: 0, count: 40)
        writeIpHeader(&pkt, srcIp: ip.destinationAddress, dstIp: ip.sourceAddress, protocol: 6, totalLength: 40)
        let off = 20
        pkt.replaceSubrange(off..<off + 2, with: ByteUtils.shortToBytes(tcp.destinationPort))
        pkt.replaceSubrange(off + 2..<off + 4, with: ByteUtils.shortToBytes(tcp.sourcePort))
        pkt.replaceSubrange(off + 4..<off + 8, with: ByteUtils.intToBytes(session.serverSeq))
        pkt.replaceSubrange(off + 8..<off + 12, with: ByteUtils.intToBytes(session.clientNextSeq))
        pkt[off + 12] = UInt8(5 << 4)
        pkt[off + 13] = UInt8(TcpHeader.flagFin | TcpHeader.flagAck)
        pkt.replaceSubrange(off + 14..<off + 16, with: ByteUtils.shortToBytes(65535))
        session.addAndGetServerSeq(1)
        updateTcpChecksum(&pkt, tcpOffset: off, tcpLength: 20)
        writeToTun(pkt)
    }

    private func sendFinToApp(_ session: TcpSession) {
        var pkt = [UInt8](repeating: 0, count: 40)
        writeIpHeader(&pkt, srcIp: session.destIp, dstIp: session.sourceIp, protocol: 6, totalLength: 40)
        let off = 20
        pkt.replaceSubrange(off..<off + 2, with: ByteUtils.shortToBytes(session.destPort))
        pkt.replaceSubrange(off + 2..<off + 4, with: ByteUtils.shortToBytes(session.sourcePort))
        pkt.replaceSubrange(off + 4..<off + 8, with: ByteUtils.intToBytes(session.serverSeq))
        pkt.replaceSubrange(off + 8..<off + 12, with: ByteUtils.intToBytes(session.clientNextSeq))
        pkt[off + 12] = UInt8(5 << 4)
        pkt[off + 13] = UInt8(TcpHeader.flagFin | TcpHeader.flagAck)
        pkt.replaceSubrange(off + 14..<off + 16, with: ByteUtils.shortToBytes(65535))
        session.addAndGetServerSeq(1)
        updateTcpChecksum(&pkt, tcpOffset: off, tcpLength: 20)
        writeToTun(pkt)
    }

    private func sendRst(ip: IpHeader, tcp: TcpHeader) {
        var pkt = [UInt8](repeating: 0, count: 40)
        writeIpHeader(&pkt, srcIp: ip.destinationAddress, dstIp: ip.sourceAddress, protocol: 6, totalLength: 40)
        let off = 20
        pkt.replaceSubrange(off..<off + 2, with: ByteUtils.shortToBytes(tcp.destinationPort))
        pkt.replaceSubrange(off + 2..<off + 4, with: ByteUtils.shortToBytes(tcp.sourcePort))
        // seq = app 期望的 server seq（tcp.ackNumber），确保 RST 落在 app 接收窗口内
        pkt.replaceSubrange(off + 4..<off + 8, with: ByteUtils.intToBytes(tcp.ackNumber))
        pkt.replaceSubrange(off + 8..<off + 12, with: ByteUtils.intToBytes(tcp.sequenceNumber))
        pkt[off + 12] = UInt8(5 << 4)
        pkt[off + 13] = UInt8(TcpHeader.flagRst | TcpHeader.flagAck)
        pkt.replaceSubrange(off + 14..<off + 16, with: ByteUtils.shortToBytes(0))
        updateTcpChecksum(&pkt, tcpOffset: off, tcpLength: 20)
        writeToTun(pkt)
    }

    private func sendRstToSession(_ session: TcpSession, serverSeqSnapshot: UInt32? = nil) {
        var pkt = [UInt8](repeating: 0, count: 40)
        writeIpHeader(&pkt, srcIp: session.destIp, dstIp: session.sourceIp, protocol: 6, totalLength: 40)
        let off = 20
        pkt.replaceSubrange(off..<off + 2, with: ByteUtils.shortToBytes(session.destPort))
        pkt.replaceSubrange(off + 2..<off + 4, with: ByteUtils.shortToBytes(session.sourcePort))
        // seq 必须在 app 的接收窗口内（= server 当前 seq），否则 RST 被 app 丢弃
        pkt.replaceSubrange(off + 4..<off + 8, with: ByteUtils.intToBytes(serverSeqSnapshot ?? session.serverSeq))
        pkt.replaceSubrange(off + 8..<off + 12, with: ByteUtils.intToBytes(session.clientNextSeq))
        pkt[off + 12] = UInt8(5 << 4)
        pkt[off + 13] = UInt8(TcpHeader.flagRst | TcpHeader.flagAck)
        pkt.replaceSubrange(off + 14..<off + 16, with: ByteUtils.shortToBytes(0))
        updateTcpChecksum(&pkt, tcpOffset: off, tcpLength: 20)
        writeToTun(pkt)
    }

    /// 构造从「服务器」到 app 的 TCP 数据包。serverSeq 由 relayUpstream 按字节数递增。
    private func buildTcpDataPacket(_ session: TcpSession, data: [UInt8], length: Int) -> IpPacket {
        let totalLen = 20 + 20 + length
        var pkt = [UInt8](repeating: 0, count: totalLen)
        writeIpHeader(&pkt, srcIp: session.destIp, dstIp: session.sourceIp, protocol: 6, totalLength: totalLen)

        let off = 20
        pkt.replaceSubrange(off..<off + 2, with: ByteUtils.shortToBytes(session.destPort))
        pkt.replaceSubrange(off + 2..<off + 4, with: ByteUtils.shortToBytes(session.sourcePort))
        pkt.replaceSubrange(off + 4..<off + 8, with: ByteUtils.intToBytes(session.serverSeq))
        pkt.replaceSubrange(off + 8..<off + 12, with: ByteUtils.intToBytes(session.clientNextSeq))
        pkt[off + 12] = UInt8(5 << 4)
        pkt[off + 13] = UInt8(TcpHeader.flagPsh | TcpHeader.flagAck)
        pkt.replaceSubrange(off + 14..<off + 16, with: ByteUtils.shortToBytes(65535))
        pkt.replaceSubrange(40..<40 + length, with: data[0..<length])

        updateTcpChecksum(&pkt, tcpOffset: off, tcpLength: 20 + length)
        return IpPacket.parse(pkt) ?? IpPacket(rawBytes: pkt, ipHeader: IpHeader(pkt))
    }

    /// 构造从「服务器」到 app 的 UDP 响应包（对应 Kotlin buildUdpResponsePacket）。
    /// UDP 校验和不能省略，填 0 会导致包被网络栈丢弃。
    private func buildUdpResponsePacket(
        _ session: UdpSessionManager.UdpSession, data: [UInt8], length: Int
    ) -> IpPacket {
        let totalLen = 20 + 8 + length
        var pkt = [UInt8](repeating: 0, count: totalLen)

        writeIpHeader(
            &pkt, srcIp: session.destIp, dstIp: session.sourceIp, protocol: 17, totalLength: totalLen
        )

        let off = 20
        let udpLen = 8 + length
        pkt.replaceSubrange(off..<off + 2, with: ByteUtils.shortToBytes(session.destPort))
        pkt.replaceSubrange(off + 2..<off + 4, with: ByteUtils.shortToBytes(session.sourcePort))
        pkt.replaceSubrange(off + 4..<off + 6, with: ByteUtils.shortToBytes(UInt16(udpLen)))
        pkt[off + 6] = 0 // checksum 占位
        pkt[off + 7] = 0
        pkt.replaceSubrange((off + 8)..<(off + 8 + length), with: data[0..<length])

        // 伪首部校验和：src IP + dst IP + protocol + UDP 长度
        var pseudo = [UInt8](repeating: 0, count: 12)
        pseudo.replaceSubrange(0..<4, with: pkt[12..<16])
        pseudo.replaceSubrange(4..<8, with: pkt[16..<20])
        pseudo[9] = 17
        pseudo[10] = UInt8((udpLen >> 8) & 0xFF)
        pseudo[11] = UInt8(udpLen & 0xFF)

        var combined = pseudo
        combined.append(contentsOf: pkt[off..<(off + udpLen)])
        let checksum = ByteUtils.computeChecksum(combined, 0, combined.count)
        pkt[off + 6] = UInt8((checksum >> 8) & 0xFF)
        pkt[off + 7] = UInt8(checksum & 0xFF)

        return IpPacket.parse(pkt) ?? IpPacket(rawBytes: pkt, ipHeader: IpHeader(pkt))
    }

    // MARK: - TUN 写入

    private func writeToTun(_ data: [UInt8]) {
        // 多个 TCP relay 队列并发写回，必须互斥（对应 Kotlin 的 synchronized(tunLock)）
        tunLock.lock()
        defer { tunLock.unlock() }
        tunnelOutput.write(data)
    }

    /// 写入 TUN 并自动分片：IP 包超过 MTU 时按 RFC 791 分片后逐片写入（对应 Kotlin writeToTunFragmented）。
    /// 用于 UDP 响应（单个数据报可能超过 MTU）。逐片调用 writeToTun，复用同一把 TUN 写锁。
    private func writeToTunFragmented(_ data: [UInt8]) {
        if data.count < 20 { return }
        let mtu = TunnelSettings.mtu
        if data.count <= mtu {
            writeToTun(data)
            return
        }

        let ipHeaderLen = Int(data[0] & 0x0F) * 4
        let totalPayloadLen = data.count - ipHeaderLen
        // 分片载荷必须是 8 的整数倍（除最后一片），单位：字节
        let maxFragPayload = ((mtu - ipHeaderLen) / 8) * 8
        let originalFlags = Int(data[6]) & 0x80 // 只保留 Reserved 位，清除 DF

        var offset = 0
        while offset < totalPayloadLen {
            let remaining = totalPayloadLen - offset
            let isLast = remaining <= maxFragPayload
            let fragPayloadLen = isLast ? remaining : maxFragPayload
            let fragTotalLen = ipHeaderLen + fragPayloadLen

            var fragPacket = [UInt8](repeating: 0, count: fragTotalLen)
            // 复制原始 IP 头与分片载荷
            fragPacket.replaceSubrange(0..<ipHeaderLen, with: data[0..<ipHeaderLen])
            fragPacket.replaceSubrange(
                ipHeaderLen..<fragTotalLen,
                with: data[(ipHeaderLen + offset)..<(ipHeaderLen + offset + fragPayloadLen)]
            )

            // 更新 total length
            fragPacket[2] = UInt8((fragTotalLen >> 8) & 0xFF)
            fragPacket[3] = UInt8(fragTotalLen & 0xFF)

            // 设置分片偏移和 MF 标志
            let offsetUnits = offset / 8
            let flagsAndOffset = isLast
                ? (originalFlags | offsetUnits) // MF=0
                : (originalFlags | 0x2000 | offsetUnits) // MF=1
            fragPacket[6] = UInt8((flagsAndOffset >> 8) & 0xFF)
            fragPacket[7] = UInt8(flagsAndOffset & 0xFF)

            // 重算 IP 头校验和
            ByteUtils.updateChecksum(
                &fragPacket, checksumOffset: 10, dataOffset: 0, dataLength: ipHeaderLen
            )

            writeToTun(fragPacket)
            offset += fragPayloadLen
        }
    }

    // MARK: - 上游 socket 读写

    /// 写满整段数据（处理部分写与 EINTR）。
    private func writeAll(_ fd: Int32, _ data: [UInt8]) -> Bool {
        var offset = 0
        return data.withUnsafeBytes { raw -> Bool in
            guard let base = raw.baseAddress else { return true }
            while offset < data.count {
                let written = Darwin.write(fd, base + offset, data.count - offset)
                if written > 0 {
                    offset += written
                    continue
                }
                if written < 0 && errno == EINTR { continue }
                return false
            }
            return true
        }
    }

    // MARK: - pendingData

    private func appendPending(_ sessionId: Int64, _ data: [UInt8]) {
        pendingLock.lock()
        defer { pendingLock.unlock() }
        let existing = pendingData[sessionId] ?? []
        let total = existing.count + data.count
        if total > Self.maxPendingPerSession { return }
        pendingData[sessionId] = existing + data
    }

    private func removePending(_ sessionId: Int64) -> [UInt8]? {
        pendingLock.lock()
        defer { pendingLock.unlock() }
        return pendingData.removeValue(forKey: sessionId)
    }

    /// 在会话写队列上按序刷出建连期间缓冲的数据；必须与写入调用同队列，顺序才成立。
    /// 会话已关闭或上游 fd 不可用视为会话终止：直接丢弃缓冲，避免 fd 关闭后仍写入。
    private func flushPending(_ session: TcpSession) {
        guard let pending = removePending(session.id), !pending.isEmpty else { return }
        guard !session.isClosed, let fd = session.channel else { return }
        _ = writeAll(fd, pending)
    }

    // MARK: - 队列与统计

    /// 把写操作投递到该会话专属的串行队列：同一会话严格按提交顺序写上游，
    /// 不同会话之间仍并发。取代原先共享的 4 宽 OperationQueue（互斥但不保证顺序）。
    private func submitOutgoing(_ session: TcpSession, _ work: @escaping () -> Void) {
        session.writeQueue.async(execute: work)
    }

    private func addSentStats(bytes: Int, packets: Int) {
        statsLock.lock()
        defer { statsLock.unlock() }
        totalBytesSent += Int64(bytes)
        totalPacketsSent += Int64(packets)
    }

    private func addReceivedStats(bytes: Int, packets: Int) {
        statsLock.lock()
        defer { statsLock.unlock() }
        totalBytesReceived += Int64(bytes)
        totalPacketsReceived += Int64(packets)
    }

    struct StatsSnapshot {
        let bytesSent: Int64
        let bytesReceived: Int64
        let packetsSent: Int64
        let packetsReceived: Int64
        let uploadSpeedBps: Int64
        let downloadSpeedBps: Int64
        let activeTcpSessions: Int
        let activeUdpSessions: Int
    }

    /// 采样流量统计：总量 + 上下行速率 + 活跃会话数。
    /// 速率算法对应 Android VpnThread.updateStats：本周期新增字节 * 1000 / 本周期毫秒数；
    /// 由 PacketTunnelProvider 每 500ms 调用一次，调用间隔即采样周期。
    func getStats() -> StatsSnapshot {
        let now = Date().timeIntervalSince1970 * 1000
        statsLock.lock()
        let bytesSent = totalBytesSent
        let bytesReceived = totalBytesReceived
        let packetsSent = totalPacketsSent
        let packetsReceived = totalPacketsReceived
        let elapsed = max(now - lastSpeedCalcTimeMs, 1)
        let uploadSpeed = max(0, (bytesSent - lastBytesSent) * 1000 / Int64(elapsed))
        let downloadSpeed = max(0, (bytesReceived - lastBytesReceived) * 1000 / Int64(elapsed))
        lastSpeedCalcTimeMs = now
        lastBytesSent = bytesSent
        lastBytesReceived = bytesReceived
        statsLock.unlock()

        return StatsSnapshot(
            bytesSent: bytesSent,
            bytesReceived: bytesReceived,
            packetsSent: packetsSent,
            packetsReceived: packetsReceived,
            uploadSpeedBps: uploadSpeed,
            downloadSpeedBps: downloadSpeed,
            activeTcpSessions: tcpSessionManager.activeCount,
            activeUdpSessions: udpSessionManager.activeCount
        )
    }

    /// 释放指定会话在管线中缓存的残余包；incoming 写回 TUN（发给 app）。
    /// outgoing 丢弃：与 Android 一致——此处仅在 TCP FIN 收尾时调用，连接即将关闭。
    /// Reorder 对 TCP 完全放行，其缓冲里不会有 TCP 包，故本路径实际只做收尾兜底。
    private func flushPipelineForSession(_ sessionKey: String) {
        let flushed = pipeline.flushForSession(sessionKey)
        for p in flushed.incoming {
            writeToTun(p.rawBytes)
        }
    }

    private func buildSessionKey(_ packet: IpPacket) -> String {
        let ip = packet.ipHeader
        var port = ""
        if ip.isTcp, let t = packet.tcpHeader {
            port = "\(t.sourcePort):\(t.destinationPort)"
        } else if let u = packet.udpHeader {
            port = "\(u.sourcePort):\(u.destinationPort)"
        }
        return "\(ip.sourceAddressString):\(ip.destinationAddressString):\(port):\(ip.protocol)"
    }

    // MARK: - 闪断调度

    /// 按当前管线的闪断配置启动/重建/停止 50ms tick 定时器（对应 Android VpnThread.disconnectJob）。
    /// 仅在 disconnectEnabled 时创建调度器；关闭时取消定时器并清空调度器。
    private func applyDisconnectConfig() {
        let hasDisconnect = pipeline.hasDisconnect
        let intervalMs = pipeline.disconnectIntervalMs
        let durationMs = pipeline.disconnectDurationMs

        disconnectLock.lock()
        defer { disconnectLock.unlock() }

        // 先取消旧定时器：条件变化时重建调度器以应用新的周期/时长
        _disconnectTimer?.cancel()
        _disconnectTimer = nil
        _disconnectScheduler = nil

        guard hasDisconnect else { return }
        guard let scheduler = DisconnectScheduler(
            intervalMs: Int64(intervalMs),
            durationMs: Int64(durationMs)
        ) else { return }
        _disconnectScheduler = scheduler

        let timer = DispatchSource.makeTimerSource(queue: disconnectQueue)
        timer.schedule(deadline: .now() + .milliseconds(50), repeating: .milliseconds(50))
        timer.setEventHandler { [weak self] in
            self?.handleDisconnectTick()
        }
        timer.resume()
        _disconnectTimer = timer
    }

    /// 闪断 tick（对应 Android PacketProcessor.handleDisconnectTick）。
    /// JUST_RECONNECTED 时：快照所有会话 serverSeq → 逐个 close → 发 RST 给 App → 移除会话。
    private func handleDisconnectTick() {
        guard let scheduler = disconnectScheduler else { return }
        switch scheduler.tick() {
        case .justReconnected:
            // 先捕获每个 session 的 seq 快照，再 close——避免 relayUpstream 线程竞争 serverSeq
            let sessions = tcpSessionManager.allSessions()
            var seqSnapshots: [ObjectIdentifier: UInt32] = [:]
            for session in sessions {
                seqSnapshots[ObjectIdentifier(session)] = session.serverSeq
            }
            for session in sessions where !session.isClosed {
                session.close()
            }
            for session in sessions {
                sendRstToSession(session, serverSeqSnapshot: seqSnapshots[ObjectIdentifier(session)] ?? 0)
                tcpSessionManager.removeSession(session)
            }
        case .connected, .disconnected:
            break
        }
    }

    /// 必须与 applyDisconnectConfig 配对，避免隧道停止后定时器仍持有 PacketProcessor。
    private func stopDisconnectTimer() {
        disconnectLock.lock()
        _disconnectTimer?.cancel()
        _disconnectTimer = nil
        _disconnectScheduler = nil
        disconnectLock.unlock()
    }

    // MARK: - 空闲会话清理

    /// 每 10s 清理一次过期会话：无 FIN/RST 的空闲会话不会一直占用 fd 与表项。
    private func startCleanupTimer() {
        let timer = DispatchSource.makeTimerSource(queue: cleanupQueue)
        timer.schedule(
            deadline: .now() + .seconds(Self.cleanupIntervalSec),
            repeating: .seconds(Self.cleanupIntervalSec)
        )
        timer.setEventHandler { [weak self] in
            self?.tcpSessionManager.cleanupExpired()
            self?.udpSessionManager.cleanupExpired()
        }
        timer.resume()
        cleanupTimer = timer
    }

    /// 必须与 startCleanupTimer 配对，避免隧道停止后定时器仍持有 PacketProcessor。
    private func stopCleanupTimer() {
        cleanupTimer?.cancel()
        cleanupTimer = nil
    }

    func shutdown() {
        upstreamReader.stop()
        stopCleanupTimer()
        stopDisconnectTimer()
        for session in tcpSessionManager.allSessions() {
            session.close()
        }
        udpSessionManager.closeAll()
    }
}
