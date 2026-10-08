import Foundation

/// UDP 头部解析：从原始字节中按偏移读取端口与长度。
/// 逐字段对照 Kotlin 的 packet/UdpHeader.kt。
struct UdpHeader {
    private let buffer: [UInt8]
    private let offset: Int

    init(_ buffer: [UInt8], offset: Int = 0) {
        precondition(
            buffer.count >= offset + 8,
            "UdpHeader: buffer too small (size=\(buffer.count), offset=\(offset))"
        )
        self.buffer = buffer
        self.offset = offset
    }

    var sourcePort: UInt16 { ByteUtils.u16(buffer, offset) }

    var destinationPort: UInt16 { ByteUtils.u16(buffer, offset + 2) }

    /// UDP 声明的总长，夹在剩余字节内
    var length: Int { min(Int(ByteUtils.u16(buffer, offset + 4)), buffer.count - offset) }

    var headerLength: Int { 8 }

    var payloadLength: Int { max(length - 8, 0) }
}
