import 'enums.dart';
import 'network_condition.dart';
import 'network_profile.dart';

/// 预设与阶梯的唯一真源；原生侧不再持有定义，只负责执行「条件」。
///
/// 通用预设 12 个（[general]）与视频监控专项阶梯 22 档（[monitor]）由本文件静态定义，
/// Android / iOS 原生侧以及控制面都从这里读取，避免各写一份造成漂移。
abstract final class PresetCatalog {
  // ---- 通用预设 12 个 ----

  static const List<NetworkProfile> general = <NetworkProfile>[
    NetworkProfile(
      id: 'preset_none',
      name: '无限制',
      description: '不施加任何网络限制',
      isPreset: true,
      condition: NetworkCondition(),
    ),
    NetworkProfile(
      id: 'preset_2g',
      name: '2G (EDGE)',
      description: '经典 2G 网络，极慢',
      isPreset: true,
      condition: NetworkCondition(
        delayMs: 300,
        jitterMs: 100,
        packetLossPercent: 5,
        uploadSpeedKbps: 30,
        downloadSpeedKbps: 50,
      ),
    ),
    NetworkProfile(
      id: 'preset_3g',
      name: '3G (HSPA)',
      description: '3G 网络，慢但可用',
      isPreset: true,
      condition: NetworkCondition(
        delayMs: 100,
        jitterMs: 40,
        packetLossPercent: 2,
        uploadSpeedKbps: 250,
        downloadSpeedKbps: 750,
      ),
    ),
    NetworkProfile(
      id: 'preset_4g_poor',
      name: '4G (弱信号)',
      description: '4G 弱信号区域',
      isPreset: true,
      condition: NetworkCondition(
        delayMs: 50,
        jitterMs: 20,
        packetLossPercent: 1,
        uploadSpeedKbps: 1000,
        downloadSpeedKbps: 3000,
      ),
    ),
    NetworkProfile(
      id: 'preset_wifi_poor',
      name: 'WiFi (弱)',
      description: '距离路由器较远的 WiFi',
      isPreset: true,
      condition: NetworkCondition(
        delayMs: 30,
        jitterMs: 15,
        packetLossPercent: 0,
        uploadSpeedKbps: 2000,
        downloadSpeedKbps: 5000,
      ),
    ),
    NetworkProfile(
      id: 'preset_subway',
      name: '地铁',
      description: '地铁中网络不稳定，进隧道时周期性断连',
      isPreset: true,
      condition: NetworkCondition(
        delayMs: 200,
        jitterMs: 150,
        packetLossPercent: 8,
        uploadSpeedKbps: 500,
        downloadSpeedKbps: 1000,
        disconnectEnabled: true,
        disconnectIntervalMs: 30000,
        disconnectDurationMs: 2000,
      ),
    ),
    NetworkProfile(
      id: 'preset_elevator',
      name: '电梯',
      description: '电梯中信号极差，频繁短暂断连',
      isPreset: true,
      condition: NetworkCondition(
        delayMs: 500,
        jitterMs: 200,
        packetLossPercent: 15,
        uploadSpeedKbps: 50,
        downloadSpeedKbps: 100,
        disconnectEnabled: true,
        disconnectIntervalMs: 20000,
        disconnectDurationMs: 3000,
      ),
    ),
    NetworkProfile(
      id: 'preset_high_latency',
      name: '高延迟',
      description: '模拟卫星网络级别的延迟',
      isPreset: true,
      condition: NetworkCondition(delayMs: 2000, jitterMs: 500, packetLossPercent: 0),
    ),
    NetworkProfile(
      id: 'preset_packet_hell',
      name: '丢包地狱',
      description: '极端丢包环境，用于测试重连逻辑',
      isPreset: true,
      condition: NetworkCondition(
        delayMs: 100,
        jitterMs: 50,
        packetLossPercent: 30,
        duplicatePercent: 5,
        reorderBufferSize: 4,
      ),
    ),
    NetworkProfile(
      id: 'preset_high_speed_rail',
      name: '高铁',
      description: '高铁经过偏远地区时周期性断网',
      isPreset: true,
      condition: NetworkCondition(
        delayMs: 150,
        jitterMs: 100,
        packetLossPercent: 5,
        uploadSpeedKbps: 300,
        downloadSpeedKbps: 800,
        disconnectEnabled: true,
        disconnectIntervalMs: 60000,
        disconnectDurationMs: 4000,
      ),
    ),
    NetworkProfile(
      id: 'preset_dns_timeout',
      name: 'DNS 超时',
      description: 'DNS 解析超时，模拟 DNS 服务器不可达',
      isPreset: true,
      condition: NetworkCondition(dnsFaultType: DnsFaultType.timeout),
    ),
    NetworkProfile(
      id: 'preset_data_corrupt',
      name: '数据校验测试',
      description: '10% 数据篡改，用于安全与容错测试',
      isPreset: true,
      condition: NetworkCondition(tamperPercent: 10),
    ),
  ];

  // ---- 视频监控专项阶梯 22 档 ----
  //
  // 设计原则：每条轴只加深一个维度，其余固定在基线（延迟 100ms / 抖动 30ms / 不丢包 / 不限速），
  // 这样才能二分定位「哪一维先崩」。列表顺序即步进顺序。

  static const List<NetworkProfile> monitor = <NetworkProfile>[
    // A. 丢包阶梯（随机）
    NetworkProfile(
      id: 'ladder_a1',
      name: '丢包 5%',
      description: '基本无感',
      isPreset: true,
      group: ProfileGroup.monitor,
      axis: 'A. 丢包阶梯（随机）',
      code: 'A1',
      condition: NetworkCondition(delayMs: 100, jitterMs: 30, packetLossPercent: 5),
    ),
    NetworkProfile(
      id: 'ladder_a2',
      name: '丢包 10%',
      description: '轻微卡顿',
      isPreset: true,
      group: ProfileGroup.monitor,
      axis: 'A. 丢包阶梯（随机）',
      code: 'A2',
      condition: NetworkCondition(delayMs: 100, jitterMs: 30, packetLossPercent: 10),
    ),
    NetworkProfile(
      id: 'ladder_a3',
      name: '丢包 20%',
      description: '明显卡顿 / 偶发花屏',
      isPreset: true,
      group: ProfileGroup.monitor,
      axis: 'A. 丢包阶梯（随机）',
      code: 'A3',
      condition: NetworkCondition(delayMs: 100, jitterMs: 30, packetLossPercent: 20),
    ),
    NetworkProfile(
      id: 'ladder_a4',
      name: '丢包 40%',
      description: '基本不可用',
      isPreset: true,
      group: ProfileGroup.monitor,
      axis: 'A. 丢包阶梯（随机）',
      code: 'A4',
      condition: NetworkCondition(delayMs: 100, jitterMs: 30, packetLossPercent: 40),
    ),
    // B. 丢包阶梯（突发）
    NetworkProfile(
      id: 'ladder_b1',
      name: '突发丢包 5%',
      description: '偶发卡顿',
      isPreset: true,
      group: ProfileGroup.monitor,
      axis: 'B. 丢包阶梯（突发）',
      code: 'B1',
      lossModel: LossModel.burst,
      condition: NetworkCondition(delayMs: 100, jitterMs: 30, packetLossPercent: 5),
    ),
    NetworkProfile(
      id: 'ladder_b2',
      name: '突发丢包 15%',
      description: '频繁花屏',
      isPreset: true,
      group: ProfileGroup.monitor,
      axis: 'B. 丢包阶梯（突发）',
      code: 'B2',
      lossModel: LossModel.burst,
      condition: NetworkCondition(delayMs: 100, jitterMs: 30, packetLossPercent: 15),
    ),
    NetworkProfile(
      id: 'ladder_b3',
      name: '突发丢包 30%',
      description: '大面积花屏 / 卡死',
      isPreset: true,
      group: ProfileGroup.monitor,
      axis: 'B. 丢包阶梯（突发）',
      code: 'B3',
      lossModel: LossModel.burst,
      condition: NetworkCondition(delayMs: 100, jitterMs: 30, packetLossPercent: 30),
    ),
    // C. 延迟 + 抖动阶梯
    NetworkProfile(
      id: 'ladder_c1',
      name: '延迟 100ms / 抖动 50ms',
      description: '可接受',
      isPreset: true,
      group: ProfileGroup.monitor,
      axis: 'C. 延迟 + 抖动阶梯',
      code: 'C1',
      condition: NetworkCondition(delayMs: 100, jitterMs: 50),
    ),
    NetworkProfile(
      id: 'ladder_c2',
      name: '延迟 200ms / 抖动 100ms',
      description: '交互变慢',
      isPreset: true,
      group: ProfileGroup.monitor,
      axis: 'C. 延迟 + 抖动阶梯',
      code: 'C2',
      condition: NetworkCondition(delayMs: 200, jitterMs: 100),
    ),
    NetworkProfile(
      id: 'ladder_c3',
      name: '延迟 400ms / 抖动 200ms',
      description: '首帧慢、卡顿',
      isPreset: true,
      group: ProfileGroup.monitor,
      axis: 'C. 延迟 + 抖动阶梯',
      code: 'C3',
      condition: NetworkCondition(delayMs: 400, jitterMs: 200),
    ),
    NetworkProfile(
      id: 'ladder_c4',
      name: '延迟 800ms / 抖动 300ms',
      description: '大概率打洞失败转 Relay',
      isPreset: true,
      group: ProfileGroup.monitor,
      axis: 'C. 延迟 + 抖动阶梯',
      code: 'C4',
      condition: NetworkCondition(delayMs: 800, jitterMs: 300),
    ),
    // D. 下行带宽阶梯
    NetworkProfile(
      id: 'ladder_d1',
      name: '下行 4000kbps',
      description: '约 1080p 主码流，应正常',
      isPreset: true,
      group: ProfileGroup.monitor,
      axis: 'D. 下行带宽阶梯',
      code: 'D1',
      condition: NetworkCondition(delayMs: 100, jitterMs: 30, downloadSpeedKbps: 4000),
    ),
    NetworkProfile(
      id: 'ladder_d2',
      name: '下行 2000kbps',
      description: '开始掉码率',
      isPreset: true,
      group: ProfileGroup.monitor,
      axis: 'D. 下行带宽阶梯',
      code: 'D2',
      condition: NetworkCondition(delayMs: 100, jitterMs: 30, downloadSpeedKbps: 2000),
    ),
    NetworkProfile(
      id: 'ladder_d3',
      name: '下行 1000kbps',
      description: '明显模糊',
      isPreset: true,
      group: ProfileGroup.monitor,
      axis: 'D. 下行带宽阶梯',
      code: 'D3',
      condition: NetworkCondition(delayMs: 100, jitterMs: 30, downloadSpeedKbps: 1000),
    ),
    NetworkProfile(
      id: 'ladder_d4',
      name: '下行 500kbps',
      description: '子码流级别，卡顿',
      isPreset: true,
      group: ProfileGroup.monitor,
      axis: 'D. 下行带宽阶梯',
      code: 'D4',
      condition: NetworkCondition(delayMs: 100, jitterMs: 30, downloadSpeedKbps: 500),
    ),
    // E. 上行带宽阶梯（Device Relay）
    NetworkProfile(
      id: 'ladder_e1',
      name: '上行 1000kbps',
      description: '尚可',
      isPreset: true,
      group: ProfileGroup.monitor,
      axis: 'E. 上行带宽阶梯（Device Relay）',
      code: 'E1',
      condition: NetworkCondition(delayMs: 100, jitterMs: 30, uploadSpeedKbps: 1000),
    ),
    NetworkProfile(
      id: 'ladder_e2',
      name: '上行 500kbps',
      description: '上行成为瓶颈',
      isPreset: true,
      group: ProfileGroup.monitor,
      axis: 'E. 上行带宽阶梯（Device Relay）',
      code: 'E2',
      condition: NetworkCondition(delayMs: 100, jitterMs: 30, uploadSpeedKbps: 500),
    ),
    NetworkProfile(
      id: 'ladder_e3',
      name: '上行 200kbps',
      description: '连得上但看不清',
      isPreset: true,
      group: ProfileGroup.monitor,
      axis: 'E. 上行带宽阶梯（Device Relay）',
      code: 'E3',
      condition: NetworkCondition(delayMs: 100, jitterMs: 30, uploadSpeedKbps: 200),
    ),
    // F. 闪断阶梯（心跳窗口 5s）
    NetworkProfile(
      id: 'ladder_f1',
      name: '周期 60s / 断开 3s',
      description: '可自愈',
      isPreset: true,
      group: ProfileGroup.monitor,
      axis: 'F. 闪断阶梯（心跳窗口 5s）',
      code: 'F1',
      condition: NetworkCondition(
        delayMs: 100,
        jitterMs: 30,
        disconnectEnabled: true,
        disconnectIntervalMs: 60000,
        disconnectDurationMs: 3000,
      ),
    ),
    NetworkProfile(
      id: 'ladder_f2',
      name: '周期 30s / 断开 5s',
      description: '临界',
      isPreset: true,
      group: ProfileGroup.monitor,
      axis: 'F. 闪断阶梯（心跳窗口 5s）',
      code: 'F2',
      condition: NetworkCondition(
        delayMs: 100,
        jitterMs: 30,
        disconnectEnabled: true,
        disconnectIntervalMs: 30000,
        disconnectDurationMs: 5000,
      ),
    ),
    NetworkProfile(
      id: 'ladder_f3',
      name: '周期 20s / 断开 8s',
      description: '必然触发 -13 并 Close 重连',
      isPreset: true,
      group: ProfileGroup.monitor,
      axis: 'F. 闪断阶梯（心跳窗口 5s）',
      code: 'F3',
      condition: NetworkCondition(
        delayMs: 100,
        jitterMs: 30,
        disconnectEnabled: true,
        disconnectIntervalMs: 20000,
        disconnectDurationMs: 8000,
      ),
    ),
    // G. 极限组合
    NetworkProfile(
      id: 'ladder_g1',
      name: '全维劣化',
      description: '验证降级与兜底行为',
      isPreset: true,
      group: ProfileGroup.monitor,
      axis: 'G. 极限组合',
      code: 'G1',
      lossModel: LossModel.burst,
      condition: NetworkCondition(
        delayMs: 300,
        jitterMs: 150,
        packetLossPercent: 20,
        downloadSpeedKbps: 500,
      ),
    ),
  ];

  static const List<NetworkProfile> all = <NetworkProfile>[...general, ...monitor];

  static NetworkProfile? byId(String id) => _find((p) => p.id == id);

  static NetworkProfile? byCode(String code) {
    final target = code.trim().toUpperCase();
    if (target.isEmpty) return null;
    return _find((p) => p.code.toUpperCase() == target);
  }

  static NetworkProfile? byName(String name) => _find((p) => p.name == name);

  /// 阶梯的下一档；当前档位不在阶梯中时返回第一档（与 Android `MonitorLadder.next` 的循环语义一致）。
  static NetworkProfile nextLadder(String? currentId) {
    final index = monitor.indexWhere((p) => p.id == currentId);
    return monitor[(index + 1) % monitor.length];
  }

  static NetworkProfile? _find(bool Function(NetworkProfile) test) {
    for (final profile in all) {
      if (test(profile)) return profile;
    }
    return null;
  }
}
