import Foundation

/// IP 数据包封装：持有原始字节与已解析的 IP 头，懒解析 TCP/UDP 头与载荷。
/// 逐成员对照 Kotlin 的 packet/IpPacket.kt。
struct IpPacket {
    let rawBytes: [UInt8]
    let ipHeader: IpHeader

    var tcpHeader: TcpHeader? {
        guard ipHeader.isTcp else { return nil }
        return TcpHeader(rawBytes, offset: ipHeader.headerLength, ipHeaderLength: ipHeader.headerLength)
    }

    var udpHeader: UdpHeader? {
        guard ipHeader.isUdp else { return nil }
        return UdpHeader(rawBytes, offset: ipHeader.headerLength)
    }

    var payload: [UInt8] {
        let transportHeaderLength: Int
        if ipHeader.isTcp {
            transportHeaderLength = tcpHeader?.headerLength ?? 0
        } else if ipHeader.isUdp {
            transportHeaderLength = 8
        } else {
            transportHeaderLength = 0
        }
        let limit = min(ipHeader.totalLength, rawBytes.count)
        let payloadStart = ipHeader.headerLength + transportHeaderLength
        guard payloadStart < limit else { return [] }
        return Array(rawBytes[payloadStart..<limit])
    }

    func withRawBytes(_ newBytes: [UInt8]) -> IpPacket {
        let header = IpHeader(newBytes)
        precondition(
            header.totalLength <= newBytes.count,
            "withRawBytes: totalLength \(header.totalLength) exceeds array \(newBytes.count)"
        )
        return IpPacket(rawBytes: newBytes, ipHeader: header)
    }

    func copy() -> IpPacket {
        let bytes = rawBytes
        return IpPacket(rawBytes: bytes, ipHeader: IpHeader(bytes))
    }

    /// 解析入口：长度不足或字段非法时返回 nil。
    /// Kotlin 的 parse(data, length=data.size) 用可选参数表达。
    static func parse(_ data: [UInt8], length: Int? = nil) -> IpPacket? {
        let len = length ?? data.count
        guard len >= 20 else { return nil }
        // 只截取有效长度，避免尾部填充字节影响边界判断
        let bytes = len < data.count ? Array(data[0..<len]) : data
        let header = IpHeader(bytes)
        guard header.version == 4 else { return nil }
        guard header.headerLength >= 20 else { return nil }
        guard header.totalLength >= header.headerLength else { return nil }
        guard header.totalLength <= bytes.count else { return nil }
        // 传输层边界校验
        if header.isTcp && bytes.count < header.headerLength + 20 { return nil }
        if header.isUdp && bytes.count < header.headerLength + 8 { return nil }
        return IpPacket(rawBytes: bytes, ipHeader: header)
    }
}

/// Kotlin 的 equals/hashCode 只比较原始字节。
extension IpPacket: Equatable {
    static func == (lhs: IpPacket, rhs: IpPacket) -> Bool {
        lhs.rawBytes == rhs.rawBytes
    }
}

extension IpPacket: Hashable {
    func hash(into hasher: inout Hasher) {
        hasher.combine(rawBytes)
    }
}
