import 'enums.dart';

/// 实时流量统计（领域模型），约 1Hz 从原生推送。
class TrafficStats {
  const TrafficStats({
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
    this.delayModel = DelayModel.uniform,
    this.lossModel = LossModel.random,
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
  final DelayModel delayModel;
  final LossModel lossModel;

  /// 当前生效的配置 id；未运行时为 null。
  final String? activeProfileId;

  static const empty = TrafficStats();

  int get totalBytes => totalBytesSent + totalBytesReceived;
}
