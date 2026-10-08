/// 平台能力声明，用于界面门控。
class VpnCapabilities {
  const VpnCapabilities({
    required this.overlay,
    required this.appFilter,
    this.packageLabel = '应用',
  });

  /// 是否支持跨应用悬浮窗（iOS 不支持）。
  final bool overlay;

  /// 是否支持按应用过滤流量（iOS 不支持）。
  final bool appFilter;

  /// 应用标识在界面上的叫法。
  final String packageLabel;
}
