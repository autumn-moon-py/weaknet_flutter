import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../data/models/enums.dart';
import '../data/models/network_profile.dart';
import '../data/models/preset_catalog.dart';
import '../data/models/traffic_stats.dart';
import '../data/repositories/profile_repository.dart';
import '../data/repositories/vpn_repository.dart';

/// 调试用本地控制面：把 App 的能力暴露成一组 HTTP 接口，供 CLI / MCP 调用。
///
/// 只监听 127.0.0.1，宿主机通过 `adb forward tcp:8787 tcp:8787` 访问，
/// 因此不需要鉴权，也不会暴露到局域网。仅在 debug 构建下启动（见 main.dart）。
///
/// 注意：它跑在 Flutter 引擎里，App 进程被杀则接口不可用。
class ControlServer {
  ControlServer._(this._vpn, this._profiles, this._server);

  static const int defaultPort = 8787;

  final VpnRepository _vpn;
  final ProfileRepository _profiles;
  final HttpServer _server;
  late final StreamSubscription<HttpRequest> _sub;
  late final StreamSubscription<TrafficStats> _statsSub;

  /// 最近一次统计快照。
  TrafficStats _last = TrafficStats.empty;

  /// 绑定失败（端口被占用等）返回 null，不阻塞 App 启动。
  static Future<ControlServer?> start({
    required VpnRepository vpn,
    required ProfileRepository profiles,
    int port = defaultPort,
  }) async {
    try {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, port);
      final control = ControlServer._(vpn, profiles, server);
      // 订阅一次并缓存最新统计：原生只在状态变化时推送，停止后不再发，
      // 每次请求都去等一帧会卡到超时。
      control._statsSub = vpn.statsStream.listen(
        (stats) => control._last = stats,
        onError: (_) {},
      );
      control._sub = server.listen(control._handle, onError: (_) {});
      return control;
    } on SocketException {
      return null;
    }
  }

  Future<void> stop() async {
    await _statsSub.cancel();
    await _sub.cancel();
    await _server.close(force: true);
  }

  Future<void> _handle(HttpRequest request) async {
    try {
      final body = await _readJson(request);
      final payload = await _route(request.method, request.uri.path, body);
      await _reply(request, HttpStatus.ok, payload);
    } on ApiError catch (e) {
      await _reply(request, e.status, {'error': e.message});
    } catch (e) {
      await _reply(request, HttpStatus.internalServerError, {'error': '$e'});
    }
  }

  Future<Object?> _route(
    String method,
    String path,
    Map<String, dynamic> body,
  ) async {
    switch ('$method $path') {
      case 'GET /health':
        return {'ok': true, 'app': 'weaknet', 'port': defaultPort};
      case 'GET /status':
        return _status();
      case 'GET /presets':
        return _presets();
      case 'GET /ladder':
        return _ladder();
      case 'POST /start':
        return _start(body);
      case 'POST /stop':
        await _vpn.stop();
        // 回真实的运行状态，而不是无条件报 false
        return {'running': await _vpn.isRunning()};
      case 'POST /pause':
        final paused = body['paused'] as bool? ?? true;
        await _vpn.setPaused(paused);
        return {'paused': paused};
      case 'POST /ladder/next':
        return _ladderNext(body);
      case 'POST /ladder/select':
        return _ladderSelect(body);
      case 'POST /model':
        return _setModel(body);
      case 'GET /stats':
        return _snapshot().toMap();
      case 'GET /apps':
        return _apps();
      case 'POST /apps':
        return _setApps(body);
    }
    throw ApiError(HttpStatus.notFound, '未知接口: $method $path');
  }

  // ---- 各接口实现 ----

  Future<Map<String, dynamic>> _status() async {
    final stats = _snapshot();
    final profile = await _findById(stats.activeProfileId);
    final selected = await _vpn.getSelectedApps();
    return {
      'running': stats.isRunning,
      'paused': stats.isPaused,
      'activeProfileId': stats.activeProfileId,
      'activeProfileName': profile?.name,
      'activeProfileCode': profile?.code,
      'delayModel': stats.delayModel.wire,
      'lossModel': stats.lossModel.wire,
      'appFilterMode': selected.isEmpty ? 'all' : 'only',
      'selectedAppCount': selected.length,
      'uploadSpeedBps': stats.uploadSpeedBps,
      'downloadSpeedBps': stats.downloadSpeedBps,
      'activeTcpSessions': stats.activeTcpSessions,
      'activeUdpSessions': stats.activeUdpSessions,
      'totalBytesSent': stats.totalBytesSent,
      'totalBytesReceived': stats.totalBytesReceived,
    };
  }

  Map<String, dynamic> _presets() {
    // 定义来自 Dart 真源，响应结构保持不变
    return {
      'general': [for (final p in PresetCatalog.general) _presetJson(p)],
      'monitor': [for (final p in PresetCatalog.monitor) _presetJson(p)],
    };
  }

  Future<Map<String, dynamic>> _ladder() async {
    final rungs = _ladderRungs();
    final stats = _snapshot();
    final index = rungs.indexWhere((p) => p.id == stats.activeProfileId);
    return {
      'current': index >= 0 ? rungs[index].code : null,
      'index': index,
      'total': rungs.length,
      'rungs': [
        for (final p in rungs)
          {
            'code': p.code,
            'id': p.id,
            'name': p.name,
            'axis': p.axis,
            'description': p.description,
            'condition': p.condition.toMap(),
          },
      ],
    };
  }

  Future<Map<String, dynamic>> _ladderNext(Map<String, dynamic> body) async {
    final current = body['currentId'] as String? ?? _snapshot().activeProfileId;
    // 下一档由 Dart 真源计算后启动
    final next = PresetCatalog.nextLadder(current);
    _requireGranted(await _vpn.startPreset(next.id));
    return {'profileId': next.id, 'code': next.code, 'name': next.name};
  }

  /// 切到指定档位并使其生效：运行中会原地重启隧道，未运行则启动。
  Future<Map<String, dynamic>> _ladderSelect(Map<String, dynamic> body) async {
    final code = (body['code'] as String?)?.toUpperCase();
    if (code == null || code.isEmpty) {
      throw ApiError(HttpStatus.badRequest, '缺少参数 code，例如 {"code":"A3"}');
    }
    return _start({'code': code});
  }

  Future<Map<String, dynamic>> _start(Map<String, dynamic> body) async {
    const presets = PresetCatalog.all;
    final id = body['profileId'] as String?;
    final code = (body['code'] as String?)?.toUpperCase();
    final name = body['name'] as String?;

    NetworkProfile? target;
    if (id != null) {
      target = _firstWhereOrNull(presets, (p) => p.id == id);
    }
    if (target == null && code != null) {
      target = _firstWhereOrNull(presets, (p) => p.code.toUpperCase() == code);
    }
    if (target == null && name != null) {
      target = _firstWhereOrNull(presets, (p) => p.name == name);
    }
    if (target != null) {
      _requireGranted(await _vpn.startPreset(target.id));
      return {
        'started': true,
        'profileId': target.id,
        'name': target.name,
        'code': target.code,
      };
    }

    // 退到自定义配置
    if (name != null) {
      final custom =
          _firstWhereOrNull(_profiles.loadProfiles(), (p) => p.name == name);
      if (custom != null) {
        _requireGranted(
          await _vpn.startCustom(custom.name, custom.condition),
        );
        return {'started': true, 'profileId': custom.id, 'name': custom.name};
      }
    }
    throw ApiError(
      HttpStatus.notFound,
      '找不到配置：profileId=$id code=$code name=$name',
    );
  }

  Future<Map<String, dynamic>> _setModel(Map<String, dynamic> body) async {
    final delay = body['delayModel'] as String?;
    final loss = body['lossModel'] as String?;
    if (delay != null) {
      await _vpn.setDelayModel(DelayModel.fromWire(delay.toUpperCase()));
    }
    if (loss != null) {
      await _vpn.setLossModel(LossModel.fromWire(loss.toUpperCase()));
    }
    final stats = _snapshot();
    return {
      'delayModel': stats.delayModel.wire,
      'lossModel': stats.lossModel.wire,
    };
  }

  Future<Map<String, dynamic>> _apps() async {
    final installed = await _vpn.getInstalledApps();
    final selected = await _vpn.getSelectedApps();
    return {
      'mode': selected.isEmpty ? 'all' : 'only',
      'selected': selected.toList(),
      'installed': [
        for (final a in installed)
          {
            'packageName': a.packageName,
            'appName': a.appName,
            'isSystemApp': a.isSystemApp,
          },
      ],
    };
  }

  /// mode=all 表示不限制（等价于空集合）；mode=only 需带 packages。
  Future<Map<String, dynamic>> _setApps(Map<String, dynamic> body) async {
    final mode = body['mode'] as String? ?? 'only';
    if (mode == 'all') {
      await _vpn.setSelectedApps(const {});
      return {'mode': 'all', 'selected': <String>[]};
    }
    final packages = (body['packages'] as List<dynamic>? ?? const [])
        .map((e) => '$e')
        .toSet();
    if (packages.isEmpty) {
      throw ApiError(
        HttpStatus.badRequest,
        'mode=only 时 packages 不能为空；全部应用请用 {"mode":"all"}',
      );
    }
    await _vpn.setSelectedApps(packages);
    return {'mode': 'only', 'selected': packages.toList()};
  }

  // ---- 辅助 ----

  /// 最近一次统计快照（缓存值，不阻塞）。
  TrafficStats _snapshot() => _last;

  List<NetworkProfile> _ladderRungs() => PresetCatalog.monitor;

  Future<NetworkProfile?> _findById(String? id) async {
    if (id == null) return null;
    return PresetCatalog.byId(id);
  }

  static void _requireGranted(bool granted) {
    if (granted) return;
    throw ApiError(
      HttpStatus.conflict,
      '需要先授予 VPN 权限：请在设备上打开 App 手动点一次「开始」并允许',
    );
  }

  static NetworkProfile? _firstWhereOrNull(
    List<NetworkProfile> items,
    bool Function(NetworkProfile) test,
  ) {
    for (final item in items) {
      if (test(item)) return item;
    }
    return null;
  }

  static Map<String, dynamic> _presetJson(NetworkProfile p) => {
        'id': p.id,
        'name': p.name,
        'description': p.description,
        'axis': p.axis,
        'code': p.code,
        'delayModel': p.delayModel?.wire,
        'lossModel': p.lossModel?.wire,
        'condition': p.condition.toMap(),
      };

  static Future<Map<String, dynamic>> _readJson(HttpRequest request) async {
    final raw = await utf8.decoder.bind(request).join();
    if (raw.trim().isEmpty) return <String, dynamic>{};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) return decoded;
      throw ApiError(HttpStatus.badRequest, '请求体必须是 JSON 对象');
    } on FormatException {
      throw ApiError(HttpStatus.badRequest, '请求体不是合法 JSON');
    }
  }

  static Future<void> _reply(
    HttpRequest request,
    int status,
    Object? payload,
  ) async {
    request.response
      ..statusCode = status
      ..headers.contentType = ContentType.json
      ..write(jsonEncode(payload));
    await request.response.close();
  }
}

/// 带 HTTP 状态码的接口错误。
class ApiError implements Exception {
  ApiError(this.status, this.message);

  final int status;
  final String message;

  @override
  String toString() => message;
}

/// 让领域模型可直接序列化给控制面。
extension TrafficStatsJson on TrafficStats {
  Map<String, dynamic> toMap() => {
        'running': isRunning,
        'paused': isPaused,
        'activeProfileId': activeProfileId,
        'uploadSpeedBps': uploadSpeedBps,
        'downloadSpeedBps': downloadSpeedBps,
        'activeTcpSessions': activeTcpSessions,
        'activeUdpSessions': activeUdpSessions,
        'totalBytesSent': totalBytesSent,
        'totalBytesReceived': totalBytesReceived,
        'totalPacketsSent': totalPacketsSent,
        'totalPacketsReceived': totalPacketsReceived,
        'delayModel': delayModel.wire,
        'lossModel': lossModel.wire,
      };
}
