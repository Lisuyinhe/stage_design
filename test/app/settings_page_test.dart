import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:stage_design/ai/ai_settings.dart';
import 'package:stage_design/ai/connection_check.dart';
import 'package:stage_design/ai/deepseek_config.dart';
import 'package:stage_design/domain/app_settings.dart';
import 'package:stage_design/settings_page.dart';

class _MemoryAiConfigStore extends AiConfigStore {
  _MemoryAiConfigStore(this.settings) : super(File('unused-ai-config.json'));

  AiSettings settings;

  @override
  Future<AiSettings> load() async => settings;

  @override
  Future<void> save(AiSettings next) async {
    settings = next;
  }
}

void main() {
  Future<void> pumpSettings(
    WidgetTester tester, {
    AiConfigStore? aiStore,
    Future<AiConnectionCheckResult> Function(DeepSeekConfig)? checker,
    Future<AppSettings> Function()? settingsLoader,
    Future<void> Function(AppSettings)? settingsSaver,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        home: SettingsPage(
          aiConfigStore:
              aiStore ??
              _MemoryAiConfigStore(
                const AiSettings(
                  baseUrl: 'https://api.example.com/v1',
                  model: 'demo-model',
                  apiKey: 'test-key',
                ),
              ),
          connectionChecker: checker,
          settingsLoader: settingsLoader,
          settingsSaver: settingsSaver,
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
  }

  Future<void> scrollToSetting(WidgetTester tester, String text) async {
    await tester.scrollUntilVisible(
      find.text(text),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pump();
  }

  testWidgets('展示已保存的 Base URL 与模型，不显示明文 Key', (tester) async {
    await pumpSettings(tester);

    expect(find.text('已配置 AI 服务'), findsOneWidget);
    expect(find.text('https://api.example.com/v1'), findsOneWidget);
    expect(find.text('demo-model'), findsOneWidget);
    expect(
      tester
          .widget<TextField>(find.byKey(const ValueKey('ai-api-key')))
          .obscureText,
      isTrue,
    );
  });

  testWidgets('缺少 API Key 时保存提示，本地功能仍可用', (tester) async {
    await pumpSettings(
      tester,
      aiStore: _MemoryAiConfigStore(const AiSettings()),
    );

    expect(find.text('尚未配置 AI 服务'), findsOneWidget);
    await tester.tap(find.text('保存配置'));
    await tester.pump();
    expect(find.text('请填写 API Key'), findsOneWidget);
  });

  testWidgets('PC 可切换到系统环境变量模式并隐藏 Key 输入', (tester) async {
    final store = _MemoryAiConfigStore(
      const AiSettings(
        baseUrl: 'https://api.example.com/v1',
        model: 'demo-model',
        apiKey: 'test-key',
      ),
    );
    await pumpSettings(tester, aiStore: store);

    await tester.tap(find.text('系统环境变量'));
    await tester.pump();
    expect(find.byKey(const ValueKey('ai-env-var')), findsOneWidget);
    expect(find.byKey(const ValueKey('ai-api-key')), findsNothing);

    await tester.enterText(
      find.byKey(const ValueKey('ai-env-var')),
      'MY_MODEL_KEY',
    );
    await tester.tap(find.text('保存配置'));
    await tester.pump();
    expect(store.settings.authMode, AiAuthMode.environment);
    expect(store.settings.apiKey, isEmpty);
    expect(store.settings.apiKeyEnvVar, 'MY_MODEL_KEY');
  });

  testWidgets('测试连接展示成功与失败结果', (tester) async {
    var ok = false;
    await pumpSettings(
      tester,
      checker: (_) async => AiConnectionCheckResult(
        ok: ok,
        message: ok ? '连接成功，模型可用' : 'API Key 无效或无权访问该模型',
      ),
    );

    await tester.tap(find.text('测试连接'));
    await tester.pump();
    expect(find.text('API Key 无效或无权访问该模型'), findsOneWidget);

    ok = true;
    await tester.tap(find.text('测试连接'));
    await tester.pump();
    expect(find.text('连接成功，模型可用'), findsOneWidget);
  });

  testWidgets('设置页展示隐私与网络说明且无账号入口', (tester) async {
    await pumpSettings(tester);

    expect(find.textContaining('项目与分镜保存在本机'), findsOneWidget);
    expect(find.textContaining('OpenAI 兼容服务'), findsWidgets);
    expect(find.textContaining('无账号、无云端同步'), findsOneWidget);
    expect(find.text('登录'), findsNothing);
    expect(find.text('注册'), findsNothing);
  });

  testWidgets('方向定义与行列号默认值读取设置并立即保存', (tester) async {
    final saved = <AppSettings>[];
    await pumpSettings(
      tester,
      settingsLoader: () async => const AppSettings(
        reverseFrontBack: true,
        showAxisAndCellLabels: false,
      ),
      settingsSaver: (settings) async => saved.add(settings),
    );

    await scrollToSetting(tester, '方向定义');
    expect(
      tester
          .widget<SwitchListTile>(find.widgetWithText(SwitchListTile, '左右反转'))
          .value,
      isFalse,
    );
    expect(
      tester
          .widget<SwitchListTile>(find.widgetWithText(SwitchListTile, '前后反转'))
          .value,
      isTrue,
    );
    expect(
      tester
          .widget<SwitchListTile>(
            find.widgetWithText(SwitchListTile, '坐标轴 / 行列号'),
          )
          .value,
      isFalse,
    );

    await tester.tap(find.text('左右反转'));
    await tester.pump();
    expect(saved.single.reverseLeftRight, isTrue);
    expect(saved.single.reverseFrontBack, isTrue);
    expect(saved.single.showAxisAndCellLabels, isFalse);

    await tester.tap(find.text('坐标轴 / 行列号'));
    await tester.pump();
    expect(saved.last.showAxisAndCellLabels, isTrue);
  });

  testWidgets('设置保存失败时提示并回退到上次成功值', (tester) async {
    await pumpSettings(
      tester,
      settingsLoader: () async => AppSettings.defaults,
      settingsSaver: (_) async => throw StateError('disk full'),
    );

    await scrollToSetting(tester, '左右反转');
    await tester.tap(find.text('左右反转'));
    await tester.pump();
    await tester.pump();

    expect(find.text('设置保存失败，请稍后重试'), findsOneWidget);
    expect(
      tester
          .widget<SwitchListTile>(find.widgetWithText(SwitchListTile, '左右反转'))
          .value,
      isFalse,
    );
  });
}
