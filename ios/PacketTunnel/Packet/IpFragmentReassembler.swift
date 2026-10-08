import Foundation

/// IP 分片重组器：收集同一原始包的所有分片，重组为完整 IP 包后返回给处理器。
/// 逐成员对照 Kotlin 的 packet/IpFragmentReassembler.kt。
///
/// 当 app 发送超过 MTU（1500 字节）的 UDP 报文时，内核 IP 层会将其分片，
/// 每个分片作为独立的 IP 包到达 TUN 接口。本类收集同一原始包的所有分片，
/// 重组为完整的 IP 包后返回给 PacketProcessor 处理。
///
/// 重组 key：源IP + 目的IP + identification + protocol（RFC 791 规定的分片标识方式）。
/// 超时未齐的分片会被丢弃，防止内存泄漏。
///
/// 与 Kotlin 的差异：
/// - 容量上限由 256 下调为 64（扩展进程内存上限远低于 App）；
/// - 超限时逐出 createTime 最旧的条目（Android 源码注释写「最旧」，但实现用的是
///   maxByOrNull 即逐出最新，此处按设计规格改为逐出最旧）。
final class IpFragmentReassembler {
    private static let timeoutMs: Double = 5000
    private static let maxEntries = 64
    private static let maxReassemblySize = 65535
    /// 超时清理节流间隔：每秒最多扫一遍，避免高频流量下的 O(n) 开销
    private static let cleanupThrottleMs: Double = 1000

    private struct FragKey: Hashable {
        let srcIp: [UInt8]
        let dstIp: [UInt8]
        let identification: Int
        let `protocol`: Int
    }

    private final class FragBuffer {
        var ipHeader: [UInt8] = []
        var ipHeaderLength = 0
        var chunks: [Int: [UInt8]] = [:]
        var totalPayloadLen = -1
        let createTime: Double = Date().timeIntervalSince1970 * 1000
    }

    private var buffers: [FragKey: FragBuffer] = [:]
    private var lastCleanupTime: Double = 0
    private let lock = NSLock()

    /// 处理一个从 TUN 读取的原始 IP 包。
    /// - 非分片包：直接返回原始数据
    /// - 分片包：缓存，所有分片收齐后返回重组数据
    /// - 分片未齐：返回 nil
    func process(_ data: [UInt8], length: Int) -> [UInt8]? {
        if length < 20 { return Array(data.prefix(max(length, 0))) }

        // 解析 flags + fragment offset（bytes 6-7）
        let flagsAndOffset = (Int(data[6]) << 8) | Int(data[7])
        let mf = (flagsAndOffset & 0x2000) != 0 // More Fragments 标志
        let fragOffset = (flagsAndOffset & 0x1FFF) * 8 // 分片偏移，单位转为字节

        // 非分片包直接返回
        if !mf && fragOffset == 0 { return Array(data.prefix(length)) }

        let ihl = Int(data[0] & 0x0F) * 4
        let rawTotalLength = (Int(data[2]) << 8) | Int(data[3])
        let totalLength = min(rawTotalLength, length)
        let payloadLen = max(totalLength - ihl, 0)
        let proto = Int(data[9])
        let identification = (Int(data[4]) << 8) | Int(data[5])
        let srcIp = Array(data[12..<16])
        let dstIp = Array(data[16..<20])

        let key = FragKey(
            srcIp: srcIp, dstIp: dstIp, identification: identification, protocol: proto
        )

        lock.lock()
        defer { lock.unlock() }

        var buffer = buffers[key]
        if buffer == nil {
            if buffers.count >= Self.maxEntries {
                // 逐出 createTime 最旧的条目以释放空间
                if let oldest = buffers.min(by: { $0.value.createTime < $1.value.createTime }) {
                    buffers.removeValue(forKey: oldest.key)
                }
            }
            let created = FragBuffer()
            buffers[key] = created
            buffer = created
        }
        guard let buffer else { return nil }

        // 首个分片（offset=0）携带原始 IP 头，保存用于重组
        if fragOffset == 0 {
            let headerEnd = min(max(ihl, 0), data.count)
            buffer.ipHeader = Array(data[0..<headerEnd])
            buffer.ipHeaderLength = headerEnd
        }

        // 检测分片重叠：已有相同偏移的分片则丢弃新分片（保留先到的）
        if buffer.chunks[fragOffset] != nil { return nil }
        // 存储分片载荷
        let payloadEnd = min(ihl + payloadLen, data.count)
        buffer.chunks[fragOffset] = payloadEnd > ihl ? Array(data[ihl..<payloadEnd]) : []

        // 最后一个分片（MF=0）确定了总载荷长度
        if !mf {
            let total = fragOffset + payloadLen
            if total > Self.maxReassemblySize { return nil }
            buffer.totalPayloadLen = total
        }

        // 超时清理：每秒最多执行一次
        let now = Date().timeIntervalSince1970 * 1000
        if now - lastCleanupTime > Self.cleanupThrottleMs {
            lastCleanupTime = now
            let expired = buffers
                .filter { now - $0.value.createTime > Self.timeoutMs }
                .map { $0.key }
            for k in expired { buffers.removeValue(forKey: k) }
        }

        // 检查重组条件：IP 头已收 + 总长度已知 + 所有分片连续无间隙
        if buffer.ipHeader.isEmpty || buffer.totalPayloadLen < 0 { return nil }

        let sortedOffsets = buffer.chunks.keys.sorted()
        var expectedOffset = 0
        for fragOff in sortedOffsets {
            if fragOff != expectedOffset { return nil } // 间隙或重叠
            expectedOffset = fragOff + (buffer.chunks[fragOff]?.count ?? 0)
        }
        if expectedOffset != buffer.totalPayloadLen { return nil }

        // ---- 重组 ----
        var result = [UInt8](repeating: 0, count: buffer.ipHeaderLength + buffer.totalPayloadLen)
        // 复制原始 IP 头
        result.replaceSubrange(0..<buffer.ipHeaderLength, with: buffer.ipHeader)

        // 更新 total length
        result[2] = UInt8((result.count >> 8) & 0xFF)
        result[3] = UInt8(result.count & 0xFF)

        // 清除 MF 标志和分片偏移，保留 Reserved(0x80) 和 DF(0x40)
        result[6] = result[6] & 0xC0
        result[7] = 0

        // 重算 IP 头校验和
        ByteUtils.updateChecksum(&result, checksumOffset: 10, dataOffset: 0, dataLength: buffer.ipHeaderLength)

        // 按 offset 排列复制各分片载荷
        for offset in sortedOffsets {
            guard let chunk = buffer.chunks[offset] else { continue }
            let start = buffer.ipHeaderLength + offset
            result.replaceSubrange(start..<(start + chunk.count), with: chunk)
        }

        buffers.removeValue(forKey: key)
        return result
    }
}
