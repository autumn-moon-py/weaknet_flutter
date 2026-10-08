import Foundation

/// IPv4 头部解析：从原始字节中按偏移读取各字段。
/// 逐字段对照 Kotlin 的 packet/IpHeader.kt。
///
/// buffer 与 offset 分离，支持在整包里定位头部；本工程调用处 offset 均为 0。
struct IpHeader {
    static let protocolIcmp = 1
    static let protocolTcp = 6
    static let protocolUdp = 17

    private let buffer: [UInt8]
    private let offset: Int

    init(_ buffer: [UInt8], offset: Int = 0) {
        precondition(
            buffer.count >= offset + 20,
            "IpHeader: buffer too small (size=\(buffer.count), offset=\(offset))"
        )
        self.buffer = buffer
        self.offset = offset
    }

    var version: Int { Int((buffer[offset] >> 4) & 0x0F) }

    var ihl: Int { Int(buffer[offset] & 0x0F) }

    var headerLength: Int { ihl * 4 }

    var dscp: Int { Int((buffer[offset + 1] >> 2) & 0x3F) }

    var totalLength: Int { Int(ByteUtils.u16(buffer, offset + 2)) }

    var identification: UInt16 { ByteUtils.u16(buffer, offset + 4) }

    var flags: Int { Int((buffer[offset + 6] >> 5) & 0x07) }

    var fragmentOffset: Int { Int(ByteUtils.u16(buffer, offset + 6) & 0x1FFF) }

    var ttl: Int { Int(buffer[offset + 8]) }

    /// `protocol` 是 Swift 关键字，用反引号保留与 Kotlin 一致的字段名
    var `protocol`: Int { Int(buffer[offset + 9]) }

    var sourceAddress: [UInt8] { Array(buffer[(offset + 12)..<(offset + 16)]) }

    var destinationAddress: [UInt8] { Array(buffer[(offset + 16)..<(offset + 20)]) }

    var sourceAddressString: String { ByteUtils.ipToString(buffer, offset + 12) }

    var destinationAddressString: String { ByteUtils.ipToString(buffer, offset + 16) }

    /// 载荷长度：totalLength 减去头长，并夹在 [0, 剩余字节] 内。
    var payloadLength: Int {
        let declared = totalLength - headerLength
        let available = buffer.count - offset - headerLength
        return min(max(declared, 0), max(available, 0))
    }

    var isTcp: Bool { `protocol` == Self.protocolTcp }

    var isUdp: Bool { `protocol` == Self.protocolUdp }

    var isIcmp: Bool { `protocol` == Self.protocolIcmp }

    /// 把整包复制到 dest，对应 copyTo（Kotlin System.arraycopy）。
    func copyTo(_ dest: inout [UInt8], destOffset: Int = 0) {
        let len = min(totalLength, buffer.count - offset)
        guard len > 0 else { return }
        dest.replaceSubrange(
            destOffset..<(destOffset + len),
            with: buffer[offset..<(offset + len)]
        )
    }

    /// 返回本 IP 包的有效字节，对应 rawBytes()。
    func rawBytes() -> [UInt8] {
        let len = min(totalLength, buffer.count - offset)
        guard len > 0 else { return [] }
        return Array(buffer[offset..<(offset + len)])
    }
}
