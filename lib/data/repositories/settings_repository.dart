import '../services/prefs_service.dart';

/// 应用级设置（目前只有悬浮窗开关），与配置数据分开存放。
class SettingsRepository {
  SettingsRepository(this._prefs);

  final PrefsService _prefs;

  static const _overlayKey = 'overlay_enabled';

  bool get overlayEnabled => _prefs.getBool(_overlayKey);

  Future<void> setOverlayEnabled(bool value) =>
      _prefs.setBool(_overlayKey, value);
}
