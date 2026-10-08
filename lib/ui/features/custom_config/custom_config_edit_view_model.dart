import 'package:flutter/foundation.dart';

import '../../../data/models/network_profile.dart';
import '../../../data/repositories/profile_repository.dart';

/// 自定义配置编辑页状态：保存与删除。
class CustomConfigEditViewModel extends ChangeNotifier {
  CustomConfigEditViewModel({required ProfileRepository profiles})
      : _profiles = profiles;

  final ProfileRepository _profiles;

  bool _saving = false;
  bool get saving => _saving;

  Future<void> save(NetworkProfile profile) async {
    _saving = true;
    notifyListeners();
    try {
      await _profiles.saveProfile(profile);
    } finally {
      _saving = false;
      notifyListeners();
    }
  }

  Future<void> delete(String id) => _profiles.deleteProfile(id);
}
