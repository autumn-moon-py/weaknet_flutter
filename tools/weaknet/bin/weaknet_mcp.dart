import 'dart:io';

import 'package:args/args.dart';
import 'package:weaknet_cli/src/mcp/server.dart';
import 'package:weaknet_cli/src/session.dart';

/// MCP stdio 入口：由 AI 客户端（Claude Code / Cursor / Trae 等）作为子进程拉起。
///
/// 参数也可用环境变量提供：WEAKNET_DEVICE / WEAKNET_HOST / WEAKNET_PORT。
Future<void> main(List<String> args) async {
  final parser = ArgParser()
    ..addOption('device', abbr: 'd', help: '目标设备序列号')
    ..addOption('host', help: '直连地址，跳过 adb')
    ..addOption('port',
        abbr: 'p',
        help: '控制面端口',
        defaultsTo: '${WeakNetSession.defaultPort}')
    ..addFlag('help', abbr: 'h', negatable: false, help: '显示帮助');

  final parsed = parser.parse(args);
  if (parsed['help'] == true) {
    stderr.writeln('weaknet-mcp: WeakNet 的 MCP stdio 服务\n');
    stderr.writeln(parser.usage);
    return;
  }

  final env = Platform.environment;
  final session = WeakNetSession(
    device: parsed['device'] as String? ?? env['WEAKNET_DEVICE'],
    host: parsed['host'] as String? ?? env['WEAKNET_HOST'],
    port: int.tryParse(
          '${parsed['port'] ?? env['WEAKNET_PORT']}',
        ) ??
        WeakNetSession.defaultPort,
  );

  await McpServer(session: session).serve();
}
