import 'package:weaknet_vpn/weaknet_vpn.dart' as channel;

/// 唯一直接接触 weaknet_vpn 插件的层。
/// 只做通道调用与透传，不含业务判断；统计流做实例缓存（见下）。
class VpnChannelService {
  VpnChannelService();

  static const channel.WeakNetVpn _vpn = channel.WeakNetVpn();

  /// 统计流必须是**同一个实例**。
  ///
  /// EventChannel 的 receiveBroadcastStream 每次调用都会注册一个同名 message
  /// handler，后者覆盖前者；多次订阅会导致只有最后一个订阅者收到数据。
  /// 缓存成单一广播流后，界面与控制面可安全共享。
  late final Stream<channel.WeakNetStats> _stats = _vpn.stats();

  Future<List<channel.WeakNetPreset>> fetchPresets() => _vpn.getPresets();

  Future<channel.WeakNetCapabilities> fetchCapabilities() =>
      _vpn.getCapabilities();

  Future<bool> isRunning() => _vpn.isRunning();

  Future<bool> requestPermission() => _vpn.requestPermission();

  Future<bool> start({
    String? profileId,
    String? name,
    Map<String, dynamic>? condition,
    String? delayModel,
    String? lossModel,
  }) =>
      _vpn.start(
        profileId: profileId,
        name: name,
        condition: condition,
        delayModel: delayModel,
        lossModel: lossModel,
      );

  Future<void> stop() => _vpn.stop();

  Future<void> setDelayModel(String wire) => _vpn.setDelayModel(wire);

  Future<void> setLossModel(String wire) => _vpn.setLossModel(wire);

  Future<List<channel.WeakNetAppInfo>> fetchInstalledApps() =>
      _vpn.getInstalledApps();

  Future<List<String>> fetchSelectedApps() => _vpn.getSelectedApps();

  Future<void> setSelectedApps(List<String> packages) =>
      _vpn.setSelectedApps(packages);

  Future<bool> canDrawOverlays() => _vpn.canDrawOverlays();

  Future<void> requestOverlayPermission() => _vpn.requestOverlayPermission();

  Future<void> setOverlayEnabled(bool enabled) =>
      _vpn.setOverlayEnabled(enabled);

  Future<void> setPaused(bool paused) => _vpn.setPaused(paused);

  Future<String?> stepLadder(String? currentId) => _vpn.stepLadder(currentId);

  /// 把阶梯清单推送给原生（Android 悬浮窗据此独立步进）。
  Future<void> setLadder(List<Map<String, dynamic>> entries) =>
      _vpn.setLadder(entries);

  Stream<channel.WeakNetStats> statsStream() => _stats;
}
