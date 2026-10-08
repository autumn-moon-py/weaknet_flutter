import 'dart:convert';
import 'dart:io';

import 'package:args/command_runner.dart';
import 'package:weaknet_cli/src/adb.dart';
import 'package:weaknet_cli/src/format.dart';
import 'package:weaknet_cli/src/session.dart';

Future<void> main(List<String> args) async {
  final runner = _buildRunner();
  try {
    final output = await runner.run(args);
    if (output != null && output.isNotEmpty) stdout.writeln(output);
  } on UsageException catch (e) {
    stderr.writeln(e.message);
    stderr.writeln();
    stderr.writeln(runner.usage);
    exit(64);
  } on Object catch (e) {
    stderr.writeln('错误: $e');
    exit(1);
  }
}

CommandRunner<String?> _buildRunner() {
  final runner = CommandRunner<String?>(
    'weaknet',
    'WeakNet 弱网模拟器命令行：驱动设备上的 App 完成启停、阶梯步进与压测采样。',
  );
  runner.argParser
    ..addOption('device',
        abbr: 'd', help: '目标设备序列号（默认取唯一在线设备）')
    ..addOption('host', help: '直连地址，跳过 adb（如 iOS 模拟器的 127.0.0.1）')
    ..addOption('port',
        abbr: 'p',
        help: '控制面端口',
        defaultsTo: '${WeakNetSession.defaultPort}')
    ..addFlag('json', help: '输出原始 JSON', negatable: false);
  runner
    ..addCommand(_DoctorCommand())
    ..addCommand(_StatusCommand())
    ..addCommand(_PresetsCommand())
    ..addCommand(_LadderCommand())
    ..addCommand(_StartCommand())
    ..addCommand(_StopCommand())
    ..addCommand(_PauseCommand())
    ..addCommand(_NextCommand())
    ..addCommand(_GotoCommand())
    ..addCommand(_ModelCommand())
    ..addCommand(_AppsCommand())
    ..addCommand(_AppsSetCommand())
    ..addCommand(_StatsCommand())
    ..addCommand(_SweepCommand());
  return runner;
}

/// 子命令公共部分：全局参数读取与输出格式。
abstract class _BaseCommand extends Command<String?> {
  bool get asJson => globalResults?['json'] == true;

  WeakNetSession session() => WeakNetSession(
        device: globalResults?['device'] as String?,
        host: globalResults?['host'] as String?,
        port: int.tryParse('${globalResults?['port']}') ??
            WeakNetSession.defaultPort,
      );

  String jsonText(Object? value) =>
      const JsonEncoder.withIndent('  ').convert(value);

  String? maybeJson(Object? value, String Function() asTable) =>
      asJson ? jsonText(value) : asTable();
}

class _DoctorCommand extends _BaseCommand {
  @override
  final name = 'doctor';
  @override
  final description = '自检：adb、设备、控制面连通性';

  @override
  Future<String?> run() async {
    final lines = <String>[];
    var failed = false;

    try {
      final adb = await Adb.resolve(serial: globalResults?['device'] as String?);
      final devices = await adb.devices();
      lines.add('[OK] adb: ${adb.binary}');
      if (devices.isEmpty) {
        lines.add('[!!] 没有在线设备（adb devices 为空）');
        failed = true;
      } else {
        lines.add('[OK] 在线设备: ${devices.join(', ')}');
      }
    } on Object catch (e) {
      lines.add('[!!] $e');
      failed = true;
    }

    if (!failed) {
      try {
        final status = await session().status();
        final running = status['running'] == true;
        lines.add('[OK] 控制面连通（端口 ${globalResults?['port']}）');
        lines.add('[OK] 运行状态: ${running ? '运行中' : '未运行'}');
      } on Object catch (e) {
        lines.add('[!!] $e');
        failed = true;
      }
    }

    lines.add(failed ? '\n自检未通过。' : '\n自检通过，可以正常调用。');
    return lines.join('\n');
  }
}

class _StatusCommand extends _BaseCommand {
  @override
  final name = 'status';
  @override
  final description = '查看运行状态、当前配置、模型与速率';

  @override
  Future<String?> run() async {
    final s = await session().status();
    return maybeJson(s, () {
      final running = s['running'] == true;
      final code = '${s['activeProfileCode'] ?? ''}';
      final name = '${s['activeProfileName'] ?? ''}';
      return table(['项', '值'], [
        ['运行状态', running ? (s['paused'] == true ? '已暂停' : '运行中') : '未运行'],
        ['当前配置', '$code $name'.trim().isEmpty ? '-' : '$code $name'.trim()],
        ['延迟模型', '${s['delayModel']}'],
        ['丢包模型', '${s['lossModel']}'],
        [
          '应用过滤',
          s['appFilterMode'] == 'all' ? '全部应用' : '已选 ${s['selectedAppCount']} 个'
        ],
        ['下行速率', humanRate(_int(s['downloadSpeedBps']))],
        ['上行速率', humanRate(_int(s['uploadSpeedBps']))],
        [
          'TCP/UDP 会话',
          '${s['activeTcpSessions']}/${s['activeUdpSessions']}'
        ],
        [
          '累计流量',
          '↑${humanBytes(_int(s['totalBytesSent']))} ↓${humanBytes(_int(s['totalBytesReceived']))}'
        ],
      ]);
    });
  }
}

class _PresetsCommand extends _BaseCommand {
  _PresetsCommand() {
    argParser.addOption('group', abbr: 'g', help: 'general / monitor');
  }

  @override
  final name = 'presets';
  @override
  final description = '列出全部预设（通用场景 + 视频监控阶梯）';

  @override
  Future<String?> run() async {
    final result = await session().presets(group: argResults?['group'] as String?);
    return maybeJson(result, () {
      final rows = <List<String>>[];
      for (final entry in result.entries) {
        for (final p in (entry.value as List<dynamic>).cast<Map<String, dynamic>>()) {
          rows.add([
            entry.key == 'monitor' ? '专项' : '通用',
            '${p['code'] ?? ''}',
            '${p['name']}',
            '${p['axis'] ?? ''}',
            '${p['description'] ?? ''}',
          ]);
        }
      }
      return table(['分组', '编号', '名称', '轴', '说明'], rows);
    });
  }
}

class _LadderCommand extends _BaseCommand {
  @override
  final name = 'ladder';
  @override
  final description = '查看视频监控阶梯的当前位置与全部档位';

  @override
  Future<String?> run() async {
    final info = await session().ladder();
    return maybeJson(info, () {
      final rows = <List<String>>[];
      for (final rung in (info['rungs'] as List<dynamic>).cast<Map<String, dynamic>>()) {
        rows.add([
          '${rung['code']}' == '${info['current']}' ? '●' : '',
          '${rung['code']}',
          '${rung['name']}',
          '${rung['description']}',
        ]);
      }
      final header =
          '当前: ${info['current'] ?? '不在阶梯中'}    共 ${info['total']} 档';
      return '$header\n\n${table(['', '编号', '名称', '预期现象'], rows)}';
    });
  }
}

class _StartCommand extends _BaseCommand {
  _StartCommand() {
    argParser
      ..addOption('code', help: '阶梯编号，如 A3')
      ..addOption('id', help: '预设 id')
      ..addOption('name', help: '预设名或自定义配置名（如 3G、地铁）');
  }

  @override
  final name = 'start';
  @override
  final description = '启动弱网（运行中会原地重启生效）';

  @override
  Future<String?> run() async {
    final result = await session().start(
      code: argResults?['code'] as String?,
      id: argResults?['id'] as String?,
      name: argResults?['name'] as String?,
    );
    return maybeJson(
      result,
      () => '已启动: ${result['code'] ?? ''} ${result['name'] ?? ''}'.trim(),
    );
  }
}

class _StopCommand extends _BaseCommand {
  @override
  final name = 'stop';
  @override
  final description = '停止弱网';

  @override
  Future<String?> run() async {
    final result = await session().stop();
    return maybeJson(result, () => '已停止');
  }
}

class _PauseCommand extends _BaseCommand {
  _PauseCommand() {
    argParser.addFlag('resume',
        help: '改为继续（默认是暂停）', negatable: false);
  }

  @override
  final name = 'pause';
  @override
  final description = '暂停 / 继续全部流量';

  @override
  Future<String?> run() async {
    final paused = argResults?['resume'] != true;
    final result = await session().pause(paused);
    return maybeJson(result, () => paused ? '已暂停' : '已继续');
  }
}

class _NextCommand extends _BaseCommand {
  @override
  final name = 'next';
  @override
  final description = '切到阶梯下一档';

  @override
  Future<String?> run() async {
    final result = await session().next();
    return maybeJson(
      result,
      () => '已切到 ${result['code']} ${result['name'] ?? ''}'.trim(),
    );
  }
}

class _GotoCommand extends _BaseCommand {
  @override
  final name = 'goto';
  @override
  final description = '切到指定档位并生效，如 weaknet goto A3';

  @override
  Future<String?> run() async {
    final rest = argResults?.rest ?? const <String>[];
    if (rest.isEmpty) {
      throw UsageException('缺少档位编号，例如: weaknet goto A3', usage);
    }
    final result = await session().goto(rest.first);
    return maybeJson(
      result,
      () => '已切到 ${result['code']} ${result['name'] ?? ''}'.trim(),
    );
  }
}

class _ModelCommand extends _BaseCommand {
  _ModelCommand() {
    argParser
      ..addOption('delay', help: '延迟模型: uniform / gaussian / longTail')
      ..addOption('loss', help: '丢包模型: random / burst');
  }

  @override
  final name = 'model';
  @override
  final description = '设置延迟 / 丢包模型（下次建立连接生效）';

  @override
  Future<String?> run() async {
    final result = await session().setModel(
      delay: argResults?['delay'] as String?,
      loss: argResults?['loss'] as String?,
    );
    return maybeJson(
      result,
      () => '延迟模型=${result['delayModel']}  丢包模型=${result['lossModel']}',
    );
  }
}

class _AppsCommand extends _BaseCommand {
  _AppsCommand() {
    argParser.addOption('query', abbr: 'q', help: '按应用名或包名过滤');
  }

  @override
  final name = 'apps';
  @override
  final description = '列出应用与当前过滤设置';

  @override
  Future<String?> run() async {
    final result = await session().apps(query: argResults?['query'] as String?);
    return maybeJson(result, () {
      final installed =
          (result['installed'] as List<dynamic>).cast<Map<String, dynamic>>();
      final selected = (result['selected'] as List<dynamic>).cast<String>().toSet();
      final rows = [
        for (final a in installed)
          [
            selected.contains(a['packageName']) ? '●' : '',
            '${a['appName']}',
            '${a['packageName']}',
          ],
      ];
      final head = '模式: ${result['mode'] == 'all' ? '全部应用' : '仅选中应用'}'
          '    共 ${installed.length} 个';
      return '$head\n\n${table(['', '应用', '包名'], rows)}';
    });
  }
}

class _AppsSetCommand extends _BaseCommand {
  _AppsSetCommand() {
    argParser
      ..addFlag('all', help: '不限制（全部应用）', negatable: false)
      ..addOption('packages', help: '包名，逗号分隔');
  }

  @override
  final name = 'apps-set';
  @override
  final description = '设置应用过滤：--all 或 --packages a.b,c.d';

  @override
  Future<String?> run() async {
    final all = argResults?['all'] == true;
    final raw = argResults?['packages'] as String?;
    // 两者互斥：同时给出或都不给都视为用法错误
    if (all == (raw != null)) {
      throw UsageException('请二选一：--all 或 --packages', usage);
    }
    final result = all
        ? await session().setApps(mode: 'all')
        : await session().setApps(
              mode: 'only',
              packages: raw!
                  .split(',')
                  .map((s) => s.trim())
                  .where((s) => s.isNotEmpty)
                  .toList(),
            );
    return maybeJson(
      result,
      () => result['mode'] == 'all'
          ? '已设为全部应用'
          : '已限制 ${(result['selected'] as List<dynamic>).length} 个应用',
    );
  }
}

class _StatsCommand extends _BaseCommand {
  _StatsCommand() {
    argParser
      ..addOption('for', help: '采样时长（秒）', defaultsTo: '10')
      ..addOption('interval', help: '采样间隔（毫秒）', defaultsTo: '1000');
  }

  @override
  final name = 'stats';
  @override
  final description = '采样一段时间并汇总速率与会话数';

  @override
  Future<String?> run() async {
    final seconds = double.tryParse('${argResults?['for']}');
    if (seconds == null || seconds <= 0) {
      throw UsageException('--for 必须是正数秒', usage);
    }
    final interval = int.tryParse('${argResults?['interval']}') ?? 1000;
    final result = await session().sample(seconds: seconds, intervalMs: interval);
    return maybeJson(result, () => _summaryTable([result]));
  }
}

class _SweepCommand extends _BaseCommand {
  _SweepCommand() {
    argParser
      ..addOption('axis', abbr: 'a', help: '轴编号 A~G', defaultsTo: 'A')
      ..addOption('dwell', help: '每档停留秒数', defaultsTo: '20')
      ..addOption('settle', help: '切换后稳定秒数', defaultsTo: '3')
      ..addOption('interval', help: '采样间隔（毫秒）', defaultsTo: '1000')
      ..addOption('out', help: '把完整结果写入 JSON 文件');
  }

  @override
  final name = 'sweep';
  @override
  final description = '走完一条阶梯轴并汇总每档表现，如 sweep --axis A --dwell 20';

  @override
  Future<String?> run() async {
    final dwell = double.tryParse('${argResults?['dwell']}');
    if (dwell == null || dwell <= 0) {
      throw UsageException('--dwell 必须是正数秒', usage);
    }
    final settle = double.tryParse('${argResults?['settle']}') ?? 3;
    final result = await session().sweep(
          axis: argResults?['axis'] as String? ?? 'A',
          dwellSeconds: dwell,
          intervalMs: int.tryParse('${argResults?['interval']}') ?? 1000,
          settleSeconds: settle,
        );

    final out = argResults?['out'] as String?;
    if (out != null) {
      File(out).writeAsStringSync(const JsonEncoder.withIndent('  ').convert(result));
    }

    if (asJson) return jsonText(result);
    final rungs = (result['rungs'] as List<dynamic>).cast<Map<String, dynamic>>();
    final body = _summaryTable(rungs, showCode: true);
    return '轴 ${result['axis']}    每档 ${result['dwellSeconds']}s'
        '    稳定 ${result['settleSeconds']}s\n\n$body'
        '${out == null ? '' : '\n\n完整结果已写入 $out'}';
  }
}

String _summaryTable(List<Map<String, dynamic>> rows, {bool showCode = false}) {
  final headers = [
    if (showCode) '编号',
    if (showCode) '名称',
    '样本',
    '均下行',
    '均上行',
    '峰下行',
    '峰上行',
    '收字节',
    '发字节',
  ];
  return table(headers, [
    for (final r in rows)
      [
        if (showCode) '${r['code']}',
        if (showCode) '${r['name']}',
        '${r['samples']}',
        humanRate(_int(r['avgDownloadBps'])),
        humanRate(_int(r['avgUploadBps'])),
        humanRate(_int(r['maxDownloadBps'])),
        humanRate(_int(r['maxUploadBps'])),
        humanBytes(_int(r['bytesReceivedDelta'])),
        humanBytes(_int(r['bytesSentDelta'])),
      ],
  ]);
}

int _int(Object? value) => value is num ? value.toInt() : int.tryParse('$value') ?? 0;
