import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:stage_design/ai/deepseek_config.dart';
import 'package:stage_design/domain/app_settings.dart';
import 'package:stage_design/settings_page.dart';

void main() {
  Future<void> pumpSettings(
    WidgetTester tester, {
    DeepSeekConfig Function()? loader,
    Future<bool> Function()? checker,
    Future<AppSettings> Function()? settingsLoader,
    Future<void> Function(AppSettings)? settingsSaver,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        home: SettingsPage(
          configLoader:
              loader ?? () => const DeepSeekConfig(apiKey: 'test-key'),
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

  testWidgets('已配置密钥时展示模型与服务地址且不输出密钥', (tester) async {
    await pumpSettings(tester);

    expect(find.text('DSH_DEEPSEEK_KEY 已配置'), findsOneWidget);
    expect(find.textContaining('模型 deepseek-chat'), findsOneWidget);
    expect(find.textContaining('https://api.deepseek.com'), findsOneWidget);
    expect(find.textContaining('test-key'), findsNothing);
  });

  testWidgets('缺少密钥时提示并说明本地功能可用', (tester) async {
    await pumpSettings(
      tester,
      loader: () => throw const MissingApiKeyException(),
    );

    expect(find.text('未找到 DSH_DEEPSEEK_KEY'), findsOneWidget);
    expect(find.text('聊天暂不可用，本地编辑、渲染与导出仍可使用'), findsOneWidget);
  });

  testWidgets('检查连接后展示可连接与不可连接状态', (tester) async {
    var connected = false;
    await pumpSettings(tester, checker: () async => connected);

    expect(find.text('网络状态：未检查'), findsOneWidget);
    await tester.tap(find.text('检查连接'));
    await tester.pump();
    expect(find.text('网络状态：无法连接 AI 服务'), findsOneWidget);

    connected = true;
    await tester.tap(find.text('检查连接'));
    await tester.pump();
    expect(find.text('网络状态：已连接 AI 服务'), findsOneWidget);
  });

  testWidgets('设置页展示隐私、网络说明且无账号入口', (tester) async {
    await pumpSettings(tester);

    expect(find.textContaining('项目与分镜保存在本机'), findsOneWidget);
    expect(find.textContaining('聊天内容会发送给 DeepSeek'), findsOneWidget);
    expect(find.textContaining('无账号、无云端同步'), findsOneWidget);
    expect(find.textContaining('聊天需要联网'), findsOneWidget);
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
          .widget<SwitchListTile>(
            find.widgetWithText(SwitchListTile, '左右反转'),
          )
          .value,
      isFalse,
    );
    expect(
      tester
          .widget<SwitchListTile>(
            find.widgetWithText(SwitchListTile, '前后反转'),
          )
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
          .widget<SwitchListTile>(
            find.widgetWithText(SwitchListTile, '左右反转'),
          )
          .value,
      isFalse,
    );
  });
}
