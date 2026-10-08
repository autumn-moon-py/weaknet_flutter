# weaknet_vpn

WeakNet 弱网模拟器的 Flutter 原生桥接插件。把两端的原生弱网引擎（Android 的 `VpnService`、iOS 的 `NEPacketTunnelProvider` 扩展）封装成一组 Dart 接口：**控制面走 `MethodChannel`，实时统计走 `EventChannel`**。

- 控制通道：`com.awu.weaknet/control`
- 统计通道：`com.awu.weaknet/stats`

> 本包是 [WeakNet 主工程](../../README.md) 的内部依赖（path 依赖），不单独发布到 pub。选档、预设定义等业务逻辑在 Dart 侧，插件只负责「下发条件 + 启停隧道 + 回传统计」。

---

## 平台能力

部分能力在两端并不对等，界面层通过 `getCapabilities()` 拿到能力声明后自行隐藏入口。

| 能力 | Android | iOS | 说明 |
|---|---|---|---|
| 弱网模拟（启停 / 参数下发） | 支持 | 支持 | 核心能力，两端口径一致 |
| 跨应用悬浮窗 | 支持 | 不支持 | iOS 不允许第三方 App 常驻其他应用之上 |
| 按应用过滤流量 | 支持 | 不支持 | iOS packet tunnel 拿不到 IP 包的 App 归属 |

---

### 原生集成前置要求

**Android**

- 插件已在自身 `AndroidManifest.xml` 声明所需权限（`INTERNET`、`FOREGROUND_SERVICE`、`FOREGROUND_SERVICE_SPECIAL_USE`、`POST_NOTIFICATIONS`、`SYSTEM_ALERT_WINDOW`、`QUERY_ALL_PACKAGES`）并注册 `WeakNetVpnService`（`foregroundServiceType="specialUse"`），宿主一般无需重复声明。
- `minSdk` 不低于 24（引擎用到 Java 8 的 `Collection.removeIf`）。
- 拉起系统 VPN 授权框依赖前台 `Activity`，需确保调用 `start()` / `requestPermission()` 时 App 处于前台。

**iOS**

- 宿主工程需额外提供 **PacketTunnel 扩展 target**（bundle id `com.awu.weaknet.tunnel`）与 **App Group**（`group.com.awu.weaknet`），并在两端 entitlement 中开启 `Network Extensions` 与 App Group。本插件只负责经 `NETunnelProviderManager` 管理隧道、下发消息、读回统计，实际的包处理在扩展进程内完成。
- 部署目标 iOS 15.0，依赖 `NetworkExtension` 框架（已在 podspec 中声明）。

---

## API

`WeakNetVpn` 为无状态入口类，所有方法均直接映射到原生实现。

### 能力与查询

| 方法 | 返回 | 说明 |
|---|---|---|
| `getCapabilities()` | `WeakNetCapabilities` | 读取当前平台的能力声明 |
| `isRunning()` | `bool` | 隧道是否处于运行态 |

### 生命周期

| 方法 | 说明 |
|---|---|
| `requestPermission()` | 申请系统 VPN 授权，已授权时直接返回 `true` |
| `start({profileId, name, condition, delayModel, lossModel})` | 启动 VPN 并下发弱网条件，返回授权 / 启动是否成功。运行中再次调用会原地切档 |
| `stop()` | 停止 VPN 并清理会话、悬浮窗与活动配置 |

### 弱网模型

| 方法 | 参数取值 | 生效时机 |
|---|---|---|
| `setDelayModel(String model)` | `UNIFORM` / `GAUSSIAN` / `LONG_TAIL` | 下次启动生效 |
| `setLossModel(String model)` | `RANDOM` / `BURST` | 下次启动生效 |

### 应用过滤（仅 Android）

| 方法 | 说明 |
|---|---|
| `getInstalledApps()` | 已安装且可启动的应用列表（不含图标，按名称排序） |
| `getSelectedApps()` | 当前选中的包名；空集合表示「全部应用」 |
| `setSelectedApps(List<String>)` | 设置走 VPN 的应用，下次启动生效 |

### 悬浮窗（仅 Android）

| 方法 | 说明 |
|---|---|
| `canDrawOverlays()` | 是否已获得 `SYSTEM_ALERT_WINDOW` 权限 |
| `requestOverlayPermission()` | 跳转系统设置申请悬浮窗权限 |
| `setOverlayEnabled(bool)` | 开关悬浮窗；VPN 运行中即时显示 / 隐藏 |

### 暂停与阶梯

| 方法 | 说明 |
|---|---|
| `setPaused(bool)` | 暂停 / 继续。暂停期间丢弃全部流量，用于复现「网络完全中断」 |
| `stepLadder(String? currentId)` | 切到视频监控专项阶梯的下一档（运行中原地重启隧道），返回新档位 id；`currentId` 传 `null` 表示从第一档开始 |
| `setLadder(List<Map<String, dynamic>> entries)` | 把阶梯清单推送给原生，供 Android 悬浮窗独立步进。每项含 `id` / `code` / `name` / `condition`；iOS 无悬浮窗，静默忽略 |

### 实时统计

```dart
Stream<WeakNetStats> stats()
```

事件约每 500ms 推送一次。

---

## 数据模型

### `condition` 参数（Map）

`start(condition: ...)` 下发的弱网条件，键名与原生 `NetworkCondition` 字段一一对齐（无对应 Dart 类，直接传 Map）。

| 字段 | 类型 | 默认值 | 说明 |
|---|---|---|---|
| `delayMs` | int | 0 | 单向延迟（ms） |
| `jitterMs` | int | 0 | 抖动幅度（ms） |
| `packetLossPercent` | int | 0 | 随机丢包百分比 |
| `uploadSpeedKbps` | int | 0 | 上行限速，0 表示不限 |
| `downloadSpeedKbps` | int | 0 | 下行限速，0 表示不限 |
| `duplicatePercent` | int | 0 | 重复包百分比 |
| `reorderBufferSize` | int | 0 | 乱序缓冲包数，0 表示关闭 |
| `tamperPercent` | int | 0 | 数据篡改百分比 |
| `disconnectEnabled` | bool | false | 周期性闪断开关 |
| `disconnectIntervalMs` | int | 30000 | 闪断间隔（ms） |
| `disconnectDurationMs` | int | 2000 | 每次闪断时长（ms）。原生会自动收敛为 `< interval` |
| `dnsFaultType` | String | `NONE` | DNS 故障类型：`NONE` / `TIMEOUT` / `FAILURE` / `HIJACK` |
| `dnsHijackIp` | String | `1.2.3.4` | 劫持时返回的 IP |

> 各维度的施加范围与 Android 引擎一致：延迟只在 TCP SYN-ACK 施加一次（数据流不加）；乱序 / 篡改只作用于 UDP；DNS（53 端口）走独立通道，只做延迟 + 丢包。

### `WeakNetStats`

| 字段 | 类型 | 说明 |
|---|---|---|
| `totalBytesSent` / `totalBytesReceived` | int | 累计发送 / 接收字节 |
| `totalPacketsSent` / `totalPacketsReceived` | int | 累计发送 / 接收包数 |
| `uploadSpeedBps` / `downloadSpeedBps` | int | 实时上行 / 下行速率（Bps） |
| `activeTcpSessions` / `activeUdpSessions` | int | 活跃 TCP / UDP 会话数 |
| `isRunning` / `isPaused` | bool | 运行态 / 暂停态 |
| `delayModel` / `lossModel` | String | 当前生效的延迟 / 丢包模型 |
| `activeProfileId` | String? | 当前生效配置 id，未运行时为 `null`；悬浮窗自行步进时界面靠它跟随 |

### 其他

| 类 | 字段 | 说明 |
|---|---|---|
| `WeakNetCapabilities` | `overlay` / `appFilter` / `packageLabel` | 平台能力声明，界面据此隐藏入口 |
| `WeakNetAppInfo` | `packageName` / `appName` / `isSystemApp` | 应用过滤列表项 |

---

## 已知限制

- Android 上 App 自身流量不走自己的隧道（`addDisallowedApplication` 排除了自身），因此 App 内自测不受弱网影响；iOS 无此排除，行为不同。
- iOS 端悬浮窗与应用过滤相关的接口行为不一：`requestOverlayPermission` / `setOverlayEnabled` / `getInstalledApps` / `setSelectedApps` / `stepLadder` 抛 `UNSUPPORTED`，`canDrawOverlays` 固定返回 `false`，`setLadder` 静默忽略。调用前请先用 `getCapabilities()` 判断。
