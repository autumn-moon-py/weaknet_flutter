import Foundation

// DnsFaultType 定义已移入共享的 NetworkCondition.swift（扩展与 App 两侧共用）。

/// DNS 响应构造器：根据查询报文构造伪造的 DNS 响应。
/// 逐成员对照 Kotlin 的 engine/DnsResponder.kt。
/// 用于模拟 DNS 超时（直接丢弃）、DNS 失败（SERVFAIL）和 DNS 劫持（返回指定 IP）。
enum DnsResponder {
    static let rcodeServfail = 2

    private static let dnsHeaderSize = 12
    /// DNS header flags 中 QR 位：1=response, 0=query
    private static let flagQr: UInt8 = 0x80

    /// 构造错误响应：12 字节头 + 原 query section，QR=1/RD=1/RA=1，RCODE 指定，无 answer。
    static func buildErrorResponse(_ queryPayload: [UInt8], rcode: Int) -> [UInt8]? {
        guard let querySectionEnd = parseQuerySectionEnd(queryPayload) else { return nil }
        let querySection = Array(queryPayload[dnsHeaderSize..<querySectionEnd])

        var response = [UInt8](repeating: 0, count: dnsHeaderSize + querySection.count)
        copyTransactionId(src: queryPayload, dst: &response)
        response[2] = flagQr | 0x01 // QR=1, RD=1
        response[3] = 0x80 | UInt8(rcode & 0x0F) // RA=1, RCODE
        response[4] = queryPayload[4] // QDCOUNT
        response[5] = queryPayload[5]
        response.replaceSubrange(
            dnsHeaderSize..<(dnsHeaderSize + querySection.count), with: querySection
        )
        return response
    }

    private static let dnsTypeA = 1
    private static let dnsTypeAaaa = 28

    /// 构造劫持响应：AAAA 查询降级为 NOERROR 空应答；A 查询拼一条 16 字节 answer。
    static func buildHijackResponse(_ queryPayload: [UInt8], hijackIp: String) -> [UInt8]? {
        guard let querySectionEnd = parseQuerySectionEnd(queryPayload) else { return nil }
        let querySection = Array(queryPayload[dnsHeaderSize..<querySectionEnd])

        if querySection.count >= 4 {
            // query section 末 4 字节为 QTYPE(2)+QCLASS(2)
            let qtype = (Int(querySection[querySection.count - 4]) << 8)
                | Int(querySection[querySection.count - 3])
            if qtype == dnsTypeAaaa {
                // AAAA 无法用 IPv4 响应，降级为空 NOERROR 应答
                return buildErrorResponse(queryPayload, rcode: 0)
            }
        }

        // Kotlin 对非法 IP 抛异常后 fallback 为 SERVFAIL；Swift 的 stringToIp 返回 nil，走同一分支
        guard let ipBytes = ByteUtils.stringToIp(hijackIp) else {
            return buildErrorResponse(queryPayload, rcode: rcodeServfail)
        }

        // Answer: name pointer(2) + type(2) + class(2) + ttl(4) + rdlength(2) + rdata(4) = 16
        let answerSize = 16
        var response = [UInt8](repeating: 0, count: dnsHeaderSize + querySection.count + answerSize)

        copyTransactionId(src: queryPayload, dst: &response)
        response[2] = flagQr | 0x01 // QR=1, RD=1
        response[3] = 0x80 // RA=1, RCODE=0 (NOERROR)
        response[4] = 0; response[5] = 1 // QDCOUNT=1（强制，防止畸形查询）
        response[6] = 0; response[7] = 1 // ANCOUNT=1
        response.replaceSubrange(
            dnsHeaderSize..<(dnsHeaderSize + querySection.count), with: querySection
        )

        let a = dnsHeaderSize + querySection.count
        response[a] = 0xC0; response[a + 1] = UInt8(dnsHeaderSize) // name pointer
        response[a + 2] = 0; response[a + 3] = 1 // TYPE A
        response[a + 4] = 0; response[a + 5] = 1 // CLASS IN
        response[a + 6] = 0; response[a + 7] = 0; response[a + 8] = 0; response[a + 9] = 60 // TTL
        response[a + 10] = 0; response[a + 11] = 4 // RDLENGTH
        response.replaceSubrange((a + 12)..<(a + 16), with: ipBytes[0..<4])
        return response
    }

    /// 解析 query section 结束位置（跳过 qdcount 个 question）；越界返回 nil。
    private static func parseQuerySectionEnd(_ query: [UInt8]) -> Int? {
        if query.count < dnsHeaderSize { return nil }
        if (query[2] & flagQr) != 0 { return nil }

        let qdcount = (Int(query[4]) << 8) | Int(query[5])
        var offset = dnsHeaderSize
        for _ in 0..<qdcount {
            while offset < query.count {
                let b = Int(query[offset])
                offset += 1
                if b == 0 { break }
                if (b & 0xC0) == 0xC0 {
                    // 压缩指针：占 2 字节，已读 1 字节，再跳 1 字节
                    offset += 1
                    break
                }
                if offset + b > query.count { return nil }
                offset += b
            }
            if offset + 4 > query.count { return nil }
            offset += 4
        }
        return offset <= query.count ? offset : nil
    }

    private static func copyTransactionId(src: [UInt8], dst: inout [UInt8]) {
        dst[0] = src[0]
        dst[1] = src[1]
    }
}
