import Foundation

/// 丢包操控器：支持随机丢包（伯努利）和突发丢包（Gilbert 模型）两种模式。
/// 逐成员对照 Kotlin 的 manipulation/PacketLossManipulator.kt。
///
/// RANDOM: 独立随机丢包，每个包以 lossPercent 概率丢弃
/// BURST:  Gilbert 两状态突发模型——好状态几乎不丢包，坏状态高概率丢包，模拟真实弱网突发特征
///
/// 入方向 TCP 不丢包：代理已从上游 socket 读出数据，丢弃会导致永久丢失。
final class PacketLossManipulator: PacketManipulator {
    private let lossPercent: Int
    private let lossModel: LossModel

    private let lock = NSLock()

    // ---- Gilbert 模型状态 ----
    private var inBadState = false

    private let p: Double // GOOD → BAD
    private let r: Double // BAD → GOOD

    init(lossPercent: Int = 0, lossModel: LossModel = .random) {
        self.lossPercent = lossPercent
        self.lossModel = lossModel
        if lossPercent >= 1 && lossPercent <= 99 {
            r = 1.0 / 3.0
            p = r * Double(lossPercent) / (100.0 - Double(lossPercent))
        } else {
            p = 0.0
            r = 1.0
        }
    }

    func manipulateOutgoing(_ packet: IpPacket) -> [IpPacket] {
        if lossPercent <= 0 { return [packet] }
        // TCP 数据不走常规丢包：VPN 已提前 ACK，丢包会导致数据永久丢失、连接卡死直到超时
        if packet.ipHeader.isTcp { return [packet] }
        if lossPercent >= 100 { return [] }
        return shouldDrop() ? [] : [packet]
    }

    func manipulateIncoming(_ packet: IpPacket) -> [IpPacket] {
        if lossPercent <= 0 { return [packet] }
        if packet.ipHeader.isTcp { return [packet] }
        if lossPercent >= 100 { return [] }
        return shouldDrop() ? [] : [packet]
    }

    /// TCP 出方向丢包判定：供 PacketProcessor 在发 ACK 之前调用。
    /// TCP 丢包只走这条路径（客户端未收到 ACK 会自然重传）。
    func shouldDropForTcp() -> Bool {
        if lossPercent <= 0 { return false }
        return shouldDrop()
    }

    /// 关键：先取当前状态决定是否丢，再按 p/r 掷骰迁移状态——顺序不能反。
    private func shouldDrop() -> Bool {
        switch lossModel {
        case .random:
            return Int.random(in: 0..<100) < lossPercent
        case .burst:
            lock.lock()
            defer { lock.unlock() }
            let drop = inBadState
            if inBadState {
                if Double.random(in: 0..<1) < r { inBadState = false }
            } else {
                if Double.random(in: 0..<1) < p { inBadState = true }
            }
            return drop
        }
    }
}
