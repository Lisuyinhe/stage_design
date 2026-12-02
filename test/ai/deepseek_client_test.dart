import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:stage_design/ai/deepseek_client.dart';
import 'package:stage_design/ai/deepseek_config.dart';

void main() {
  test('缺少或空白环境变量时提示且不发起任何请求', () async {
    final server = await _TestServer.start((server, request) async {
      request.response.statusCode = HttpStatus.ok;
      await request.response.close();
    });

    expect(
      () => DeepSeekConfig.fromEnvironment(environment: const {}),
      throwsA(
        isA<MissingApiKeyException>().having(
          (error) => error.message,
          'message',
          '未找到 DSH_DEEPSEEK_KEY',
        ),
      ),
    );
    expect(
      () => DeepSeekConfig.fromEnvironment(
        environment: const {DeepSeekConfig.apiKeyEnvironmentVariable: '   '},
      ),
      throwsA(isA<MissingApiKeyException>()),
    );
    expect(server.requestCount, 0);

    await server.close();
  });

  test('从环境变量读取密钥并用于请求，密钥不出现在诊断信息中', () async {
    final server = await _TestServer.start((server, request) async {
      server.lastAuthorization = request.headers.value(
        HttpHeaders.authorizationHeader,
      );
      request.response.write(
        '{"choices":[{"message":{"content":"收到"},"finish_reason":"stop"}]}',
      );
      await request.response.close();
    });
    final config = DeepSeekConfig.fromEnvironment(
      environment: const {
        DeepSeekConfig.apiKeyEnvironmentVariable: 'sk-secret',
      },
      baseUrl: server.baseUrl,
    );
    final client = DeepSeekClient(config, retryDelays: const []);

    final result = await client.complete(
      messages: const [
        {'role': 'user', 'content': '你好'},
      ],
    );

    expect(result.content, '收到');
    expect(server.lastAuthorization, 'Bearer sk-secret');
    expect(config.toString().contains('sk-secret'), isFalse);
    expect(config.chatCompletionsUri.path, '/chat/completions');

    client.close();
    await server.close();
  });

  test('401 与 402 不重试并返回明确原因', () async {
    for (final status in [
      HttpStatus.unauthorized,
      HttpStatus.paymentRequired,
    ]) {
      final server = await _TestServer.start((server, request) async {
        request.response.statusCode = status;
        request.response.write('{"error":{"message":"provider detail"}}');
        await request.response.close();
      });
      final client = _client(server);

      await expectLater(
        client.complete(messages: _userMessages),
        throwsA(
          isA<DeepSeekException>()
              .having(
                (error) => error.code,
                'code',
                status == HttpStatus.unauthorized
                    ? AiErrorCodes.authInvalid
                    : AiErrorCodes.insufficientBalance,
              )
              .having((error) => error.retryable, 'retryable', isFalse)
              .having(
                (error) => error.message.contains('sk-test'),
                'contains key',
                isFalse,
              ),
        ),
      );
      expect(server.requestCount, 1);

      client.close();
      await server.close();
    }
  });

  test('429 最多重试两次后返回限流错误', () async {
    final server = await _TestServer.start((server, request) async {
      request.response.statusCode = HttpStatus.tooManyRequests;
      await request.response.close();
    });
    final client = _client(server);

    await expectLater(
      client.complete(messages: _userMessages),
      throwsA(
        isA<DeepSeekException>().having(
          (error) => error.code,
          'code',
          AiErrorCodes.rateLimited,
        ),
      ),
    );
    expect(server.requestCount, 3);

    client.close();
    await server.close();
  });

  test('5xx 重试后成功返回结果', () async {
    final server = await _TestServer.start((server, request) async {
      if (server.requestCount == 1) {
        request.response.statusCode = HttpStatus.internalServerError;
      } else {
        request.response.write(
          '{"choices":[{"message":{"content":"恢复"},"finish_reason":"stop"}]}',
        );
      }
      await request.response.close();
    });
    final client = _client(server);

    final result = await client.complete(messages: _userMessages);

    expect(result.content, '恢复');
    expect(server.requestCount, 2);

    client.close();
    await server.close();
  });

  test('400 参数错误不重试', () async {
    final server = await _TestServer.start((server, request) async {
      request.response.statusCode = HttpStatus.badRequest;
      request.response.write('{"error":{"message":"bad payload"}}');
      await request.response.close();
    });
    final client = _client(server);

    await expectLater(
      client.complete(messages: _userMessages),
      throwsA(
        isA<DeepSeekException>().having(
          (error) => error.code,
          'code',
          AiErrorCodes.invalidRequest,
        ),
      ),
    );
    expect(server.requestCount, 1);

    client.close();
    await server.close();
  });

  test('超时重试两次后返回超时错误', () async {
    final server = await _TestServer.start((server, request) async {
      await Future<void>.delayed(const Duration(seconds: 1));
      try {
        await request.response.close();
      } on Object {
        // 客户端已超时关闭连接，服务端忽略写入失败。
      }
    });
    final client = _client(server, timeout: const Duration(milliseconds: 150));

    await expectLater(
      client.complete(messages: _userMessages),
      throwsA(
        isA<DeepSeekException>().having(
          (error) => error.code,
          'code',
          AiErrorCodes.timeout,
        ),
      ),
    );
    expect(server.requestCount, 3);

    client.close();
    await server.close();
  });

  test('流式回复聚合文字与工具调用片段', () async {
    final server = await _TestServer.start((server, request) async {
      request.response.statusCode = HttpStatus.ok;
      request.response.headers.contentType = ContentType(
        'text',
        'event-stream',
      );
      _writeSse(
        request.response,
        'data: {"choices":[{"delta":{"content":"你"}}]}\n\n',
      );
      _writeSse(
        request.response,
        'data: {"choices":[{"delta":{"content":"好"}}]}\n\n',
      );
      _writeSse(
        request.response,
        'data: {"choices":[{"delta":{"tool_calls":[{"index":0,"id":"call_1","function":{"name":"place_actors","arguments":"{\\"act"}}]}}]}\n\n',
      );
      _writeSse(
        request.response,
        'data: {"choices":[{"delta":{"tool_calls":[{"index":0,"function":{"arguments":"ors\\":[\\"A\\"]}"}}]}}]}\n\n',
      );
      _writeSse(
        request.response,
        'data: {"choices":[{"delta":{},"finish_reason":"tool_calls"}]}\n\n',
      );
      _writeSse(request.response, 'data: [DONE]\n\n');
      await request.response.close();
    });
    final client = _client(server);
    final deltas = <String>[];

    final result = await client.complete(
      messages: _userMessages,
      stream: true,
      onTextDelta: deltas.add,
    );

    expect(result.content, '你好');
    expect(deltas, ['你', '好']);
    expect(result.finishReason, 'tool_calls');
    expect(result.toolCalls, hasLength(1));
    expect(result.toolCalls.single.id, 'call_1');
    expect(result.toolCalls.single.name, 'place_actors');
    expect(result.toolCalls.single.argumentsJson, '{"actors":["A"]}');

    client.close();
    await server.close();
  });

  test('流式中断保留已显示文字并标记未完成', () async {
    final server = await _TestServer.start((server, request) async {
      request.response.statusCode = HttpStatus.ok;
      request.response.headers.contentType = ContentType(
        'text',
        'event-stream',
      );
      _writeSse(
        request.response,
        'data: {"choices":[{"delta":{"content":"部分"}}]}\n\n',
      );
      await request.response.flush();
      await request.response.close();
    });
    final client = _client(server);
    final deltas = <String>[];

    await expectLater(
      client.complete(
        messages: _userMessages,
        stream: true,
        onTextDelta: deltas.add,
      ),
      throwsA(
        isA<StreamInterruptedException>().having(
          (error) => error.partialText,
          'partialText',
          '部分',
        ),
      ),
    );
    expect(deltas, ['部分']);
    expect(server.requestCount, 1);

    client.close();
    await server.close();
  });

  test('解析非流式回复中的工具调用', () async {
    final server = await _TestServer.start((server, request) async {
      request.response.write(
        '{"choices":[{"message":{"content":"","tool_calls":[{"id":"call_9","type":"function","function":{"name":"move_actor","arguments":"{\\"actor\\":\\"A\\"}"}}]},"finish_reason":"tool_calls"}]}',
      );
      await request.response.close();
    });
    final client = _client(server);

    final result = await client.complete(messages: _userMessages);

    expect(result.content, '');
    expect(result.toolCalls.single.name, 'move_actor');
    expect(result.toolCalls.single.argumentsJson, '{"actor":"A"}');

    client.close();
    await server.close();
  });
}

const List<Map<String, dynamic>> _userMessages = [
  {'role': 'user', 'content': '测试'},
];

DeepSeekClient _client(
  _TestServer server, {
  Duration timeout = const Duration(seconds: 2),
}) {
  return DeepSeekClient(
    DeepSeekConfig(
      apiKey: 'sk-test',
      baseUrl: server.baseUrl,
      timeout: timeout,
    ),
    retryDelays: const [Duration.zero, Duration.zero],
  );
}

/// 以 UTF-8 原始字节写入 SSE，避免默认 Latin-1 编码拒绝中文。
void _writeSse(HttpResponse response, String data) {
  response.add(utf8.encode(data));
}

class _TestServer {
  _TestServer._(this._server);

  final HttpServer _server;
  int requestCount = 0;
  String? lastAuthorization;

  String get baseUrl => 'http://127.0.0.1:${_server.port}';

  static Future<_TestServer> start(
    Future<void> Function(_TestServer server, HttpRequest request) handler,
  ) async {
    final httpServer = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final server = _TestServer._(httpServer);
    httpServer.listen((request) async {
      server.requestCount++;
      await handler(server, request);
    });
    return server;
  }

  Future<void> close() => _server.close(force: true);
}
