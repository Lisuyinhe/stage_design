import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:stage_design/actor_panel.dart';
import 'package:stage_design/data/json_repair.dart';
import 'package:stage_design/data/json_storage.dart';
import 'package:stage_design/domain/app_settings.dart';
import 'package:stage_design/domain/camera_solver.dart';
import 'package:stage_design/domain/height_tier.dart';
import 'package:stage_design/domain/project.dart';
import 'package:stage_design/domain/session.dart';
import 'package:stage_design/domain/shot.dart';
import 'package:stage_design/domain/stage_geometry.dart';
import 'package:stage_design/domain/stage_state.dart';
import 'package:stage_design/main.dart';
import 'package:stage_design/project_manager.dart';
import 'package:stage_design/rendering/background_image.dart';
import 'package:stage_design/rendering/perspective_view.dart';
import 'package:stage_design/rendering/top_view.dart';
import 'package:stage_design/session_page.dart';
import 'package:stage_design/tools/shot_tools.dart';

import '../support/test_images.dart';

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
  late Uint8List pngBytes;
  late ui.Image backgroundImage;

  setUpAll(() async {
    pngBytes = await onePixelPng();
    backgroundImage = await decodeBackgroundImage(pngBytes);
  });

  tearDownAll(() {
    backgroundImage.dispose();
  });

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('stage_v05_');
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

  void useDesktopSize(WidgetTester tester) {
    tester.view.physicalSize = const Size(1400, 1000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
  }

  Future<Project> openSession(
    WidgetTester tester, {
    String name = 'v0.5 项目',
  }) async {
    useDesktopSize(tester);
    final project = await manager.createProject(name);
    await tester.pumpWidget(StageDesignApp(storage: storage));
    await tester.pump();
    await tester.pump();
    await tester.tap(find.text(name));
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();
    return project;
  }

  Future<void> switchToTopView(WidgetTester tester) async {
    await tester.tap(find.byTooltip('切换视图'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(find.text('顶视图'));
    await tester.pump();
    await tester.pump();
  }

  Future<void> openStageMenu(WidgetTester tester, String item) async {
    await tester.tap(find.byTooltip('舞台设置'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(find.text(item));
    await tester.pump();
    await tester.pump();
  }

  Future<void> openProjectMenu(WidgetTester tester, String item) async {
    await tester.tap(find.byTooltip('项目'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(find.text(item));
    await tester.pump();
    await tester.pump();
  }

  Future<void> waitFor(
    WidgetTester tester,
    Future<bool> Function() check,
  ) async {
    final deadline = DateTime.now().add(const Duration(seconds: 15));
    while (DateTime.now().isBefore(deadline)) {
      final done = await tester.runAsync(check) ?? false;
      if (done) {
        await tester.pump();
        return;
      }
      await tester.pump(const Duration(milliseconds: 50));
    }
    throw StateError('等待条件超时');
  }

  Future<void> pumpSessionPage(
    WidgetTester tester,
    Project project, {
    required String backgroundPath,
  }) async {
    useDesktopSize(tester);
    await tester.pumpWidget(
      MaterialApp(
        home: SessionPage(
          storage: storage,
          projectId: project.id,
          chooseBackgroundPath: () async => backgroundPath,
          backgroundDecoder: (bytes) async => backgroundImage.clone(),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
  }

  Future<void> pumpReal(WidgetTester tester) async {
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    });
    await tester.pump();
  }

  testWidgets('v0.5 背景图：导入后保存为正式文件，移除后旧文件删除', (tester) async {
    final project = await manager.createProject('背景项目');
    final source = File(p.join(tempDir.path, 'background.png'));
    source.writeAsBytesSync(pngBytes);
    await pumpSessionPage(tester, project, backgroundPath: source.path);

    await openStageMenu(tester, '导入背景图…');
    await pumpReal(tester);
    expect(find.text('背景图适配方式'), findsOneWidget);
    await tester.tap(find.text('拉伸铺满'));
    await tester.pump();
    await tester.tap(find.text('导入'));
    await tester.pump();
    await waitFor(
      tester,
      () async =>
          storage.backgroundFiles.keys.any((path) => path.endsWith('.tmp')),
    );
    expect(find.text('背景图已导入（未保存）'), findsWidgets);

    await tester.tap(find.byTooltip('保存当前分镜'));
    await tester.pump();
    await waitFor(
      tester,
      () async =>
          (await storage.loadProject(project.id)).backgroundPath?.endsWith(
            '.tmp',
          ) ==
          false,
    );
    final saved = await storage.loadProject(project.id);
    expect(saved.backgroundPath, isNotNull);
    expect(saved.backgroundFit, BackgroundFit.stretch);
    expect(storage.backgroundFiles.containsKey(saved.backgroundPath), isTrue);
    expect(saved.backgroundPath, endsWith('.png'));

    await openStageMenu(tester, '移除背景图');
    await tester.pump();
    await tester.tap(find.byTooltip('保存当前分镜'));
    await tester.pump();
    await waitFor(
      tester,
      () async => (await storage.loadProject(project.id)).backgroundPath == null,
    );
    expect(storage.backgroundFiles.containsKey(saved.backgroundPath), isFalse);
  });

  testWidgets('v0.5 背景图：未保存退出删除暂存文件，项目配置不变', (tester) async {
    final project = await manager.createProject('背景退出项目');
    final source = File(p.join(tempDir.path, 'background2.png'));
    source.writeAsBytesSync(pngBytes);
    await pumpSessionPage(tester, project, backgroundPath: source.path);

    await openStageMenu(tester, '导入背景图…');
    await pumpReal(tester);
    await tester.tap(find.text('导入'));
    await tester.pump();
    await waitFor(
      tester,
      () async =>
          storage.backgroundFiles.keys.any((path) => path.endsWith('.tmp')),
    );

    await tester.tap(find.byIcon(Icons.arrow_back));
    await tester.pump();
    expect(find.text('存在未保存改动'), findsOneWidget);
    await tester.tap(find.text('放弃未保存改动并退出'));
    await tester.pump();
    await tester.pump();
    await waitFor(tester, () async => storage.backgroundFiles.isEmpty);
    expect((await storage.loadProject(project.id)).backgroundPath, isNull);
  });

  testWidgets('v0.5 行列号默认值：设置关闭时进入会话不显示，工具栏开关可切换', (tester) async {
    storage.settings = const AppSettings(showAxisAndCellLabels: false);
    await openSession(tester, name: '行列号项目');
    final camera = tester.widget<PerspectiveView>(find.byType(PerspectiveView));
    expect(camera.showAxis, isFalse);
    expect(camera.showCellLabels, isFalse);
    await switchToTopView(tester);

    final top = tester.widget<TopView>(find.byType(TopView));
    expect(top.showCellLabels, isFalse);

    await tester.tap(find.byTooltip('坐标轴 / 行列号'));
    await tester.pump();

    final toggled = tester.widget<TopView>(find.byType(TopView));
    expect(toggled.showCellLabels, isTrue);
    await tester.tap(find.byTooltip('切换视图'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(find.text('摄像机视图'));
    await tester.pump();
    final cameraToggled = tester.widget<PerspectiveView>(
      find.byType(PerspectiveView),
    );
    expect(cameraToggled.showAxis, isTrue);
    expect(cameraToggled.showCellLabels, isTrue);
  });

  testWidgets('v0.5 行列号默认值：设置开启时进入会话即显示', (tester) async {
    storage.settings = const AppSettings(showAxisAndCellLabels: true);
    await openSession(tester, name: '行列号默认项目');
    final camera = tester.widget<PerspectiveView>(find.byType(PerspectiveView));
    expect(camera.showAxis, isTrue);
    expect(camera.showCellLabels, isTrue);
    await switchToTopView(tester);

    final top = tester.widget<TopView>(find.byType(TopView));
    expect(top.showCellLabels, isTrue);
  });

  testWidgets('v0.5 背景图：保存项目提交背景，替换后旧文件删除', (tester) async {
    final project = await manager.createProject('背景替换项目');
    final first = File(p.join(tempDir.path, 'first.png'));
    final second = File(p.join(tempDir.path, 'second.png'));
    first.writeAsBytesSync(pngBytes);
    second.writeAsBytesSync(pngBytes);
    var current = first.path;
    useDesktopSize(tester);
    await tester.pumpWidget(
      MaterialApp(
        home: SessionPage(
          storage: storage,
          projectId: project.id,
          chooseBackgroundPath: () async => current,
          backgroundDecoder: (bytes) async => backgroundImage.clone(),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    await openStageMenu(tester, '导入背景图…');
    await pumpReal(tester);
    await tester.tap(find.text('导入'));
    await tester.pump();
    await waitFor(
      tester,
      () async =>
          storage.backgroundFiles.keys.any((path) => path.endsWith('.tmp')),
    );
    await openProjectMenu(tester, '保存项目（全部分镜）');
    await waitFor(
      tester,
      () async =>
          (await storage.loadProject(project.id)).backgroundPath?.endsWith(
            '.tmp',
          ) ==
          false,
    );
    final firstPath = (await storage.loadProject(project.id)).backgroundPath;
    expect(storage.backgroundFiles.containsKey(firstPath), isTrue);
    expect(
      tester.widget<PerspectiveView>(find.byType(PerspectiveView)).backgroundImage,
      isNotNull,
    );

    current = second.path;
    await openStageMenu(tester, '替换背景图…');
    await pumpReal(tester);
    await tester.tap(find.text('导入'));
    await tester.pump();
    await openProjectMenu(tester, '保存项目（全部分镜）');
    await waitFor(
      tester,
      () async {
        final path = (await storage.loadProject(project.id)).backgroundPath;
        return path != null && path != firstPath && !path.endsWith('.tmp');
      },
    );
    final secondPath = (await storage.loadProject(project.id)).backgroundPath;
    expect(storage.backgroundFiles.containsKey(firstPath), isFalse);
    expect(storage.backgroundFiles.containsKey(secondPath), isTrue);
  });

  testWidgets('v0.5 背景图：超过 10 MiB 拒绝导入', (tester) async {
    final project = await manager.createProject('大背景项目');
    final large = File(p.join(tempDir.path, 'large.png'));
    large.writeAsBytesSync(Uint8List(10 * 1024 * 1024 + 1));
    await pumpSessionPage(tester, project, backgroundPath: large.path);
    await openStageMenu(tester, '导入背景图…');
    await tester.pump();
    expect(find.text('背景图不能超过 10 MiB'), findsOneWidget);
    expect(storage.backgroundFiles, isEmpty);
  });

  testWidgets('v0.5 方向偏好：添加角色的左前按设置映射为物理右前', (tester) async {
    StageArea? captured;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ActorPanel(
            actors: const [],
            geometry: const StageGeometry(),
            onClose: () {},
            onDragUpdate: (_) {},
            onAdd: ({
              required String name,
              required StageArea area,
              required HeightTier heightTier,
              required String color,
            }) async {
              captured = area;
              return null;
            },
            onRemove: (_) async {},
            isEditMode: false,
            onEnterEditMode: () {},
            onConfirmEdit: () {},
            onCancelEdit: () {},
            direction: const DirectionPreference(
              leftRightReversed: true,
              frontBackReversed: true,
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('添加角色'));
    await tester.pump();
    await tester.enterText(find.byType(TextField), 'A');
    await tester.tap(find.text('左前'));
    await tester.pump();
    await tester.tap(find.text('添加'));
    await tester.pump();
    await tester.pump();
    expect(captured, StageArea.upstageRight);
  });
}

/// 页面测试存储：项目/会话/设置走内存，缩略图写入真实临时目录。
class MemoryJsonStorage extends JsonStorage {
  MemoryJsonStorage(super.dataDirectory);

  ProjectsIndex _index = const ProjectsIndex(projects: []);
  final _projects = <String, Project>{};
  final _sessions = <String, Session>{};
  final backgroundFiles = <String, Uint8List>{};
  AppSettings settings = AppSettings.defaults;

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
    backgroundFiles.removeWhere(
      (path, _) => path.startsWith('backgrounds/$projectId-'),
    );
  }

  @override
  Future<String> stageBackground({
    required String projectId,
    required File source,
    required String extension,
  }) async {
    final path =
        'backgrounds/$projectId-bg${backgroundFiles.length}.${extension.toLowerCase()}.tmp';
    backgroundFiles[path] = source.readAsBytesSync();
    return path;
  }

  @override
  Future<String> commitBackground(String tempRelativePath) async {
    final finalPath = tempRelativePath.substring(
      0,
      tempRelativePath.length - '.tmp'.length,
    );
    final bytes = backgroundFiles.remove(tempRelativePath);
    if (bytes != null) {
      backgroundFiles[finalPath] = bytes;
    }
    return finalPath;
  }

  @override
  Future<void> rollbackBackground({
    required String tempRelativePath,
    required String finalRelativePath,
  }) async {
    final bytes = backgroundFiles.remove(finalRelativePath);
    if (bytes != null) {
      backgroundFiles[tempRelativePath] = bytes;
    }
  }

  @override
  Future<void> deleteBackground(String? relativePath) async {
    if (relativePath != null) {
      backgroundFiles.remove(relativePath);
    }
  }

  @override
  Future<Uint8List> readBackgroundBytes(String relativePath) async {
    final bytes = backgroundFiles[relativePath];
    if (bytes == null) {
      throw StorageException('背景图不存在：$relativePath');
    }
    return bytes;
  }

  @override
  Future<bool> backgroundExists(String relativePath) async =>
      backgroundFiles.containsKey(relativePath);

  @override
  Future<String?> copyBackground({
    required String sourceRelativePath,
    required String projectId,
  }) async {
    final bytes = backgroundFiles[sourceRelativePath];
    if (bytes == null) {
      return null;
    }
    final extension = sourceRelativePath.split('.').last;
    final path =
        'backgrounds/$projectId-bg${backgroundFiles.length}.$extension';
    backgroundFiles[path] = Uint8List.fromList(bytes);
    return path;
  }

  @override
  Future<AppSettings> loadSettings() async => settings;

  @override
  Future<void> saveSettings(AppSettings value) async {
    settings = value;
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
      // 忽略：残留文件由启动清理回收。
    }
  }
}
