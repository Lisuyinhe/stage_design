import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:archive/archive.dart';
import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:stage_design/actor_panel.dart';
import 'package:stage_design/data/json_repair.dart';
import 'package:stage_design/data/json_storage.dart';
import 'package:stage_design/domain/chat_message.dart';
import 'package:stage_design/domain/camera_solver.dart';
import 'package:stage_design/domain/preview_aspect.dart';
import 'package:stage_design/domain/project.dart';
import 'package:stage_design/domain/session.dart';
import 'package:stage_design/domain/shot.dart';
import 'package:stage_design/domain/stage_state.dart';
import 'package:stage_design/main.dart';
import 'package:stage_design/project_manager.dart';
import 'package:stage_design/rendering/perspective_view.dart';
import 'package:stage_design/session_manager.dart';
import 'package:stage_design/session_page.dart';
import 'package:stage_design/tools/shot_tools.dart';

/// 测试用缩略图渲染桩：即时返回占位字节，避免依Picture.toImage
/// （无 GPU 环境下耗时可达数十秒且偶发）。真实缩略图内容thumbnail 测试单独验证
Future<Uint8List> _stubRenderer(
  StageState state, {
  double stageWidthM = 0,
  double stageDepthM = 0,
  int stageLengthCells = 0,
  int stageWidthCells = 0,
  int width = 0,
  double? aspectRatio,
  CameraSolution? solution,
  ui.Image? backgroundImage,
  BackgroundFit backgroundFit = BackgroundFit.keepRatio,
  bool showAxis = false,
  bool showCellLabels = true,
}) async {
  return Uint8List.fromList(const [137, 80, 78, 71, 13, 10, 26, 10]);
}

/// 触发工具栏“保存分镜缩略图”并等待磁盘满足 [persisted] 条件
/// v0.2 中编辑只入草稿，只有“保存到缩略图”才写盘；直接调PopupMenuButton 
/// onSelected 避免菜单动画命中问题，轮询放runAsync 中让异步保存完成
Future<void> saveAndWait(
  WidgetTester tester,
  Future<bool> Function() persisted,
) async {
  final iconButton = tester.widget<IconButton>(
    find.ancestor(
      of: find.byTooltip('保存当前分镜'),
      matching: find.byType(IconButton),
    ),
  );
  iconButton.onPressed?.call();
  final deadline = DateTime.now().add(const Duration(seconds: 20));
  await tester.runAsync(() async {
    var diskOk = false;
    while (DateTime.now().isBefore(deadline)) {
      if (await persisted()) {
        diskOk = true;
        // 磁盘已写，让出事件循环让保存尾部（saveProject、清理缩略图、调setState）跑完，
        // 避免只等磁盘写入导致后续操作与过setState 竞态
        await Future.delayed(const Duration(milliseconds: 100));
        break;
      }
      await Future.delayed(const Duration(milliseconds: 10));
    }
    if (!diskOk) {
      throw StateError('保存未在 20 秒内完成');
    }
  });
  // 冲刷 setState 调度的帧，让 UI 对齐保存后的草稿
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 50));
}

void main() {
  late MemoryJsonStorage storage;
  late ProjectManager manager;

  setUp(() async {
    final tempDir = await Directory.systemTemp.createTemp('stage_widget_');
    storage = MemoryJsonStorage(tempDir);
    manager = ProjectManager(storage);
    // 安装缩略图渲染桩：避免依Picture.toImage（无 GPU 环境下缓慢且偶发）
    ShotToolService.debugRendererOverride = _stubRenderer;
    addTearDown(() async {
      ShotToolService.debugRendererOverride = null;
      try {
        await tempDir.delete(recursive: true);
      } catch (_) {}
    });
  });

  /// 打开「舞台设置」菜单并点击指定项（v0.4 起尺寸与画幅合并为单一入口）
  Future<void> openStageSetting(WidgetTester tester, String item) async {
    await tester.tap(find.byTooltip('舞台设置'));
    await tester.pump();
    // 菜单展开动画期间AbsorbPointer 拦截点击，等动画结束再点菜单项
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(find.text(item));
    await tester.pumpAndSettle();
  }

  testWidgets('应用启动直接进入项目列表且无账号入口', (tester) async {
    await tester.pumpWidget(StageDesignApp(storage: storage));
    await tester.pump();
    await tester.pump();

    expect(find.text('项目列表'), findsOneWidget);
    expect(find.text('新建项目'), findsOneWidget);
    expect(find.text('登录'), findsNothing);
    expect(find.text('注册'), findsNothing);
  });

  testWidgets('项目列表设置入口打开隐私与网络说', (tester) async {
    await tester.pumpWidget(StageDesignApp(storage: storage));
    await tester.pump();
    await tester.pump();

    await tester.tap(find.byTooltip('设置'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('隐私与数据'),
      250,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pump();

    expect(find.text('隐私与数据'), findsOneWidget);
    expect(find.textContaining('项目与分镜保存在本机'), findsOneWidget);
    expect(find.textContaining('OpenAI 兼容服务'), findsOneWidget);
  });

  testWidgets('新建项目校验空白名称并自动进入分1 会话', (tester) async {
    await tester.pumpWidget(StageDesignApp(storage: storage));
    await tester.pump();
    await tester.pump();

    await tester.tap(find.text('新建项目'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();
    await tester.enterText(find.widgetWithText(TextField, '项目名'), '   ');
    await tester.tap(find.text('创建'));
    await tester.pump();

    expect(find.text('项目名不能为空'), findsOneWidget);
    expect((await storage.loadIndex()).projects, isEmpty);

    await tester.enterText(find.widgetWithText(TextField, '项目名'), '毕业戏第三幕');
    await tester.tap(find.text('创建'));
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();

    expect(find.text('毕业戏第三幕'), findsOneWidget);
    expect(find.text('分镜 1'), findsWidgets);
    expect((await storage.loadIndex()).projects.single.name, '毕业戏第三幕');
  });

  testWidgets('新建项目默认 6 人，并按填写人数初始化舞台格', (tester) async {
    await tester.pumpWidget(StageDesignApp(storage: storage));
    await tester.pump();
    await tester.pump();

    await tester.tap(find.text('新建项目'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();

    final peopleField = find.widgetWithText(TextField, '预计舞台人数');
    expect(tester.widget<TextField>(peopleField).controller?.text, '6');

    await tester.enterText(find.widgetWithText(TextField, '项目名'), '群戏');
    await tester.enterText(peopleField, '0');
    await tester.tap(find.text('创建'));
    await tester.pump();

    expect(find.text('预计舞台人数应在 1–24 之间'), findsOneWidget);
    expect((await storage.loadIndex()).projects, isEmpty);

    await tester.enterText(peopleField, '12');
    await tester.tap(find.text('创建'));
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();

    final index = await storage.loadIndex();
    final project = await storage.loadProject(index.projects.single.id);
    expect(project.stageLengthCells, 6);
    expect(project.stageWidthCells, 4);
  });

  testWidgets('项目列表显示更新时间并可重命名项', (tester) async {
    await manager.createProject('旧名称');
    await tester.pumpWidget(StageDesignApp(storage: storage));
    await tester.pump();
    await tester.pump();

    expect(find.text('旧名称'), findsOneWidget);
    expect(find.textContaining('更新时间'), findsOneWidget);

    await tester.tap(find.byTooltip('重命名'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();
    await tester.enterText(find.byType(TextField), '新名称');
    await tester.tap(find.text('保存'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();

    expect(find.text('旧名称'), findsNothing);
    expect(find.text('新名称'), findsOneWidget);
    expect((await storage.loadIndex()).projects.single.name, '新名称');
  });

  testWidgets('v0.3 项目列表清理缓存：确认后清空所有会话聊天记', (tester) async {
    final projects = [
      await manager.createProject('缓存项目一'),
      await manager.createProject('缓存项目'),
    ];
    for (final project in projects) {
      final session = await storage.loadSession(project.activeSessionId);
      await storage.saveSession(
        Session(
          id: session.id,
          projectId: session.projectId,
          title: session.title,
          activeShotId: session.activeShotId,
          shots: session.shots,
          messages: [
            ChatMessage(
              id: 'history-${session.id}',
              role: ChatRole.user,
              type: 'text',
              content: '历史消息',
              createdAt: DateTime(2026, 11, 20, 9),
            ),
          ],
        ),
      );
    }

    await tester.pumpWidget(StageDesignApp(storage: storage));
    await tester.pump();
    await tester.pump();

    await tester.tap(find.byTooltip('清理缓存'));
    await tester.pumpAndSettle();
    expect(find.text('将清除所有项目的聊天记录，分镜与缩略图不受影响。是否继续？'), findsOneWidget);

    await tester.tap(find.text('确认清理'));
    await tester.pump();
    await tester.pump();

    expect(find.text('已清理 2 个会话的聊天记录'), findsOneWidget);
    for (final project in projects) {
      expect(
        (await storage.loadSession(project.activeSessionId)).messages,
        isEmpty,
      );
    }

    // 等第一条提示消失后再触发一次，避免提示排队影响断言
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();

    // 没有可清理内容时给出明确提示
    await tester.tap(find.byTooltip('清理缓存'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('确认清理'));
    await tester.pumpAndSettle();
    expect(find.text('没有可清理的聊天记录'), findsOneWidget);
  });

  testWidgets('删除项目必须二次确认且取消不会删', (tester) async {
    final project = await manager.createProject('待删除项');
    await tester.pumpWidget(StageDesignApp(storage: storage));
    await tester.pump();
    await tester.pump();

    await tester.tap(find.byTooltip('删除项目'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();
    expect(find.textContaining('确认删除项目'), findsOneWidget);

    await tester.tap(find.text('取消'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();
    expect(find.text('待删除项'), findsOneWidget);
    expect((await storage.loadIndex()).projects, hasLength(1));

    await tester.tap(find.byTooltip('删除项目'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();
    await tester.tap(find.text('确认删除'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();

    expect(find.text('暂无项目'), findsOneWidget);
    expect((await storage.loadIndex()).projects, isEmpty);
    await expectLater(
      storage.loadProject(project.id),
      throwsA(isA<StorageException>()),
    );
  });

  testWidgets('会话页可修改舞台尺寸并校验格数范', (tester) async {
    final project = await manager.createProject('舞台尺寸项目');
    await tester.pumpWidget(StageDesignApp(storage: storage));
    await tester.pump();
    await tester.pump();

    await tester.tap(find.text('舞台尺寸项目'));
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();

    expect(find.textContaining('舞台尺寸：3×3'), findsOneWidget);

    await openStageSetting(tester, '设置舞台大小');

    final fields = find.descendant(
      of: find.byType(AlertDialog),
      matching: find.byType(TextField),
    );
    await tester.enterText(fields.at(0), '2');
    await tester.tap(find.text('保存'));
    await tester.pump();

    expect(find.text('舞台长格数应在 3–12 之间'), findsOneWidget);
    expect((await storage.loadProject(project.id)).stageLengthCells, 3);

    await tester.enterText(fields.at(0), '5');
    await tester.enterText(fields.at(1), '4');
    await tester.tap(find.text('保存'));
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();

    // v0.2：舞台尺寸是草稿，保存到缩略图后才写入项目文件
    await saveAndWait(
      tester,
      () async => (await storage.loadProject(project.id)).stageLengthCells == 5,
    );

    final restored = await storage.loadProject(project.id);
    expect(restored.stageLengthCells, 5);
    expect(restored.stageWidthCells, 4);
    expect(find.textContaining('舞台尺寸：5×4'), findsOneWidget);

    final view = tester.widget<PerspectiveView>(find.byType(PerspectiveView));
    expect(view.stageWidthM, 20);
    expect(view.stageDepthM, 12);
    expect(view.stageLengthCells, 5);
    expect(view.stageWidthCells, 4);
  });

  testWidgets('会话页可切换预览画幅并持久化', (tester) async {
    final project = await manager.createProject('画幅项目');
    await tester.pumpWidget(StageDesignApp(storage: storage));
    await tester.pump();
    await tester.pump();

    await tester.tap(find.text('画幅项目'));
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();

    expect(find.text('画幅：自由'), findsOneWidget);

    // 菜单弹出动画期间命中会被屏障吸收，改用舞台设置菜单项触发画幅切换
    await openStageSetting(tester, '画幅：16:9');

    // v0.2：画幅切换是草稿，保存到缩略图后才写入项目文件
    await saveAndWait(
      tester,
      () async =>
          (await storage.loadProject(project.id)).previewAspect ==
          PreviewAspect.ratio16x9,
    );

    expect(
      (await storage.loadProject(project.id)).previewAspect,
      PreviewAspect.ratio16x9,
    );
    expect(find.text('画幅：16:9'), findsOneWidget);
    final ratioBox = tester.widget<AspectRatio>(
      find.byWidgetPredicate(
        (widget) =>
            widget is AspectRatio && (widget.aspectRatio - 16 / 9).abs() < 1e-9,
      ),
    );
    expect(ratioBox.aspectRatio, closeTo(16 / 9, 1e-9));
    final hasAspectFrame = tester
        .widgetList<DecoratedBox>(find.byType(DecoratedBox))
        .any((box) {
          final decoration = box.decoration;
          return decoration is BoxDecoration &&
              decoration.border is Border &&
              (decoration.border! as Border).top.color ==
                  const Color(0xFF2F6FED);
        });
    expect(hasAspectFrame, isTrue);

    await openStageSetting(tester, '画幅：自由');

    // v0.2：画幅切换是草稿，保存到缩略图后才写入项目文件
    await saveAndWait(
      tester,
      () async =>
          (await storage.loadProject(project.id)).previewAspect ==
          PreviewAspect.free,
    );

    expect(
      (await storage.loadProject(project.id)).previewAspect,
      PreviewAspect.free,
    );
    final hasFreeAspectFrame = tester
        .widgetList<DecoratedBox>(find.byType(DecoratedBox))
        .any((box) {
          final decoration = box.decoration;
          return decoration is BoxDecoration &&
              decoration.border is Border &&
              (decoration.border! as Border).top.color ==
                  const Color(0xFF2F6FED);
        });
    expect(hasFreeAspectFrame, isFalse);
  });

  testWidgets('右键分镜卡片复制并在原分镜后粘贴副本', (tester) async {
    final project = await manager.createProject('剪贴板项');
    await tester.pumpWidget(StageDesignApp(storage: storage));
    await tester.pump();
    await tester.pump();

    await tester.tap(find.text('剪贴板项'));
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();

    final firstCard = find.text('第 1 帧');
    await tester.tap(firstCard, buttons: kSecondaryButton);
    await tester.pumpAndSettle();
    expect(find.text('复制分镜'), findsOneWidget);
    expect(find.text('粘贴分镜'), findsOneWidget);

    await tester.tap(find.text('复制分镜'));
    await tester.pumpAndSettle();
    expect(find.text('已复制分镜'), findsOneWidget);

    await tester.tap(firstCard, buttons: kSecondaryButton);
    await tester.pumpAndSettle();
    final pasteItem = tester.widget<PopupMenuItem<String>>(
      find.widgetWithText(PopupMenuItem<String>, '粘贴分镜'),
    );
    expect(pasteItem.enabled, isTrue);

    await tester.tap(find.text('粘贴分镜'));
    await tester.pumpAndSettle();

    // v0.2：粘贴是草稿，保存到缩略图后才落盘
    await saveAndWait(
      tester,
      () async =>
          (await storage.loadSession(project.activeSessionId)).shots.length ==
          2,
    );

    final session = await storage.loadSession(project.activeSessionId);
    expect(session.shots, hasLength(2));
    expect(session.shots[1].title, '分镜 1 副本');
    expect(session.activeShotId, session.shots[1].id);
  });

  testWidgets('分镜表全屏页展示全部帧并支持切换激', (tester) async {
    final sessionManager = SessionManager(storage);
    final project = await manager.createProject('全屏项目');
    var session = await storage.loadSession(project.activeSessionId);
    session = await sessionManager.createShot(session, title: '中景');
    session = await sessionManager.createShot(session, title: '近景');
    // v0.2：新建分镜是草稿，保存后磁盘才有 3 帧供页面加载
    await sessionManager.save(session);

    await tester.pumpWidget(StageDesignApp(storage: storage));
    await tester.pump();
    await tester.pump();

    await tester.tap(find.text('全屏项目'));
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();

    await tester.tap(find.byTooltip('分镜表全屏'));
    await tester.pumpAndSettle();

    expect(find.text('分镜表 · 全屏项目'), findsOneWidget);
    expect(find.text('第 1 帧'), findsOneWidget);
    expect(find.text('第 3 帧'), findsOneWidget);
    expect(find.textContaining('视图'), findsNWidgets(3));

    await tester.tap(find.text('第 3 帧'));
    await tester.pumpAndSettle();

    final updated = await storage.loadSession(project.activeSessionId);
    expect(updated.activeShotId, updated.shots[2].id);
    expect(find.byTooltip('分镜表全屏'), findsOneWidget);
  });

  testWidgets('分镜表全屏页可把分镜下移', (tester) async {
    final sessionManager = SessionManager(storage);
    final project = await manager.createProject('排序全屏项目');
    var session = await storage.loadSession(project.activeSessionId);
    session = await sessionManager.createShot(session, title: '中景');
    session = await sessionManager.createShot(session, title: '近景');
    // v0.2：新建分镜是草稿，保存后磁盘才有 3 帧供页面加载
    await sessionManager.save(session);

    await tester.pumpWidget(StageDesignApp(storage: storage));
    await tester.pump();
    await tester.pump();

    await tester.tap(find.text('排序全屏项目'));
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();

    await tester.tap(find.byTooltip('分镜表全屏'));
    await tester.pumpAndSettle();

    await tester.tap(find.byIcon(Icons.more_vert).first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('下移'));
    await tester.pumpAndSettle();

    // v0.2：重排是草稿，全屏页无保存入口，先退回会话页再保存到缩略图
    Navigator.of(tester.element(find.text('分镜表 · 排序全屏项目'))).pop();
    await tester.pumpAndSettle();
    await saveAndWait(
      tester,
      () async => listEquals(
        (await storage.loadSession(project.activeSessionId)).shots
            .map((shot) => shot.title)
            .toList(),
        ['中景', '分镜 1', '近景'],
      ),
    );

    final updated = await storage.loadSession(project.activeSessionId);
    expect(updated.shots.map((shot) => shot.title), ['中景', '分镜 1', '近景']);
  });

  testWidgets('拖拽排序回调触发分镜重排并重新编', (tester) async {
    final sessionManager = SessionManager(storage);
    final project = await manager.createProject('排序项目');
    var session = await storage.loadSession(project.activeSessionId);
    session = await sessionManager.createShot(session, title: '中景');
    session = await sessionManager.createShot(session, title: '近景');
    // v0.2：新建分镜是草稿，保存后磁盘才有 3 帧
    await sessionManager.save(session);

    final created = await storage.loadSession(project.activeSessionId);
    expect(created.shots.map((shot) => shot.title), ['分镜 1', '中景', '近景']);

    await tester.pumpWidget(StageDesignApp(storage: storage));
    await tester.pump();
    await tester.pump();

    await tester.tap(find.text('排序项目'));
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();

    final list = tester.widget<ReorderableListView>(
      find.byType(ReorderableListView),
    );
    expect(list.onReorderItem, isNotNull);
    list.onReorderItem!(2, 0);
    await tester.pump();
    await tester.pump();

    // v0.2：重排是草稿，保存到缩略图后才落盘
    await saveAndWait(
      tester,
      () async => listEquals(
        (await storage.loadSession(project.activeSessionId)).shots
            .map((shot) => shot.title)
            .toList(),
        ['近景', '分镜 1', '中景'],
      ),
    );

    final updated = await storage.loadSession(project.activeSessionId);
    expect(updated.shots.map((shot) => shot.title), ['近景', '分镜 1', '中景']);
    expect(updated.shots.map((shot) => shot.orderIndex), [1, 2, 3]);
    expect(updated.activeShotId, updated.shots.first.id);
  });

  testWidgets('右键菜单可编辑分镜标题与备注', (tester) async {
    final project = await manager.createProject('编辑项目');
    await tester.pumpWidget(StageDesignApp(storage: storage));
    await tester.pump();
    await tester.pump();

    await tester.tap(find.text('编辑项目'));
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();

    await tester.tap(find.text('第 1 帧'), buttons: kSecondaryButton);
    await tester.pumpAndSettle();
    await tester.tap(find.text('编辑基本信息'));
    await tester.pumpAndSettle();

    expect(find.text('编辑分镜'), findsOneWidget);
    final dialogFields = find.descendant(
      of: find.byType(AlertDialog),
      matching: find.byType(TextField),
    );
    await tester.enterText(dialogFields.at(0), '   ');
    await tester.tap(find.text('保存'));
    await tester.pump();
    expect(find.text('标题不能为空'), findsOneWidget);

    await tester.enterText(dialogFields.at(0), '开场全景');
    await tester.enterText(dialogFields.at(1), '演员依次入场');
    await tester.tap(find.text('保存'));
    await tester.pump();
    await tester.pump();

    // v0.2：编辑标题备注是草稿，保存到缩略图后才落盘
    await saveAndWait(
      tester,
      () async =>
          (await storage.loadSession(project.activeSessionId))
              .shots
              .single
              .title ==
          '开场全景',
    );

    final session = await storage.loadSession(project.activeSessionId);
    expect(session.shots.single.title, '开场全景');
    expect(session.shots.single.note, '演员依次入场');
    expect(find.text('开场全景'), findsWidgets);
  });

  testWidgets('会话页支持新建分镜、切换、编辑标题备注与删除确认', (tester) async {
    final project = await manager.createProject('分镜界面项目');
    final sessionId = project.activeSessionId;
    await tester.pumpWidget(StageDesignApp(storage: storage));
    await tester.pump();
    await tester.pump();

    await tester.tap(find.text('分镜界面项目'));
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();

    expect(find.text('第 1 帧'), findsOneWidget);
    expect(find.text('分镜 1'), findsWidgets);

    await tester.tap(find.byTooltip('新建分镜'));
    await tester.pump();
    await tester.pump();

    expect(find.text('第 2 帧'), findsOneWidget);
    expect(find.text('分镜 2'), findsWidgets);
    // v0.2：新建分镜是草稿，保存到缩略图后才落盘
    await saveAndWait(
      tester,
      () async => (await storage.loadSession(sessionId)).shots.length == 2,
    );
    var session = await storage.loadSession(sessionId);
    expect(session.shots, hasLength(2));
    expect(session.activeShotId, session.shots.last.id);

    await tester.tap(find.text('第 1 帧'));
    await tester.pump();
    await tester.pump();

    session = await storage.loadSession(sessionId);
    expect(session.activeShotId, session.shots.first.id);
    // v0.3：界面点击切换只更新激活标识，不产生聊天消息（B-68）
    expect(session.messages, isEmpty);
    expect(find.text('当前分镜：第 1 分镜「分镜 1」'), findsOneWidget);

    await tester.tap(find.byTooltip('编辑标题与备注'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();
    final dialogFields = find.descendant(
      of: find.byType(AlertDialog),
      matching: find.byType(TextField),
    );
    await tester.enterText(dialogFields.at(0), '开');
    await tester.enterText(dialogFields.at(1), '从左侧进');
    await tester.tap(find.text('保存'));
    await tester.pump();
    await tester.pump();

    expect(find.text('开'), findsWidgets);
    expect(find.text('从左侧进'), findsOneWidget);
    // v0.2：编辑标题备注是草稿，保存到缩略图后才落盘
    await saveAndWait(
      tester,
      () async =>
          (await storage.loadSession(sessionId)).shots.first.title == '开',
    );
    session = await storage.loadSession(sessionId);
    expect(session.shots.first.title, '开');
    expect(session.shots.first.note, '从左侧进');

    await tester.tap(find.byTooltip('删除当前分镜'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();
    expect(find.textContaining('确认删除第 1 帧'), findsOneWidget);

    await tester.tap(find.text('取消'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();
    expect((await storage.loadSession(sessionId)).shots, hasLength(2));

    await tester.tap(find.byTooltip('删除当前分镜'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();
    await tester.tap(find.text('确认删除'));
    await tester.pump();
    await tester.pump();

    // v0.2：删除是草稿，保存到缩略图后才落盘
    await saveAndWait(tester, () async {
      final s = await storage.loadSession(sessionId);
      return s.shots.length == 1 && s.shots.single.title == '分镜 2';
    });

    session = await storage.loadSession(sessionId);
    expect(session.shots, hasLength(1));
    expect(session.shots.single.title, '分镜 2');
    expect(session.shots.single.orderIndex, 1);
    expect(session.activeShotId, session.shots.single.id);

    await tester.tap(find.byTooltip('删除当前分镜'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();
    await tester.tap(find.text('确认删除'));
    await tester.pump();
    await tester.pump();

    // v0.2：删除最后一帧会自动新建空分1；保存到缩略图后才落盘
    await saveAndWait(tester, () async {
      final s = await storage.loadSession(sessionId);
      return s.shots.length == 1 && s.shots.single.title == '分镜 1';
    });

    session = await storage.loadSession(sessionId);
    expect(session.shots, hasLength(1));
    expect(session.shots.single.title, '分镜 1');
    expect(session.shots.single.stageState.actors, isEmpty);
    expect(session.activeShotId, session.shots.single.id);
    expect(find.text('分镜 1'), findsWidgets);
  });

  // ===== v0.2 行为测试：草稿边/ 重置 / 撤销重做 / 退出提=====

  /// 创建项目并进入其会话页，返回 sessionId（复setUp 中的 storage/manager 与渲染桩）
  Future<String> openSession(
    WidgetTester tester, {
    String name = '草稿测试',
  }) async {
    final project = await manager.createProject(name);
    await tester.pumpWidget(StageDesignApp(storage: storage));
    await tester.pump();
    await tester.pump();
    await tester.tap(find.text(name));
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();
    return project.activeSessionId;
  }

  /// 判断工具栏重置子菜单入口的启用状态（v0.4 从单一 IconButton 改成 PopupMenuButton）
  /// 通过 Icons.restart_alt PopupMenuButton 内部Icon，ancestor PopupMenuButton enabled
  bool isResetEnabled(WidgetTester tester) {
    // find.byType 对泛widget（PopupMenuButton<_ResetMenuAction> vs PopupMenuButton<dynamic>
    // 不做 subtype 匹配，改runtimeType 字符串遍历所widget
    for (final widget in tester.allWidgets) {
      final typeName = widget.runtimeType.toString();
      if (typeName.startsWith('PopupMenuButton<')) {
        try {
          final enabled = (widget as dynamic).enabled as bool;
          final icon = (widget as dynamic).icon;
          if (icon is Icon && icon.icon == Icons.restart_alt) {
            return enabled;
          }
        } catch (_) {}
      }
    }
    return false;
  }

  /// 触发"全部重置"：先弹出重置子菜单，tap "全部重置" 项
  Future<void> tapResetAll(WidgetTester tester) async {
    await tester.tap(find.byTooltip('重置当前分镜'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('全部重置'));
    await tester.pump();
    await tester.pump();
  }

  /// 当前摄像机视图求解出的机位参数，用于比较草稿切换与重进后的状态
  CameraSolution previewSolution(WidgetTester tester) =>
      tester.widget<PerspectiveView>(find.byType(PerspectiveView)).solution;

  void expectSolution(CameraSolution actual, CameraSolution expected) {
    expect(actual.yawDeg, closeTo(expected.yawDeg, 1e-6));
    expect(actual.pitchDeg, closeTo(expected.pitchDeg, 1e-6));
    expect(actual.distanceM, closeTo(expected.distanceM, 1e-6));
    expect(actual.heightM, closeTo(expected.heightM, 1e-6));
    expect(actual.position.x, closeTo(expected.position.x, 1e-6));
    expect(actual.position.y, closeTo(expected.position.y, 1e-6));
    expect(actual.position.z, closeTo(expected.position.z, 1e-6));
    expect(actual.framing, expected.framing);
    expect(actual.angle, expected.angle);
  }

  Future<void> openActorPanel(WidgetTester tester) async {
    await tester.tap(find.byTooltip('角色'));
    await tester.pump();
    await tester.pump();
  }

  /// 通过角色面板添加一个位于默认中心位置的角色
  Future<void> addActorThroughPanel(WidgetTester tester, String label) async {
    await tester.tap(find.text('添加角色'));
    await tester.pump();
    await tester.enterText(
      find.descendant(
        of: find.byType(ActorPanel),
        matching: find.byType(TextField),
      ),
      label,
    );
    await tester.tap(find.text('添加'));
    await tester.pump();
    await tester.pump();
  }

  /// 返回项目列表前放弃未保存改动
  Future<void> discardAndExit(WidgetTester tester) async {
    await tester.tap(find.byIcon(Icons.arrow_back));
    await tester.pumpAndSettle();
    expect(find.text('存在未保存改动'), findsOneWidget);
    await tester.tap(find.text('放弃未保存改动并退出'));
    await tester.pumpAndSettle();
  }

  testWidgets('v0.2 重置当前分镜：干净时禁用，修改后启用，点击回到已保存基', (tester) async {
    final sessionId = await openSession(tester);

    // 先保存一次，建立已保存基准
    await saveAndWait(
      tester,
      () async => (await storage.loadSession(sessionId)).shots.isNotEmpty,
    );

    // 干净状态：重置按钮禁用
    expect(isResetEnabled(tester), isFalse);

    // 拖动相机产生草稿改动：重置按钮启用
    await tester.drag(find.byType(PerspectiveView), const Offset(120, 0));
    await tester.pump();
    await tester.pump();
    expect(isResetEnabled(tester), isTrue);

    // 触发重置：弹出子菜单全部重置"，回到基准，按钮再次禁用
    await tapResetAll(tester);
    expect(isResetEnabled(tester), isFalse);
  });

  testWidgets('v0.2 键盘 Ctrl+Z 撤销 / Ctrl+Y 重做（以重置按钮为观测）', (tester) async {
    final sessionId = await openSession(tester);
    await saveAndWait(
      tester,
      () async => (await storage.loadSession(sessionId)).shots.isNotEmpty,
    );

    // Shortcuts 仅包body；显式聚焦分镜卡片（InkWell Focus，非文本、可聚焦），
    // 按键才能冒泡Shortcuts 并触发撤销/重做
    // 注意：下层项目列表路由仍留在 element 树中，用会话页特有的“第 1 帧”定位当前页卡片
    Focus.of(tester.element(find.text('第 1 帧').first)).requestFocus();
    await tester.pump();

    // 拖动产生改动：重置按钮启用
    await tester.drag(find.byType(PerspectiveView), const Offset(120, 0));
    await tester.pump();
    await tester.pump();
    expect(isResetEnabled(tester), isTrue);

    // Ctrl+Z 撤销：回到基准，重置按钮禁用
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyZ);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump();
    await tester.pump();
    expect(isResetEnabled(tester), isFalse);

    // Ctrl+Y 重做：恢复改动，重置按钮启用
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyY);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump();
    await tester.pump();
    expect(isResetEnabled(tester), isTrue);
  });

  testWidgets('v0.2 退出项目：干净直接退出，有未保存改动则提', (tester) async {
    final sessionId = await openSession(tester);
    await saveAndWait(
      tester,
      () async => (await storage.loadSession(sessionId)).shots.isNotEmpty,
    );

    // 干净会话：返回键直接退出，不弹提示
    await tester.tap(find.byIcon(Icons.arrow_back));
    await tester.pumpAndSettle();
    expect(find.text('存在未保存改动'), findsNothing);
    // 会话页独有的重置按钮消失，说明确实回到了项目列表
    expect(find.byTooltip('重置当前分镜'), findsNothing);

    // 再次进入会话，制造未保存改动
    await tester.tap(find.text('草稿测试'));
    await tester.pumpAndSettle();
    await tester.drag(find.byType(PerspectiveView), const Offset(120, 0));
    await tester.pump();
    await tester.pump();

    // 返回键：弹出提示，列出未保存分镜
    await tester.tap(find.byIcon(Icons.arrow_back));
    await tester.pumpAndSettle();
    expect(find.text('存在未保存改动'), findsOneWidget);
    // 限定在对话框内：分镜卡片上也有“第 1 帧”，会造成歧义
    expect(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.textContaining('1 '),
      ),
      findsOneWidget,
    );

    // 继续编辑：对话框关闭，仍停留在会话页
    await tester.tap(find.text('继续编辑'));
    await tester.pumpAndSettle();
    expect(find.text('存在未保存改动'), findsNothing);
    expect(find.byTooltip('重置当前分镜'), findsOneWidget);

    // 再次返回并放弃：回到项目列表
    await tester.tap(find.byIcon(Icons.arrow_back));
    await tester.pumpAndSettle();
    expect(find.text('存在未保存改动'), findsOneWidget);
    await tester.tap(find.text('放弃未保存改动并退出'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('重置当前分镜'), findsNothing);
  });

  testWidgets('v0.2 草稿边界：重命名不自动落盘，保存后才落盘', (tester) async {
    final sessionId = await openSession(tester);

    // 右键菜单编辑当前分镜标题（仅草稿，不落盘）
    await tester.tap(find.text('第 1 帧'), buttons: kSecondaryButton);
    await tester.pumpAndSettle();
    await tester.tap(find.text('编辑基本信息'));
    await tester.pumpAndSettle();
    expect(find.text('编辑分镜'), findsOneWidget);
    final titleField = find.descendant(
      of: find.byType(AlertDialog),
      matching: find.byType(TextField),
    );
    await tester.enterText(titleField.at(0), '开');
    await tester.tap(find.text('保存'));
    await tester.pump();
    await tester.pump();

    // 未落盘：磁盘仍是旧标题
    var disk = await storage.loadSession(sessionId);
    expect(disk.shots.single.title, '分镜 1');

    // 保存后落盘
    await saveAndWait(
      tester,
      () async =>
          (await storage.loadSession(sessionId)).shots.single.title == '开',
    );
  });

  // ===== v0.3 行为测试：分镜入口集/ 角色面板 / 聊天记录清理 =====

  testWidgets('v0.3 分镜入口集中在分镜区标题行，AppBar 不再保留入口', (tester) async {
    await openSession(tester, name: '入口项目');

    const entryTooltips = ['新建分镜', '分镜表全屏', '编辑标题与备注', '删除当前分镜'];
    for (final tooltip in entryTooltips) {
      expect(find.byTooltip(tooltip), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(AppBar),
          matching: find.byTooltip(tooltip),
        ),
        findsNothing,
      );
    }

    // 四个按钮与「分镜」标题垂直居中，并按既定顺序从左到右排列
    final titleCenter = tester.getCenter(find.text('分镜'));
    var lastX = titleCenter.dx;
    for (final tooltip in entryTooltips) {
      final center = tester.getCenter(find.byTooltip(tooltip));
      expect(center.dx, greaterThan(lastX));
      expect(center.dy, closeTo(titleCenter.dy, 8));
      lastX = center.dx;
    }
  });

  testWidgets('v0.3 新建分镜后界面只显示序号且不显示时长', (tester) async {
    await openSession(tester, name: '序号项目');

    await tester.tap(find.byTooltip('新建分镜'));
    await tester.pump();
    await tester.pump();

    expect(find.text('第 1 帧'), findsOneWidget);
    expect(find.text('第 2 帧'), findsOneWidget);
    expect(find.textContaining('时长'), findsNothing);
  });

  testWidgets('v0.3 角色面板可添加角色、校验重名、批量删除并整批撤销', (tester) async {
    final sessionId = await openSession(tester, name: '角色项目');

    await tester.tap(find.byTooltip('角色'));
    await tester.pump();
    await tester.pump();
    expect(find.text('当前分镜还没有角色'), findsOneWidget);
    expect(find.text('删除所选（0）'), findsOneWidget);

    // 拖动标题栏移动面板，关闭再打开保持上次位置
    final originalTopLeft = tester.getTopLeft(find.byType(ActorPanel));
    await tester.drag(find.text('角色'), const Offset(-80, 140));
    await tester.pump();
    final movedTopLeft = tester.getTopLeft(find.byType(ActorPanel));
    expect(movedTopLeft.dx, lessThan(originalTopLeft.dx));
    expect(movedTopLeft.dy, greaterThan(originalTopLeft.dy));

    await tester.tap(find.byTooltip('关闭'));
    await tester.pump();
    await tester.tap(find.byTooltip('角色'));
    await tester.pump();
    expect(tester.getTopLeft(find.byType(ActorPanel)), movedTopLeft);

    // 添加 A：默认位置为中心，颜色由现有色板自动分配
    final panelField = find.descendant(
      of: find.byType(ActorPanel),
      matching: find.byType(TextField),
    );
    await tester.tap(find.text('添加角色'));
    await tester.pump();
    await tester.enterText(panelField, 'A');
    await tester.tap(find.text('添加'));
    await tester.pump();
    await tester.pump();
    expect(
      find.descendant(of: find.byType(ActorPanel), matching: find.text('A')),
      findsOneWidget,
    );
    expect(find.byType(Checkbox), findsOneWidget);
    expect(find.text('删除所选（0）'), findsOneWidget);

    // 重名校验：提示后不新增角色
    await tester.tap(find.text('添加角色'));
    await tester.pump();
    await tester.enterText(panelField, 'A');
    await tester.tap(find.text('添加'));
    await tester.pump();
    await tester.pump();
    expect(find.text('角色名称已存在'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pump();

    // 添加 B 并选左后，批量勾选两个角色后删除
    await tester.tap(find.text('添加角色'));
    await tester.pump();
    await tester.enterText(panelField, 'B');
    await tester.tap(find.text('左后'));
    await tester.pump();
    await tester.tap(find.text('添加'));
    await tester.pump();
    await tester.pump();
    expect(
      find.descendant(of: find.byType(ActorPanel), matching: find.text('B')),
      findsOneWidget,
    );

    await tester.tap(find.byType(Checkbox).first);
    await tester.tap(find.byType(Checkbox).last);
    await tester.pump();
    expect(find.text('删除所选（2）'), findsOneWidget);

    await tester.tap(find.text('删除所选（2）'));
    await tester.pumpAndSettle();
    expect(find.text('删除所选 2 个角色？'), findsOneWidget);
    await tester.tap(find.text('确认删除'));
    await tester.pump();
    await tester.pump();

    expect(find.text('当前分镜还没有角色'), findsOneWidget);
    expect(find.text('删除所选（0）'), findsOneWidget);
    // 草稿未保存：磁盘分镜仍没有角色
    expect(
      (await storage.loadSession(sessionId)).shots.single.stageState.actors,
      isEmpty,
    );

    // 一次撤销恢复整批角色
    await tester.tap(find.byTooltip('撤销（Ctrl+Z）'));
    await tester.pump();
    await tester.pump();
    expect(find.text('当前分镜还没有角色'), findsNothing);
    expect(find.byType(Checkbox), findsNWidgets(2));
  });

  testWidgets('v0.3 进入项目时清理上次残留的聊天记录', (tester) async {
    final project = await manager.createProject('残留项目');
    final session = await storage.loadSession(project.activeSessionId);
    await storage.saveSession(
      Session(
        id: session.id,
        projectId: session.projectId,
        title: session.title,
        activeShotId: session.activeShotId,
        shots: session.shots,
        messages: [
          ChatMessage(
            id: 'stale-1',
            role: ChatRole.user,
            type: 'text',
            content: '上次关闭前的消息',
            createdAt: DateTime(2026, 11, 20, 9),
          ),
        ],
      ),
    );

    await tester.pumpWidget(StageDesignApp(storage: storage));
    await tester.pump();
    await tester.pump();
    await tester.tap(find.text('残留项目'));
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();

    expect(find.text('上次关闭前的消息'), findsNothing);
    expect((await storage.loadSession(session.id)).messages, isEmpty);
  });

  // ===== v0.2 草稿边界：切换、保存、重进与导出 =====

  testWidgets('v0.2 新建角色与分镜未保存，退出重进后都不存在', (tester) async {
    final sessionId = await openSession(tester, name: '草稿角色项目');
    await openActorPanel(tester);
    await addActorThroughPanel(tester, 'A');
    expect(
      find.descendant(of: find.byType(ActorPanel), matching: find.text('A')),
      findsOneWidget,
    );

    await tester.tap(find.byTooltip('新建分镜'));
    await tester.pump();
    await tester.pump();
    expect(find.text('第 2 帧'), findsOneWidget);

    // 未保存直接退出：磁盘只保留原来那个空分镜
    await discardAndExit(tester);
    final disk = await storage.loadSession(sessionId);
    expect(disk.shots, hasLength(1));
    expect(disk.shots.single.stageState.actors, isEmpty);

    // 重新进入：分2 与角A 都不存在
    await tester.tap(find.text('草稿角色项目'));
    await tester.pumpAndSettle();
    expect(find.text('第 2 帧'), findsNothing);
    expect(find.text('分镜 2'), findsNothing);
    await openActorPanel(tester);
    expect(find.text('当前分镜还没有角色'), findsOneWidget);
  });

  testWidgets('v0.2 未保存机位在分镜切换后保留，退出重进恢复保存', (tester) async {
    final sessionId = await openSession(tester, name: '机位草稿项目');
    final original = previewSolution(tester);

    await tester.tap(find.byTooltip('新建分镜'));
    await tester.pump();
    await tester.pump();
    await saveAndWait(
      tester,
      () async => (await storage.loadSession(sessionId)).shots.length == 2,
    );

    await tester.tap(find.text('第 1 帧'));
    await tester.pumpAndSettle();
    expectSolution(previewSolution(tester), original);

    await tester.drag(find.byType(PerspectiveView), const Offset(120, 0));
    await tester.pump();
    await tester.pump();
    final moved = previewSolution(tester);
    expect(moved.yawDeg, isNot(closeTo(original.yawDeg, 1e-6)));

    // 切到分镜 2 再切回，草稿里的机位改动仍在
    await tester.tap(find.text('第 2 帧'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('第 1 帧'));
    await tester.pumpAndSettle();
    expectSolution(previewSolution(tester), moved);

    // 退出放弃改动后重进，机位回到上次保存态
    await discardAndExit(tester);
    await tester.tap(find.text('机位草稿项目'));
    await tester.pumpAndSettle();
    expectSolution(previewSolution(tester), original);
  });

  testWidgets('v0.2 保存摄像机视图后重进：机位与缩略图为保存态且撤销栈清', (tester) async {
    final sessionId = await openSession(tester, name: '机位保存项目');
    await tester.drag(find.byType(PerspectiveView), const Offset(120, 0));
    await tester.pump();
    await tester.pump();
    final moved = previewSolution(tester);

    await saveAndWait(tester, () async {
      final shot = (await storage.loadSession(sessionId)).shots.single;
      return shot.cameraThumbnailPath != null &&
          (shot.stageState.camera.yawDeg - moved.yawDeg).abs() < 1e-6;
    });

    final savedShot = (await storage.loadSession(sessionId)).shots.single;
    expect(savedShot.cameraThumbnailPath, isNotNull);
    expect(await storage.thumbnailExists(savedShot.cameraThumbnailPath!), isTrue);

    // 保存后是干净状态，返回不弹提示
    await tester.tap(find.byIcon(Icons.arrow_back));
    await tester.pumpAndSettle();
    expect(find.text('存在未保存改动'), findsNothing);

    await tester.tap(find.text('机位保存项目'));
    await tester.pumpAndSettle();
    expectSolution(previewSolution(tester), moved);
    expect(isResetEnabled(tester), isFalse);
    expect(
      tester
          .widget<IconButton>(
            find.ancestor(
              of: find.byTooltip('撤销（Ctrl+Z）'),
              matching: find.byType(IconButton),
            ),
          )
          .onPressed,
      isNull,
    );

    // 分镜卡片展示的是已保存快照对应的缩略图文件
    final image = tester.widget<Image>(find.byType(Image));
    expect(
      (image.key! as ValueKey<String>).value,
      contains(savedShot.cameraThumbnailPath!),
    );
  });

  testWidgets('v0.2 分镜 2 保存缩略图不覆盖分镜 1 未保存机', (tester) async {
    final sessionId = await openSession(tester, name: '分镜保存隔离项目');
    final original = previewSolution(tester);

    await tester.tap(find.byTooltip('新建分镜'));
    await tester.pump();
    await tester.pump();
    await saveAndWait(
      tester,
      () async => (await storage.loadSession(sessionId)).shots.length == 2,
    );

    await tester.tap(find.text('第 1 帧'));
    await tester.pumpAndSettle();
    await tester.drag(find.byType(PerspectiveView), const Offset(120, 0));
    await tester.pump();
    await tester.pump();
    final moved = previewSolution(tester);

    await tester.tap(find.text('第 2 帧'));
    await tester.pumpAndSettle();
    await saveAndWait(
      tester,
      () async =>
          (await storage.loadSession(sessionId)).shots.last.cameraThumbnailPath !=
          null,
    );

    // 保存分镜 2 后，磁盘上的分镜 1 仍是上次保存态
    final disk = await storage.loadSession(sessionId);
    expect(
      disk.shots.first.stageState.camera.yawDeg,
      closeTo(original.yawDeg, 1e-6),
    );
    expect(
      disk.shots.first.stageState.camera.pitchDeg,
      closeTo(original.pitchDeg, 1e-6),
    );
    expect(disk.shots.first.cameraThumbnailPath, isNull);

    // 切回分镜 1：未保存机位改动没有被分2 的保存覆盖
    await tester.tap(find.text('第 1 帧'));
    await tester.pumpAndSettle();
    expectSolution(previewSolution(tester), moved);

    await discardAndExit(tester);
    await tester.tap(find.text('分镜保存隔离项目'));
    await tester.pumpAndSettle();
    expectSolution(previewSolution(tester), original);
  });

  testWidgets('v0.2 舞台尺寸与画幅未保存退出恢复原值，保存后重进保', (tester) async {
    await openSession(tester, name: '尺寸画幅项目');
    final projectId = (await storage.loadIndex()).projects
        .singleWhere((summary) => summary.name == '尺寸画幅项目')
        .id;

    Future<void> changeTo54And169() async {
      await openStageSetting(tester, '设置舞台大小');
      final fields = find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(TextField),
      );
      await tester.enterText(fields.at(0), '5');
      await tester.enterText(fields.at(1), '4');
      await tester.tap(find.text('保存'));
      await tester.pump();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await openStageSetting(tester, '画幅：16:9');
    }

    await changeTo54And169();
    expect(find.textContaining('舞台尺寸：5×4'), findsOneWidget);
    expect(find.text('画幅：16:9'), findsOneWidget);
    var diskProject = await storage.loadProject(projectId);
    expect(diskProject.stageLengthCells, 3);
    expect(diskProject.stageWidthCells, 3);
    expect(diskProject.previewAspect, PreviewAspect.free);

    // 未保存退出：重进恢复项目文件里的原值
    await tester.tap(find.byIcon(Icons.arrow_back));
    await tester.pumpAndSettle();
    expect(find.text('存在未保存改动'), findsOneWidget);
    expect(find.textContaining('舞台尺寸、画幅或背景图也存在未保存改动'), findsOneWidget);
    await tester.tap(find.text('放弃未保存改动并退出'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('尺寸画幅项目'));
    await tester.pumpAndSettle();
    expect(find.textContaining('舞台尺寸：3×3'), findsOneWidget);
    expect(find.text('画幅：自由'), findsOneWidget);
    var view = tester.widget<PerspectiveView>(find.byType(PerspectiveView));
    expect(view.stageLengthCells, 3);
    expect(view.stageWidthCells, 3);

    // 再次修改并保存缩略图：重进保留新值和画幅
    await changeTo54And169();
    await saveAndWait(tester, () async {
      final project = await storage.loadProject(projectId);
      return project.stageLengthCells == 5 &&
          project.stageWidthCells == 4 &&
          project.previewAspect == PreviewAspect.ratio16x9;
    });

    await tester.tap(find.byIcon(Icons.arrow_back));
    await tester.pumpAndSettle();
    expect(find.text('存在未保存改动'), findsNothing);

    await tester.tap(find.text('尺寸画幅项目'));
    await tester.pumpAndSettle();
    expect(find.textContaining('舞台尺寸：5×4'), findsOneWidget);
    expect(find.text('画幅：16:9'), findsOneWidget);
    view = tester.widget<PerspectiveView>(find.byType(PerspectiveView));
    expect(view.stageLengthCells, 5);
    expect(view.stageWidthCells, 4);
    diskProject = await storage.loadProject(projectId);
    expect(diskProject.previewAspect, PreviewAspect.ratio16x9);
  });

  testWidgets('v0.2 新增删除重排后保存，重进保持保存时的草稿顺序', (tester) async {
    final sessionId = await openSession(tester, name: '分镜结构项目');

    await tester.tap(find.byTooltip('新建分镜'));
    await tester.pump();
    await tester.pump();
    await tester.tap(find.byTooltip('新建分镜'));
    await tester.pump();
    await tester.pump();
    expect(find.text('第 3 帧'), findsOneWidget);

    await tester.tap(find.byTooltip('删除当前分镜'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();
    await tester.tap(find.text('确认删除'));
    await tester.pump();
    await tester.pump();
    expect(find.text('第 3 帧'), findsNothing);

    // 把当前的分镜 2 重排到第 1 位
    tester
        .widget<ReorderableListView>(find.byType(ReorderableListView))
        .onReorderItem!(1, 0);
    await tester.pump();
    await tester.pump();

    await saveAndWait(tester, () async {
      final shots = (await storage.loadSession(sessionId)).shots;
      return shots.length == 2 &&
          shots.first.title == '分镜 2' &&
          shots.last.title == '分镜 1';
    });
    final saved = await storage.loadSession(sessionId);
    expect(saved.shots.map((shot) => shot.title).toList(), ['分镜 2', '分镜 1']);
    expect(saved.shots.map((shot) => shot.orderIndex).toList(), [1, 2]);

    await tester.tap(find.byIcon(Icons.arrow_back));
    await tester.pumpAndSettle();
    expect(find.text('存在未保存改动'), findsNothing);

    await tester.tap(find.text('分镜结构项目'));
    await tester.pumpAndSettle();
    final restored = await storage.loadSession(sessionId);
    expect(restored.shots.map((shot) => shot.title).toList(), ['分镜 2', '分镜 1']);
    expect(find.text('第 3 帧'), findsNothing);
    expect(find.text('分镜 3'), findsNothing);
    final firstCenter = tester.getCenter(
      find.byKey(ValueKey<String>('shot_card_${restored.shots.first.id}')),
    );
    final secondCenter = tester.getCenter(
      find.byKey(ValueKey<String>('shot_card_${restored.shots.last.id}')),
    );
    expect(firstCenter.dx, lessThan(secondCenter.dx));
  });

  testWidgets('v0.2 新分镜重置回到创建时状', (tester) async {
    await openSession(tester, name: '重置新分镜项');
    await openActorPanel(tester);
    await addActorThroughPanel(tester, 'A');

    // 新分2 复制分镜 1 的画面，包括角色 A
    await tester.tap(find.byTooltip('新建分镜'));
    await tester.pump();
    await tester.pump();
    expect(find.text('第 2 帧'), findsOneWidget);
    expect(
      find.descendant(of: find.byType(ActorPanel), matching: find.text('A')),
      findsOneWidget,
    );

    await addActorThroughPanel(tester, 'B');
    expect(isResetEnabled(tester), isTrue);

    await tapResetAll(tester);

    // 回到创建时复制的来源画面：角A 保留，后来添加的 B 消失
    expect(
      find.descendant(of: find.byType(ActorPanel), matching: find.text('A')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: find.byType(ActorPanel), matching: find.text('B')),
      findsNothing,
    );
    expect(isResetEnabled(tester), isFalse);
  });

  testWidgets('v0.2 导出 XLSX 包含未保存草稿，重建页面后草稿仍不存', (tester) async {
    final project = await manager.createProject('导出草稿项目');
    final exportPath = p.join(storage.dataDirectory.path, '草稿导出.xlsx');

    await tester.pumpWidget(
      MaterialApp(
        home: SessionPage(
          storage: storage,
          projectId: project.id,
          chooseSavePath: ({
            required String suggestedName,
            required String extension,
            required String typeLabel,
          }) async => exportPath,
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();

    await openActorPanel(tester);
    await addActorThroughPanel(tester, 'A');
    // 角色面板会遮住分镜区标题行的导出按钮，导出前先关闭
    await tester.tap(find.byTooltip('关闭'));
    await tester.pump();
    await tester.pump();

    await tester.tap(find.byTooltip('项目'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    await tester.tap(find.text('导出 XLSX'));
    await tester.pump();

    // 弹出菜单收起动画与真实文件写入都需要事件循环推进，交替等待pump
    for (var attempt = 0; attempt < 200; attempt++) {
      if (File(exportPath).existsSync()) {
        break;
      }
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 20));
    }
    expect(File(exportPath).existsSync(), isTrue);

    final archive = ZipDecoder().decodeBytes(
      File(exportPath).readAsBytesSync(),
    );
    final sheet = utf8.decode(
      archive.findFile('xl/worksheets/sheet1.xml')!.content,
    );
    expect(sheet, contains('A(0.00'));

    // 导出只读草稿，不写盘
    final disk = await storage.loadSession(project.activeSessionId);
    expect(disk.shots.single.stageState.actors, isEmpty);

    // 等导出提示条结束，再重建应用模拟退出重进
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpWidget(StageDesignApp(storage: storage));
    await tester.pump();
    await tester.pump();
    await tester.tap(find.text('导出草稿项目'));
    await tester.pumpAndSettle();
    await openActorPanel(tester);
    expect(find.text('当前分镜还没有角色'), findsOneWidget);
  });

  // ===== v0.3 磁盘异常：损坏会话与损坏项目 =====

  testWidgets('v0.3 会话读取失败时页面提示读取失', (tester) async {
    final failingStorage = _FailingSessionStorage(storage.dataDirectory);
    final failingManager = ProjectManager(failingStorage);
    await failingManager.createProject('损坏会话项目');

    await tester.pumpWidget(StageDesignApp(storage: failingStorage));
    await tester.pump();
    await tester.pump();
    await tester.tap(find.text('损坏会话项目'));
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.textContaining('读取会话失败'), findsOneWidget);
    expect(find.textContaining('文件内容无法解析'), findsOneWidget);
  });
}

/// 会话读取必然失败的存储：用于验证会话文件损坏时的页面提示
class _FailingSessionStorage extends MemoryJsonStorage {
  _FailingSessionStorage(super.dataDirectory);

  @override
  Future<Session> loadSession(String sessionId, {String? projectId, RepairReport? report}) async {
    throw StorageException(
      '文件内容无法解析：sessions/$sessionId.json',
      path: 'sessions/$sessionId.json',
    );
  }
}

/// 页面测试存储：会项目走内存（pump 能同步推进），缩略图写入真实临时目录
/// 以便“保存分镜缩略图”流程能完成 Picture.toImage 与文件写盘
class MemoryJsonStorage extends JsonStorage {
  MemoryJsonStorage(super.dataDirectory);

  ProjectsIndex _index = const ProjectsIndex(projects: []);
  final _projects = <String, Project>{};
  final _sessions = <String, Session>{};

  @override
  Future<ProjectsIndex> loadIndex({RepairReport? report}) async => _index;

  @override
  Future<Project> loadProject(String projectId, {RepairReport? report}) async {
    final project = _projects[projectId];
    if (project == null) {
      throw StorageException('项目不存在：$projectId');
    }
    return project;
  }

  @override
  Future<Session> loadSession(String sessionId, {String? projectId, RepairReport? report}) async {
    final session = _sessions[sessionId];
    if (session == null) {
      throw StorageException('会话不存在：$sessionId');
    }
    return session;
  }

  @override
  Future<void> saveIndex(ProjectsIndex index) async {
    _index = index;
  }

  @override
  Future<void> saveProject(Project project) async {
    _projects[project.id] = project;
  }

  @override
  Future<void> saveSession(Session session) async {
    _sessions[session.id] = session;
  }

  @override
  Future<void> deleteProject(String projectId) async {
    _sessions.removeWhere((_, session) => session.projectId == projectId);
    _projects.remove(projectId);
  }

  @override
  Future<String> saveThumbnail(
    String shotId,
    ThumbnailView view,
    Uint8List bytes,
  ) async {
    final suffix = view == ThumbnailView.top ? 'top' : 'camera';
    final path = 'thumbnails/$shotId-$suffix.png';
    final file = thumbnailFile(path);
    file.parent.createSync(recursive: true);
    file.writeAsBytesSync(bytes);
    return path;
  }

  @override
  Future<bool> thumbnailExists(String path) async =>
      thumbnailFile(path).existsSync();

  @override
  Future<void> deleteThumbnail(String? relativePath) async {
    if (relativePath == null) {
      return;
    }
    // 测试不校验缩略图文件清理：同步尝试删除，文件被占用（Windows errno 32）时静默忽略
    // 避免真实文件 IO 的异步等待拖慢保存尾部，或抛出未捕获异常中断保存
    try {
      final file = thumbnailFile(relativePath);
      if (file.existsSync()) {
        file.deleteSync();
      }
    } on FileSystemException {
      // 忽略：残留文件由启动清理回收，不影响保存流程
    }
  }
}
