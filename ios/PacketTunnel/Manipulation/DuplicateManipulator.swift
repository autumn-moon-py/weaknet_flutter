import Foundation

/// 重复包操控器：按概率复制数据包，模拟网络中常见的重复传输现象。
/// 逐成员对照 Kotlin 的 manipulation/DuplicateManipulator.kt。
///
/// 两个方向都生效且不排除 TCP（与 Reorder/Tamper 不同）。
final class DuplicateManipulator: PacketManipulator {
    private let duplicatePercent: Int

    init(duplicatePercent: Int = 0) {
        self.duplicatePercent = duplicatePercent
    }

    func manipulateOutgoing(_ packet: IpPacket) -> [IpPacket] {
        if duplicatePercent <= 0 { return [packet] }
        // IpPacket 是 struct（值类型），[packet, packet] 即天然复制
        return Int.random(in: 0..<100) < duplicatePercent ? [packet, packet] : [packet]
    }

    func manipulateIncoming(_ packet: IpPacket) -> [IpPacket] {
        if duplicatePercent <= 0 { return [packet] }
        return Int.random(in: 0..<100) < duplicatePercent ? [packet, packet] : [packet]
    }
}
