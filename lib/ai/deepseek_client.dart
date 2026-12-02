import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'deepseek_config.dart';

/// 客户端层错误码。
abstract final class AiErrorCodes {
  static const String authInvalid = 'AUTH_INVALID';
  static const String insufficientBalance = 'INSUFFICIENT_BALANCE';
  static const String rateLimited = 'RATE_LIMITED';
  static const String serverError = 'SERVER_ERROR';
  static const String invalidRequest = 'INVALID_REQUEST';
  static const String networkError = 'NETWORK_ERROR';
  static const String timeout = 'TIMEOUT';
  static const String invalidResponse = 'INVALID_RESPONSE';
}

/// 归一化后的 AI 请求错误。
class DeepSeekException implements Exception {
  const DeepSeekException({
    required this.code,
    required this.message,
    this.retryable = false,
    this.statusCode,
    this.detail,
  });

  final String code;
  final String message;
  final bool retryable;
  final int? statusCode;

  /// 诊断信息，不包含密钥，不直接展示给用户。
  final String? detail;

  @override
  String toString() => message;
}

/// 流式回复中断时抛出，已显示的部分文字通过 [partialText] 返回。
class StreamInterruptedException implements Exception {
  const StreamInterruptedException({required this.partialText});

  final String partialText;

  String get message => '回复中断，已保留部分内容';

  @override
  String toString() => message;
}

/// 模型返回的一次工具调用。
class ToolInvocation {
  const ToolInvocation({
    required this.id,
    required this.name,
    required this.argumentsJson,
  });

  final String id;
  final String name;
  final String argumentsJson;
}

/// 一次对话补全的聚合结果。
class ChatCompletionResult {
  const ChatCompletionResult({
    required this.content,
    required this.toolCalls,
    this.finishReason,
  });

  final String content;
  final List<ToolInvocation> toolCalls;
  final String? finishReason;
}

/// 编排器依赖的最小模型客户端接口，便于测试注入模型替身。
abstract class AgentModelClient {
  Future<ChatCompletionResult> complete({
    required List<Map<String, dynamic>> messages,
    List<Map<String, dynamic>>? tools,
    bool stream = false,
    void Function(String delta)? onTextDelta,
  });
}

/// DeepSeek OpenAI 兼容客户端：对话补全、流式、工具调用、超时与重试。
class DeepSeekClient implements AgentModelClient {
  DeepSeekClient(
    this.config, {
    HttpClient? httpClient,
    List<Duration>? retryDelays,
  }) : _http = httpClient ?? HttpClient(),
       _retryDelays =
           retryDelays ?? const [Duration(seconds: 1), Duration(seconds: 2)] {
    _http.connectionTimeout = config.timeout;
  }

  final DeepSeekConfig config;
  final HttpClient _http;
  final List<Duration> _retryDelays;

  @override
  Future<ChatCompletionResult> complete({
    required List<Map<String, dynamic>> messages,
    List<Map<String, dynamic>>? tools,
    bool stream = false,
    void Function(String delta)? onTextDelta,
  }) async {
    final payload = <String, dynamic>{
      'model': config.model,
      'messages': messages,
      'temperature': config.temperature,
      'stream': stream,
      if (tools != null && tools.isNotEmpty) 'tools': tools,
      if (tools != null && tools.isNotEmpty) 'tool_choice': 'auto',
    };

    for (var attempt = 0; ; attempt++) {
      try {
        final response = await _send(payload);
        if (response.statusCode == HttpStatus.ok) {
          if (stream) {
            return await _consumeStream(response, onTextDelta);
          }
          return await _consumeJson(response);
        }
        final body = await response
            .transform(utf8.decoder)
            .join()
            .timeout(config.timeout);
        final error = _mapStatus(response.statusCode, body);
        if (!error.retryable || attempt >= _retryDelays.length) {
          throw error;
        }
      } on DeepSeekException {
        rethrow;
      } on TimeoutException {
        if (attempt >= _retryDelays.length) {
          throw const DeepSeekException(
            code: AiErrorCodes.timeout,
            message: 'AI 响应超时，当前舞台已保留',
            retryable: true,
          );
        }
      } on SocketException {
        if (attempt >= _retryDelays.length) {
          throw const DeepSeekException(
            code: AiErrorCodes.networkError,
            message: '暂时无法连接 AI，当前舞台已保留',
            retryable: true,
          );
        }
      } on HttpException {
        if (attempt >= _retryDelays.length) {
          throw const DeepSeekException(
            code: AiErrorCodes.networkError,
            message: '暂时无法连接 AI，当前舞台已保留',
            retryable: true,
          );
        }
      }
      await Future<void>.delayed(_retryDelays[attempt]);
    }
  }

  Future<HttpClientResponse> _send(Map<String, dynamic> payload) async {
    final request = await _http
        .postUrl(config.chatCompletionsUri)
        .timeout(config.timeout);
    request.headers.set(
      HttpHeaders.authorizationHeader,
      'Bearer ${config.apiKey}',
    );
    request.headers.contentType = ContentType.json;
    request.headers.set(
      HttpHeaders.acceptHeader,
      payload['stream'] == true ? 'text/event-stream' : 'application/json',
    );
    request.add(utf8.encode(jsonEncode(payload)));
    return request.close().timeout(config.timeout);
  }

  Future<ChatCompletionResult> _consumeJson(HttpClientResponse response) async {
    final body = await response
        .transform(utf8.decoder)
        .join()
        .timeout(config.timeout);
    final Object? decoded;
    try {
      decoded = jsonDecode(body);
    } on FormatException catch (error) {
      throw DeepSeekException(
        code: AiErrorCodes.invalidResponse,
        message: 'AI 返回内容无法解析',
        detail: error.message,
      );
    }
    if (decoded is! Map) {
      throw const DeepSeekException(
        code: AiErrorCodes.invalidResponse,
        message: 'AI 返回内容无法解析',
      );
    }
    final choice = _firstChoice(decoded);
    final message = choice?['message'];
    final content = message is Map && message['content'] is String
        ? message['content'] as String
        : '';
    final toolCalls = <ToolInvocation>[];
    final rawCalls = message is Map ? message['tool_calls'] : null;
    if (rawCalls is List) {
      for (final raw in rawCalls) {
        if (raw is Map) {
          toolCalls.add(_parseToolCall(raw));
        }
      }
    }
    return ChatCompletionResult(
      content: content,
      toolCalls: toolCalls,
      finishReason: choice?['finish_reason'] is String
          ? choice!['finish_reason'] as String
          : null,
    );
  }

  Future<ChatCompletionResult> _consumeStream(
    HttpClientResponse response,
    void Function(String delta)? onTextDelta,
  ) async {
    final text = StringBuffer();
    final builders = <int, _ToolCallBuilder>{};
    String? finishReason;
    var done = false;
    try {
      await for (final line
          in response.transform(utf8.decoder).transform(const LineSplitter())) {
        final trimmed = line.trim();
        if (trimmed.isEmpty || !trimmed.startsWith('data:')) {
          continue;
        }
        final data = trimmed.substring(5).trim();
        if (data == '[DONE]') {
          done = true;
          break;
        }
        final decoded = jsonDecode(data);
        if (decoded is! Map) {
          continue;
        }
        final choice = _firstChoice(decoded);
        if (choice == null) {
          continue;
        }
        final delta = choice['delta'];
        if (delta is Map) {
          final content = delta['content'];
          if (content is String && content.isNotEmpty) {
            text.write(content);
            onTextDelta?.call(content);
          }
          final rawCalls = delta['tool_calls'];
          if (rawCalls is List) {
            for (final raw in rawCalls) {
              if (raw is Map) {
                _accumulateToolCall(builders, raw);
              }
            }
          }
        }
        final reason = choice['finish_reason'];
        if (reason is String) {
          finishReason = reason;
        }
      }
    } on FormatException {
      throw StreamInterruptedException(partialText: text.toString());
    }
    if (!done) {
      throw StreamInterruptedException(partialText: text.toString());
    }
    final toolCalls = [
      for (final index in builders.keys.toList()..sort())
        builders[index]!.build(),
    ];
    return ChatCompletionResult(
      content: text.toString(),
      toolCalls: toolCalls,
      finishReason: finishReason,
    );
  }

  void _accumulateToolCall(
    Map<int, _ToolCallBuilder> builders,
    Map<dynamic, dynamic> raw,
  ) {
    final index = raw['index'] is int ? raw['index'] as int : 0;
    final builder = builders.putIfAbsent(index, _ToolCallBuilder.new);
    final id = raw['id'];
    if (id is String) {
      builder.id = id;
    }
    final function = raw['function'];
    if (function is Map) {
      final name = function['name'];
      if (name is String) {
        builder.name = name;
      }
      final arguments = function['arguments'];
      if (arguments is String) {
        builder.arguments.write(arguments);
      }
    }
  }

  ToolInvocation _parseToolCall(Map<dynamic, dynamic> raw) {
    final id = raw['id'] is String ? raw['id'] as String : '';
    final function = raw['function'];
    final name = function is Map && function['name'] is String
        ? function['name'] as String
        : '';
    final arguments = function is Map && function['arguments'] is String
        ? function['arguments'] as String
        : '';
    return ToolInvocation(id: id, name: name, argumentsJson: arguments);
  }

  Map<dynamic, dynamic>? _firstChoice(Map<dynamic, dynamic> json) {
    final choices = json['choices'];
    if (choices is List && choices.isNotEmpty && choices.first is Map) {
      return choices.first as Map;
    }
    return null;
  }

  DeepSeekException _mapStatus(int status, String body) {
    final detail = _errorDetail(body);
    if (status == HttpStatus.unauthorized) {
      return DeepSeekException(
        code: AiErrorCodes.authInvalid,
        message: 'API Key 无效，请检查 DSH_DEEPSEEK_KEY',
        statusCode: status,
        detail: detail,
      );
    }
    if (status == HttpStatus.paymentRequired) {
      return DeepSeekException(
        code: AiErrorCodes.insufficientBalance,
        message: '账户余额不足，请检查 DeepSeek 账户余额',
        statusCode: status,
        detail: detail,
      );
    }
    if (status == HttpStatus.tooManyRequests) {
      return DeepSeekException(
        code: AiErrorCodes.rateLimited,
        message: '请求过于频繁，请稍后重试',
        retryable: true,
        statusCode: status,
        detail: detail,
      );
    }
    if (status >= 500) {
      return DeepSeekException(
        code: AiErrorCodes.serverError,
        message: 'AI 服务暂时不可用，请稍后重试',
        retryable: true,
        statusCode: status,
        detail: detail,
      );
    }
    if (status == HttpStatus.badRequest ||
        status == HttpStatus.unprocessableEntity) {
      return DeepSeekException(
        code: AiErrorCodes.invalidRequest,
        message: '请求未完成，请稍后重试',
        statusCode: status,
        detail: detail,
      );
    }
    return DeepSeekException(
      code: 'HTTP_$status',
      message: 'AI 请求失败（HTTP $status）',
      statusCode: status,
      detail: detail,
    );
  }

  String? _errorDetail(String body) {
    try {
      final decoded = jsonDecode(body);
      if (decoded is Map) {
        final error = decoded['error'];
        if (error is Map && error['message'] is String) {
          return error['message'] as String;
        }
      }
    } on FormatException {
      return null;
    }
    return null;
  }

  void close() {
    _http.close(force: true);
  }
}

class _ToolCallBuilder {
  String id = '';
  String name = '';
  final StringBuffer arguments = StringBuffer();

  ToolInvocation build() {
    return ToolInvocation(
      id: id,
      name: name,
      argumentsJson: arguments.toString(),
    );
  }
}
