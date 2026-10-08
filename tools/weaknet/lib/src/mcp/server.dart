import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../session.dart';
import 'tools.dart';

/// 最小可用的 MCP stdio 服务：按行读 JSON-RPC 2.0，按行写响应。
///
/// 约定：stdout 只用于协议通信，一切日志走 stderr。
class McpServer {
  McpServer({
    required this.session,
    this.serverName = 'weaknet',
    this.serverVersion = '1.0.0',
  }) : _tools = buildTools();

  /// 支持的协议版本；客户端请求命中则回显，否则回最新版。
  static const _supported = ['2024-11-05', '2025-03-26', '2025-06-18'];
  static const _latest = '2025-06-18';

  final WeakNetSession session;
  final String serverName;
  final String serverVersion;
  final List<McpTool> _tools;

  Future<void> serve() async {
    _log('$serverName $serverVersion 已启动，等待 AI 调用');
    final lines = stdin
        .transform(utf8.decoder)
        .transform(const LineSplitter());
    await for (final line in lines) {
      if (line.trim().isEmpty) continue;
      await _dispatch(line);
    }
    _log('stdin 关闭，退出');
  }

  Future<void> _dispatch(String line) async {
    Object? id;
    try {
      final decoded = jsonDecode(line);
      if (decoded is! Map<String, dynamic>) {
        _writeError(null, -32600, '请求必须是 JSON 对象');
        return;
      }
      id = decoded['id'];
      final method = decoded['method'];
      if (method is! String) {
        // 响应类消息，无需处理
        return;
      }
      final params = (decoded['params'] as Map<String, dynamic>?) ??
          const <String, dynamic>{};

      // 通知没有 id，不回复
      if (id == null) {
        _log('收到通知: $method');
        return;
      }

      final result = await _handle(method, params);
      _write({'jsonrpc': '2.0', 'id': id, 'result': result});
    } on McpError catch (e) {
      _writeError(id, e.code, e.message);
    } on Object catch (e) {
      _writeError(id, -32603, '内部错误: $e');
    }
  }

  Future<Object?> _handle(
    String method,
    Map<String, dynamic> params,
  ) async {
    switch (method) {
      case 'initialize':
        final requested = params['protocolVersion'] as String?;
        return {
          'protocolVersion':
              _supported.contains(requested) ? requested : _latest,
          'capabilities': {'tools': <String, dynamic>{}},
          'serverInfo': {'name': serverName, 'version': serverVersion},
        };
      case 'ping':
        return <String, dynamic>{};
      case 'tools/list':
        return {
          'tools': [for (final tool in _tools) tool.toJson()],
        };
      case 'tools/call':
        return _callTool(params);
      case 'resources/list':
        return {'resources': <dynamic>[]};
      case 'prompts/list':
        return {'prompts': <dynamic>[]};
    }
    throw McpError(-32601, '不支持的方法: $method');
  }

  Future<Map<String, dynamic>> _callTool(
    Map<String, dynamic> params,
  ) async {
    final name = params['name'] as String?;
    final args = (params['arguments'] as Map<String, dynamic>?) ??
        const <String, dynamic>{};

    McpTool? tool;
    for (final candidate in _tools) {
      if (candidate.name == name) tool = candidate;
    }
    if (tool == null) {
      return _text('未知工具: $name', isError: true);
    }

    try {
      _log('调用工具: $name ${jsonEncode(args)}');
      final result = await tool.handler(args, session);
      final text = result is String
          ? result
          : const JsonEncoder.withIndent('  ').convert(result);
      return _text(text);
    } on Object catch (e) {
      _log('工具失败: $name -> $e');
      return _text('执行失败: $e', isError: true);
    }
  }

  Map<String, dynamic> _text(String text, {bool isError = false}) => {
        'content': [
          {'type': 'text', 'text': text},
        ],
        if (isError) 'isError': true,
      };

  void _write(Map<String, dynamic> message) {
    stdout.writeln(jsonEncode(message));
  }

  void _writeError(Object? id, int code, String message) {
    _write({
      'jsonrpc': '2.0',
      'id': id,
      'error': {'code': code, 'message': message},
    });
  }

  void _log(String message) => stderr.writeln('[weaknet-mcp] $message');
}

/// JSON-RPC 层错误。
class McpError implements Exception {
  McpError(this.code, this.message);

  final int code;
  final String message;

  @override
  String toString() => message;
}
