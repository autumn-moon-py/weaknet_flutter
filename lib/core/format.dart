/// 速率、流量与网络条件的展示格式化，供各 View 复用。
library;

import '../data/models/enums.dart';
import '../data/models/network_condition.dart';

String formatSpeed(int bytesPerSecond) {
  if (bytesPerSecond <= 0) return '0 B/s';
  if (bytesPerSecond < 1024) return '$bytesPerSecond B/s';
  if (bytesPerSecond < 1024 * 1024) {
    return '${(bytesPerSecond / 1024).toStringAsFixed(1)} KB/s';
  }
  return '${(bytesPerSecond / 1024 / 1024).toStringAsFixed(2)} MB/s';
}

String formatBytes(int bytes) {
  if (bytes <= 0) return '0 B';
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) {
    return '${(bytes / 1024).toStringAsFixed(1)} KB';
  }
  if (bytes < 1024 * 1024 * 1024) {
    return '${(bytes / 1024 / 1024).toStringAsFixed(2)} MB';
  }
  return '${(bytes / 1024 / 1024 / 1024).toStringAsFixed(2)} GB';
}

/// 把网络条件概括成一行摘要，用于卡片副标题。
String conditionSummary(NetworkCondition c) {
  if (c.isUnrestricted) return '不施加任何网络限制';
  final parts = <String>[];
  if (c.delayMs > 0) parts.add('延迟 ${c.delayMs}ms');
  if (c.jitterMs > 0) parts.add('抖动 ${c.jitterMs}ms');
  if (c.packetLossPercent > 0) parts.add('丢包 ${c.packetLossPercent}%');
  if (c.downloadSpeedKbps > 0) parts.add('下载 ${c.downloadSpeedKbps}kbps');
  if (c.uploadSpeedKbps > 0) parts.add('上传 ${c.uploadSpeedKbps}kbps');
  if (c.duplicatePercent > 0) parts.add('重发 ${c.duplicatePercent}%');
  if (c.reorderBufferSize > 0) parts.add('乱序 ${c.reorderBufferSize}');
  if (c.tamperPercent > 0) parts.add('篡改 ${c.tamperPercent}%');
  if (c.disconnectEnabled) parts.add('闪断');
  if (c.dnsFaultType != DnsFaultType.none) {
    parts.add('DNS ${c.dnsFaultType.label}');
  }
  return parts.join(' · ');
}
