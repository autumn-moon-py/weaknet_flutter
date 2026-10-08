# WeakNet 弱网模拟器

一个面向 **Android / iOS 双端**的弱网模拟测试工具，用真实设备而不是模拟器来复现
弱网体验，用于验证视频监控、直播、实时通信类应用在各种劣化网络下的表现。

支持 12 个通用场景预设 + 22 档「视频监控专项」阶梯，可逐维加深以二分定位
「究竟是哪一维先崩」。

---

## 它能做什么

- **真实的系统级弱网**：通过 VPN 服务接管设备流量，在数据包层面施加真实劣化，
  而不是在应用内部打桩。
- **单维度加深**：阶梯每条轴只加深一个维度，其余固定在基线，便于定位瓶颈。
- **可编程控制**：内置控制面 HTTP 接口，附带 CLI 与 MCP 工具，可脚本化跑对照实验。
- **实时可观测**：上下行速率、TCP/UDP 会话数、累计流量每 500ms 回传到界面。

## 弱网档位

### 通用预设（12 个）

`无限制` / `2G (EDGE)` / `3G (HSPA)` / `4G (弱信号)` / `WiFi (弱)` / `地铁` /
`电梯` / `高延迟` / `丢包地狱` / `高铁` / `DNS 超时` / `数据校验测试`

### 视频监控专项阶梯（22 档，7 条轴）

| 轴 | 档位 | 加深的维度 |
|---|---|---|
| A | A1–A4 | 随机丢包 5% → 40% |
| B | B1–B3 | 突发丢包（Gilbert 模型）5% → 30% |
| C | C1–C4 | 延迟 + 抖动，最重 800ms ± 300ms |
| D | D1–D4 | 下行带宽 4000 → 500 kbps |
| E | E1–E3 | 上行带宽 1000 → 200 kbps |
| F | F1–F3 | 周期性闪断，最重每 20s 断 8s |
| G | G1 | 多维极限组合 |

基线（未加深的维度固定值）：延迟 100ms / 抖动 30ms / 不丢包 / 不限速。

> 档位定义是**单一真源**，集中在 `lib/data/models/preset_catalog.dart`，
> Android 与 iOS 共用同一份定义，避免两端漂移。

## 支持的劣化维度

延迟、抖动（均匀 / 高斯 / 长尾三种分布）、上行限速、下行限速、随机丢包、
Gilbert 突发丢包、乱序、重复包、数据篡改、周期性闪断、DNS 故障注入
（超时 / 失败 / 劫持）。

各维度的施加范围与 Android 保持一致：

- **延迟**：TCP 只在 SYN-ACK 施加一次，**数据流不加**（逐包加会堆叠失真）；
  UDP 出/入方向各加一次；DNS 查询/响应、ICMP 也各有独立施加点。
- **乱序 / 篡改**：只作用于 UDP。TCP 已提前 ACK，乱序或篡改会破坏字节流且不可恢复。
- **DNS（53 端口）**：走独立串行通道，**绕过操纵管线**，只做延迟 + 丢包。

## 工作原理

App 通过系统的 VPN 能力接管设备流量，**弱网引擎运行在独立进程**中：

```
Android:  App 进程  ──MethodChannel──▶  WeakNetVpnService（引擎）
iOS:      App 进程  ──IPC────────────▶  PacketTunnel 扩展（引擎）
```

引擎**不是**一个完整的用户态 TCP 栈，而是「**伪造 SYN-ACK + 系统 socket 中继**」：

1. 捕获 App 发出的 TCP SYN，直接回一个伪造的 SYN-ACK，让内核认为连接已建立
2. 同时用扩展自己的 socket 去连接真实服务器
3. 后续双向字节流在两个 socket 之间搬运，途中经过操纵管线施加弱网

关键设计点：

- **每个 TCP 会话一条串行写队列**。上游写入必须严格按提交顺序，否则同一连接的
  字节流会乱序、导致 TLS 校验失败（这一条是实测踩出来的，两端同源缺陷）。
- **UDP 逐流一条 socket**，空闲 30s 回收；DNS 走独立通道。
- **TCP 丢包在本地 ACK 之前判定**，被丢弃的包不回 ACK，让客户端 TCP 自然重传。
- 支持 IP 分片重组（入方向）与超 MTU 分片回写（出方向）。

## 目录结构

```
lib/                     Flutter App
  data/models/           领域模型；preset_catalog.dart 是预设唯一真源
  data/repositories/     仓储层（预设、设置、VPN）
  data/services/         通道封装（MethodChannel / EventChannel）
  control/               内置控制面 HTTP 服务
  ui/                    界面（MVVM）
packages/weaknet_vpn/    VPN 插件
  android/               Android 引擎实现
  ios/Classes/           iOS 插件实现
ios/PacketTunnel/        iOS 弱网引擎（Network Extension）
tools/weaknet/           CLI 与 MCP 工具
scripts/                 打包脚本
docs/                    设计与发布文档
```

## 环境要求

| 项 | 版本 |
|---|---|
| Flutter | 3.24.0（项目用 [fvm](https://fvm.app) 管理，命令统一加 `fvm` 前缀） |
| Dart SDK | ^3.5.0 |
| Android | minSdk 24，需 Android SDK + JDK |
| iOS | 部署目标 15.0，需 Xcode 26+（构建与上传 App Store Connect 均要求） |
| macOS | 打包 iOS 必需 |

## 快速开始

```bash
fvm flutter pub get

# Android
fvm flutter run -d <设备序列号>

# iOS（首次需用 Xcode 打开一次以完成自动签名）
open ios/Runner.xcworkspace
fvm flutter run -d <设备 UDID>
```

> ⚠️ **隧道启动后设备流量会被接管**。若引擎正常，上网不受影响；若处于调试中途，
> 记得及时停止隧道，否则设备可能无法上网。
>
> ⚠️ **iOS 卸载重装会清空 VPN 授权**，之后首次启动隧道需要用户在设备上点一次「允许」。

## 打包与发布

```bash
./scripts/build_apk.sh                 # Android 一键打包
./scripts/gen_keystore.sh              # 首次配置正式签名（只需一次）
fvm flutter build ipa --release        # iOS 打包
```

完整的签名、上传与 TestFlight 测试流程见 **[docs/release.md](docs/release.md)**。

## 控制面 / CLI / MCP

Debug 构建会在 App 内启动控制面，监听 `127.0.0.1:8787`（release 包不开放）。

```bash
adb forward tcp:8787 tcp:8787
curl -s http://127.0.0.1:8787/status
```

HTTP 接口：`/health` `/status` `/presets` `/ladder` `/stats` `/apps`（GET）与
`/start` `/stop` `/pause` `/ladder/next` `/ladder/select` `/model` `/apps`（POST）。

命令行工具：

```bash
fvm dart run tools/weaknet/bin/weaknet.dart doctor    # 环境自检
fvm dart run tools/weaknet/bin/weaknet.dart status
fvm dart run tools/weaknet/bin/weaknet.dart presets
fvm dart run tools/weaknet/bin/weaknet.dart start --code A3
fvm dart run tools/weaknet/bin/weaknet.dart next      # 下一档
fvm dart run tools/weaknet/bin/weaknet.dart sweep --axis B --dwell 3
```

子命令：`doctor` `status` `presets` `ladder` `start` `stop` `pause` `next`
`goto` `model` `apps` `apps-set` `stats` `sweep`。
全局参数：`-d/--device`、`--host`、`-p/--port`、`--json`。

MCP 服务（供 AI 客户端调用）：

```bash
fvm dart run tools/weaknet/bin/weaknet_mcp.dart
```

提供 13 个工具：`weaknet_status` `weaknet_list_presets` `weaknet_ladder_info`
`weaknet_start` `weaknet_stop` `weaknet_pause` `weaknet_ladder_next`
`weaknet_ladder_select` `weaknet_set_model` `weaknet_list_apps`
`weaknet_set_app_filter` `weaknet_sample_stats` `weaknet_ladder_sweep`。

## 平台差异

两个平台的能力**并不对等**，界面会按平台自动隐藏不可用的入口：

| 能力 | Android | iOS | 原因 |
|---|---|---|---|
| 弱网模拟 | ✅ | ✅ | |
| 跨应用悬浮窗 | ✅ | ❌ | iOS 不允许第三方 App 常驻其他应用之上 |
| 按应用过滤流量 | ✅ | ❌ | iOS 的 packet tunnel 拿不到 IP 包的 App 归属，只能全机生效 |
| 控制面 / CLI / MCP | ✅ | ✅（调试构建） | |

## 已知限制

- **Android 上 App 自身流量不走自己的隧道**（`addDisallowedApplication` 排除了自身），
  因此用 App 内自测做验证时不会被弱网影响；iOS 无此排除，行为不同。
- 分片重组缓存上限：iOS 64 条、Android 256 条（iOS 扩展内存更紧张）。
- 隧道内存在极低频的 TCP 连接重置，成因尚未完全定性，详见设计文档。

## 文档

- [打包与发布](docs/release.md) —— APK 一键打包、iOS 签名与 TestFlight
- [iOS 移植设计与实测结论](docs/superpowers/specs/2026-10-06-ios-port-design.md)
- [iOS 移植实现计划](docs/superpowers/plans/2026-10-06-ios-port.md)
