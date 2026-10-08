import 'dart:convert';

import '../models/network_profile.dart';
import '../services/prefs_service.dart';

/// 自定义配置的本地持久化（shared_preferences 里存 JSON 数组）。
class ProfileRepository {
  ProfileRepository(this._prefs);

  final PrefsService _prefs;

  static const _profilesKey = 'custom_profiles';

  List<NetworkProfile> loadProfiles() {
    final raw = _prefs.getString(_profilesKey);
    if (raw == null || raw.isEmpty) return const [];
    try {
      final decoded = jsonDecode(raw) as List<dynamic>;
      return decoded
          .map((e) => NetworkProfile.fromMap(e as Map<dynamic, dynamic>))
          .toList(growable: false);
    } on FormatException {
      // 本地数据损坏时按空列表处理，避免整个页面起不来
      return const [];
    }
  }

  /// 新增或覆盖同 id 的配置。
  Future<void> saveProfile(NetworkProfile profile) {
    final next = loadProfiles().where((p) => p.id != profile.id).toList()
      ..add(profile);
    return _persist(next);
  }

  Future<void> deleteProfile(String id) =>
      _persist(loadProfiles().where((p) => p.id != id).toList());

  Future<void> _persist(List<NetworkProfile> profiles) => _prefs.setString(
        _profilesKey,
        jsonEncode(profiles.map((p) => p.toMap()).toList()),
      );
}
