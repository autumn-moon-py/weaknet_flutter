import Flutter

/// iOS 侧插件入口：把弱网引擎的能力查询与隧道启停暴露给 Dart。
/// 实时统计经 StatsBridge 从 App Group 读回并推给 EventChannel。
@MainActor
public class WeaknetVpnPlugin: NSObject, FlutterPlugin, FlutterStreamHandler {

  private static let methodChannelName = "com.awu.weaknet/control"
  private static let eventChannelName = "com.awu.weaknet/stats"

  /// 隧道管理器；启停与消息通道都走它。
  private let tunnel = TunnelManager()

  /// 统计桥：订阅时挂 sink 并轮询共享容器，取消时成对拆除。
  private let statsBridge = StatsBridge()

  /// 全局模型，对应 Android VpnStateHolder 的同名字段（默认值一致）。
  /// 预设无覆盖时（delayModel/lossModel 为 null），start 用这里的值兜底下发。
  private var globalDelayModel = "UNIFORM"
  private var globalLossModel = "RANDOM"

  public static func register(with registrar: FlutterPluginRegistrar) {
    let instance = WeaknetVpnPlugin()

    let methodChannel = FlutterMethodChannel(
      name: methodChannelName,
      binaryMessenger: registrar.messenger()
    )
    registrar.addMethodCallDelegate(instance, channel: methodChannel)

    let eventChannel = FlutterEventChannel(
      name: eventChannelName,
      binaryMessenger: registrar.messenger()
    )
    eventChannel.setStreamHandler(instance)
  }

  public func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "getCapabilities":
      // iOS 无跨应用悬浮窗，也拿不到按应用过滤所需的应用清单
      result([
        "overlay": false,
        "appFilter": false,
        "packageLabel": "App",
      ])

    case "getPresets":
      // 预设定义将在任务 D1 迁到 Dart 侧，届时本方法会被移除
      result([])

    case "isRunning":
      result(tunnel.isRunning)

    case "getSelectedApps":
      result([])

    case "canDrawOverlays":
      result(false)

    case "requestPermission":
      // 首次会弹系统「允许 VPN 配置」授权框
      Task {
        do {
          _ = try await tunnel.prepare()
          result(true)
        } catch {
          result(false)
        }
      }

    case "start":
      // Dart 传入档位与条件；模型为 null 表示预设无覆盖，用全局值兜底
      let args = call.arguments as? [String: Any] ?? [:]
      let profileId = args["profileId"] as? String
      let name = args["name"] as? String
      let condition = args["condition"] as? [String: Any]
      let delayModel = args["delayModel"] as? String ?? globalDelayModel
      let lossModel = args["lossModel"] as? String ?? globalLossModel
      Task {
        // 已在运行则原地切档：不重启隧道，避免打断会话、也天然保住暂停态
        if !tunnel.isRunning {
          do {
            try await tunnel.start()
          } catch {
            result(false)
            return
          }
          guard await tunnel.waitUntilConnected(timeout: 5) else {
            result(false)
            return
          }
          // 收到扩展对 status 的应答才算双向打通
          guard await tunnel.send("{\"cmd\":\"status\"}") != nil else {
            result(false)
            return
          }
        }
        // 紧接着下发一次弱网参数；只有这一步也成功，start 才算成功
        guard let text = Self.conditionPayload(
          profileId: profileId, name: name, condition: condition,
          delayModel: delayModel, lossModel: lossModel
        ) else {
          result(false)
          return
        }
        result(await tunnel.send(text) != nil)
      }

    case "stop":
      tunnel.stop()
      result(nil)

    case "setCondition":
      // 参数原样序列化成 JSON 下发扩展；扩展侧重建管线，运行中即时生效
      guard let args = call.arguments as? [String: Any] else {
        result(FlutterError(code: "BAD_ARGS", message: "setCondition 需要一个 Map 参数", details: nil))
        return
      }
      var payload = args
      payload["cmd"] = "setCondition"
      guard let data = try? JSONSerialization.data(withJSONObject: payload),
            let text = String(data: data, encoding: .utf8) else {
        result(nil)
        return
      }
      Task {
        let ack = await tunnel.send(text)
        result(ack)
      }

    case "setLadder":
      // 阶梯缓存只服务于 Android 悬浮窗；iOS 无悬浮窗，静默成功，
      // 避免抛 PlatformException 打断 Dart 侧 load() 的启动流程。
      result(nil)

    case "setDelayModel":
      // 全局模型只存 App 侧，start 时随条件下发；预设自带覆盖优先于它
      globalDelayModel = (call.arguments as? [String: Any])?["model"] as? String ?? "UNIFORM"
      result(nil)

    case "setLossModel":
      globalLossModel = (call.arguments as? [String: Any])?["model"] as? String ?? "RANDOM"
      result(nil)

    case "setPaused":
      let paused = (call.arguments as? [String: Any])?["paused"] as? Bool ?? false
      Task {
        let ack = await tunnel.send("{\"cmd\":\"setPaused\",\"paused\":\(paused)}")
        // 暂停状态由扩展进程持有；隧道未运行时无处设置，
        // 返回可捕获的错误，避免控制面误报「已暂停」。
        if ack != nil {
          result(nil)
        } else {
          result(FlutterError(
            code: "NOT_RUNNING", message: "隧道未运行，无法设置暂停", details: nil))
        }
      }

    case "stepLadder",
         "getInstalledApps",
         "setSelectedApps",
         "requestOverlayPermission",
         "setOverlayEnabled":
      result(FlutterError(code: "UNSUPPORTED", message: "iOS 上该功能尚未实现", details: nil))

    default:
      result(FlutterMethodNotImplemented)
    }
  }

  /// 组装 setCondition 指令。condition 为 nil 时下发空条件（等价默认值）。
  private static func conditionPayload(
    profileId: String?,
    name: String?,
    condition: [String: Any]?,
    delayModel: String,
    lossModel: String
  ) -> String? {
    var payload: [String: Any] = [
      "cmd": "setCondition",
      "delayModel": delayModel,
      "lossModel": lossModel,
      "condition": condition ?? [:],
    ]
    if let profileId { payload["profileId"] = profileId }
    if let name { payload["name"] = name }
    guard let data = try? JSONSerialization.data(withJSONObject: payload) else { return nil }
    return String(data: data, encoding: .utf8)
  }

  // MARK: - FlutterStreamHandler

  public func onListen(
    withArguments arguments: Any?,
    eventSink events: @escaping FlutterEventSink
  ) -> FlutterError? {
    statsBridge.attach(events)
    return nil
  }

  public func onCancel(withArguments arguments: Any?) -> FlutterError? {
    statsBridge.detach()
    return nil
  }
}
