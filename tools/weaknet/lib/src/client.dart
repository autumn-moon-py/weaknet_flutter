import 'dart:convert';
import 'dart:io';

/// 控制面的 HTTP 客户端。
class WeakNetClient {
  WeakNetClient(this.baseUri);

  final Uri baseUri;

  Future<Map<String, dynamic>> get(String path) => _send('GET', path);

  Future<Map<String, dynamic>> post(
    String path, [
    Map<String, dynamic>? body,
  ]) =>
      _send('POST', path, body);

  Future<Map<String, dynamic>> _send(
    String method,
    String path, [
    Map<String, dynamic>? body,
  ]) async {
    final http = HttpClient()..connectionTimeout = const Duration(seconds: 5);
    try {
      final request = await http.openUrl(method, baseUri.resolve(path));
      if (body != null) {
        request.headers.contentType = ContentType.json;
        request.write(jsonEncode(body));
      }
      final response = await request.close();
      final text = await utf8.decoder.bind(response).join();
      if (response.statusCode >= 400) {
        throw WeakNetApiException(response.statusCode, _errorMessage(text));
      }
      if (text.trim().isEmpty) return <String, dynamic>{};
      final decoded = jsonDecode(text);
      if (decoded is! Map<String, dynamic>) {
        throw WeakNetApiException(response.statusCode, '响应不是 JSON 对象: $text');
      }
      return decoded;
    } finally {
      http.close(force: true);
    }
  }

  static String _errorMessage(String text) {
    try {
      final decoded = jsonDecode(text);
      if (decoded is Map && decoded['error'] != null) return '${decoded['error']}';
    } on FormatException {
      // 非 JSON 错误体，直接透传
    }
    return text.trim();
  }
}

/// 控制面返回的错误（带 HTTP 状态码）。
class WeakNetApiException implements Exception {
  WeakNetApiException(this.statusCode, this.message);

  final int statusCode;
  final String message;

  @override
  String toString() => message;
}
