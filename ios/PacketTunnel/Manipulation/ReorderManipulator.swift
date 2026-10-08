import Foundation

/// 乱序操控器：按会话缓冲数据包，用「与前一个包交换」方式模拟网络乱序。
/// 逐成员对照 Kotlin 的 manipulation/ReorderManipulator.kt。
///
/// 每个 session 只保留最新一个缓冲包；下一个包到达时两包一起发出，
/// 顺序由 随机 < swapChance 决定是否交换。
final class ReorderManipulator: PacketManipulator {
    /// 交换概率：bufferSize / 20，上限 1.0；bufferSize <= 0 时直通
    private let swapChance: Float

    /// 会话缓冲：key 为 5 元组，值只保留最新一个包
    private let buffersLock = NSLock()
    private var outgoingBuffers: [String: IpPacket] = [:]
    private var incomingBuffers: [String: IpPacket] = [:]

    init(bufferSize: Int = 0) {
        swapChance = bufferSize > 0 ? min(Float(bufferSize) / 20.0, 1.0) : 0.0
    }

    /// 与 ThrottleManipulator 不同：这里用「冒号分隔的 5 元组」格式。
    private func sessionKey(_ packet: IpPacket) -> String {
        let ip = packet.ipHeader
        let port: String
        if ip.isTcp {
            port = packet.tcpHeader.map { "\($0.sourcePort):\($0.destinationPort)" } ?? ""
        } else if let udp = packet.udpHeader {
            port = "\(udp.sourcePort):\(udp.destinationPort)"
        } else {
            port = ""
        }
        return "\(ip.sourceAddressString):\(ip.destinationAddressString):\(port):\(ip.protocol)"
    }

    func manipulateOutgoing(_ packet: IpPacket) -> [IpPacket] {
        if swapChance <= 0 { return [packet] }
        // TCP 出方向不重排：ACK 已发，乱序写入上游会损坏 TCP 字节流
        if packet.ipHeader.isTcp { return [packet] }
        let key = sessionKey(packet)

        buffersLock.lock()
        defer { buffersLock.unlock() }
        let last = outgoingBuffers.removeValue(forKey: key)
        outgoingBuffers[key] = packet
        if let last {
            // 配对成功后必须移除缓冲条目，否则当前包会在下一个包到达时被二次发出
            outgoingBuffers.removeValue(forKey: key)
            return Float.random(in: 0..<1) < swapChance ? [packet, last] : [last, packet]
        }
        // 缓冲区溢出保护：超限时移除刚插入的条目，直接发出
        if outgoingBuffers.count > Self.maxBufferEntries {
            outgoingBuffers.removeValue(forKey: key)
            return [packet]
        }
        // 首包缓冲不发，等下一个包到达时成对发出；flush 时释放剩余缓冲包
        return []
    }

    func manipulateIncoming(_ packet: IpPacket) -> [IpPacket] {
        if swapChance <= 0 { return [packet] }
        // TCP 入方向不重排：数据已从上游 socket 读出，缓冲会导致数据永久丢失
        if packet.ipHeader.isTcp { return [packet] }
        let key = sessionKey(packet)

        buffersLock.lock()
        defer { buffersLock.unlock() }
        let last = incomingBuffers.removeValue(forKey: key)
        incomingBuffers[key] = packet
        if let last {
            // 配对成功后必须移除缓冲条目，否则当前包会在下一个包到达时被二次发出
            incomingBuffers.removeValue(forKey: key)
            return Float.random(in: 0..<1) < swapChance ? [packet, last] : [last, packet]
        }
        if incomingBuffers.count > Self.maxBufferEntries {
            incomingBuffers.removeValue(forKey: key)
            return [packet]
        }
        return []
    }

    /// 原子 drain：逐 key 移除，避免 iterate+clear 竞争丢包。
    func flushOutgoing() -> [IpPacket] {
        buffersLock.lock()
        defer { buffersLock.unlock() }
        return Self.drainAll(&outgoingBuffers)
    }

    func flushIncoming() -> [IpPacket] {
        buffersLock.lock()
        defer { buffersLock.unlock() }
        return Self.drainAll(&incomingBuffers)
    }

    /// 只 flush 指定 session key 的缓冲包。
    func flushOutgoing(_ key: String) -> [IpPacket] {
        buffersLock.lock()
        defer { buffersLock.unlock() }
        return Self.drainKey(&outgoingBuffers, key)
    }

    func flushIncoming(_ key: String) -> [IpPacket] {
        buffersLock.lock()
        defer { buffersLock.unlock() }
        return Self.drainKey(&incomingBuffers, key)
    }

    /// 条件删除：仅当值仍与取出时相同才移除（对应 Kotlin map.remove(key, value)）。
    /// Kotlin 用 ConcurrentHashMap 支持并发写；这里在锁内完成，语义等价。
    private static func drainAll(_ buffers: inout [String: IpPacket]) -> [IpPacket] {
        var result: [IpPacket] = []
        let entries = buffers
        for (key, value) in entries {
            if buffers[key] == value {
                buffers.removeValue(forKey: key)
                result.append(value)
            }
        }
        return result
    }

    private static func drainKey(_ buffers: inout [String: IpPacket], _ key: String) -> [IpPacket] {
        guard let packet = buffers.removeValue(forKey: key) else { return [] }
        return [packet]
    }

    private static let maxBufferEntries = 1024
}
