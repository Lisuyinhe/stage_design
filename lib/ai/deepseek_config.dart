import 'dart:io';

/// OpenAI 兼容 AI 客户端配置（DeepSeek、OpenAI 或自建兼容服务均可）。
class DeepSeekConfig {
  const DeepSeekConfig({
    required this.apiKey,
    this.baseUrl = 'https://api.deepseek.com',
    this.model = 'deepseek-chat',
    this.timeout = const Duration(seconds: 60),
    this.temperature = 0.2,
  });

  final String apiKey;
  final String baseUrl;
  final String model;
  final Duration timeout;
  final double temperature;

  /// 仅保留旧开发入口；公开客户端必须由用户在设置页配置。
  static DeepSeekConfig fromEnvironment({
    Map<String, String>? environment,
    String baseUrl = 'https://api.deepseek.com',
    String model = 'deepseek-chat',
    Duration timeout = const Duration(seconds: 60),
    double temperature = 0.2,
  }) {
    final env = environment ?? Platform.environment;
    final key = env['OPENAI_API_KEY']?.trim();
    if (key == null || key.isEmpty) {
      throw const MissingApiKeyException('未找到环境变量 OPENAI_API_KEY');
    }
    return DeepSeekConfig(
      apiKey: key,
      baseUrl: baseUrl,
      model: model,
      timeout: timeout,
      temperature: temperature,
    );
  }

  Uri get chatCompletionsUri {
    final normalized = baseUrl.endsWith('/')
        ? baseUrl.substring(0, baseUrl.length - 1)
        : baseUrl;
    return Uri.parse('$normalized/chat/completions');
  }

  /// 不输出密钥，避免进入日志或诊断信息。
  @override
  String toString() => 'AiConfig(baseUrl: $baseUrl, model: $model)';
}

/// 缺少可用 API Key 时抛出，消息可直接展示给用户。
class MissingApiKeyException implements Exception {
  const MissingApiKeyException([this.message = '请配置 API Key']);

  final String message;

  @override
  String toString() => message;
}
