import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'deepseek_config.dart';

class AiConnectionCheckResult {
  const AiConnectionCheckResult({required this.ok, required this.message});

  final bool ok;
  final String message;
}

/// 发送一次最小聊天请求，验证 Base URL、API Key 与模型名是否可用。
Future<AiConnectionCheckResult> checkAiConnection(
  DeepSeekConfig config, {
  HttpClient? httpClient,
  Duration timeout = const Duration(seconds: 15),
}) async {
  final client = httpClient ?? HttpClient();
  client.connectionTimeout = timeout;
  try {
    final request = await client
        .postUrl(config.chatCompletionsUri)
        .timeout(timeout);
    request.headers.contentType = ContentType.json;
    request.headers.set(
      HttpHeaders.authorizationHeader,
      'Bearer ${config.apiKey}',
    );
    request.write(
      jsonEncode({
        'model': config.model,
        'messages': [
          {'role': 'user', 'content': 'ping'},
        ],
        'max_tokens': 1,
        'stream': false,
      }),
    );
    final response = await request.close().timeout(timeout);
    await response.drain<void>();
    return switch (response.statusCode) {
      HttpStatus.ok => const AiConnectionCheckResult(
        ok: true,
        message: '连接成功，模型可用',
      ),
      401 || 403 => const AiConnectionCheckResult(
        ok: false,
        message: 'API Key 无效或无权访问该模型',
      ),
      404 => const AiConnectionCheckResult(
        ok: false,
        message: 'Base URL 或模型名不正确',
      ),
      429 => const AiConnectionCheckResult(ok: false, message: '请求被限流，请稍后再试'),
      _ => AiConnectionCheckResult(
        ok: false,
        message: '服务返回 HTTP ${response.statusCode}',
      ),
    };
  } on TimeoutException {
    return const AiConnectionCheckResult(ok: false, message: '连接超时');
  } on IOException {
    return const AiConnectionCheckResult(ok: false, message: '无法连接 AI 服务');
  } finally {
    if (httpClient == null) {
      client.close(force: true);
    }
  }
}
