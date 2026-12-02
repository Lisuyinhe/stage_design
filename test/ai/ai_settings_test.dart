import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:stage_design/ai/ai_settings.dart';
import 'package:stage_design/ai/deepseek_config.dart';

void main() {
  test('直接填写 API Key 时解析为 OpenAI 兼容配置', () {
    const settings = AiSettings(
      baseUrl: 'https://example.com/v1',
      model: 'demo-model',
      apiKey: 'sk-test',
    );

    final config = settings.resolve();

    expect(config.apiKey, 'sk-test');
    expect(config.baseUrl, 'https://example.com/v1');
    expect(config.model, 'demo-model');
    expect(
      config.chatCompletionsUri.toString(),
      'https://example.com/v1/chat/completions',
    );
  });

  test('环境变量模式按自定义变量名读取密钥', () {
    const settings = AiSettings(
      authMode: AiAuthMode.environment,
      apiKeyEnvVar: 'MY_MODEL_KEY',
    );

    final config = settings.resolve(
      environment: const {'MY_MODEL_KEY': 'sk-env'},
    );
    expect(config.apiKey, 'sk-env');
    expect(
      () => settings.resolve(environment: const {}),
      throwsA(
        isA<MissingApiKeyException>().having(
          (error) => error.message,
          'message',
          contains('MY_MODEL_KEY'),
        ),
      ),
    );
  });

  test('配置文件中环境变量模式不保存 API Key', () async {
    final directory = await Directory.systemTemp.createTemp('ai_settings_');
    addTearDown(() => directory.delete(recursive: true));
    final store = AiConfigStore(File('${directory.path}/ai_config.json'));
    const settings = AiSettings(
      authMode: AiAuthMode.environment,
      baseUrl: 'https://example.com/v1',
      model: 'demo-model',
      apiKey: 'should-not-be-written',
      apiKeyEnvVar: 'MY_MODEL_KEY',
    );

    await store.save(settings);
    final loaded = await store.load();

    expect(loaded.authMode, AiAuthMode.environment);
    expect(loaded.apiKey, isEmpty);
    expect(loaded.apiKeyEnvVar, 'MY_MODEL_KEY');
    expect(
      await File('${directory.path}/ai_config.json').readAsString(),
      isNot(contains('should-not-be-written')),
    );
  });
}
