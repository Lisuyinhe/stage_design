import 'dart:async';
import 'dart:io';

/// 检测 AI 服务是否可连接；收到任意 HTTP 响应即视为网络可达。
Future<bool> checkAiConnection(
  Uri baseUri, {
  HttpClient? httpClient,
  Duration timeout = const Duration(seconds: 5),
}) async {
  final client = httpClient ?? HttpClient();
  client.connectionTimeout = timeout;
  try {
    final request = await client.headUrl(baseUri).timeout(timeout);
    final response = await request.close().timeout(timeout);
    await response.drain<void>();
    return true;
  } on IOException {
    return false;
  } on TimeoutException {
    return false;
  } finally {
    if (httpClient == null) {
      client.close(force: true);
    }
  }
}
