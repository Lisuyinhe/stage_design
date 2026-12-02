import 'dart:io';

/// AI 客户端配置：DeepSeek 官方 OpenAI 兼容接口。
class DeepSeekConfig {
  const DeepSeekConfig({
    required this.apiKey,
    this.baseUrl = 'https://api.deepseek.com',
    this.model = 'deepseek-chat',
    this.timeout = const Duration(seconds: 60),
    this.temperature = 0.2,
  });

  /// 系统环境变量名，密钥只从运行环境读取。
  static const String apiKeyEnvironmentVariable = 'DSH_DEEPSEEK_KEY';

  final String apiKey;
  final String baseUrl;
  final String model;
  final Duration timeout;
  final double temperature;

  /// 从环境变量读取配置；缺失或空白时抛出 [MissingApiKeyException]。
  static DeepSeekConfig fromEnvironment({
    Map<String, String>? environment,
    String baseUrl = 'https://api.deepseek.com',
    String model = 'deepseek-chat',
    Duration timeout = const Duration(seconds: 60),
    double temperature = 0.2,
  }) {
    final env = environment ?? Platform.environment;
    final runtimeKey = env[apiKeyEnvironmentVariable]?.trim();
    // Android 没有进程环境变量，允许构建时通过
    // --dart-define=DSH_DEEPSEEK_KEY=... 注入。
    final buildKey = const String.fromEnvironment(
      apiKeyEnvironmentVariable,
    ).trim();
    final key = (runtimeKey == null || runtimeKey.isEmpty) ? buildKey : runtimeKey;
    if (key.isEmpty) {
      throw const MissingApiKeyException();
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
  String toString() => 'DeepSeekConfig(baseUrl: $baseUrl, model: $model)';
}

/// 环境变量缺失时抛出，消息可直接展示给用户。
class MissingApiKeyException implements Exception {
  const MissingApiKeyException();

  String get message => '未找到 DSH_DEEPSEEK_KEY';

  @override
  String toString() => message;
}
