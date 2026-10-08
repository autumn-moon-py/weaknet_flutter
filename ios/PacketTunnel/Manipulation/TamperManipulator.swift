import Foundation

/// 篡改操控器：随机修改负载字节并重算校验和，模拟网络传输中的数据损坏。
/// 逐成员对照 Kotlin 的 manipulation/TamperManipulator.kt。
final class TamperManipulator: PacketManipulator {
    private let tamperPercent: Int

    init(tamperPercent: Int = 0) {
        self.tamperPercent = tamperPercent
    }

    func manipulateOutgoing(_ packet: IpPacket) -> [IpPacket] {
        if tamperPercent <= 0 { return [packet] }
        // TCP 数据不走篡改：VPN 已提前 ACK，篡改会导致数据损坏且不可恢复
        if packet.ipHeader.isTcp { return [packet] }
        return Int.random(in: 0..<100) < tamperPercent ? [tamperPacket(packet)] : [packet]
    }

    func manipulateIncoming(_ packet: IpPacket) -> [IpPacket] {
        if tamperPercent <= 0 { return [packet] }
        // TCP 入方向同样不篡改：数据已从上游 socket 读出，篡改等于永久损坏
        if packet.ipHeader.isTcp { return [packet] }
        return Int.random(in: 0..<100) < tamperPercent ? [tamperPacket(packet)] : [packet]
    }

    private func tamperPacket(_ packet: IpPacket) -> IpPacket {
        var bytes = packet.rawBytes
        let ipHeaderLen = packet.ipHeader.headerLength
        let transportHeaderLen: Int
        if packet.ipHeader.isTcp {
            transportHeaderLen = packet.tcpHeader?.headerLength ?? 20
        } else if packet.ipHeader.isUdp {
            transportHeaderLen = 8
        } else {
            return packet
        }
        let payloadStart = ipHeaderLen + transportHeaderLen
        let payloadEnd = packet.ipHeader.totalLength

        if payloadEnd <= payloadStart { return packet }

        let tamperOffset = payloadStart + Int.random(in: 0..<(payloadEnd - payloadStart))
        bytes[tamperOffset] = bytes[tamperOffset] ^ UInt8(Int.random(in: 1..<256))

        // 篡改后必须重算 IP + 传输层校验和，否则接收端会直接丢弃
        updateChecksums(&bytes, original: packet)
        return packet.withRawBytes(bytes)
    }

    /// 重算 IP 校验和与传输层校验和（含伪首部）。
    /// TCP 分支：manipulateOutgoing/Incoming 已对 TCP 提前返回，实际不可达；
    /// 保留以与 Kotlin 逐行一致，避免将来上游 guard 变化时行为漂移。
    private func updateChecksums(_ bytes: inout [UInt8], original: IpPacket) {
        ByteUtils.updateChecksum(
            &bytes, checksumOffset: 10, dataOffset: 0,
            dataLength: original.ipHeader.headerLength
        )

        if original.ipHeader.isTcp {
            let tcpOffset = original.ipHeader.headerLength
            let tcpLen = original.ipHeader.totalLength - tcpOffset
            bytes[tcpOffset + 16] = 0
            bytes[tcpOffset + 17] = 0
            let checksum = Self.transportChecksum(
                bytes: bytes, offset: tcpOffset, length: tcpLen, protocolNumber: 6
            )
            bytes[tcpOffset + 16] = UInt8((checksum >> 8) & 0xFF)
            bytes[tcpOffset + 17] = UInt8(checksum & 0xFF)
        } else if original.ipHeader.isUdp {
            let udpOffset = original.ipHeader.headerLength
            let udpLen = original.ipHeader.totalLength - udpOffset
            bytes[udpOffset + 6] = 0
            bytes[udpOffset + 7] = 0
            let checksum = Self.transportChecksum(
                bytes: bytes, offset: udpOffset, length: udpLen, protocolNumber: 17
            )
            bytes[udpOffset + 6] = UInt8((checksum >> 8) & 0xFF)
            bytes[udpOffset + 7] = UInt8(checksum & 0xFF)
        }
    }

    /// 带伪首部的传输层校验和：src IP(4) + dst IP(4) + 零(1) + 协议号(1) + 长度(2，大端)。
    private static func transportChecksum(
        bytes: [UInt8], offset: Int, length: Int, protocolNumber: UInt8
    ) -> UInt16 {
        var pseudo = [UInt8](repeating: 0, count: 12)
        for i in 0..<4 { pseudo[i] = bytes[12 + i] }
        for i in 0..<4 { pseudo[4 + i] = bytes[16 + i] }
        // 索引 8 为那个零字节，协议号写在索引 9
        pseudo[9] = protocolNumber
        pseudo[10] = UInt8((length >> 8) & 0xFF)
        pseudo[11] = UInt8(length & 0xFF)

        var combined = pseudo
        combined.append(contentsOf: bytes[offset..<(offset + length)])
        return ByteUtils.computeChecksum(combined, 0, combined.count)
    }
}
