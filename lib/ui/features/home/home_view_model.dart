import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../../../data/models/capabilities.dart';
import '../../../data/models/enums.dart';
import '../../../data/models/network_profile.dart';
import '../../../data/models/preset_catalog.dart';
import '../../../data/models/traffic_stats.dart';
import '../../../data/repositories/profile_repository.dart';
import '../../../data/repositories/settings_repository.dart';
import '../../../data/repositories/vpn_repository.dart';

/// 主页状态：预设与自定义配置的选择、模型选择、实时统计、启停。
class HomeViewModel extends ChangeNotifier {
  HomeViewModel({
    required VpnRepository vpn,
    required ProfileRepository profiles,
    required SettingsRepository settings,
  })  : _vpn = vpn,
        _profiles = profiles,
        _settings = settings {
    _statsSub = _vpn.statsStream.listen(
      (stats) {
        _stats = stats;
        _syncFromStats(stats);
        notifyListeners();
      },
      onError: (_) {
        // 统计流断开时保持最后一次值，不打扰用户
      },
    );
  }

  final VpnRepository _vpn;
  final ProfileRepository _profiles;
  final SettingsRepository _settings;
  StreamSubscription<TrafficStats>? _statsSub;

  List<NetworkProfile> _presets = const [];
  List<NetworkProfile> _generalPresets = const [];
  List<NetworkProfile> _monitorPresets = const [];
  List<NetworkProfile> _customProfiles = const [];
  String? _selectedPresetId;
  String? _selectedCustomId;
  TrafficStats _stats = TrafficStats.empty;
  int _selectedAppCount = 0;
  DelayModel _delayModel = DelayModel.uniform;
  LossModel _lossModel = LossModel.random;
  bool _loading = true;
  bool _busy = false;
  String? _error;
  int _tab = 0; // 0=场景预设 1=自定义配置
  bool _overlayEnabled = false;
  bool _overlayPermissionGranted = false;
  VpnCapabilities _capabilities =
      const VpnCapabilities(overlay: false, appFilter: false);

  List<NetworkProfile> get presets => _presets;
  List<NetworkProfile> get generalPresets => _generalPresets;
  List<NetworkProfile> get monitorPresets => _monitorPresets;
  List<NetworkProfile> get customProfiles => _customProfiles;
  String? get selectedPresetId => _selectedPresetId;
  String? get selectedCustomId => _selectedCustomId;
  TrafficStats get stats => _stats;
  int get selectedAppCount => _selectedAppCount;
  DelayModel get delayModel => _delayModel;
  LossModel get lossModel => _lossModel;
  bool get loading => _loading;
  bool get busy => _busy;
  String? get error => _error;
  int get tab => _tab;
  bool get isRunning => _stats.isRunning;

  /// 当前标签页下是否有可启动的配置。
  bool get canStart =>
      _tab == 0 ? _selectedPresetId != null : _selectedCustomId != null;

  bool get overlayPermissionGranted => _overlayPermissionGranted;

  /// 平台能力，供界面门控使用。
  VpnCapabilities get capabilities => _capabilities;

  /// 当前选中档位的编号（如 "A3"）；不在阶梯里则为空串。
  String get currentLadderCode {
    final id = _selectedPresetId;
    if (id == null) return '';
    for (final profile in _monitorPresets) {
      if (profile.id == id) return profile.code;
    }
    return '';
  }

  Future<void> load() async {
    try {
      _capabilities = await _vpn.capabilities();
      final presets = await _vpn.getPresets();
      final running = await _vpn.isRunning();
      final apps = await _vpn.getSelectedApps();
      _presets = presets;
      _generalPresets = presets
          .where((p) => p.group == ProfileGroup.general)
          .toList(growable: false);
      _monitorPresets = presets
          .where((p) => p.group == ProfileGroup.monitor)
          .toList(growable: false);
      _selectedPresetId =
          _generalPresets.isNotEmpty ? _generalPresets.first.id : null;
      _stats = TrafficStats(isRunning: running);
      _selectedAppCount = apps.length;
      // 阶梯定义在 Dart 侧，推送给原生供 Android 悬浮窗独立步进
      await _vpn.syncLadderToNative(PresetCatalog.monitor);
      _reloadCustomProfiles();
      // 悬浮窗只在支持的平台上查询与下发；iOS 无跨应用悬浮窗能力
      if (_capabilities.overlay) {
        // 悬浮窗偏好存在 Dart 侧；已授权即视为开启
        _overlayPermissionGranted = await _vpn.canDrawOverlays();
        _overlayEnabled =
            _settings.overlayEnabled || _overlayPermissionGranted;
        await _settings.setOverlayEnabled(_overlayEnabled);
        await _vpn.setOverlayEnabled(_overlayEnabled);
      } else {
        _overlayPermissionGranted = false;
        _overlayEnabled = false;
      }
      _error = null;
    } on PlatformException catch (e) {
      _error = e.message ?? e.code;
    } finally {
      _loading = false;
      notifyListeners();
    }
  }

  /// 自定义配置增删改后刷新列表，尽量保留已选项。
  void reloadCustomProfiles() {
    _reloadCustomProfiles();
    notifyListeners();
  }

  void _reloadCustomProfiles() {
    _customProfiles = _profiles.loadProfiles();
    if (_selectedCustomId != null &&
        !_customProfiles.any((p) => p.id == _selectedCustomId)) {
      _selectedCustomId = null;
    }
    _selectedCustomId ??=
        _customProfiles.isNotEmpty ? _customProfiles.first.id : null;
  }

  void selectTab(int index) {
    if (_tab == index) return;
    _tab = index;
    notifyListeners();
  }

  void selectPreset(String id) {
    _selectedPresetId = id;
    notifyListeners();
  }

  void selectCustom(String id) {
    _selectedCustomId = id;
    notifyListeners();
  }

  Future<void> setDelayModel(DelayModel model) async {
    if (_delayModel == model) return;
    _delayModel = model;
    notifyListeners();
    try {
      await _vpn.setDelayModel(model);
    } on PlatformException catch (_) {
      // 模型仅在下次建立连接时生效，失败不阻塞交互
    }
  }

  Future<void> setLossModel(LossModel model) async {
    if (_lossModel == model) return;
    _lossModel = model;
    notifyListeners();
    try {
      await _vpn.setLossModel(model);
    } on PlatformException catch (_) {}
  }

  /// 从应用选择页返回后刷新摘要。
  Future<void> refreshSelectedApps() async {
    try {
      _selectedAppCount = (await _vpn.getSelectedApps()).length;
      notifyListeners();
    } on PlatformException catch (_) {
      // 读取失败保持原值
    }
  }

  /// 启停 VPN；成功返回 null，否则返回需要提示给用户的文案。
  Future<String?> toggleVpn() async {
    if (_busy) return null;
    _busy = true;
    notifyListeners();
    try {
      if (isRunning) {
        await _vpn.stop();
        return null;
      }
      // 停止时原生会重置模型，启动前重新下发，保证与界面一致
      await _vpn.setDelayModel(_delayModel);
      await _vpn.setLossModel(_lossModel);
      final granted = _tab == 0 ? await _startPreset() : await _startCustom();
      return granted ? null : '需要授予 VPN 权限才能工作';
    } on PlatformException catch (e) {
      return '操作失败: ${e.message ?? e.code}';
    } finally {
      _busy = false;
      notifyListeners();
    }
  }

  Future<bool> _startPreset() async {
    final id = _selectedPresetId;
    if (id == null) return true;
    return _vpn.startPreset(id);
  }

  Future<bool> _startCustom() async {
    final id = _selectedCustomId;
    if (id == null) return true;
    final profile = _customProfiles.firstWhere((p) => p.id == id);
    return _vpn.startCustom(profile.name, profile.condition);
  }

  /// 申请悬浮窗权限（跳系统设置）；返回需要提示用户的文案。
  Future<String?> requestOverlayPermission() async {
    if (!_capabilities.overlay) return null;
    try {
      await _vpn.requestOverlayPermission();
    } on PlatformException catch (e) {
      return '操作失败: ${e.message ?? e.code}';
    }
    return '请在系统设置里允许「显示在其他应用上层」';
  }

  /// 从系统设置返回后刷新授权状态；一旦授权即自动开启悬浮窗。
  Future<void> refreshOverlayPermission() async {
    // 平台不支持悬浮窗时无需查询
    if (!_capabilities.overlay) return;
    try {
      final granted = await _vpn.canDrawOverlays();
      if (granted == _overlayPermissionGranted) return;
      _overlayPermissionGranted = granted;
      if (granted && !_overlayEnabled) {
        _overlayEnabled = true;
        await _settings.setOverlayEnabled(true);
        await _vpn.setOverlayEnabled(true);
      }
      notifyListeners();
    } on PlatformException catch (_) {
      // 读取失败保持原值
    }
  }

  /// 切到视频监控专项阶梯的下一档；返回需要提示用户的文案（成功为 null）。
  Future<String?> stepLadder() async {
    try {
      _selectedPresetId = await _vpn.stepLadder(_selectedPresetId);
      notifyListeners();
      return null;
    } on PlatformException catch (e) {
      return '操作失败: ${e.message ?? e.code}';
    }
  }

  /// 悬浮窗与控制面都能绕过界面直接改状态，统计流会带上实际生效的配置；
  /// 据此同步界面，避免两边不一致（模型只在运行中同步，免得停止后被重置值刷回默认）。
  void _syncFromStats(TrafficStats stats) {
    if (!stats.isRunning) return;
    final activeId = stats.activeProfileId;
    if (activeId != null &&
        activeId != _selectedPresetId &&
        _presets.any((p) => p.id == activeId)) {
      _selectedPresetId = activeId;
    }
    _delayModel = stats.delayModel;
    _lossModel = stats.lossModel;
  }

  @override
  void dispose() {
    _statsSub?.cancel();
    super.dispose();
  }
}

