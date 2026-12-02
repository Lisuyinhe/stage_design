import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:stage_design/actor_panel.dart';
import 'package:stage_design/ai/deepseek_config.dart';
import 'package:stage_design/data/json_repair.dart';
import 'package:stage_design/data/json_storage.dart';
import 'package:stage_design/domain/actor.dart';
import 'package:stage_design/domain/camera_solver.dart';
import 'package:stage_design/domain/project.dart';
import 'package:stage_design/domain/session.dart';
import 'package:stage_design/domain/actor_pose.dart';
import 'package:stage_design/domain/height_tier.dart';
import 'package:stage_design/domain/shot.dart';
import 'package:stage_design/domain/stage_geometry.dart';
import 'package:stage_design/domain/stage_state.dart';
import 'package:stage_design/main.dart';
import 'package:stage_design/project_manager.dart';
import 'package:stage_design/rendering/perspective_view.dart';
import 'package:stage_design/session_page.dart';
import 'package:stage_design/tools/shot_tools.dart';

/// 缩略图渲染桩：跳过 Picture.toImage，只返回合法 PNG 文件头。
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

void main() {
  late Directory tempDir;
  late MemoryJsonStorage storage;
  late ProjectManager manager;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('stage_v04_');
    storage = MemoryJsonStorage(tempDir);
    manager = ProjectManager(storage);
    ShotToolService.debugRendererOverride = _stubRenderer;
    addTearDown(() async {
      ShotToolService.debugRendererOverride = null;
      try {
        await tempDir.delete(recursive: true);
      } catch (_) {}
    });
  });

  /// 桌面窗口尺寸：默认 800×600 会让长工具栏与右键菜单挤压变形。
  void useDesktopSize(WidgetTester tester) {
    tester.view.physicalSize = const Size(1400, 1000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
  }

  /// 清空当前 SnackBar，避免提示排队导致后续断言误判。
  Future<void> clearSnackBars(WidgetTester tester) async {
    ScaffoldMessenger.of(tester.element(find.byType(SessionPage)))
        .clearSnackBars();
    await tester.pump(const Duration(milliseconds: 400));
  }

  /// 创建项目并进入会话页，返回项目对象。
  Future<Project> openSession(
    WidgetTester tester, {
    String name = 'v0.4 项目',
  }) async {
    useDesktopSize(tester);
    final project = await manager.createProject(name);
    await tester.pumpWidget(
      StageDesignApp(
        storage: storage,
        configLoader: () => const DeepSeekConfig(apiKey: 'test-key'),
      ),
    );
    await tester.pump();
    await tester.pump();
    await tester.tap(find.text(name));
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();
    return project;
  }

  Future<void> openActorPanel(WidgetTester tester) async {
    await tester.tap(find.byTooltip('角色'));
    await tester.pump();
    await tester.pump();
  }

  /// 通过角色面板添加一个位于默认中心位置的角色。
  Future<void> addActor(WidgetTester tester, String label) async {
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

  /// 从角色面板底部进入编辑模式。
  Future<void> enterEditMode(WidgetTester tester) async {
    await tester.tap(find.text('编辑模式'));
    await tester.pump();
    await tester.pump();
  }

  /// 打开「项目」菜单并点击指定项。
  Future<void> openProjectMenu(WidgetTester tester, String item) async {
    await tester.tap(find.byTooltip('项目'));
    await tester.pump();
    // 菜单展开动画期间由 AbsorbPointer 拦截点击。
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(find.text(item));
    await tester.pump();
    await tester.pump();
  }

  /// 判断工具栏中指定图标对应的 PopupMenuButton 是否启用。
  bool toolbarMenuEnabled(WidgetTester tester, IconData icon) {
    for (final widget in tester.allWidgets) {
      final typeName = widget.runtimeType.toString();
      if (!typeName.startsWith('PopupMenuButton<')) {
        continue;
      }
      try {
        final widgetIcon = (widget as dynamic).icon;
        if (widgetIcon is Icon && widgetIcon.icon == icon) {
          return (widget as dynamic).enabled as bool;
        }
      } catch (_) {}
    }
    throw StateError('未找到工具栏菜单：$icon');
  }

  /// 轮询磁盘状态，等待异步保存完成。
  Future<void> waitDisk(
    WidgetTester tester,
    Future<bool> Function() check,
  ) async {
    final deadline = DateTime.now().add(const Duration(seconds: 20));
    await tester.runAsync(() async {
      while (DateTime.now().isBefore(deadline)) {
        if (await check()) {
          // 让出事件循环，等待保存尾部（setState、SnackBar）跑完。
          await Future.delayed(const Duration(milliseconds: 100));
          return;
        }
        await Future.delayed(const Duration(milliseconds: 10));
      }
      throw StateError('磁盘状态未在 20 秒内满足');
    });
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
  }

  /// 触发工具栏「保存当前分镜」（顶视图 + 机位视图）。
  Future<void> tapSaveActiveShot(WidgetTester tester) async {
    final iconButton = tester.widget<IconButton>(
      find.ancestor(
        of: find.byTooltip('保存当前分镜'),
        matching: find.byType(IconButton),
      ),
    );
    iconButton.onPressed?.call();
  }

  Actor firstActor(WidgetTester tester) => tester
      .widget<PerspectiveView>(find.byType(PerspectiveView))
      .state
      .actors
      .first;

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

  testWidgets('v0.4 编辑模式：面板底部入口、返回与聊天发送被拦截', (tester) async {
    await openSession(tester, name: '编辑模式项目');
    await openActorPanel(tester);

    expect(find.text('编辑模式'), findsOneWidget);
    await enterEditMode(tester);

    expect(find.text('角色（编辑中）'), findsOneWidget);
    expect(find.text('保存变更'), findsOneWidget);
    expect(find.text('取消'), findsOneWidget);
    // 编辑模式下项目菜单与舞台设置菜单禁用（B-75/B-82）。
    expect(toolbarMenuEnabled(tester, Icons.folder), isFalse);
    expect(toolbarMenuEnabled(tester, Icons.grid_on), isFalse);
    // 保存当前分镜禁用。
    final saveButton = tester.widget<IconButton>(
      find.ancestor(
        of: find.byTooltip('保存当前分镜'),
        matching: find.byType(IconButton),
      ),
    );
    expect(saveButton.onPressed, isNull);

    // 返回项目列表被拦截并提示。
    await tester.tap(find.byIcon(Icons.arrow_back));
    await tester.pump();
    expect(find.text('请先退出编辑模式'), findsWidgets);
    await clearSnackBars(tester);

    // 聊天发送被拦截并提示。
    await tester.enterText(find.byType(TextField).last, '把 A 移到左侧');
    await tester.pump();
    final sendButton = tester.widget<IconButton>(
      find.ancestor(
        of: find.byTooltip('发送'),
        matching: find.byType(IconButton),
      ),
    );
    sendButton.onPressed?.call();
    await tester.pump();
    expect(find.text('请先退出编辑模式'), findsWidgets);

    // 取消退出编辑模式。
    final cancelButton = tester.widget<TextButton>(
      find.widgetWithText(TextButton, '取消'),
    );
    cancelButton.onPressed?.call();
    await tester.pump();
    expect(find.text('角色（编辑中）'), findsNothing);
    expect(find.text('编辑模式'), findsOneWidget);
  });

  testWidgets('v0.4 控制面板：整格步进、格内百分比、保存与撤销', (tester) async {
    await openSession(tester, name: '控制面板项目');
    await openActorPanel(tester);
    await addActor(tester, 'A');
    await enterEditMode(tester);

    // 未选中角色时不显示控制面板。
    expect(find.text('控制面板'), findsNothing);
    await tester.tap(find.byType(Checkbox).first);
    await tester.pump();
    expect(find.text('控制面板'), findsOneWidget);

    final before = firstActor(tester).position;
    void pressIcon(String tooltip) {
      final button = tester.widget<IconButton>(
        find.ancestor(
          of: find.byTooltip(tooltip),
          matching: find.byType(IconButton),
        ),
      );
      button.onPressed?.call();
    }

    Future<void> saveAdjust() async {
      final save = tester.widget<ElevatedButton>(
        find.widgetWithText(ElevatedButton, '保存调整'),
      );
      save.onPressed?.call();
      await tester.pump();
      await tester.pump();
    }

    // X 整格 +1：向右移动一个格宽（4m）。
    pressIcon('向右一格');
    await tester.pump();
    expect(find.text('+1'), findsOneWidget);
    final lockedCheckbox = tester.widget<Checkbox>(find.byType(Checkbox).first);
    expect(lockedCheckbox.onChanged, isNull);
    await saveAdjust();

    var after = firstActor(tester).position;
    expect(after.x - before.x, closeTo(stageCellWidthM, 1e-6));
    expect(after.z, closeTo(before.z, 1e-6));
    expect(find.text('0%'), findsNWidgets(2));
    expect(
      tester.widget<Text>(find.byKey(const ValueKey('ctrl-x-step-value'))).data,
      '0',
    );
    expect(
      tester.widget<Text>(find.byKey(const ValueKey('ctrl-z-step-value'))).data,
      '0',
    );

    await tester.tap(find.byTooltip('撤销（Ctrl+Z）'));
    await tester.pump();
    await tester.pump();
    expect(firstActor(tester).position.x, closeTo(before.x, 1e-6));

    // X 格内 +50%：移动半格（2m）。
    tester.widget<Slider>(find.byType(Slider).at(0)).onChanged!(50);
    await tester.pump();
    expect(find.text('50%'), findsOneWidget);
    await saveAdjust();
    after = firstActor(tester).position;
    expect(after.x - before.x, closeTo(stageCellWidthM * 0.5, 1e-6));

    await tester.tap(find.byTooltip('撤销（Ctrl+Z）'));
    await tester.pump();
    await tester.pump();

    // Z 整格 +1：向前移动一个格深（3m）。
    pressIcon('向前一格');
    await tester.pump();
    await saveAdjust();
    after = firstActor(tester).position;
    expect(after.z - before.z, closeTo(stageCellDepthM, 1e-6));
  });

  testWidgets('v0.5 预览：中键拖拽平移机位、滚轮上近下远、淡灰画布黑边', (tester) async {
    await openSession(tester, name: '预览交互项目');
    final view = tester.widget<PerspectiveView>(find.byType(PerspectiveView));
    expect(view.backgroundColor, const Color(0xFFEDEDED));
    final hasBlackBorder = tester
        .widgetList<DecoratedBox>(find.byType(DecoratedBox))
        .any((box) {
          final decoration = box.decoration;
          return decoration is BoxDecoration &&
              decoration.border is Border &&
              (decoration.border! as Border).top.color ==
                  const Color(0xFF000000);
        });
    expect(hasBlackBorder, isTrue);

    final before = previewSolution(tester);
    final center = tester.getCenter(find.byType(PerspectiveView));
    final gesture = await tester.startGesture(
      center,
      buttons: kMiddleMouseButton,
    );
    await gesture.moveBy(const Offset(80, 0));
    await tester.pump();
    await gesture.up();
    await tester.pump();
    await tester.pump();
    final panned = previewSolution(tester);
    // 中键是平移：画面跟随拖拽方向，向右拖时相机左移，朝向不变。
    expect((panned.yawDeg - before.yawDeg).abs(), lessThan(0.5));
    expect(panned.position.x, lessThan(before.position.x));
    expect(panned.lookAt.x, lessThan(before.lookAt.x));

    final beforeUp = previewSolution(tester);
    final vertical = await tester.startGesture(
      center,
      buttons: kMiddleMouseButton,
    );
    await vertical.moveBy(const Offset(0, -40));
    await tester.pump();
    await vertical.up();
    await tester.pump();
    await tester.pump();
    // 向上拖时画面向上走，相机下移。
    expect(previewSolution(tester).position.y, lessThan(beforeUp.position.y));

    final distance = previewSolution(tester).distanceM;
    await tester.sendEventToBinding(
      PointerScrollEvent(
        position: center,
        scrollDelta: const Offset(0, -120),
        kind: PointerDeviceKind.mouse,
      ),
    );
    await tester.pump();
    await tester.pump();
    final closer = previewSolution(tester).distanceM;
    expect(closer, lessThan(distance));

    await tester.sendEventToBinding(
      PointerScrollEvent(
        position: center,
        scrollDelta: const Offset(0, 120),
        kind: PointerDeviceKind.mouse,
      ),
    );
    await tester.pump();
    await tester.pump();
    expect(previewSolution(tester).distanceM, greaterThan(closer));
  });

  testWidgets('v0.5 控制面板整格数值可双击输入并限制为整数', (tester) async {
    await openSession(tester, name: '整格输入项目');
    await openActorPanel(tester);
    await addActor(tester, 'A');
    await enterEditMode(tester);
    await tester.tap(find.byType(Checkbox).first);
    await tester.pump();

    final zero = find.byKey(const ValueKey('ctrl-x-step-value'));
    await tester.tap(zero);
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tap(zero);
    await tester.pump();
    final gridInput = find.byWidgetPredicate(
      (widget) =>
          widget is TextField && widget.keyboardType == TextInputType.number,
    );
    expect(gridInput, findsOneWidget);

    await tester.enterText(gridInput, '2');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    expect(find.text('+2'), findsOneWidget);

    final plusTwo = find.byKey(const ValueKey('ctrl-x-step-value'));
    await tester.tap(plusTwo);
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tap(plusTwo);
    await tester.pump();
    await tester.enterText(gridInput, 'abc');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    // 非法输入被格式器拦截，提交时保持原值。
    expect(find.text('+2'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 400));
  });

  testWidgets('v0.6 控制面板局部升降：高度滑块保存到分镜', (tester) async {
    await openSession(tester, name: '平台项目');
    await openActorPanel(tester);
    await addActor(tester, 'A');
    await enterEditMode(tester);
    await tester.tap(find.byType(Checkbox).first);
    await tester.pump();

    final sliders = find.byType(Slider);
    expect(sliders, findsNWidgets(4));
    tester.widget<Slider>(sliders.at(3)).onChanged!(0.5);
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('platform-smooth')));
    await tester.pump();
    expect(find.text('0.5m'), findsOneWidget);

    final save = tester.widget<ElevatedButton>(
      find.widgetWithText(ElevatedButton, '保存调整'),
    );
    save.onPressed?.call();
    await tester.pump();
    await tester.pump();

    final actor = firstActor(tester);
    expect(actor.platformHeightM, closeTo(0.5, 1e-9));
    expect(actor.platformSmooth, isTrue);
    expect(actor.platformGroupId, isNotNull);
    expect(find.text('0.5m'), findsOneWidget);
  });

  testWidgets('v0.6 编辑角色属性：身高档位可改并写入档案', (tester) async {
    await openSession(tester, name: '角色属性项目');
    await openActorPanel(tester);
    await addActor(tester, 'A');
    await tester.tap(find.byTooltip('编辑属性'));
    await tester.pumpAndSettle();
    expect(find.text('编辑属性 · A'), findsOneWidget);

    await tester.tap(find.byType(DropdownButtonFormField<HeightTier>).first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('成男 · 180 cm').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('保存'));
    await tester.pump();
    await tester.pump();

    expect(firstActor(tester).heightTier, HeightTier.man180);
  });

  testWidgets('v0.6 编辑角色属性：姿态按当前分镜保存', (tester) async {
    await openSession(tester, name: '角色姿态项目');
    await openActorPanel(tester);
    await addActor(tester, 'A');
    await tester.tap(find.byTooltip('编辑属性'));
    await tester.pumpAndSettle();

    await tester.tap(find.byType(DropdownButtonFormField<ActorPose>).first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('单膝跪地').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('保存'));
    await tester.pump();
    await tester.pump();

    expect(firstActor(tester).pose, ActorPose.kneelingOneKnee);
  });

  testWidgets('v0.6 角色编辑面板可拖动标题移动', (tester) async {
    await openSession(tester, name: '可拖动面板项目');
    await openActorPanel(tester);
    await addActor(tester, 'A');
    await tester.tap(find.byTooltip('编辑属性'));
    await tester.pumpAndSettle();
    final before = tester.getTopLeft(find.byType(AlertDialog));
    await tester.drag(find.text('编辑属性 · A'), const Offset(48, 36));
    await tester.pump();
    final after = tester.getTopLeft(find.byType(AlertDialog));
    expect(after.dx, greaterThan(before.dx));
    expect(after.dy, greaterThan(before.dy));
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
  });

  testWidgets('v0.4 重置子菜单：仅重置镜头恢复机位并保留演员站位', (tester) async {
    final project = await openSession(tester, name: '重置项目');
    await openActorPanel(tester);
    await addActor(tester, 'A');
    // 关闭面板，避免遮挡舞台视图导致拖动命中失败。
    await tester.tap(find.byTooltip('关闭'));
    await tester.pump();
    await tapSaveActiveShot(tester);
    await waitDisk(tester, () async {
      final session = await storage.loadSession(project.activeSessionId);
      final shot = session.shots.single;
      return shot.topThumbnailPath != null && shot.cameraThumbnailPath != null;
    });

    final baselineCamera = previewSolution(tester);
    final actorBefore = firstActor(tester).position;
    await tester.drag(find.byType(PerspectiveView), const Offset(120, 0));
    await tester.pump();
    await tester.pump();

    await tester.tap(find.byTooltip('重置当前分镜'));
    await tester.pumpAndSettle();
    expect(find.text('仅重置镜头'), findsOneWidget);
    expect(find.text('全部重置'), findsOneWidget);
    await tester.tap(find.text('仅重置镜头'));
    await tester.pump();
    await tester.pump();

    expectSolution(previewSolution(tester), baselineCamera);
    // 演员站位不受影响。
    expect(firstActor(tester).position.x, closeTo(actorBefore.x, 1e-6));
    expect(firstActor(tester).position.z, closeTo(actorBefore.z, 1e-6));
  });

  testWidgets('v0.4 保存项目：全部分镜写入双视角缩略图并清空撤销栈', (tester) async {
    final project = await openSession(tester, name: '保存项目');
    await tester.tap(find.byTooltip('新建分镜'));
    await tester.pump();
    await tester.pump();
    await tester.tap(find.byTooltip('新建分镜'));
    await tester.pump();
    await tester.pump();

    await openProjectMenu(tester, '保存项目（全部分镜）');
    await waitDisk(tester, () async {
      final session = await storage.loadSession(project.activeSessionId);
      return session.shots.length == 3 &&
          session.shots.every(
            (shot) =>
                shot.topThumbnailPath != null &&
                shot.cameraThumbnailPath != null,
          );
    });

    expect(find.text('已保存 3 个分镜'), findsOneWidget);
    // 保存项目后撤销栈清空（B-81）。
    final undoButton = tester.widget<IconButton>(
      find.ancestor(
        of: find.byTooltip('撤销（Ctrl+Z）'),
        matching: find.byType(IconButton),
      ),
    );
    expect(undoButton.onPressed, isNull);
  });

  testWidgets('v0.4 另存为：复制缩略图、清空聊天并保留原项目', (tester) async {
    final project = await openSession(tester, name: '原项目');
    await openProjectMenu(tester, '保存项目（全部分镜）');
    await waitDisk(tester, () async {
      final session = await storage.loadSession(project.activeSessionId);
      return session.shots.every(
        (shot) =>
            shot.topThumbnailPath != null && shot.cameraThumbnailPath != null,
      );
    });

    // 清空保存提示，避免另存为提示排队延迟显示。
    await clearSnackBars(tester);

    await openProjectMenu(tester, '另存为…');
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('另存为新项目'), findsOneWidget);
    await tester.enterText(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(TextField),
      ),
      '原项目 副本',
    );
    await tester.tap(find.text('另存为'));
    await tester.pump();
    await waitDisk(
      tester,
      () async => (await storage.loadIndex()).projects.length == 2,
    );
    final index = await storage.loadIndex();
    final original = index.projects.firstWhere((item) => item.name == '原项目');
    final copy = index.projects.firstWhere((item) => item.name == '原项目 副本');
    expect(original.id, project.id);
    expect(copy.id, isNot(project.id));

    final copyProject = await storage.loadProject(copy.id);
    final copySession = await storage.loadSession(copyProject.activeSessionId);
    expect(copySession.shots, hasLength(1));
    final shot = copySession.shots.single;
    expect(shot.topThumbnailPath, isNotNull);
    expect(shot.cameraThumbnailPath, isNotNull);
    expect(copySession.messages, isEmpty);
    // 副本缩略图文件真实存在（文件 IO 用同步接口，避免 fake async 下挂起）。
    expect(storage.thumbnailFile(shot.topThumbnailPath!).existsSync(), isTrue);
    expect(
      storage.thumbnailFile(shot.cameraThumbnailPath!).existsSync(),
      isTrue,
    );
    // 原项目的缩略图未被移动。
    final originalSession = await storage.loadSession(project.activeSessionId);
    expect(
      storage
          .thumbnailFile(originalSession.shots.single.topThumbnailPath!)
          .existsSync(),
      isTrue,
    );
  });

  testWidgets('v0.4 分镜卡片右键切换缩略图显示偏好并持久化', (tester) async {
    final project = await openSession(tester, name: '显示偏好');
    await openProjectMenu(tester, '保存项目（全部分镜）');
    await waitDisk(tester, () async {
      final session = await storage.loadSession(project.activeSessionId);
      final shot = session.shots.single;
      return shot.topThumbnailPath != null && shot.cameraThumbnailPath != null;
    });
    expect(
      (await storage.loadSession(project.activeSessionId))
          .shots
          .single
          .thumbnailView,
      ThumbnailView.camera,
    );

    await tester.tap(find.text('第 1 帧'), buttons: kSecondaryButton);
    await tester.pumpAndSettle();
    // 右键菜单靠近窗口底部时部分菜单项会被裁剪，直接让菜单路由返回选中值。
    Navigator.of(tester.element(find.text('显示顶视图缩略图'))).pop('view_top');
    await tester.pumpAndSettle();
    await waitDisk(tester, () async {
      return (await storage.loadSession(project.activeSessionId))
              .shots
              .single
              .thumbnailView ==
          ThumbnailView.top;
    });

    // 切回机位视图。
    await tester.tap(find.text('第 1 帧'), buttons: kSecondaryButton);
    await tester.pumpAndSettle();
    Navigator.of(tester.element(find.text('显示机位视图缩略图'))).pop('view_camera');
    await tester.pumpAndSettle();
    await waitDisk(tester, () async {
      return (await storage.loadSession(project.activeSessionId))
              .shots
              .single
              .thumbnailView ==
          ThumbnailView.camera;
    });
  });

  testWidgets('v0.4 Ctrl+Shift+Z 不触发重做', (tester) async {
    await openSession(tester, name: '快捷键项目');
    // Shortcuts 仅包裹页面主体，焦点需落在分镜卡片上按键才会冒泡。
    Focus.of(tester.element(find.text('第 1 帧').first)).requestFocus();
    await tester.pump();
    final baseline = previewSolution(tester);
    await tester.drag(find.byType(PerspectiveView), const Offset(120, 0));
    await tester.pump();
    await tester.pump();

    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyZ);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump();
    expectSolution(previewSolution(tester), baseline);

    // Ctrl+Shift+Z 不应触发重做，画面保持撤销后的状态。
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyZ);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump();
    expectSolution(previewSolution(tester), baseline);
  });

  testWidgets('v0.4 工具栏：舞台设置合并入口，编辑模式下禁用', (tester) async {
    await openSession(tester, name: '工具栏项目');

    expect(find.byTooltip('舞台设置'), findsOneWidget);
    expect(find.byTooltip('舞台尺寸'), findsNothing);
    expect(find.byTooltip('选择画幅'), findsNothing);
    // 编辑入口只在角色面板底部，工具栏不再重复提供。
    expect(find.byTooltip('进入编辑模式'), findsNothing);
    expect(toolbarMenuEnabled(tester, Icons.grid_on), isTrue);

    await openActorPanel(tester);
    await enterEditMode(tester);
    expect(toolbarMenuEnabled(tester, Icons.grid_on), isFalse);

    // 退出后恢复可用。
    await tester.tap(find.text('取消'));
    await tester.pump();
    expect(toolbarMenuEnabled(tester, Icons.grid_on), isTrue);
  });

  testWidgets('v0.4 关闭角色面板退出编辑模式，未保存时提示确认', (tester) async {
    await openSession(tester, name: '面板编辑项目');
    await openActorPanel(tester);
    await addActor(tester, 'A');
    await enterEditMode(tester);

    // 无未保存调整：关闭面板直接退出编辑模式。
    await tester.tap(find.byTooltip('关闭'));
    await tester.pumpAndSettle();
    expect(find.text('角色（编辑中）'), findsNothing);
    await openActorPanel(tester);
    expect(find.text('编辑模式'), findsOneWidget);

    // 再次进入编辑模式并产生未保存的滑块调整。
    await enterEditMode(tester);
    await tester.tap(find.byType(Checkbox).first);
    await tester.pump();
    tester
        .widget<IconButton>(
          find.ancestor(
            of: find.byTooltip('向右一格'),
            matching: find.byType(IconButton),
          ),
        )
        .onPressed
        ?.call();
    await tester.pump();

    // 关闭面板提示「编辑模式尚未保存」；取消后保持编辑模式。
    await tester.tap(find.byTooltip('关闭'));
    await tester.pumpAndSettle();
    expect(find.text('编辑模式尚未保存'), findsOneWidget);
    await tester.tap(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.widgetWithText(TextButton, '取消'),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('角色（编辑中）'), findsOneWidget);

    // 确认退出：退出编辑模式并丢弃滑块调整。
    await tester.tap(find.byTooltip('关闭'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('退出编辑模式'));
    await tester.pumpAndSettle();
    expect(find.text('角色（编辑中）'), findsNothing);
    await openActorPanel(tester);
    expect(find.text('编辑模式'), findsOneWidget);
  });

  testWidgets('v0.4 角色面板全选与清空按钮', (tester) async {
    await openSession(tester, name: '全选项目');
    await openActorPanel(tester);
    await addActor(tester, 'A');
    await addActor(tester, 'B');

    // 全选：删除按钮计数为 2。
    await tester.tap(find.text('全选'));
    await tester.pump();
    expect(find.text('删除所选（2）'), findsOneWidget);

    // 清空：计数回到 0，按钮不可用。
    await tester.tap(find.text('清空'));
    await tester.pump();
    final removeButton = tester.widget<FilledButton>(
      find.widgetWithText(FilledButton, '删除所选（0）'),
    );
    expect(removeButton.onPressed, isNull);
  });
}

/// 页面测试存储：会话/项目走内存（让 pump 能同步推进），缩略图写入真实临时目录。
/// 复制自 widget_test.dart，并补充 copyThumbnail 的同步实现，避免 fake async 下挂起。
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
  Future<Session> loadSession(
    String sessionId, {
    String? projectId,
    RepairReport? report,
  }) async {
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
  Future<String> copyThumbnail(
    String fromRelativePath,
    String toRelativePath,
  ) async {
    final source = thumbnailFile(fromRelativePath);
    if (!source.existsSync()) {
      return toRelativePath;
    }
    final target = thumbnailFile(toRelativePath);
    target.parent.createSync(recursive: true);
    source.copySync(target.path);
    return toRelativePath;
  }

  @override
  Future<void> deleteThumbnail(String? relativePath) async {
    if (relativePath == null) {
      return;
    }
    try {
      final file = thumbnailFile(relativePath);
      if (file.existsSync()) {
        file.deleteSync();
      }
    } on FileSystemException {
      // 忽略：残留文件由启动清理回收，不影响保存流程。
    }
  }
}
