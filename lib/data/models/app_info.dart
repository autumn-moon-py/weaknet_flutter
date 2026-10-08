/// 设备上可启动的应用，用于按应用过滤流量。
class AppInfo {
  const AppInfo({
    required this.packageName,
    required this.appName,
    this.isSystemApp = false,
  });

  final String packageName;
  final String appName;
  final bool isSystemApp;
}
