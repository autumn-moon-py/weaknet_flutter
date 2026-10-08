import Foundation

/// 与 Android 版一致：两个方向各返回一组包，支持增减。
/// 对应 Kotlin 的 manipulation/PacketManipulator.kt。
protocol PacketManipulator: AnyObject {
    func manipulateOutgoing(_ packet: IpPacket) -> [IpPacket]
    func manipulateIncoming(_ packet: IpPacket) -> [IpPacket]
}
