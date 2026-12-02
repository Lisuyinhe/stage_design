import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'deepseek_config.dart';

/// 用户可配置的 AI 服务接入方式。
enum AiAuthMode { apiKey, environment }

/// OpenAI 兼容服务的本地配置；API Key 只保存在应用目录，不进入项目数据。
class AiSettings {
  const AiSettings({
    this.authMode = AiAuthMode.apiKey,
    this.baseUrl = defaultBaseUrl,
    this.model = defaultModel,
    this.apiKey = '',
    this.apiKeyEnvVar = defaultEnvVar,
  });

  static const String defaultBaseUrl = 'https://api.deepseek.com';
  static const String defaultModel = 'deepseek-chat';
  static const String defaultEnvVar = 'OPENAI_API_KEY';

  final AiAuthMode authMode;
  final String baseUrl;
  final String model;
  final String apiKey;
  final String apiKeyEnvVar;

  AiSettings copyWith({
    AiAuthMode? authMode,
    String? baseUrl,
    String? model,
    String? apiKey,
    String? apiKeyEnvVar,
  }) {
    return AiSettings(
      authMode: authMode ?? this.authMode,
      baseUrl: baseUrl ?? this.baseUrl,
      model: model ?? this.model,
      apiKey: apiKey ?? this.apiKey,
      apiKeyEnvVar: apiKeyEnvVar ?? this.apiKeyEnvVar,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'schemaVersion': 1,
      'authMode': authMode.name,
      'baseUrl': baseUrl,
      'model': model,
      'apiKey': authMode == AiAuthMode.apiKey ? apiKey : '',
      'apiKeyEnvVar': apiKeyEnvVar,
    };
  }

  factory AiSettings.fromJson(Map<String, dynamic> json) {
    final mode = AiAuthMode.values
        .where((value) => value.name == json['authMode'])
        .firstOrNull;
    return AiSettings(
      authMode: mode ?? AiAuthMode.apiKey,
      baseUrl: (json['baseUrl'] as String?)?.trim().isNotEmpty == true
          ? json['baseUrl'] as String
          : defaultBaseUrl,
      model: (json['model'] as String?)?.trim().isNotEmpty == true
          ? json['model'] as String
          : defaultModel,
      apiKey: json['apiKey'] as String? ?? '',
      apiKeyEnvVar: (json['apiKeyEnvVar'] as String?)?.trim().isNotEmpty == true
          ? json['apiKeyEnvVar'] as String
          : defaultEnvVar,
    );
  }

  /// 保存前校验字段；环境变量模式不要求当前进程已注入密钥。
  void validateForSave() {
    final normalizedBase = baseUrl.trim();
    final normalizedModel = model.trim();
    if (normalizedBase.isEmpty) {
      throw const AiConfigException('请填写 Base URL');
    }
    final uri = Uri.tryParse(normalizedBase);
    if (uri == null ||
        (uri.scheme != 'http' && uri.scheme != 'https') ||
        uri.host.isEmpty) {
      throw const AiConfigException('Base URL 需要以 http:// 或 https:// 开头');
    }
    if (normalizedModel.isEmpty) {
      throw const AiConfigException('请填写模型名');
    }
    if (authMode == AiAuthMode.environment) {
      if (apiKeyEnvVar.trim().isEmpty) {
        throw const AiConfigException('请填写系统环境变量名');
      }
      return;
    }
    if (apiKey.trim().isEmpty) {
      throw const MissingApiKeyException('请填写 API Key');
    }
  }

  /// 解析成客户端直接使用的配置；缺失字段时抛出可展示的异常。
  DeepSeekConfig resolve({Map<String, String>? environment}) {
    validateForSave();
    final normalizedBase = baseUrl.trim();
    final normalizedModel = model.trim();

    String key;
    if (authMode == AiAuthMode.environment) {
      final name = apiKeyEnvVar.trim();
      final source = environment ?? Platform.environment;
      key = (source[name] ?? '').trim();
      if (key.isEmpty) {
        throw MissingApiKeyException('未找到环境变量 $name');
      }
    } else {
      key = apiKey.trim();
    }
    return DeepSeekConfig(
      apiKey: key,
      baseUrl: normalizedBase,
      model: normalizedModel,
    );
  }
}

class AiConfigException implements Exception {
  const AiConfigException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// AI 配置独立文件；不放进项目数据目录，避免进入项目备份或随项目导出。
class AiConfigStore {
  AiConfigStore(this.file);

  final File file;

  static Future<AiConfigStore> open() async {
    if (Platform.isAndroid) {
      final support = await getApplicationSupportDirectory();
      return AiConfigStore(
        File(p.join(support.path, 'StageDesign', 'ai_config.json')),
      );
    }
    final localAppData = Platform.environment['LOCALAPPDATA'];
    if (localAppData == null || localAppData.isEmpty) {
      throw const AiConfigException('未找到 LOCALAPPDATA，无法保存 AI 配置');
    }
    return AiConfigStore(
      File(p.join(localAppData, 'StageDesign', 'ai_config.json')),
    );
  }

  Future<AiSettings> load() async {
    if (!await file.exists()) {
      return const AiSettings();
    }
    try {
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is! Map) {
        return const AiSettings();
      }
      return AiSettings.fromJson(Map<String, dynamic>.from(decoded));
    } catch (_) {
      return const AiSettings();
    }
  }

  Future<void> save(AiSettings settings) async {
    await file.parent.create(recursive: true);
    final temp = File('${file.path}.tmp');
    await temp.writeAsString(
      const JsonEncoder.withIndent('  ').convert(settings.toJson()),
      flush: true,
    );
    await temp.rename(file.path);
  }
}
