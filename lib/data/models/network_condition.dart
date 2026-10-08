import 'enums.dart';

/// 网络条件（领域模型）。字段与原生 NetworkCondition 一一对应。
class NetworkCondition {
  const NetworkCondition({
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
    this.dnsFaultType = DnsFaultType.none,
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
  final DnsFaultType dnsFaultType;
  final String dnsHijackIp;

  /// 不做任何限制的默认值（对应「无限制」预设）。
  static const none = NetworkCondition();

  /// 传给原生，也用于本地持久化。
  Map<String, dynamic> toMap() => <String, dynamic>{
        'delayMs': delayMs,
        'jitterMs': jitterMs,
        'packetLossPercent': packetLossPercent,
        'uploadSpeedKbps': uploadSpeedKbps,
        'downloadSpeedKbps': downloadSpeedKbps,
        'duplicatePercent': duplicatePercent,
        'reorderBufferSize': reorderBufferSize,
        'tamperPercent': tamperPercent,
        'disconnectEnabled': disconnectEnabled,
        'disconnectIntervalMs': disconnectIntervalMs,
        'disconnectDurationMs': disconnectDurationMs,
        'dnsFaultType': dnsFaultType.wire,
        'dnsHijackIp': dnsHijackIp,
      };

  factory NetworkCondition.fromMap(Map<dynamic, dynamic> map) {
    int asInt(String key, int fallback) =>
        (map[key] as num?)?.toInt() ?? fallback;
    return NetworkCondition(
      delayMs: asInt('delayMs', 0),
      jitterMs: asInt('jitterMs', 0),
      packetLossPercent: asInt('packetLossPercent', 0),
      uploadSpeedKbps: asInt('uploadSpeedKbps', 0),
      downloadSpeedKbps: asInt('downloadSpeedKbps', 0),
      duplicatePercent: asInt('duplicatePercent', 0),
      reorderBufferSize: asInt('reorderBufferSize', 0),
      tamperPercent: asInt('tamperPercent', 0),
      disconnectEnabled: map['disconnectEnabled'] as bool? ?? false,
      disconnectIntervalMs: asInt('disconnectIntervalMs', 30000),
      disconnectDurationMs: asInt('disconnectDurationMs', 2000),
      dnsFaultType: DnsFaultType.fromWire(map['dnsFaultType'] as String?),
      dnsHijackIp: map['dnsHijackIp'] as String? ?? '1.2.3.4',
    );
  }

  NetworkCondition copyWith({
    int? delayMs,
    int? jitterMs,
    int? packetLossPercent,
    int? uploadSpeedKbps,
    int? downloadSpeedKbps,
    int? duplicatePercent,
    int? reorderBufferSize,
    int? tamperPercent,
    bool? disconnectEnabled,
    int? disconnectIntervalMs,
    int? disconnectDurationMs,
    DnsFaultType? dnsFaultType,
    String? dnsHijackIp,
  }) {
    return NetworkCondition(
      delayMs: delayMs ?? this.delayMs,
      jitterMs: jitterMs ?? this.jitterMs,
      packetLossPercent: packetLossPercent ?? this.packetLossPercent,
      uploadSpeedKbps: uploadSpeedKbps ?? this.uploadSpeedKbps,
      downloadSpeedKbps: downloadSpeedKbps ?? this.downloadSpeedKbps,
      duplicatePercent: duplicatePercent ?? this.duplicatePercent,
      reorderBufferSize: reorderBufferSize ?? this.reorderBufferSize,
      tamperPercent: tamperPercent ?? this.tamperPercent,
      disconnectEnabled: disconnectEnabled ?? this.disconnectEnabled,
      disconnectIntervalMs: disconnectIntervalMs ?? this.disconnectIntervalMs,
      disconnectDurationMs:
          disconnectDurationMs ?? this.disconnectDurationMs,
      dnsFaultType: dnsFaultType ?? this.dnsFaultType,
      dnsHijackIp: dnsHijackIp ?? this.dnsHijackIp,
    );
  }

  /// 无任何限制时为 true（用于列表里显示「无限制」）。
  bool get isUnrestricted =>
      delayMs == 0 &&
      jitterMs == 0 &&
      packetLossPercent == 0 &&
      uploadSpeedKbps == 0 &&
      downloadSpeedKbps == 0 &&
      duplicatePercent == 0 &&
      reorderBufferSize == 0 &&
      tamperPercent == 0 &&
      !disconnectEnabled &&
      dnsFaultType == DnsFaultType.none;
}
