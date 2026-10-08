import 'dart:io';

/// adb 交互：设备发现与端口转发。
class Adb {
  Adb(this.binary, {this.serial});

  final String binary;

  /// 目标设备序列号；为空表示「唯一在线设备」。
  final String? serial;

  /// 优先用 PATH 上的 adb，找不到再退回 Android SDK 默认位置。
  static Future<Adb> resolve({String? serial}) async {
    if (await _which('adb') != null) return Adb('adb', serial: serial);
    final home = Platform.environment['HOME'] ?? '';
    final sdk = Platform.environment['ANDROID_HOME'] ??
        Platform.environment['ANDROID_SDK_ROOT'] ??
        '$home/Library/Android/sdk';
    final candidate = '$sdk/platform-tools/adb';
    if (File(candidate).existsSync()) return Adb(candidate, serial: serial);
    throw StateError(
      '找不到 adb。请安装 Android platform-tools，或设置 ANDROID_HOME 环境变量。',
    );
  }

  /// 返回在线设备序列号。
  Future<List<String>> devices() async {
    final output = await run(const ['devices']);
    return output
        .split('\n')
        .skip(1)
        .map((line) => line.trim())
        .where((line) => line.endsWith('\tdevice') || line.endsWith(' device'))
        .map((line) => line.split(RegExp(r'\s+')).first)
        .where((s) => s.isNotEmpty)
        .toList(growable: false);
  }

  /// 确保能唯一定位到一台设备，返回其序列号。
  Future<String> requireDevice() async {
    if (serial != null) return serial!;
    final online = await devices();
    if (online.isEmpty) {
      throw StateError('没有在线设备（adb devices 为空），请先连接设备并打开 USB 调试。');
    }
    if (online.length > 1) {
      throw StateError('检测到多台设备，请用 --device 指定：${online.join(', ')}');
    }
    return online.first;
  }

  /// 建立 tcp 端口转发（幂等）。
  Future<void> forward(int port) async {
    await requireDevice();
    await run(['forward', 'tcp:$port', 'tcp:$port']);
  }

  /// 移除端口转发。
  Future<void> removeForward(int port) async {
    await requireDevice();
    try {
      await run(['forward', '--remove', 'tcp:$port']);
    } on ProcessException {
      // 本来就没有转发，忽略
    }
  }

  Future<String> run(List<String> args) async {
    final result = await Process.run(binary, [
      if (serial != null) ...['-s', serial!],
      ...args,
    ]);
    if (result.exitCode != 0) {
      final stderr = '${result.stderr}'.trim();
      throw StateError(
        'adb ${args.join(' ')} 失败（exit ${result.exitCode}）'
        '${stderr.isEmpty ? '' : ': $stderr'}',
      );
    }
    return '${result.stdout}';
  }

  static Future<String?> _which(String name) async {
    try {
      final result = await Process.run('which', [name]);
      final path = '${result.stdout}'.trim();
      if (result.exitCode == 0 && path.isNotEmpty) return path;
    } on ProcessException {
      // 没有 which，按未找到处理
    }
    return null;
  }
}
