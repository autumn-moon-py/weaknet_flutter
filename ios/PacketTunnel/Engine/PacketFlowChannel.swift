import Foundation
import NetworkExtension

/// packetFlow 读写封装：读走回调循环，写加锁串行。
/// 对应 Android 的 PacketReader（读循环）+ FileOutputStream 配 tunLock（写互斥）。
///
/// 说明：`NEPacketTunnelFlow` 是回调式 API，没有阻塞读；每次回调内**只续接下一轮
/// readPackets**，保证同时最多一轮在途。读写上层的包统一用 `[UInt8]`（等同 Kotlin
/// ByteArray），在通道边界与 `Data` 互转，避免 `Data.startIndex` 偏移带来的索引错误。
final class PacketFlowChannel {
    private let flow: NEPacketTunnelFlow
    /// 写互斥：多个中继队列会并发写回
    private let writeLock = NSLock()
    private let stateLock = NSLock()
    private var stopped = false

    /// packetFlow 给出的必是 IP 包，协议族固定 IPv4
    private static let protocolFamily = NSNumber(value: AF_INET)

    init(flow: NEPacketTunnelFlow) {
        self.flow = flow
    }

    var isStopped: Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        return stopped
    }

    /// 启动读取循环；每读到一个包回调一次。
    func start(onPacket: @escaping ([UInt8]) -> Void) {
        readNext(onPacket: onPacket)
    }

    private func readNext(onPacket: @escaping ([UInt8]) -> Void) {
        guard !isStopped else { return }
        flow.readPackets { [weak self] packets, _ in
            guard let self, !self.isStopped else { return }
            for packet in packets {
                onPacket([UInt8](packet))
            }
            self.readNext(onPacket: onPacket)
        }
    }

    /// 写回单个包。
    func write(_ packet: [UInt8]) {
        writeBatch([packet])
    }

    /// 批量写回，减少系统调用次数。
    func writeBatch(_ packets: [[UInt8]]) {
        guard !packets.isEmpty else { return }
        writeLock.lock()
        defer { writeLock.unlock() }
        flow.writePackets(
            packets.map { Data($0) },
            withProtocols: Array(repeating: Self.protocolFamily, count: packets.count)
        )
    }

    /// 置标志位退出回调循环；已在途的回调会自行放弃续接。
    func stop() {
        stateLock.lock()
        stopped = true
        stateLock.unlock()
    }
}
