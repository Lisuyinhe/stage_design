import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:stage_design/ai/connection_check.dart';
import 'package:stage_design/ai/deepseek_config.dart';

void main() {
  test('测试连接会校验 Base URL、Key 与模型', () async {
    var authorization = '';
    var path = '';
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final serving = server.forEach((request) async {
      authorization =
          request.headers.value(HttpHeaders.authorizationHeader) ?? '';
      path = request.uri.path;
      request.response.statusCode = HttpStatus.ok;
      request.response.write('{"choices":[{"message":{"content":"pong"}}]}');
      await request.response.close();
    });
    final config = DeepSeekConfig(
      apiKey: 'sk-test',
      baseUrl: 'http://127.0.0.1:${server.port}/v1',
      model: 'demo-model',
    );

    final result = await checkAiConnection(config);

    expect(result.ok, isTrue);
    expect(authorization, 'Bearer sk-test');
    expect(path, '/v1/chat/completions');

    await server.close(force: true);
    await serving;
  });

  test('测试连接对 401 与不可达服务返回失败原因', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final serving = server.forEach((request) async {
      request.response.statusCode = HttpStatus.unauthorized;
      await request.response.close();
    });
    final config = DeepSeekConfig(
      apiKey: 'sk-test',
      baseUrl: 'http://127.0.0.1:${server.port}',
      model: 'demo-model',
    );

    final unauthorized = await checkAiConnection(config);
    expect(unauthorized.ok, isFalse);
    expect(unauthorized.message, contains('API Key'));

    await server.close(force: true);
    await serving;
    final offline = await checkAiConnection(config);
    expect(offline.ok, isFalse);
    expect(offline.message, contains('无法连接'));
  });
}
