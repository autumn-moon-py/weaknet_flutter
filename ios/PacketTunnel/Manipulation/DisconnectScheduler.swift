import Foundation

/// 周期性网络闪断调度器：基于取模时间在每个周期的末尾产生断开窗口。
/// 逐成员对照 Kotlin 的 manipulation/DisconnectScheduler.kt。
///
/// 在每个 intervalMs 周期的最后 durationMs 时间内处于断开状态。
/// 调用方以固定频率调用 tick() 驱动状态切换。
final class DisconnectScheduler {
    enum State {
        case connected
        case disconnected
        case justReconnected
    }

    private let intervalMs: Int64
    private let durationMs: Int64

    private let lock = NSLock()
    private var _isDisconnected = false

    private let startNanos: UInt64

    /// 构造校验：intervalMs > 0、durationMs >= 0。
    /// Kotlin 用 require 抛异常；此处返回 nil 由调用方跳过，避免扩展进程崩溃。
    init?(intervalMs: Int64, durationMs: Int64) {
        guard intervalMs > 0, durationMs >= 0 else { return nil }
        self.intervalMs = intervalMs
        self.durationMs = durationMs
        self.startNanos = DispatchTime.now().uptimeNanoseconds
    }

    var isDisconnected: Bool {
        lock.lock()
        defer { lock.unlock() }
        return _isDisconnected
    }

    func tick() -> State {
        // 与 Kotlin 一致的取模语义：elapsed 为自启动以来的毫秒数，单调非负
        let now = DispatchTime.now().uptimeNanoseconds
        let elapsed = Int64((now &- startNanos) / 1_000_000)
        let phase = elapsed % intervalMs
        let shouldDisconnect = phase >= intervalMs - durationMs

        lock.lock()
        defer { lock.unlock() }

        if shouldDisconnect == _isDisconnected {
            return _isDisconnected ? .disconnected : .connected
        }

        _isDisconnected = shouldDisconnect
        return shouldDisconnect ? .disconnected : .justReconnected
    }
}
