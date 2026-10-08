import 'dart:io';

import 'adb.dart';
import 'client.dart';

/// 面向用例的操作层，CLI 与 MCP 共用。
///
/// 懒建立连接：首次调用时才解析设备并建立 adb 转发，
/// 这样即使设备当前不可用，CLI / MCP 也能正常启动并给出可读的报错。
class WeakNetSession {
  WeakNetSession({this.device, this.host, this.port = defaultPort});

  static const int defaultPort = 8787;

  /// 目标设备序列号；为空表示唯一在线设备。
  final String? device;

  /// 直连地址（iOS 模拟器等场景）；设置后不走 adb。
  final String? host;

  final int port;

  WeakNetClient? _client;
  Adb? _adb;

  /// 设备序列号（连接建立后可读）。
  String? get resolvedDevice => _adb?.serial;

  Future<Map<String, dynamic>> status() =>
      _call((c) => c.get('/status'));

  Future<Map<String, dynamic>> presets({String? group}) async {
    final all = await _call((c) => c.get('/presets'));
    if (group == null) return all;
    return {group: all[group] ?? const []};
  }

  Future<Map<String, dynamic>> ladder() => _call((c) => c.get('/ladder'));

  Future<Map<String, dynamic>> start({
    String? code,
    String? id,
    String? name,
  }) {
    if (code == null && id == null && name == null) {
      throw ArgumentError('start 需要 code / id / name 之一');
    }
    return _call(
      (c) => c.post('/start', {
        if (code != null) 'code': code,
        if (id != null) 'profileId': id,
        if (name != null) 'name': name,
      }),
    );
  }

  Future<Map<String, dynamic>> stop() => _call((c) => c.post('/stop'));

  Future<Map<String, dynamic>> pause(bool paused) =>
      _call((c) => c.post('/pause', {'paused': paused}));

  Future<Map<String, dynamic>> next({String? currentId}) => _call(
        (c) => c.post('/ladder/next', {
          if (currentId != null) 'currentId': currentId,
        }),
      );

  /// 切到指定档位并使其生效（运行中会原地重启隧道）。
  Future<Map<String, dynamic>> goto(String code) =>
      _call((c) => c.post('/ladder/select', {'code': code}));

  Future<Map<String, dynamic>> setModel({String? delay, String? loss}) {
    if (delay == null && loss == null) {
      throw ArgumentError('setModel 需要 delay / loss 至少一个');
    }
    return _call(
      (c) => c.post('/model', {
        if (delay != null) 'delayModel': delay,
        if (loss != null) 'lossModel': loss,
      }),
    );
  }

  Future<Map<String, dynamic>> stats() => _call((c) => c.get('/stats'));

  /// 已安装应用；[query] 按应用名或包名过滤。
  Future<Map<String, dynamic>> apps({String? query}) async {
    final result = await _call((c) => c.get('/apps'));
    if (query == null || query.isEmpty) return result;
    final needle = query.toLowerCase();
    final installed =
        (result['installed'] as List<dynamic>? ?? const <dynamic>[])
            .cast<Map<String, dynamic>>()
            .where((a) =>
                '${a['appName']}'.toLowerCase().contains(needle) ||
                '${a['packageName']}'.toLowerCase().contains(needle))
            .toList();
    return {...result, 'installed': installed};
  }

  Future<Map<String, dynamic>> setApps({String mode = 'only', List<String>? packages}) =>
      _call(
        (c) => c.post('/apps', {
          'mode': mode,
          if (packages != null) 'packages': packages,
        }),
      );

  /// 在 [seconds] 内按 [intervalMs] 轮询统计并汇总。
  Future<Map<String, dynamic>> sample({
    required double seconds,
    int intervalMs = 1000,
  }) async {
    final uploads = <int>[];
    final downloads = <int>[];
    final tcp = <int>[];
    final udp = <int>[];
    var lastSent = 0;
    var lastReceived = 0;
    int? firstSent;
    int? firstReceived;
    var running = false;
    var paused = false;

    final end = DateTime.now().add(_duration(seconds));
    while (true) {
      final s = await stats();
      running = s['running'] == true;
      paused = s['paused'] == true;
      uploads.add(_asInt(s['uploadSpeedBps']));
      downloads.add(_asInt(s['downloadSpeedBps']));
      tcp.add(_asInt(s['activeTcpSessions']));
      udp.add(_asInt(s['activeUdpSessions']));
      lastSent = _asInt(s['totalBytesSent']);
      lastReceived = _asInt(s['totalBytesReceived']);
      firstSent ??= lastSent;
      firstReceived ??= lastReceived;

      final remaining = end.difference(DateTime.now());
      if (remaining.inMilliseconds <= 0) break;
      final wait = remaining.inMilliseconds < intervalMs
          ? remaining.inMilliseconds
          : intervalMs;
      await Future<void>.delayed(Duration(milliseconds: wait));
    }

    return {
      'seconds': seconds,
      'samples': uploads.length,
      'running': running,
      'paused': paused,
      'avgUploadBps': _avg(uploads),
      'avgDownloadBps': _avg(downloads),
      'maxUploadBps': uploads.isEmpty ? 0 : uploads.reduce(_max),
      'maxDownloadBps': downloads.isEmpty ? 0 : downloads.reduce(_max),
      'avgTcpSessions': _avg(tcp),
      'avgUdpSessions': _avg(udp),
      'bytesSentDelta': lastSent - firstSent,
      'bytesReceivedDelta': lastReceived - firstReceived,
    };
  }

  /// 走完一条阶梯轴：逐档切换 → 稳定 → 采样，返回每档汇总。
  Future<Map<String, dynamic>> sweep({
    required String axis,
    required double dwellSeconds,
    int intervalMs = 1000,
    double settleSeconds = 3,
  }) async {
    final info = await ladder();
    final prefix = axis.toUpperCase();
    final rungs = (info['rungs'] as List<dynamic>? ?? const <dynamic>[])
        .cast<Map<String, dynamic>>()
        .where((r) => '${r['code']}'.toUpperCase().startsWith(prefix))
        .toList(growable: false);
    if (rungs.isEmpty) {
      throw StateError('阶梯里没有编号以「$axis」开头的档位');
    }

    final results = <Map<String, dynamic>>[];
    for (final rung in rungs) {
      final code = '${rung['code']}';
      await goto(code);
      if (settleSeconds > 0) {
        await Future<void>.delayed(_duration(settleSeconds));
      }
      final summary = await sample(
        seconds: dwellSeconds,
        intervalMs: intervalMs,
      );
      results.add({
        'code': code,
        'name': rung['name'],
        'description': rung['description'],
        'axis': rung['axis'],
        ...summary,
      });
    }

    return {
      'axis': prefix,
      'dwellSeconds': dwellSeconds,
      'settleSeconds': settleSeconds,
      'intervalMs': intervalMs,
      'rungs': results,
    };
  }

  /// 释放缓存（下次调用重连）。adb 转发刻意保留，避免多进程互相踩。
  void close() => _client = null;

  // ---- 内部 ----

  Future<Map<String, dynamic>> _call(
    Future<Map<String, dynamic>> Function(WeakNetClient) action,
  ) async {
    final client = await _ensure();
    try {
      return await action(client);
    } on SocketException {
      _client = null;
      return action(await _ensure());
    } on HttpException {
      _client = null;
      return action(await _ensure());
    }
  }

  Future<WeakNetClient> _ensure() async {
    final existing = _client;
    if (existing != null) return existing;
    return _open();
  }

  Future<WeakNetClient> _open() async {
    if (host != null) {
      final client = WeakNetClient(Uri.parse('http://$host:$port/'));
      await _probe(client, '控制面无响应，请确认 App 正在运行');
      _client = client;
      return client;
    }

    final adb = await Adb.resolve(serial: device);
    await adb.forward(port);
    _adb = adb;
    final client = WeakNetClient(Uri.parse('http://127.0.0.1:$port/'));
    await _probe(
      client,
      'adb 转发已建立，但控制面无响应。请确认：\n'
      '  1. 设备上的 WeakNet 是 debug 构建且正在运行（前台或后台均可）\n'
      '  2. 设备端口 $port 未被其它进程占用\n'
      '  3. 若刚重启过 App，稍等几秒再试',
    );
    _client = client;
    return client;
  }

  static Future<void> _probe(WeakNetClient client, String hint) async {
    try {
      await client.get('/health');
    } on Object catch (e) {
      throw StateError('$hint\n原始错误: $e');
    }
  }

  static Duration _duration(double seconds) =>
      Duration(milliseconds: (seconds * 1000).round());

  static int _asInt(Object? value) =>
      value is num ? value.toInt() : int.tryParse('$value') ?? 0;

  static int _avg(List<int> values) {
    if (values.isEmpty) return 0;
    return values.reduce((a, b) => a + b) ~/ values.length;
  }

  static int _max(int a, int b) => a > b ? a : b;
}
