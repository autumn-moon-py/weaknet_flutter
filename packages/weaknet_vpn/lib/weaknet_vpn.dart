import 'dart:async';

import 'package:flutter/services.dart';

/// 网络条件参数，与原生 `NetworkCondition` 对齐（MVP 只用到其中一部分）。
class WeakNetCondition {
  const WeakNetCondition({
    this.delayMs = 0,
    this.jitterMs = 0,
    this.packetLossPercent = 0,
    this.uploadSpeedKbps = 0,
    this.downloadSpeedKbps = 0,
    this.duplicatePercent = 0,
    this.reorderBufferSize = 0,
    this.tamperPercent = 0,
    this.disconnectEnabled = false,
    this.disconnectIntervalMs = 30000,
    this.disconnectDurationMs = 2000,
    this.dnsFaultType = 'NONE',
    this.dnsHijackIp = '1.2.3.4',
  });

  final int delayMs;
  final int jitterMs;
  final int packetLossPercent;
  final int uploadSpeedKbps;
  final int downloadSpeedKbps;
  final int duplicatePercent;
  final int reorderBufferSize;
  final int tamperPercent;
  final bool disconnectEnabled;
  final int disconnectIntervalMs;
  final int disconnectDurationMs;
  final String dnsFaultType;
  final String dnsHijackIp;

  factory WeakNetCondition.fromMap(Map<dynamic, dynamic> map) {
    int asInt(String key) => (map[key] as num?)?.toInt() ?? 0;
    return WeakNetCondition(
      delayMs: asInt('delayMs'),
      jitterMs: asInt('jitterMs'),
      packetLossPercent: asInt('packetLossPercent'),
      uploadSpeedKbps: asInt('uploadSpeedKbps'),
      downloadSpeedKbps: asInt('downloadSpeedKbps'),
      duplicatePercent: asInt('duplicatePercent'),
      reorderBufferSize: asInt('reorderBufferSize'),
      tamperPercent: asInt('tamperPercent'),
      disconnectEnabled: map['disconnectEnabled'] as bool? ?? false,
      disconnectIntervalMs:
          (map['disconnectIntervalMs'] as num?)?.toInt() ?? 30000,
      disconnectDurationMs:
          (map['disconnectDurationMs'] as num?)?.toInt() ?? 2000,
      dnsFaultType: map['dnsFaultType'] as String? ?? 'NONE',
      dnsHijackIp: map['dnsHijackIp'] as String? ?? '1.2.3.4',
    );
  }
}

/// 一个弱网预设（12 个内置场景之一）。
class WeakNetPreset {
  const WeakNetPreset({
    required this.id,
    required this.name,
    this.icon = '',
    this.description = '',
    this.condition = const WeakNetCondition(),
    this.group = 'general',
    this.axis = '',
    this.code = '',
    this.delayModel,
    this.lossModel,
  });

  final String id;
  final String name;
  final String icon;
  final String description;
  final WeakNetCondition condition;

  /// 分组："general"（通用场景）或 "monitor"（视频监控专项阶梯）。
  final String group;

  /// 阶梯所属轴标题；非阶梯项为空。
  final String axis;

  /// 阶梯编号，如 "A1"；非阶梯项为空。
  final String code;

  /// 该预设自带的模型覆盖；null 表示沿用设置里的全局值。
  final String? delayModel;
  final String? lossModel;

  factory WeakNetPreset.fromMap(Map<dynamic, dynamic> map) => WeakNetPreset(
        id: map['id'] as String,
        name: map['name'] as String,
        icon: map['icon'] as String? ?? '',
        description: map['description'] as String? ?? '',
        group: map['group'] as String? ?? 'general',
        axis: map['axis'] as String? ?? '',
        code: map['code'] as String? ?? '',
        delayModel: map['delayModel'] as String?,
        lossModel: map['lossModel'] as String?,
        condition: WeakNetCondition.fromMap(
          (map['condition'] as Map<dynamic, dynamic>?) ?? const {},
        ),
      );
}

/// 实时流量统计，约 1Hz 从原生推送。
class WeakNetStats {
  const WeakNetStats({
    this.totalBytesSent = 0,
    this.totalBytesReceived = 0,
    this.totalPacketsSent = 0,
    this.totalPacketsReceived = 0,
    this.uploadSpeedBps = 0,
    this.downloadSpeedBps = 0,
    this.activeTcpSessions = 0,
    this.activeUdpSessions = 0,
    this.isRunning = false,
    this.isPaused = false,
    this.delayModel = 'UNIFORM',
    this.lossModel = 'RANDOM',
    this.activeProfileId,
  });

  final int totalBytesSent;
  final int totalBytesReceived;
  final int totalPacketsSent;
  final int totalPacketsReceived;
  final int uploadSpeedBps;
  final int downloadSpeedBps;
  final int activeTcpSessions;
  final int activeUdpSessions;
  final bool isRunning;
  final bool isPaused;
  final String delayModel;
  final String lossModel;

  /// 当前生效的配置 id；未运行时为 null。悬浮窗自行步进时界面靠它跟随。
  final String? activeProfileId;

  factory WeakNetStats.fromMap(Map<dynamic, dynamic> map) {
    int asInt(String key) => (map[key] as num?)?.toInt() ?? 0;
    return WeakNetStats(
      totalBytesSent: asInt('totalBytesSent'),
      totalBytesReceived: asInt('totalBytesReceived'),
      totalPacketsSent: asInt('totalPacketsSent'),
      totalPacketsReceived: asInt('totalPacketsReceived'),
      uploadSpeedBps: asInt('uploadSpeedBps'),
      downloadSpeedBps: asInt('downloadSpeedBps'),
      activeTcpSessions: asInt('activeTcpSessions'),
      activeUdpSessions: asInt('activeUdpSessions'),
      isRunning: map['isRunning'] as bool? ?? false,
      isPaused: map['isPaused'] as bool? ?? false,
      delayModel: map['delayModel'] as String? ?? 'UNIFORM',
      lossModel: map['lossModel'] as String? ?? 'RANDOM',
      activeProfileId: map['activeProfileId'] as String?,
    );
  }
}

/// 设备上可启动的应用，用于按应用过滤流量。
class WeakNetAppInfo {
  const WeakNetAppInfo({
    required this.packageName,
    required this.appName,
    this.isSystemApp = false,
  });

  final String packageName;
  final String appName;
  final bool isSystemApp;

  factory WeakNetAppInfo.fromMap(Map<dynamic, dynamic> map) => WeakNetAppInfo(
        packageName: map['packageName'] as String,
        appName: map['appName'] as String,
        isSystemApp: map['isSystemApp'] as bool? ?? false,
      );
}

/// 平台能力：iOS 上悬浮窗与应用过滤均不可用，界面据此隐藏入口。
class WeakNetCapabilities {
  const WeakNetCapabilities({
    required this.overlay,
    required this.appFilter,
    required this.packageLabel,
  });

  final bool overlay;
  final bool appFilter;
  final String packageLabel;

  factory WeakNetCapabilities.fromMap(Map<dynamic, dynamic> map) =>
      WeakNetCapabilities(
        overlay: map['overlay'] as bool? ?? false,
        appFilter: map['appFilter'] as bool? ?? false,
        packageLabel: map['packageLabel'] as String? ?? '应用',
      );
}

/// 弱网引擎的 Dart 入口：控制走 MethodChannel，统计走 EventChannel。
class WeakNetVpn {
  const WeakNetVpn();

  static const MethodChannel _method =
      MethodChannel('com.awu.weaknet/control');
  static const EventChannel _stats =
      EventChannel('com.awu.weaknet/stats');

  /// 读取当前平台的能力声明。
  Future<WeakNetCapabilities> getCapabilities() async {
    final raw =
        await _method.invokeMethod<Map<dynamic, dynamic>>('getCapabilities');
    return WeakNetCapabilities.fromMap(raw ?? const {});
  }

  /// 读取 12 个内置预设。
  Future<List<WeakNetPreset>> getPresets() async {
    final raw = await _method.invokeMethod<List<dynamic>>('getPresets');
    return (raw ?? const <dynamic>[])
        .map((e) => WeakNetPreset.fromMap(e as Map<dynamic, dynamic>))
        .toList(growable: false);
  }

  /// 申请系统 VPN 授权，已授权时直接返回 true。
  Future<bool> requestPermission() async =>
      await _method.invokeMethod<bool>('requestPermission') ?? false;

  /// 启动 VPN。二选一：给 [profileId] 走内置预设，或给 [condition] 走自定义配置
  /// （此时可传 [name] 用于通知与悬浮窗展示）。返回授权是否成功。
  /// [delayModel] / [lossModel] 为预设自带的模型覆盖（UNIFORM 等 / RANDOM、BURST），
  /// null 表示沿用设置里的全局值。
  Future<bool> start({
    String? profileId,
    String? name,
    Map<String, dynamic>? condition,
    String? delayModel,
    String? lossModel,
  }) async {
    if (profileId == null && condition == null) {
      throw ArgumentError('profileId 与 condition 至少提供一个');
    }
    return await _method.invokeMethod<bool>('start', {
          'profileId': profileId,
          'name': name,
          'condition': condition,
          'delayModel': delayModel,
          'lossModel': lossModel,
        }) ??
        false;
  }

  Future<void> stop() => _method.invokeMethod<void>('stop');

  /// 设置延迟抖动分布模型（UNIFORM / GAUSSIAN / LONG_TAIL），下次启动生效。
  Future<void> setDelayModel(String model) =>
      _method.invokeMethod<void>('setDelayModel', {'model': model});

  /// 设置丢包模型（RANDOM / BURST），下次启动生效。
  Future<void> setLossModel(String model) =>
      _method.invokeMethod<void>('setLossModel', {'model': model});

  /// 已安装且可启动的应用列表。
  Future<List<WeakNetAppInfo>> getInstalledApps() async {
    final raw = await _method.invokeMethod<List<dynamic>>('getInstalledApps');
    return (raw ?? const <dynamic>[])
        .map((e) => WeakNetAppInfo.fromMap(e as Map<dynamic, dynamic>))
        .toList(growable: false);
  }

  /// 当前选中的应用包名（空集合表示「全部应用」）。
  Future<List<String>> getSelectedApps() async {
    final raw = await _method.invokeMethod<List<dynamic>>('getSelectedApps');
    return raw?.cast<String>() ?? const [];
  }

  /// 设置走 VPN 的应用包名；下次启动生效。
  Future<void> setSelectedApps(List<String> packages) =>
      _method.invokeMethod<void>('setSelectedApps', {'packages': packages});

  /// 是否已获得悬浮窗（SYSTEM_ALERT_WINDOW）权限。
  Future<bool> canDrawOverlays() async =>
      await _method.invokeMethod<bool>('canDrawOverlays') ?? false;

  /// 跳转系统设置申请悬浮窗权限。
  Future<void> requestOverlayPermission() =>
      _method.invokeMethod<void>('requestOverlayPermission');

  /// 开关悬浮窗；VPN 运行中会立即显示或隐藏。
  Future<void> setOverlayEnabled(bool enabled) =>
      _method.invokeMethod<void>('setOverlayEnabled', {'enabled': enabled});

  /// 暂停 / 继续：暂停期间丢弃全部流量，用于复现「网络完全中断」。
  Future<void> setPaused(bool paused) =>
      _method.invokeMethod<void>('setPaused', {'paused': paused});

  /// 切到视频监控专项阶梯的下一档（运行中会原地重启隧道），返回新的档位 id。
  /// [currentId] 为当前所在档位，传 null 表示从第一档开始。
  Future<String?> stepLadder(String? currentId) =>
      _method.invokeMethod<String>('stepLadder', {'currentId': currentId});

  /// 把阶梯清单推送给原生，供 Android 悬浮窗独立步进。
  /// 每项含 id / code / name / condition（与原生缓存结构对齐）；iOS 无悬浮窗，静默忽略。
  Future<void> setLadder(List<Map<String, dynamic>> entries) =>
      _method.invokeMethod<void>('setLadder', {'entries': entries});

  Future<bool> isRunning() async =>
      await _method.invokeMethod<bool>('isRunning') ?? false;

  /// 订阅实时统计流。
  Stream<WeakNetStats> stats() => _stats
      .receiveBroadcastStream()
      .map((event) => WeakNetStats.fromMap(event as Map<dynamic, dynamic>));
}
