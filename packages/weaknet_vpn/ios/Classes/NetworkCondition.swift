import Foundation

/// 抖动分布模型，对应 Kotlin data.model.DelayModel。
enum DelayModel: String {
    case uniform = "UNIFORM"
    case gaussian = "GAUSSIAN"
    case longTail = "LONG_TAIL"

    /// 由 Dart 下发的 wire 字符串还原；无法识别时退回 UNIFORM。
    init(wire: String?) {
        self = DelayModel(rawValue: wire ?? "") ?? .uniform
    }
}

/// 丢包模型，对应 Kotlin data.model.LossModel。
enum LossModel: String {
    case random = "RANDOM"
    case burst = "BURST"

    init(wire: String?) {
        self = LossModel(rawValue: wire ?? "") ?? .random
    }
}

/// DNS 故障类型，对应 Kotlin data.model.DnsFaultType。
enum DnsFaultType: String {
    case none = "NONE"
    case timeout = "TIMEOUT"
    case failure = "FAILURE"
    case hijack = "HIJACK"

    init(wire: String?) {
        self = DnsFaultType(rawValue: wire ?? "") ?? .none
    }
}

/// 网络条件数据模型，字段与 Android data/model/NetworkCondition.kt 完全对齐。
/// key 名与 Dart 侧 NetworkCondition.toMap() 一致（JSON 由 Dart 组装后经
/// sendProviderMessage 下发，本模型负责还原）。
struct NetworkCondition {
    var delayMs: Int = 0
    var jitterMs: Int = 0
    var packetLossPercent: Int = 0
    var uploadSpeedKbps: Int = 0
    var downloadSpeedKbps: Int = 0
    var duplicatePercent: Int = 0
    var reorderBufferSize: Int = 0
    var tamperPercent: Int = 0
    // 网络闪断
    var disconnectEnabled: Bool = false
    var disconnectIntervalMs: Int = 30000
    var disconnectDurationMs: Int = 2000
    // DNS 故障
    var dnsFaultType: DnsFaultType = .none
    var dnsHijackIp: String = "1.2.3.4"

    /// 保证 duration < interval，防止 DisconnectScheduler require 崩溃。
    var safeDisconnectDurationMs: Int {
        guard disconnectIntervalMs > 0 else { return 0 }
        return min(max(disconnectDurationMs, 0), disconnectIntervalMs - 1000)
    }

    /// 从 Dart 下发的 Map 还原。JSON 数字统一为 NSNumber。
    static func fromMap(_ map: [String: Any]) -> NetworkCondition {
        func int(_ key: String, _ fallback: Int) -> Int {
            if let number = map[key] as? NSNumber { return number.intValue }
            if let value = map[key] as? Int { return value }
            return fallback
        }
        func bool(_ key: String, _ fallback: Bool) -> Bool {
            if let number = map[key] as? NSNumber { return number.boolValue }
            if let value = map[key] as? Bool { return value }
            return fallback
        }

        var condition = NetworkCondition()
        condition.delayMs = int("delayMs", 0)
        condition.jitterMs = int("jitterMs", 0)
        condition.packetLossPercent = int("packetLossPercent", 0)
        condition.uploadSpeedKbps = int("uploadSpeedKbps", 0)
        condition.downloadSpeedKbps = int("downloadSpeedKbps", 0)
        condition.duplicatePercent = int("duplicatePercent", 0)
        condition.reorderBufferSize = int("reorderBufferSize", 0)
        condition.tamperPercent = int("tamperPercent", 0)
        condition.disconnectEnabled = bool("disconnectEnabled", false)
        condition.disconnectIntervalMs = int("disconnectIntervalMs", 30000)
        condition.disconnectDurationMs = int("disconnectDurationMs", 2000)
        condition.dnsFaultType = DnsFaultType(wire: map["dnsFaultType"] as? String)
        condition.dnsHijackIp = map["dnsHijackIp"] as? String ?? "1.2.3.4"
        return condition
    }
}
