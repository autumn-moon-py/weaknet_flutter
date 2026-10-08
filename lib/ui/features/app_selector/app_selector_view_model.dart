import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../../../data/models/app_info.dart';
import '../../../data/repositories/vpn_repository.dart';

/// 应用选择页状态：应用列表、搜索、多选、按应用过滤开关。
class AppSelectorViewModel extends ChangeNotifier {
  AppSelectorViewModel({required VpnRepository vpn}) : _vpn = vpn;

  final VpnRepository _vpn;

  List<AppInfo> _apps = const [];
  Set<String> _selected = <String>{};
  String _query = '';
  bool _loading = true;
  bool _usePerApp = false;
  String? _error;

  bool get loading => _loading;
  String? get error => _error;
  bool get usePerApp => _usePerApp;
  bool get hasSelection => _selected.isNotEmpty;
  int get selectedCount => _selected.length;

  bool isSelected(String packageName) => _selected.contains(packageName);

  /// 先按搜索词过滤，再把已选中的应用排到最前（组内保持原有的名称顺序）。
  List<AppInfo> get filteredApps {
    final q = _query.trim().toLowerCase();
    final base = q.isEmpty
        ? _apps
        : _apps.where((a) =>
            a.appName.toLowerCase().contains(q) ||
            a.packageName.toLowerCase().contains(q));

    final selected = <AppInfo>[];
    final others = <AppInfo>[];
    for (final app in base) {
      (_selected.contains(app.packageName) ? selected : others).add(app);
    }
    return <AppInfo>[...selected, ...others];
  }

  /// 当前筛选结果是否已全部选中。
  bool get allFilteredSelected {
    final filtered = filteredApps;
    return filtered.isNotEmpty &&
        filtered.every((a) => _selected.contains(a.packageName));
  }

  Future<void> load() async {
    try {
      final apps = await _vpn.getInstalledApps();
      final selected = await _vpn.getSelectedApps();
      _apps = apps;
      _selected = selected;
      _usePerApp = selected.isNotEmpty;
      _error = null;
    } on PlatformException catch (e) {
      _error = e.message ?? e.code;
    } finally {
      _loading = false;
      notifyListeners();
    }
  }

  void setQuery(String value) {
    _query = value;
    notifyListeners();
  }

  Future<void> toggleApp(String packageName) {
    final next = Set<String>.from(_selected);
    if (!next.remove(packageName)) next.add(packageName);
    return _apply(next);
  }

  Future<void> toggleAllFiltered() {
    final filtered = filteredApps.map((a) => a.packageName).toSet();
    final next = Set<String>.from(_selected);
    if (allFilteredSelected) {
      next.removeAll(filtered);
    } else {
      next.addAll(filtered);
    }
    return _apply(next);
  }

  void enablePerApp() {
    if (_usePerApp) return;
    _usePerApp = true;
    notifyListeners();
  }

  /// 关闭「仅限制选中的应用」。选择非空时由 View 先弹确认，再传 clearSelection。
  Future<void> disablePerApp({required bool clearSelection}) async {
    _usePerApp = false;
    if (clearSelection) {
      await _apply(<String>{});
    } else {
      notifyListeners();
    }
  }

  Future<void> _apply(Set<String> next) async {
    _selected = next;
    notifyListeners();
    try {
      await _vpn.setSelectedApps(next);
    } on PlatformException catch (_) {
      // 选择仅在下次启动 VPN 时生效，写入失败不阻塞交互
    }
  }
}
