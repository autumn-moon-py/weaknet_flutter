import Foundation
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
            completionHandler(nil)
        }
    }

    override func stopTunnel(with reason: NEProviderStopReason, completionHandler: @escaping () -> Void) {
        stopStatsTimer()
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
            let delayModelWire = json?["delayModel"] as? String ?? TunnelState.shared.delayModel
            let lossModelWire = json?["lossModel"] as? String ?? TunnelState.shared.lossModel
            let conditionMap = json?["condition"] as? [String: Any] ?? [:]
            let pipeline = ManipulationPipeline(
                condition: NetworkCondition.fromMap(conditionMap),
                delayModel: DelayModel(wire: delayModelWire),
                lossModel: LossModel(wire: lossModelWire)
            )
            let processor = packetProcessor
            processor?.updatePipeline(pipeline)
            TunnelState.shared.activeProfileId = profileId
            TunnelState.shared.delayModel = delayModelWire
            TunnelState.shared.lossModel = lossModelWire
            let ack: [String: Any] = [
                "ok": processor != nil,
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
