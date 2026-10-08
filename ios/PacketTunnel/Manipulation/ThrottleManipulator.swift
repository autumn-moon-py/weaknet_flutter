import Foundation

/// 节流操控器（纯节流，不含延迟）。
/// 延迟由 PacketProcessor 在 SYN-ACK、ICMP 回复和各方向数据中单独施加。
///
/// 每个会话（TCP 连接 / UDP 会话）拥有独立的速率控制器，
/// 避免多连接共享同一令牌桶导致延迟线性叠加。
/// 逐成员对照 Kotlin 的 manipulation/ThrottleManipulator.kt。
final class ThrottleManipulator: PacketManipulator {
    private let nanosPerByteUpload: Double
    private let nanosPerByteDownload: Double

    /// 每会话独立速率控制器；key = "srcIp:srcPort-dstIp:dstPort"
    private let controllersLock = NSLock()
    private var uploadControllers: [String: RateController] = [:]
    private var downloadControllers: [String: RateController] = [:]

    init(uploadSpeedKbps: Int = 0, downloadSpeedKbps: Int = 0) {
        nanosPerByteUpload = uploadSpeedKbps > 0
            ? 1_000_000_000.0 / (Double(uploadSpeedKbps) * 1000.0 / 8.0)
            : 0.0
        nanosPerByteDownload = downloadSpeedKbps > 0
            ? 1_000_000_000.0 / (Double(downloadSpeedKbps) * 1000.0 / 8.0)
            : 0.0
    }

    func manipulateOutgoing(_ packet: IpPacket) -> [IpPacket] {
        // 0 表示不限速：直通
        if nanosPerByteUpload <= 0.0 { return [packet] }
        guard let key = Self.sessionKey(packet) else { return [packet] }
        controller(for: key, upload: true).acquire(bytes: packet.rawBytes.count)
        return [packet]
    }

    func manipulateIncoming(_ packet: IpPacket) -> [IpPacket] {
        if nanosPerByteDownload <= 0.0 { return [packet] }
        guard let key = Self.sessionKey(packet) else { return [packet] }
        controller(for: key, upload: false).acquire(bytes: packet.rawBytes.count)
        return [packet]
    }

    private func controller(for key: String, upload: Bool) -> RateController {
        controllersLock.lock()
        defer { controllersLock.unlock() }
        if upload {
            if let existing = uploadControllers[key] { return existing }
            let created = RateController(nanosPerByte: nanosPerByteUpload)
            uploadControllers[key] = created
            return created
        }
        if let existing = downloadControllers[key] { return existing }
        let created = RateController(nanosPerByte: nanosPerByteDownload)
        downloadControllers[key] = created
        return created
    }

    private static func sessionKey(_ packet: IpPacket) -> String? {
        let ip = packet.ipHeader
        if let tcp = packet.tcpHeader {
            return "\(ip.sourceAddressString):\(tcp.sourcePort)-"
                + "\(ip.destinationAddressString):\(tcp.destinationPort)"
        }
        if let udp = packet.udpHeader {
            return "\(ip.sourceAddressString):\(udp.sourcePort)-"
                + "\(ip.destinationAddressString):\(udp.destinationPort)"
        }
        return nil
    }

    /// 按字节累积 nextSendTimeNanos，超出当前时间时 sleep，实现匀速发送。
    private final class RateController {
        private let nanosPerByte: Double
        private let lock = NSLock()
        private var nextSendTimeNanos: UInt64

        init(nanosPerByte: Double) {
            self.nanosPerByte = nanosPerByte
            self.nextSendTimeNanos = DispatchTime.now().uptimeNanoseconds
        }

        func acquire(bytes: Int) {
            // 调度区与休眠区分开：先在同一把锁内推进 nextSendTimeNanos，再锁外 sleep
            lock.lock()
            let now = DispatchTime.now().uptimeNanoseconds
            let sendAt = max(nextSendTimeNanos, now)
            nextSendTimeNanos = sendAt + UInt64(Double(bytes) * nanosPerByte)
            lock.unlock()

            if sendAt > now {
                Thread.sleep(forTimeInterval: Double(sendAt - now) / 1_000_000_000.0)
            }
        }
    }
}
