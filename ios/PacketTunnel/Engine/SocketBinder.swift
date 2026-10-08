import Foundation
import Darwin

/// 把 socket 绑到物理网卡，对应 Android 的 VpnService.protect()。
///
/// 实测结论（任务 B2，iPhone 11 / iOS 18.1.1，WiFi：en0，无蜂窝数据）：
/// - 隧道用**真正的默认路由** 0.0.0.0/0 接管流量时，扩展进程自己的 socket 会自动走
///   物理网卡，不绑定即可直连外网（实测 TCP 223.5.5.5:53 connect 成功）；
/// - 若把默认路由拆成两条 /1，扩展进程的 socket 完全无路由（connect 立即 ENETUNREACH），
///   且 `IP_BOUND_IF` 绑 en0 / pdp_ip0、或 bind 到 en0 源地址，都无法恢复连通；
/// - 设备走 WiFi 时 pdp_ip0 只有 index 没有地址，绑上去反而会切断本可用的连接。
///
/// 因此本工程**不做绑定**：保留与 Android protect() 相同的调用契约，恒返回 true，
/// 表示该 socket 可以出网。将来若出现必须绑定的场景，需按上述实测重新评估候选网卡。
enum SocketBinder {
    /// 恒返回 true；调用方据此认为 socket 可直连外网。
    @discardableResult
    static func bind(_ fd: Int32) -> Bool {
        true
    }
}
