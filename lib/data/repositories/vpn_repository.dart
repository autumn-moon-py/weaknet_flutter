import 'package:weaknet_vpn/weaknet_vpn.dart' as channel;

import '../models/app_info.dart';
import '../models/capabilities.dart';
import '../models/enums.dart';
import '../models/network_condition.dart';
import '../models/network_profile.dart';
import '../models/preset_catalog.dart';
import '../models/traffic_stats.dart';
import '../services/vpn_channel_service.dart';

/// VPN 能力的统一入口：把插件模型翻译成领域模型，向 ViewModel 暴露干净 API。
class VpnRepository {
  VpnRepository(this._channel);

  final VpnChannelService _channel;

  /// 内置弱网预设（通用 12 + 专项阶梯 22）。定义在 Dart 侧，原生不再提供。
  Future<List<NetworkProfile>> getPresets() async => PresetCatalog.all;

  /// 实时统计流（约 1Hz）。保持单一实例：通道层的 EventChannel 只允许一份订阅，
  /// 界面与控制面共享同一个广播流。
  late final Stream<TrafficStats> _statsStream =
      _channel.statsStream().map(_toStats);

  Stream<TrafficStats> get statsStream => _statsStream;

  Future<bool> isRunning() => _channel.isRunning();

  /// 平台能力：界面据此隐藏 iOS 上不存在的功能入口。
  Future<VpnCapabilities> capabilities() async {
    final caps = await _channel.fetchCapabilities();
    return VpnCapabilities(
      overlay: caps.overlay,
      appFilter: caps.appFilter,
      packageLabel: caps.packageLabel,
    );
  }

  Future<bool> requestPermission() => _channel.requestPermission();

  /// 按预设 id 启动。条件与模型覆盖一并下发（预设自带的 delayModel/lossModel 优先于全局值），
  /// 原生只负责执行；同时传 profileId 保证原生统计里的 activeProfileId 仍是正确档位。
  Future<bool> startPreset(String profileId) {
    final profile = PresetCatalog.byId(profileId);
    if (profile == null) {
      throw ArgumentError('未知预设: $profileId');
    }
    return _channel.start(
      profileId: profile.id,
      name: profile.name,
      condition: profile.condition.toMap(),
      delayModel: profile.delayModel?.wire,
      lossModel: profile.lossModel?.wire,
    );
  }

  /// 按自定义配置启动，[name] 用于通知与悬浮窗展示。
  /// 自定义配置无模型覆盖，delayModel/lossModel 留空，原生沿用全局值。
  Future<bool> startCustom(String name, NetworkCondition condition) =>
      _channel.start(name: name, condition: condition.toMap());

  Future<void> stop() => _channel.stop();

  /// 暂停 / 继续；暂停期间全部流量被丢弃。
  Future<void> setPaused(bool paused) => _channel.setPaused(paused);

  Future<void> setDelayModel(DelayModel model) =>
      _channel.setDelayModel(model.wire);

  Future<void> setLossModel(LossModel model) =>
      _channel.setLossModel(model.wire);

  Future<List<AppInfo>> getInstalledApps() async {
    final apps = await _channel.fetchInstalledApps();
    return apps
        .map((a) => AppInfo(
              packageName: a.packageName,
              appName: a.appName,
              isSystemApp: a.isSystemApp,
            ))
        .toList(growable: false);
  }

  /// 当前走 VPN 的包名；空集合表示「全部应用」。
  Future<Set<String>> getSelectedApps() async =>
      (await _channel.fetchSelectedApps()).toSet();

  Future<void> setSelectedApps(Set<String> packages) =>
      _channel.setSelectedApps(packages.toList());

  /// 是否已获得悬浮窗权限。
  Future<bool> canDrawOverlays() => _channel.canDrawOverlays();

  /// 跳转系统设置申请悬浮窗权限。
  Future<void> requestOverlayPermission() =>
      _channel.requestOverlayPermission();

  /// 开关悬浮窗。
  Future<void> setOverlayEnabled(bool enabled) =>
      _channel.setOverlayEnabled(enabled);

  /// 切到视频监控专项阶梯的下一档，返回新的档位 id。
  /// 下一档由 Dart 侧计算并启动，原生不再持有阶梯定义。
  Future<String> stepLadder(String? currentId) async {
    final next = PresetCatalog.nextLadder(currentId);
    await startPreset(next.id);
    return next.id;
  }

  /// 把阶梯清单推送给原生，供 Android 悬浮窗独立步进；iOS 无悬浮窗，静默忽略。
  /// 每项带上该档自带的模型覆盖，否则悬浮窗步进到 B 轴/G1 时会丢失 BURST。
  Future<void> syncLadderToNative(List<NetworkProfile> ladder) =>
      _channel.setLadder(
        ladder
            .map((p) => <String, dynamic>{
                  'id': p.id,
                  'code': p.code,
                  'name': p.name,
                  'condition': p.condition.toMap(),
                  'delayModel': p.delayModel?.wire,
                  'lossModel': p.lossModel?.wire,
                })
            .toList(growable: false),
      );

  // ---- 模型映射 ----

  static TrafficStats _toStats(channel.WeakNetStats s) => TrafficStats(
        totalBytesSent: s.totalBytesSent,
        totalBytesReceived: s.totalBytesReceived,
        totalPacketsSent: s.totalPacketsSent,
        totalPacketsReceived: s.totalPacketsReceived,
        uploadSpeedBps: s.uploadSpeedBps,
        downloadSpeedBps: s.downloadSpeedBps,
        activeTcpSessions: s.activeTcpSessions,
        activeUdpSessions: s.activeUdpSessions,
        isRunning: s.isRunning,
        isPaused: s.isPaused,
        delayModel: DelayModel.fromWire(s.delayModel),
        lossModel: LossModel.fromWire(s.lossModel),
        activeProfileId: s.activeProfileId,
      );
}
