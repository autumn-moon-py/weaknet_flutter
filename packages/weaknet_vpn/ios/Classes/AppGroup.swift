import Foundation

/// App 进程与 PacketTunnel 扩展进程共享的容器读写。
///
/// 本文件被同时编译进 pod target 与扩展 target，
/// 两边必须保持同一份实现（磁盘上只有一个文件）。
enum AppGroup {
    static let identifier = "group.com.awu.weaknet"
    /// 扩展写入、App 读取的统计快照
    static let statsKey = "weaknet.stats"
    /// Darwin 通知名：仅作「数据已更新」的信号，不携带数据
    static let darwinNotifyName = "com.awu.weaknet.stats.changed"

    static var defaults: UserDefaults? { UserDefaults(suiteName: identifier) }

    static func writeStats(_ json: [String: Any]) {
        defaults?.set(json, forKey: statsKey)
        postChangeNotification()
    }

    /// 从共享容器读回统计；扩展未写过时返回 nil。
    static func readStats() -> [String: Any]? {
        defaults?.dictionary(forKey: statsKey)
    }

    static func postChangeNotification() {
        let center = CFNotificationCenterGetDarwinNotifyCenter()
        CFNotificationCenterPostNotification(
            center,
            CFNotificationName(darwinNotifyName as CFString),
            nil, nil, true
        )
    }
}
