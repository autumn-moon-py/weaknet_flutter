import Foundation

/// 扩展进程内的单例状态，对应 Android 的 VpnStateHolder。
/// 流量计数由 PacketProcessor 每 500ms 采样后经 updateStats 写入；
/// 状态类字段（暂停 / 档位 / 模型）由各自 setter 维护。
final class TunnelState {
    static let shared = TunnelState()
    private init() {}

    /// 流量计数与活跃会话数（对应 Android TrafficStats 的数值部分）。
    struct TrafficCounters {
        var totalBytesSent: Int64 = 0
        var totalBytesReceived: Int64 = 0
        var totalPacketsSent: Int64 = 0
        var totalPacketsReceived: Int64 = 0
        var uploadSpeedBps: Int64 = 0
        var downloadSpeedBps: Int64 = 0
        var activeTcpSessions: Int = 0
        var activeUdpSessions: Int = 0
    }

    private let lock = NSLock()

    private var _isRunning = false
    private var _isPaused = false
    private var _activeProfileId: String?
    private var _delayModel = "UNIFORM"
    private var _lossModel = "RANDOM"
    private var _counters = TrafficCounters()

    // NSLock.withLock 需要 iOS 16+，本 target 最低 15.0，故用 lock/defer
    var isRunning: Bool {
        get {
            lock.lock()
            defer { lock.unlock() }
            return _isRunning
        }
        set {
            lock.lock()
            defer { lock.unlock() }
            _isRunning = newValue
        }
    }

    var isPaused: Bool {
        get {
            lock.lock()
            defer { lock.unlock() }
            return _isPaused
        }
        set {
            lock.lock()
            defer { lock.unlock() }
            _isPaused = newValue
        }
    }

    /// 当前档位 id；D 阶段下发配置后才会有值。
    var activeProfileId: String? {
        get {
            lock.lock()
            defer { lock.unlock() }
            return _activeProfileId
        }
        set {
            lock.lock()
            defer { lock.unlock() }
            _activeProfileId = newValue
        }
    }

    var delayModel: String {
        get {
            lock.lock()
            defer { lock.unlock() }
            return _delayModel
        }
        set {
            lock.lock()
            defer { lock.unlock() }
            _delayModel = newValue
        }
    }

    var lossModel: String {
        get {
            lock.lock()
            defer { lock.unlock() }
            return _lossModel
        }
        set {
            lock.lock()
            defer { lock.unlock() }
            _lossModel = newValue
        }
    }

    /// 用最新采样值整体替换流量计数。
    func updateStats(_ counters: TrafficCounters) {
        lock.lock()
        defer { lock.unlock() }
        _counters = counters
    }

    /// 组装给 App 的统计快照，字段名与 Dart 的 WeakNetStats.fromMap 一致。
    ///
    /// isPaused 与 activeProfileId 必须并入快照值本身：暂停后流量冻结，
    /// 消费方若靠「值变化」去重就永远收不到「已暂停」（Android 同款处理）。
    func snapshot() -> [String: Any] {
        lock.lock()
        defer { lock.unlock() }
        var dict: [String: Any] = [
            "totalBytesSent": _counters.totalBytesSent,
            "totalBytesReceived": _counters.totalBytesReceived,
            "totalPacketsSent": _counters.totalPacketsSent,
            "totalPacketsReceived": _counters.totalPacketsReceived,
            "uploadSpeedBps": _counters.uploadSpeedBps,
            "downloadSpeedBps": _counters.downloadSpeedBps,
            "activeTcpSessions": _counters.activeTcpSessions,
            "activeUdpSessions": _counters.activeUdpSessions,
            "isRunning": _isRunning,
            "isPaused": _isPaused,
            "delayModel": _delayModel,
            "lossModel": _lossModel,
        ]
        // 无档位时整个 key 不出现，Dart 侧读不到即为 null
        if let id = _activeProfileId {
            dict["activeProfileId"] = id
        }
        return dict
    }
}
