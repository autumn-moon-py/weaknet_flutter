import Foundation

/// 操控管线：将多个包操控器（节流、重排、重发、丢包、篡改）串联执行。
/// 返回 [IpPacket] 而非单个包，因为重发、分片等操控会增减包数量。
/// 逐成员对照 Kotlin 的 manipulation/ManipulationPipeline.kt。
final class ManipulationPipeline {
    let delayMs: Int
    let jitterMs: Int
    let packetLossPercent: Int
    private let delayModel: DelayModel

    // 闪断参数（任务 C5 供 VpnThread 等价物创建 DisconnectScheduler 使用）
    let hasDisconnect: Bool
    let disconnectIntervalMs: Int
    let disconnectDurationMs: Int

    // DNS 故障参数（供 PacketProcessor 使用）
    let dnsFaultType: DnsFaultType
    let dnsHijackIp: String

    // 顺序很重要：节流→重排→重发→丢包→篡改
    // 延迟由 PacketProcessor 在 SYN-ACK、ICMP 回复和入方向数据中单独施加
    private let manipulators: [PacketManipulator]
    /// 丢包槽位引用：供 TCP 出方向在 ACK 前单独调用（Android 语义）
    private let lossManipulator: PacketLossManipulator?

    init(
        condition: NetworkCondition,
        delayModel: DelayModel = .uniform,
        lossModel: LossModel = .random
    ) {
        self.delayMs = condition.delayMs
        self.jitterMs = condition.jitterMs
        self.packetLossPercent = condition.packetLossPercent
        self.delayModel = delayModel
        self.hasDisconnect = condition.disconnectEnabled
        self.disconnectIntervalMs = condition.disconnectIntervalMs
        self.disconnectDurationMs = condition.safeDisconnectDurationMs
        self.dnsFaultType = condition.dnsFaultType
        self.dnsHijackIp = condition.dnsHijackIp

        let loss = PacketLossManipulator(
            lossPercent: condition.packetLossPercent,
            lossModel: lossModel
        )
        self.lossManipulator = loss
        // 注册顺序固定：节流→乱序→重复→丢包→篡改
        self.manipulators = [
            ThrottleManipulator(
                uploadSpeedKbps: condition.uploadSpeedKbps,
                downloadSpeedKbps: condition.downloadSpeedKbps
            ),
            ReorderManipulator(bufferSize: condition.reorderBufferSize),
            DuplicateManipulator(duplicatePercent: condition.duplicatePercent),
            loss,              // PacketLoss 槽位
            TamperManipulator(tamperPercent: condition.tamperPercent),
        ]
    }

    /// TCP 出方向丢包判定：委托给 PacketLossManipulator，支持 RANDOM 与 BURST 模型。
    func shouldDropTcpOutgoing() -> Bool {
        lossManipulator?.shouldDropForTcp() ?? false
    }

    /// 根据延迟模型计算抖动值。
    /// UNIFORM: 均匀分布在 [-jitterMs, +jitterMs] 内取值
    /// GAUSSIAN: 高斯分布，jitterMs 作为标准差(σ)，3σ 裁剪
    /// LONG_TAIL: 对数正态分布，模拟真实弱网长尾效应
    func calculateJitter(jitterMs: Int) -> Int {
        if jitterMs <= 0 { return 0 }
        switch delayModel {
        case .uniform:
            return Int.random(in: -jitterMs...jitterMs)

        case .gaussian:
            // Box-Muller 变换生成标准正态分布
            let u1 = Double.random(in: 1e-10..<1.0)
            let u2 = Double.random(in: 0.0..<1.0)
            let g = (-2.0 * log(u1)).squareRoot() * cos(2.0 * Double.pi * u2)
            return min(max(Int(g * Double(jitterMs)), -3 * jitterMs), 3 * jitterMs)

        case .longTail:
            // 对数正态分布：e^N(0,1)，中位数=1，乘以 jitterMs 后截断上限防止极端值
            let u1 = Double.random(in: 1e-10..<1.0)
            let u2 = Double.random(in: 0.0..<1.0)
            let normal = (-2.0 * log(u1)).squareRoot() * cos(2.0 * Double.pi * u2)
            let logNormal = exp(normal)
            return min(max(Int(logNormal * Double(jitterMs)), 0), 5 * jitterMs)
        }
    }

    func processOutgoing(_ packet: IpPacket) -> [IpPacket] {
        var packets: [IpPacket] = [packet]
        for manipulator in manipulators {
            packets = packets.flatMap { manipulator.manipulateOutgoing($0) }
        }
        return packets
    }

    func processIncoming(_ packet: IpPacket) -> [IpPacket] {
        var packets: [IpPacket] = [packet]
        for manipulator in manipulators {
            packets = packets.flatMap { manipulator.manipulateIncoming($0) }
        }
        return packets
    }

    struct FlushResult {
        let outgoing: [IpPacket]
        let incoming: [IpPacket]
    }

    /// 释放所有操纵器中缓存的残余包，按方向区分。
    func flush() -> FlushResult {
        var outgoing: [IpPacket] = []
        var incoming: [IpPacket] = []
        for m in manipulators {
            if let reorder = m as? ReorderManipulator {
                outgoing.append(contentsOf: reorder.flushOutgoing())
                incoming.append(contentsOf: reorder.flushIncoming())
            }
        }
        return FlushResult(outgoing: outgoing, incoming: incoming)
    }

    /// 只释放指定 session key 的缓冲包，并将结果交由后续操纵器继续处理。
    /// 顺序依赖：遇到 Reorder 先把缓冲包 drain 出来，后续操纵器按注册顺序 flow 下去。
    func flushForSession(_ sessionKey: String) -> FlushResult {
        var outgoing: [IpPacket] = []
        var incoming: [IpPacket] = []
        for m in manipulators {
            if let reorder = m as? ReorderManipulator {
                outgoing.append(contentsOf: reorder.flushOutgoing(sessionKey))
                incoming.append(contentsOf: reorder.flushIncoming(sessionKey))
            } else {
                outgoing = outgoing.flatMap { m.manipulateOutgoing($0) }
                incoming = incoming.flatMap { m.manipulateIncoming($0) }
            }
        }
        return FlushResult(outgoing: outgoing, incoming: incoming)
    }
}
