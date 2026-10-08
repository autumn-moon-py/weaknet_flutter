import NetworkExtension

/// 隧道虚拟网络参数。取值与 Android 版 VpnConfig 保持一致，
/// 保证两端弱网行为可比。
enum TunnelSettings {
    /// 用 10.0.0.x 网段而非 192.168.x.x，避免与常见路由器网段冲突
    static let virtualGateway = "10.0.0.1"
    static let virtualClient = "10.0.0.2"
    static let prefixLength = 24
    static let mtu = 1500
    /// 三个国内公共 DNS，与 Android 版一致
    static let dnsServers = ["223.5.5.5", "119.29.29.29", "114.114.114.114"]

    static func make() -> NEPacketTunnelNetworkSettings {
        let settings = NEPacketTunnelNetworkSettings(tunnelRemoteAddress: virtualGateway)

        let ipv4 = NEIPv4Settings(
            addresses: [virtualClient],
            subnetMasks: ["255.255.255.0"]
        )
        // 必须用真正的默认路由 0.0.0.0/0：实测（任务 B2）把它拆成两条 /1 之后，
        // 扩展进程自己的 socket 会完全无路由（connect 立即 ENETUNREACH），
        // 本地 socket 中继架构无法工作；用 0.0.0.0/0 时系统仍会为扩展自身的
        // 流量保留物理出口，同时全部 IPv4 流量照常被隧道接管。
        ipv4.includedRoutes = [
            NEIPv4Route(destinationAddress: "0.0.0.0", subnetMask: "0.0.0.0"),
        ]
        settings.ipv4Settings = ipv4

        settings.dnsSettings = NEDNSSettings(servers: dnsServers)
        settings.mtu = NSNumber(value: mtu)
        return settings
    }
}
