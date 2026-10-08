import Foundation

/// TCP 头部解析：从原始字节中按偏移读取端口、序号、标志位等。
/// 逐字段对照 Kotlin 的 packet/TcpHeader.kt。
struct TcpHeader {
    static let flagFin = 0x01
    static let flagSyn = 0x02
    static let flagRst = 0x04
    static let flagPsh = 0x08
    static let flagAck = 0x10

    private let buffer: [UInt8]
    private let offset: Int
    /// IP 头长度，用于回读 IP 总长以推算 TCP 载荷
    private let ipHeaderLen: Int

    init(_ buffer: [UInt8], offset: Int = 0, ipHeaderLength: Int = 20) {
        precondition(
            buffer.count >= offset + 20,
            "TcpHeader: buffer too small (size=\(buffer.count), offset=\(offset))"
        )
        self.buffer = buffer
        self.offset = offset
        self.ipHeaderLen = ipHeaderLength
    }

    var sourcePort: UInt16 { ByteUtils.u16(buffer, offset) }

    var destinationPort: UInt16 { ByteUtils.u16(buffer, offset + 2) }

    var sequenceNumber: UInt32 { ByteUtils.u32(buffer, offset + 4) }

    var ackNumber: UInt32 { ByteUtils.u32(buffer, offset + 8) }

    /// 数据偏移以 4 字节为单位，最小 20 字节
    var dataOffset: Int { max(Int((buffer[offset + 12] >> 4) & 0x0F) * 4, 20) }

    var flags: Int { Int(buffer[offset + 13]) }

    var isSyn: Bool { (flags & Self.flagSyn) != 0 }

    var isAck: Bool { (flags & Self.flagAck) != 0 }

    var isFin: Bool { (flags & Self.flagFin) != 0 }

    var isRst: Bool { (flags & Self.flagRst) != 0 }

    var isPsh: Bool { (flags & Self.flagPsh) != 0 }

    var windowSize: UInt16 { ByteUtils.u16(buffer, offset + 14) }

    var headerLength: Int { dataOffset }

    var payloadLength: Int {
        let ipTotalLength = Int(ByteUtils.u16(buffer, offset - ipHeaderLen + 2))
        return max(ipTotalLength - ipHeaderLen - headerLength, 0)
    }
}
