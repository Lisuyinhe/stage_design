import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:stage_design/ai/ai_settings.dart';
import 'package:stage_design/ai/deepseek_config.dart';
import 'package:stage_design/data/json_storage.dart';
import 'package:stage_design/domain/session.dart';
import 'package:stage_design/domain/shot.dart';
import 'package:stage_design/domain/stage_state.dart';
import 'package:stage_design/project_list_page.dart';
import 'package:stage_design/project_manager.dart';
import 'package:stage_design/session_manager.dart';
import 'package:stage_design/session_page.dart';
import 'package:stage_design/settings_page.dart';
import 'package:stage_design/storyboard/storyboard_page.dart';
import 'package:stage_design/tools/stage_tools.dart';

void main() {
  Future<JsonStorage> emptyStorage() async {
    final dir = await Directory.systemTemp.createTemp('stage-mobile-shell-');
    final storage = JsonStorage(dir);
    await storage.initialize();
    return storage;
  }

  Future<void> pumpAtPhone(WidgetTester tester, Widget child) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(MaterialApp(home: child));
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 20));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
    }
    await tester.pump();
    expect(tester.takeException(), isNull);
  }

  testWidgets('360dp 项目列表无溢出并可新建项目', (tester) async {
    final storage = (await tester.runAsync(emptyStorage))!;
    addTearDown(() async {
      if (await storage.dataDirectory.exists()) {
        await storage.dataDirectory.delete(recursive: true);
      }
    });
    await pumpAtPhone(tester, ProjectListPage(storage: storage));
    expect(find.text('项目列表'), findsOneWidget);
    expect(find.text('新建项目'), findsOneWidget);
  });

  testWidgets('360dp 设置页无溢出，方向开关可达', (tester) async {
    await pumpAtPhone(tester, SettingsPage(aiConfigStore: _EmptyAiStore()));
    expect(find.text('设置'), findsOneWidget);
    expect(find.text('测试连接'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('左右反转'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pump();
    expect(find.text('左右反转'), findsOneWidget);
  });

  testWidgets('360dp 会话页单视图与聊天/分镜 Tab 切换', (tester) async {
    final storage = (await tester.runAsync(emptyStorage))!;
    addTearDown(() async {
      if (await storage.dataDirectory.exists()) {
        await storage.dataDirectory.delete(recursive: true);
      }
    });
    final project = (await tester.runAsync(
      () => ProjectManager(storage).createProject('手机舞台'),
    ))!;
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        home: SessionPage(
          storage: storage,
          projectId: project.id,
          configLoader: () => throw const MissingApiKeyException(),
        ),
      ),
    );
    for (var i = 0; i < 30; i++) {
      await tester.pump(const Duration(milliseconds: 20));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
    }
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(find.text('顶视图'), findsOneWidget);
    expect(find.text('机位视图'), findsOneWidget);
    expect(find.byTooltip('坐标轴 / 行列号'), findsOneWidget);
    expect(find.byTooltip('朝向标识'), findsOneWidget);
    expect(find.text('聊天'), findsOneWidget);
    expect(find.byTooltip('发送'), findsNothing);
    await tester.tap(find.text('聊天'));
    await tester.pump();
    expect(find.byTooltip('发送'), findsOneWidget);
    await tester.tap(find.text('分镜').last);
    await tester.pump();

    await tester.tap(find.text('顶视图'));
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 20));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
    }
    await tester.pump();
    final segmented = tester.widget<SegmentedButton<ViewMode>>(
      find.byType(SegmentedButton<ViewMode>),
    );
    expect(segmented.selected, {ViewMode.top});
  });

  testWidgets('360dp 顶视图单指拖动角色', (tester) async {
    final storage = (await tester.runAsync(emptyStorage))!;
    addTearDown(() async {
      if (await storage.dataDirectory.exists()) {
        await storage.dataDirectory.delete(recursive: true);
      }
    });
    final project = (await tester.runAsync(
      () => ProjectManager(storage).createProject('手机拖动'),
    ))!;
    final session = (await tester.runAsync(
      () => storage.loadSession(project.activeSessionId),
    ))!;
    final stageTools = StageToolService(
      stageWidthM: project.stageWidthM,
      stageDepthM: project.stageDepthM,
      stageLengthCells: project.stageLengthCells,
      stageWidthCells: project.stageWidthCells,
    );
    final placed = stageTools.placeActors(
      session.shots.single.stageState,
      actors: const ['A'],
    );
    final seeded = (await tester.runAsync(
      () => SessionManager(storage).updateStageState(session, placed.state),
    ))!;
    await tester.runAsync(() => storage.saveSession(seeded));

    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        home: SessionPage(
          storage: storage,
          projectId: project.id,
          configLoader: () => throw const MissingApiKeyException(),
        ),
      ),
    );
    for (var i = 0; i < 30; i++) {
      await tester.pump(const Duration(milliseconds: 20));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
    }
    await tester.tap(find.text('顶视图'));
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 20));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
    }
    await tester.pump();

    final actorLabel = find.text('A');
    expect(actorLabel, findsOneWidget);
    final before = tester.getCenter(actorLabel);
    await tester.drag(actorLabel, const Offset(50, 0));
    for (var i = 0; i < 30; i++) {
      await tester.pump(const Duration(milliseconds: 20));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
    }
    await tester.pump();
    expect(tester.getCenter(find.text('A')).dx, greaterThan(before.dx));

    await tester.tap(find.byTooltip('角色'));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 20));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
    }
    await tester.tap(find.byType(Checkbox).first);
    await tester.pump();
    await tester.tap(find.text('编辑'));
    await tester.pump();
    expect(find.text('角色'), findsWidgets);
    expect(find.text('控制'), findsOneWidget);
    expect(find.text('整格'), findsNWidgets(2));
    expect(find.text('格内'), findsNWidgets(2));
    expect(find.byType(Slider), findsWidgets);
    expect(find.text('保存'), findsWidgets);
    expect(find.text('取消'), findsWidgets);
    expect(tester.takeException(), isNull);

    final controlTitleBefore = tester.getRect(find.text('控制'));
    await tester.drag(
      find.byIcon(Icons.drag_indicator).last,
      const Offset(-40, 0),
    );
    await tester.pump();
    expect(
      tester.getRect(find.text('控制')).left,
      lessThan(controlTitleBefore.left),
    );

    await tester.tap(find.byTooltip('编辑属性').first);
    await tester.pump();
    expect(find.textContaining('编辑属性 · A'), findsOneWidget);
    expect(find.text('控制'), findsNothing);
    expect(tester.takeException(), isNull);

    await tester.tap(find.text('取消').last);
    await tester.pump();
    expect(find.text('控制'), findsOneWidget);
    await tester.drag(
      find.byIcon(Icons.drag_indicator).last,
      const Offset(-250, 0),
    );
    await tester.pump();
    expect(find.text('控制'), findsOneWidget);
    await tester.drag(
      find.byIcon(Icons.drag_indicator).last,
      const Offset(30, 0),
    );
    await tester.pump();
    expect(tester.getRect(find.text('控制')).left, greaterThan(0));
    expect(tester.takeException(), isNull);
  });

  testWidgets('360dp 分镜表使用单列且无溢出', (tester) async {
    final revision = ValueNotifier<int>(0);
    addTearDown(revision.dispose);
    final shot = Shot(
      id: 'shot_1',
      orderIndex: 1,
      title: '第一帧',
      note: '',
      topThumbnailPath: null,
      cameraThumbnailPath: null,
      thumbnailView: ThumbnailView.camera,
      stageState: StageState.empty,
    );
    final session = Session(
      id: 'session_1',
      projectId: 'project_1',
      title: '手机测试项目',
      activeShotId: shot.id,
      shots: [shot],
      messages: const [],
    );
    await pumpAtPhone(
      tester,
      StoryboardPage(
        projectName: '手机测试项目',
        session: session,
        currentSession: () => session,
        thumbnailBuilder: (_) => const ColoredBox(color: Colors.black12),
        thumbnailRevision: revision,
        onActivate: (_) async {},
        onReorder: (_, _) async {},
        onCopy: (_) {},
        onExport: (_) async => null,
      ),
    );
    expect(find.text('分镜表'), findsOneWidget);
    final grid = tester.widget<GridView>(find.byType(GridView));
    final delegate =
        grid.gridDelegate as SliverGridDelegateWithFixedCrossAxisCount;
    expect(delegate.crossAxisCount, 1);
  });
}

class _EmptyAiStore extends AiConfigStore {
  _EmptyAiStore() : super(File('unused-ai-config.json'));

  @override
  Future<AiSettings> load() async => const AiSettings();

  @override
  Future<void> save(AiSettings settings) async {}
}
