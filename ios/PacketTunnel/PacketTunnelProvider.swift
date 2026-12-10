import Foundation
import Network
import NetworkExtension

/// WeakNet 的 Packet Tunnel 扩展入口。
/// 负责建立隧道网络设置、接管流量，并把读到的 IP 包交给 PacketProcessor 中继；
/// 同时每 500ms 采样一次统计写入 App Group 供 App 侧读取。
class PacketTunnelProvider: NEPacketTunnelProvider {
    /// 统计采样间隔：与 Android VpnThread.statsJob 的 500ms 对齐
    private static let statsIntervalMs = 500

    private var packetChannel: PacketFlowChannel?
    private var packetProcessor: PacketProcessor?

    private let statsQueue = DispatchQueue(label: "com.awu.weaknet.stats")
    private var statsTimer: DispatchSourceTimer?
    private var startedAt: Double?
    /// 扩展内置控制面；App 被挂起后脚本仍可经它切档（见 ControlListener）
    private var controlListener: ControlListener?

    override func startTunnel(options: [String: NSObject]?, completionHandler: @escaping (Error?) -> Void) {
        startedAt = Date().timeIntervalSince1970
        TunnelState.shared.isRunning = true
        writeStatsSnapshot(processor: nil)

        // 下发虚拟网卡参数与全局路由；成功后隧道才真正接管流量
        setTunnelNetworkSettings(TunnelSettings.make()) { [weak self] error in
            guard let self else {
                completionHandler(error)
                return
            }
            if let error {
                TunnelState.shared.isRunning = false
                self.writeStatsSnapshot(processor: nil)
                completionHandler(error)
                return
            }
            // 开始读取 TUN 中的 IP 包并交给 TCP 中继处理
            let channel = PacketFlowChannel(flow: self.packetFlow)
            // 初始管线用默认条件；运行中由 setCondition 指令整体替换
            let pipeline = ManipulationPipeline(
                condition: NetworkCondition(),
                delayModel: DelayModel(wire: TunnelState.shared.delayModel),
                lossModel: LossModel(wire: TunnelState.shared.lossModel)
            )
            let processor = PacketProcessor(
                tcpSessionManager: TcpSessionManager(),
                udpSessionManager: UdpSessionManager(),
                tunnelOutput: channel,
                pipeline: pipeline
            )
            self.packetChannel = channel
            self.packetProcessor = processor
            // 先启动 UDP 上游轮询，再开始读取 TUN，避免 DNS 响应无人读取
            processor.start()
            channel.start { [weak processor] data in
                processor?.processPacket(data)
            }
            self.startStatsTimer(processor: processor)
            self.startControlListener()
            completionHandler(nil)
        }
    }

    override func stopTunnel(with reason: NEProviderStopReason, completionHandler: @escaping () -> Void) {
        stopStatsTimer()
        stopControlListener()
        packetChannel?.stop()
        packetProcessor?.shutdown()
        packetChannel = nil
        packetProcessor = nil
        TunnelState.shared.isRunning = false
        // 完整停止才清空暂停；切档 / 重启路径不经此处，故暂停态得以保留
        TunnelState.shared.isPaused = false
        // 处理器已释放，此处沿用 TunnelState 中最后一次采样值
        writeStatsSnapshot(processor: nil)
        completionHandler()
    }

    override func handleAppMessage(_ messageData: Data, completionHandler: ((Data?) -> Void)?) {
        guard let completionHandler else { return }

        let json = (try? JSONSerialization.jsonObject(with: messageData)) as? [String: Any]
        switch json?["cmd"] as? String {
        case "ping":
            completionHandler("pong".data(using: .utf8))

        case "status":
            // 从共享容器读回，用于证明跨进程共享可用
            let stats = AppGroup.readStats() ?? [:]
            let payload: [String: Any] = [
                "isRunning": stats["isRunning"] ?? false,
                "heartbeatAt": stats["heartbeatAt"] ?? 0,
            ]
            completionHandler(try? JSONSerialization.data(withJSONObject: payload))

        case "setCondition":
            // 运行中即时生效：重建管线并替换，不重启隧道
            let profileId = json?["profileId"] as? String
            let ok = applyCondition(
                profileId: profileId,
                delayModel: json?["delayModel"] as? String,
                lossModel: json?["lossModel"] as? String,
                conditionMap: json?["condition"] as? [String: Any] ?? [:]
            )
            let ack: [String: Any] = [
                "ok": ok,
                "profileId": profileId ?? "",
            ]
            completionHandler(try? JSONSerialization.data(withJSONObject: ack))

        case "setPaused":
            // 暂停是用户态开关：切档与隧道重启都刻意保留，只有完整停止才清空
            let paused = (json?["paused"] as? Bool) ?? false
            TunnelState.shared.isPaused = paused
            let ack: [String: Any] = ["ok": true, "paused": paused]
            completionHandler(try? JSONSerialization.data(withJSONObject: ack))

        default:
            completionHandler(nil)
        }
    }

    /// 应用一份网络条件（运行中即时生效）。
    /// handleAppMessage 的 "setCondition" 与扩展内置控制面共用这一条路径，避免两套实现。
    @discardableResult
    func applyCondition(
        profileId: String?,
        delayModel: String?,
        lossModel: String?,
        conditionMap: [String: Any]
    ) -> Bool {
        let delayWire = delayModel ?? TunnelState.shared.delayModel
        let lossWire = lossModel ?? TunnelState.shared.lossModel
        let pipeline = ManipulationPipeline(
            condition: NetworkCondition.fromMap(conditionMap),
            delayModel: DelayModel(wire: delayWire),
            lossModel: LossModel(wire: lossWire)
        )
        let processor = packetProcessor
        processor?.updatePipeline(pipeline)
        TunnelState.shared.activeProfileId = profileId
        TunnelState.shared.delayModel = delayWire
        TunnelState.shared.lossModel = lossWire
        return processor != nil
    }

    private func startControlListener() {
        let listener = ControlListener(provider: self)
        listener.start()
        controlListener = listener
    }

    private func stopControlListener() {
        controlListener?.stop()
        controlListener = nil
    }

    // MARK: - 统计采样与回传

    /// 每 500ms 采样一次流量，连同状态字段写入 App Group（writeStats 内部会发 Darwin 通知）。
    private func startStatsTimer(processor: PacketProcessor) {
        let timer = DispatchSource.makeTimerSource(queue: statsQueue)
        timer.schedule(
            deadline: .now() + .milliseconds(Self.statsIntervalMs),
            repeating: .milliseconds(Self.statsIntervalMs)
        )
        // 弱引用处理器：停止隧道时属性被置空，在途回调不会强持有已关闭的处理器
        timer.setEventHandler { [weak self, weak processor] in
            self?.writeStatsSnapshot(processor: processor)
        }
        timer.resume()
        statsTimer = timer
    }

    /// 必须与 startStatsTimer 配对，避免停止后定时器继续持有 provider。
    private func stopStatsTimer() {
        statsTimer?.cancel()
        statsTimer = nil
    }

    /// 组装并写入统计快照。
    /// 心跳字段与统计字段共存于同一字典，保持 A4 已验证的 {"cmd":"status"} 行为。
    private func writeStatsSnapshot(processor: PacketProcessor?) {
        if let processor {
            let stats = processor.getStats()
            TunnelState.shared.updateStats(TunnelState.TrafficCounters(
                totalBytesSent: stats.bytesSent,
                totalBytesReceived: stats.bytesReceived,
                totalPacketsSent: stats.packetsSent,
                totalPacketsReceived: stats.packetsReceived,
                uploadSpeedBps: stats.uploadSpeedBps,
                downloadSpeedBps: stats.downloadSpeedBps,
                activeTcpSessions: stats.activeTcpSessions,
                activeUdpSessions: stats.activeUdpSessions
            ))
        }
        var snapshot = TunnelState.shared.snapshot()
        snapshot["startedAt"] = startedAt ?? 0
        snapshot["heartbeatAt"] = Date().timeIntervalSince1970
        AppGroup.writeStats(snapshot)
    }
}

/// 扩展内置的最小控制面（127.0.0.1:8788）。
///
/// 背景：主 App 的控制面跑在 Flutter 引擎里（127.0.0.1:8787），App 一旦被 iOS 挂起
/// 即不可达；而隧道运行期间扩展进程常驻。自动化脚本因此改从扩展侧切档：
/// 起步仍由 App 拉起隧道（一次性授权），之后切档全部走这里，App 可留在后台。
///
/// 语义与 handleAppMessage 的 "setCondition" 完全一致，不引入第二套实现。
final class ControlListener {
    static let port: UInt16 = 8788

    private static let queue = DispatchQueue(label: "com.awu.weaknet.control")
    private weak var provider: PacketTunnelProvider?
    private var listener: NWListener?

    init(provider: PacketTunnelProvider) {
        self.provider = provider
    }

    func start() {
        guard let port = NWEndpoint.Port(rawValue: Self.port) else { return }
        do {
            let params = NWParameters.tcp
            params.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: port)
            let listener = try NWListener(using: params)
            listener.newConnectionHandler = { [weak self] connection in
                self?.accept(connection)
            }
            listener.start(queue: Self.queue)
            self.listener = listener
            NSLog("[WeakNetExt] 控制面已启动 127.0.0.1:\(Self.port)")
        } catch {
            NSLog("[WeakNetExt] 控制面监听失败: \(error)")
        }
    }

    func stop() {
        listener?.cancel()
        listener = nil
    }

    // MARK: - 极简 HTTP/1.1（只在收到完整头 + 完整 body 时下发）

    private func accept(_ connection: NWConnection) {
        connection.start(queue: Self.queue)
        receive(connection, buffer: Data())
    }

    private func receive(_ connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 1 << 16) {
            [weak self] data, _, isComplete, error in
            guard let self else { return }
            var buf = buffer
            if let data { buf.append(data) }
            if let request = Self.parse(buf) {
                self.route(connection, request)
            } else if isComplete || error != nil || buf.count > (1 << 20) {
                connection.cancel()
            } else {
                self.receive(connection, buffer: buf)
            }
        }
    }

    private struct Request {
        let method: String
        let path: String
        let body: [String: Any]
    }

    private static func parse(_ data: Data) -> Request? {
        guard let headerEnd = data.range(of: Data("\r\n\r\n".utf8)) else { return nil }
        let header = String(decoding: data[..<headerEnd.lowerBound], as: UTF8.self)
        let lines = header.split(separator: "\r\n")
        guard let requestLine = lines.first else { return nil }
        let parts = requestLine.split(separator: " ")
        guard parts.count >= 2 else { return nil }
        var contentLength = 0
        for line in lines.dropFirst() where line.lowercased().hasPrefix("content-length:") {
            let value = line.split(separator: ":", maxSplits: 1).last ?? ""
            contentLength = Int(value.trimmingCharacters(in: .whitespaces)) ?? 0
        }
        let bodyStart = headerEnd.upperBound
        guard data.count - bodyStart >= contentLength else { return nil }
        let bodyData = data[bodyStart ..< (bodyStart + contentLength)]
        let json = (try? JSONSerialization.jsonObject(with: bodyData)) as? [String: Any] ?? [:]
        return Request(method: String(parts[0]), path: String(parts[1]), body: json)
    }

    private func route(_ connection: NWConnection, _ request: Request) {
        switch "\(request.method) \(request.path)" {
        case "GET /health":
            reply(connection, ["ok": true, "app": "weaknet-ext", "port": Int(Self.port)])

        case "GET /status":
            var payload: [String: Any] = [
                "running": TunnelState.shared.isRunning,
                "paused": TunnelState.shared.isPaused,
                "delayModel": TunnelState.shared.delayModel,
                "lossModel": TunnelState.shared.lossModel,
            ]
            if let id = TunnelState.shared.activeProfileId {
                payload["activeProfileId"] = id
            }
            reply(connection, payload)

        case "POST /apply":
            let profileId = request.body["profileId"] as? String
            let delay = request.body["delayModel"] as? String
            let loss = request.body["lossModel"] as? String
            let condition = request.body["condition"] as? [String: Any] ?? [:]
            // 管线替换与 provider 状态都按主队列串行，避免与 start/stopTunnel 竞态
            DispatchQueue.main.async { [weak self] in
                let ok = self?.provider?.applyCondition(
                    profileId: profileId,
                    delayModel: delay,
                    lossModel: loss,
                    conditionMap: condition
                ) ?? false
                self?.reply(connection, ["ok": ok, "profileId": profileId ?? ""])
            }

        default:
            reply(connection, ["error": "未知接口: \(request.method) \(request.path)"], status: 404)
        }
    }

    private func reply(_ connection: NWConnection, _ payload: [String: Any], status: Int = 200) {
        let body = (try? JSONSerialization.data(withJSONObject: payload)) ?? Data("{}".utf8)
        var head = "HTTP/1.1 \(status) \(status == 200 ? "OK" : "Err")\r\n"
        head += "Content-Type: application/json\r\n"
        head += "Content-Length: \(body.count)\r\n"
        head += "Connection: close\r\n\r\n"
        var out = Data(head.utf8)
        out.append(body)
        connection.send(content: out, completion: .contentProcessed { _ in
            connection.cancel()
        })
    }
}
