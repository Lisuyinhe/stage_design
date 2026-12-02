import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart' show RenderImage;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:stage_design/ai/deepseek_config.dart';
import 'package:stage_design/data/json_repair.dart';
import 'package:stage_design/data/json_storage.dart';
import 'package:stage_design/domain/actor.dart';
import 'package:stage_design/domain/camera_solver.dart';
import 'package:stage_design/domain/camera_state.dart';
import 'package:stage_design/domain/position2d.dart';
import 'package:stage_design/domain/project.dart';
import 'package:stage_design/domain/session.dart';
import 'package:stage_design/domain/shot.dart';
import 'package:stage_design/domain/stage_state.dart';
import 'package:stage_design/project_manager.dart';
import 'package:stage_design/rendering/perspective_view.dart';
import 'package:stage_design/session_page.dart';
import 'package:stage_design/tools/shot_tools.dart';

/// 测试用缩略图渲染桩：返回合法最小 PNG 并混入 state 差异，避免依赖 Picture.toImage。
/// 同 widget_test.dart 的 stub 但保证 PNG 可被 Image.file 解码，
/// 让 TC-37 等需要读取 RenderImage 像素的测试能正常工作。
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
  // 1x1 RGBA 合法 PNG。混入 state.hashCode 和时间戳，保证不同 state 或多次调用
  // 都产出不同内容。故意不 await 任何东西，让 stub 同步 complete，
  // 避免 fire-and-forget Future 被 runAsync 捕获前就跑完整条链。
  final hash = state.hashCode;
  final now = DateTime.now().millisecondsSinceEpoch;
  final r = (hash >> 24) & 0xFF;
  final g = (hash >> 16) & 0xFF;
  final b = (hash >> 8) & 0xFF;
  final a = (hash ^ now) & 0xFF;
  return _buildMinimalPng(r, g, b, a);
}

/// 构造 1x1 RGBA 合法 PNG，共约 69 字节。
Uint8List _buildMinimalPng(int r, int g, int b, int a) {
  // PNG signature: 89 50 4E 47 0D 0A 1A 0A
  final signature = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A];
  // IHDR: width=1, height=1, bitDepth=8, colorType=6 (RGBA), compression=0, filter=0, interlace=0
  // 长度 13 + 4(type) + 4(crc) = 21 字节
  final ihdr = <int>[
    0, 0, 0, 13, // length
    0x49, 0x48, 0x44, 0x52, // 'IHDR'
    0, 0, 0, 1, // width
    0, 0, 0, 1, // height
    8, 6, 0, 0, 0, // bitDepth, colorType(RGBA), compression, filter, interlace
  ];
  final ihdrCrc = _crc32([0x49, 0x48, 0x44, 0x52, ...ihdr.sublist(4)]);
  // IDAT: 1 filter byte(0) + 1 RGBA pixel = 5 bytes, zlib 压缩后约 15 字节
  final raw = <int>[0, r, g, b, a]; // filter + RGBA
  final compressed = _zlibCompress(raw);
  final idat = <int>[
    0, 0, 0, compressed.length,
    0x49, 0x44, 0x41, 0x54, // 'IDAT'
    ...compressed,
  ];
  final idatCrc = _crc32([0x49, 0x44, 0x41, 0x54, ...compressed]);
  // IEND
  final iendCrc = _crc32([0x49, 0x45, 0x4E, 0x44]);

  final total = signature.length + ihdr.length + 4 + idat.length + 4 + 12;
  final bytes = Uint8List(total);
  var offset = 0;
  // signature
  bytes.setRange(offset, offset + 8, signature); offset += 8;
  // IHDR
  bytes.setRange(offset, offset + ihdr.length, ihdr); offset += ihdr.length;
  bytes.setRange(offset, offset + 4, _intToBytes(ihdrCrc)); offset += 4;
  // IDAT
  bytes.setRange(offset, offset + idat.length, idat); offset += idat.length;
  bytes.setRange(offset, offset + 4, _intToBytes(idatCrc)); offset += 4;
  // IEND
  bytes.setRange(offset, offset + 8, [0, 0, 0, 0, 0x49, 0x45, 0x4E, 0x44]); offset += 8;
  bytes.setRange(offset, offset + 4, _intToBytes(iendCrc));
  return bytes;
}

List<int> _intToBytes(int value) => [
  (value >> 24) & 0xFF,
  (value >> 16) & 0xFF,
  (value >> 8) & 0xFF,
  value & 0xFF,
];

// CRC32 表与计算
final _crcTable = List<int>.generate(256, (i) {
  var c = i;
  for (var k = 0; k < 8; k++) {
    c = c & 1 != 0 ? 0xEDB88320 ^ (c >> 1) : c >> 1;
  }
  return c & 0xFFFFFFFF;
});

int _crc32(List<int> data) {
  var crc = 0xFFFFFFFF;
  for (final byte in data) {
    crc = _crcTable[(crc ^ byte) & 0xFF] ^ (crc >> 8);
  }
  return (crc ^ 0xFFFFFFFF) & 0xFFFFFFFF;
}

List<int> _zlibCompress(List<int> data) {
  // Dart 内置 zlib：ZLibCodec 会自动添加 2 字节 header + 4 字节 adler32 校验
  return zlib.encode(data);
}

void main() {
  late Directory tempDir;
  late _B18AStorage storage;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('stage_b18a_');
    storage = _B18AStorage(tempDir);
    await storage.initialize();
    ShotToolService.debugRendererOverride = _stubRenderer;
  });

  tearDown(() async {
    ShotToolService.debugRendererOverride = null;
    // Image.file 可能仍持有缩略图文件句柄，Windows 下删除会失败，忽略即可。
    try {
      await tempDir.delete(recursive: true);
    } catch (_) {}
  });

  /// 构造一个含演员与特写机位的会话，保证摄像机视图可求解且与顶视图画面不同。
  Future<Session> sessionWithCloseupActor() async {
    final project = await ProjectManager(storage).createProject('B18A');
    final loaded = await storage.loadSession(project.activeSessionId);
    final first = loaded.shots.single;
    final updated = Session(
      id: loaded.id,
      projectId: loaded.projectId,
      title: loaded.title,
      activeShotId: first.id,
      shots: [
        Shot(
          id: first.id,
          orderIndex: first.orderIndex,
          title: first.title,
          note: first.note,
          topThumbnailPath: first.topThumbnailPath,
          cameraThumbnailPath: first.cameraThumbnailPath,
          thumbnailView: first.thumbnailView,
          stageState: StageState(
            viewMode: ViewMode.camera,
            actors: const [
              Actor(
                id: 'actor_a',
                label: 'A',
                color: '#E4572E',
                position: Position2D(x: 0, z: 0),
                facingDeg: 0,
              ),
            ],
            camera: const CameraState(
              target: CameraTarget(
                type: CameraTargetType.actor,
                actorIds: ['actor_a'],
              ),
              framing: CameraFraming.closeUp,
              angle: CameraAngle.eyeLevel,
              pitchDeg: 5,
              yawDeg: 0,
              distanceM: 1.24,
              fovDeg: 40,
              heightM: 1.6,
              follow: false,
            ),
          ),
        ),
      ],
      messages: loaded.messages,
    );
    await storage.saveSession(updated);
    return updated;
  }

  /// 预生成缩略图：同时生成顶视图与机位视图，并保存会话到磁盘。
  /// ShotCard 默认显示机位视图（thumbnailView = camera），必须保证
  /// cameraThumbnailPath 有值才能让 Image.file 正常渲染。
  /// 返回传入 [mode] 对应视角的 bytes 作为 beforeBytes。
  Future<List<int>> pregenerate(
    WidgetTester tester,
    ShotToolService tools,
    Session session,
    String shotId,
    ViewMode mode,
  ) async {
    late Session current;
    late List<int> resultBytes;
    await tester.runAsync(() async {
      // 先保存顶视图
      final topOutcome = await tools.generateThumbnail(
        session,
        shotId: shotId,
        view: ThumbnailView.top,
        mode: ViewMode.top,
      );
      current = topOutcome.session;
      // 再保存机位视图（ShotCard 默认显示这个）
      final cameraOutcome = await tools.generateThumbnail(
        current,
        shotId: shotId,
        view: ThumbnailView.camera,
        mode: mode,
      );
      current = cameraOutcome.session;
      // 取出请求视角对应的 bytes
      final view = mode == ViewMode.camera
          ? ThumbnailView.camera
          : ThumbnailView.top;
      final path = current.shots.single.thumbnailPathFor(view)!;
      resultBytes = storage.thumbnailFile(path).readAsBytesSync();
    });
    await storage.saveSession(current);
    return resultBytes;
  }

  /// 触发工具栏保存当前分镜并等待磁盘写入完成。
  /// 直接触发 IconButton 的 onPressed，保存同时生成顶视图和摄像机视图。
  /// 等待写入放在 runAsync 中，让 _saveActiveThumbnail 内部的 Picture.toImage
  /// 能在真实事件循环中完成。
  ///
  /// 完成判定基于文件修改时间（而非内容），因为 _saveActiveThumbnail 渲染的画面
  /// 可能与 pregenerate 预生成的完全相同（没改视角时 StageState 引用相同），
  /// 但保存一定会触发放盘，修改时间必定更新。
  Future<void> saveAndWait(
    WidgetTester tester,
    String path,
    List<int> beforeBytes, {
    Future<void> Function()? afterStart,
  }) async {
    final iconButton = tester.widget<IconButton>(
      find.ancestor(
        of: find.byTooltip('保存当前分镜'),
        matching: find.byType(IconButton),
      ),
    );

    // 触发前先记录 poll 目标路径的修改时间（或文件不存在的哨兵时间）。
    // 保存同时生成顶视图和摄像机视图，测试以摄像机视图为主，poll -camera.png。
    // 传入路径可能是旧格式 .png、新格式 -top.png 或 -camera.png。
    final base = path.replaceAll(RegExp(r'-(top|camera)\.png$'), '.png');
    final pollPath = base.replaceAll('.png', '-camera.png');
    final pollFile = storage.thumbnailFile(pollPath);
    final triggerTime = pollFile.existsSync()
        ? pollFile.lastModifiedSync()
        : DateTime.fromMillisecondsSinceEpoch(0);

    iconButton.onPressed?.call();
    await afterStart?.call();

    await tester.runAsync(() async {
      // 先等 mtime 变化（20 轮 = 400ms），Windows 文件系统精度 ~10ms，
      // 短时间内多次写盘可能导致 mtime 没变，fallback 到字节变化判定。
      var mtimeChanged = false;
      for (var i = 0; i < 20; i++) {
        if (pollFile.existsSync() && pollFile.lastModifiedSync().isAfter(triggerTime)) {
          mtimeChanged = true;
          break;
        }
        await Future.delayed(const Duration(milliseconds: 20));
      }
      if (mtimeChanged) {
        await Future.delayed(const Duration(milliseconds: 100));
        return;
      }
      // Fallback：轮询文件字节跟 beforeBytes 不同
      for (var i = 0; i < 500; i++) {
        if (!listEquals(pollFile.readAsBytesSync(), beforeBytes)) {
          await Future.delayed(const Duration(milliseconds: 100));
          return;
        }
        await Future.delayed(const Duration(milliseconds: 20));
      }
      throw StateError('缩略图未在限定时间内更新');
    });
    // 保存完成后的 setState 需要一帧来重建分镜卡片；先让真实事件循环收尾，
    // 避免只等到磁盘写入就读取界面，导致版本号尚未递增。
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    await tester.pump();
  }

  /// 读取当前 Image 实际提交的像素，避免只凭 widget key 判断画面已经刷新。
  Future<Uint8List> visibleImagePixels(WidgetTester tester) async {
    for (var i = 0; i < 100; i++) {
      final renderImage = tester.renderObject<RenderImage>(
        find.byElementPredicate(
          (element) =>
              element is RenderObjectElement &&
              element.renderObject is RenderImage,
        ),
      );
      final image = renderImage.image;
      if (image != null) {
        final data = await tester.runAsync(
          () => image.toByteData(format: ui.ImageByteFormat.rawRgba),
        );
        return data!.buffer.asUint8List();
      }
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump();
    }
    throw StateError('缩略图未在限定时间内完成解码');
  }

  testWidgets('进入旧版本缩略图会话时自动重算并写回当前版本', (tester) async {
    final session = await sessionWithCloseupActor();
    final shotId = session.shots.single.id;
    await pregenerate(
      tester,
      ShotToolService(storage),
      session,
      shotId,
      ViewMode.camera,
    );
    final withThumbnails = await storage.loadSession(session.id);
    await storage.saveSession(
      Session(
        id: withThumbnails.id,
        projectId: withThumbnails.projectId,
        title: withThumbnails.title,
        activeShotId: withThumbnails.activeShotId,
        shots: [
          withThumbnails.shots.single.copyWith(thumbnailVersion: 1),
        ],
        messages: withThumbnails.messages,
      ),
    );

    tester.view.physicalSize = const Size(1600, 1000);
    tester.view.devicePixelRatio = 1.0;
    await tester.pumpWidget(
      MaterialApp(
        home: SessionPage(
          storage: storage,
          projectId: session.projectId,
          configLoader: () => throw const MissingApiKeyException(),
        ),
      ),
    );
    await tester.pump();
    await tester.runAsync(() async {
      for (var i = 0; i < 500; i++) {
        final loaded = await storage.loadSession(session.id);
        if (loaded.shots.single.thumbnailVersion ==
            Shot.currentThumbnailVersion) {
          return;
        }
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      throw StateError('旧缩略图未自动重算');
    });
    await tester.pump();

    final refreshed = await storage.loadSession(session.id);
    expect(
      refreshed.shots.single.thumbnailVersion,
      Shot.currentThumbnailVersion,
    );
  });

  testWidgets('保存摄像机视图缩略图后分镜卡片立即刷新', (tester) async {
    final session = await sessionWithCloseupActor();
    final shotId = session.shots.single.id;
    final tools = ShotToolService(storage);
    final path = 'thumbnails/$shotId.png';
    // 预生成顶视图缩略图，模拟自动补齐后的初始画面。
    final beforeBytes = await pregenerate(
      tester,
      tools,
      session,
      shotId,
      ViewMode.top,
    );
    expect(beforeBytes.length, greaterThan(50));

    tester.view.physicalSize = const Size(1600, 1000);
    tester.view.devicePixelRatio = 1.0;
    await tester.pumpWidget(
      MaterialApp(
        home: SessionPage(
          storage: storage,
          projectId: session.projectId,
          configLoader: () => throw const MissingApiKeyException(),
        ),
      ),
    );
    // 会话加载是同步内存操作，泵两帧让首帧渲染完成。
    await tester.pump();
    await tester.pump();

    final imageBefore = tester.widget<Image>(find.byType(Image));

    await saveAndWait(tester, path, beforeBytes);

    // 磁盘文件已按摄像机视图重写。
    final cameraPath = path.replaceAll('.png', '-camera.png');
    final afterBytes = storage.thumbnailFile(cameraPath).readAsBytesSync();
    expect(listEquals(afterBytes, beforeBytes), isFalse);

    // 分镜卡片的缩略图必须重建并重新加载，否则仍显示旧画面。
    final imageAfter = tester.widget<Image>(find.byType(Image));
    expect(imageAfter.key, isNot(equals(imageBefore.key)));
  });

  testWidgets('保存顶视图缩略图后分镜卡片也立即刷新', (tester) async {
    final session = await sessionWithCloseupActor();
    final shotId = session.shots.single.id;
    final tools = ShotToolService(storage);
    final path = 'thumbnails/$shotId.png';
    // 先写入摄像机视图缩略图作为初始画面，再覆盖为顶视图。
    final beforeBytes = await pregenerate(
      tester,
      tools,
      session,
      shotId,
      ViewMode.camera,
    );

    tester.view.physicalSize = const Size(1600, 1000);
    tester.view.devicePixelRatio = 1.0;
    await tester.pumpWidget(
      MaterialApp(
        home: SessionPage(
          storage: storage,
          projectId: session.projectId,
          configLoader: () => throw const MissingApiKeyException(),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();

    final imageBefore = tester.widget<Image>(find.byType(Image));

    await saveAndWait(tester, path, beforeBytes);

    final topPath = path.replaceAll('.png', '-top.png');
    final afterBytes = storage.thumbnailFile(topPath).readAsBytesSync();
    expect(listEquals(afterBytes, beforeBytes), isFalse);

    final imageAfter = tester.widget<Image>(find.byType(Image));
    expect(imageAfter.key, isNot(equals(imageBefore.key)));
  });

  testWidgets('TC-37 未保存草稿不刷新分镜缩略图，保存后才更新', (tester) async {
    final session = await sessionWithCloseupActor();
    final shotId = session.shots.single.id;
    final tools = ShotToolService(storage);
    final path = 'thumbnails/$shotId-top.png';
    final beforeBytes = await pregenerate(
      tester,
      tools,
      session,
      shotId,
      ViewMode.top,
    );

    tester.view.physicalSize = const Size(1600, 1000);
    tester.view.devicePixelRatio = 1.0;
    await tester.pumpWidget(
      MaterialApp(
        home: SessionPage(
          storage: storage,
          projectId: session.projectId,
          configLoader: () => throw const MissingApiKeyException(),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();

    final savedImage = tester.widget<Image>(find.byType(Image));
    final savedPixels = await visibleImagePixels(tester);
    final savedCamera = session.shots.single.stageState.camera;

    // 拖拽机位只改草稿：分镜条仍显示上次保存的图片、Image key 与实际像素。
    await tester.drag(find.byType(PerspectiveView), const Offset(140, 20));
    await tester.pump();
    await tester.pump();
    final draftImage = tester.widget<Image>(find.byType(Image));
    expect(draftImage.key, equals(savedImage.key));
    expect(listEquals(await visibleImagePixels(tester), savedPixels), isTrue);
    expect(
      listEquals(storage.thumbnailFile(path).readAsBytesSync(), beforeBytes),
      isTrue,
    );
    final disk = await storage.loadSession(session.id);
    expect(disk.shots.single.stageState.camera.yawDeg, savedCamera.yawDeg);
    expect(disk.shots.single.topThumbnailPath, path);

    // 分镜表全屏页同样只读已保存缩略图。
    await tester.tap(find.byTooltip('分镜表全屏'));
    await tester.pumpAndSettle();
    final fullscreenImage = tester.widget<Image>(find.byType(Image));
    expect(fullscreenImage.key, equals(savedImage.key));
    expect(listEquals(await visibleImagePixels(tester), savedPixels), isTrue);
    expect(
      listEquals(storage.thumbnailFile(path).readAsBytesSync(), beforeBytes),
      isTrue,
    );
    Navigator.of(tester.element(find.text('分镜表 · B18A'))).pop();
    await tester.pumpAndSettle();

    // 保存后文件内容与分镜条 Image 都必须更新。
    await saveAndWait(tester, path, beforeBytes);
    final cameraPath = path.replaceAll('-top.png', '-camera.png');
    final afterBytes = storage.thumbnailFile(cameraPath).readAsBytesSync();
    expect(listEquals(afterBytes, beforeBytes), isFalse);
    final savedAgainImage = tester.widget<Image>(find.byType(Image));
    expect(savedAgainImage.key, isNot(equals(savedImage.key)));
    final savedAgainPixels = await visibleImagePixels(tester);
    expect(listEquals(savedAgainPixels, savedPixels), isFalse);

    await tester.tap(find.byTooltip('分镜表全屏'));
    await tester.pumpAndSettle();
    final fullscreenSavedImage = tester.widget<Image>(find.byType(Image));
    expect(fullscreenSavedImage.key, equals(savedAgainImage.key));
    expect(
      listEquals(await visibleImagePixels(tester), savedAgainPixels),
      isTrue,
    );
  });

  testWidgets('TC-37 保存期间已打开的全屏分镜表同步刷新', (tester) async {
    final session = await sessionWithCloseupActor();
    final shotId = session.shots.single.id;
    final tools = ShotToolService(storage);
    final path = 'thumbnails/$shotId-top.png';
    final beforeBytes = await pregenerate(
      tester,
      tools,
      session,
      shotId,
      ViewMode.top,
    );

    tester.view.physicalSize = const Size(1600, 1000);
    tester.view.devicePixelRatio = 1.0;
    await tester.pumpWidget(
      MaterialApp(
        home: SessionPage(
          storage: storage,
          projectId: session.projectId,
          configLoader: () => throw const MissingApiKeyException(),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();

    final savedImage = tester.widget<Image>(find.byType(Image));
    final savedPixels = await visibleImagePixels(tester);
    await tester.drag(find.byType(PerspectiveView), const Offset(140, 20));
    await tester.pump();
    await tester.pump();

    // 保存渲染尚未完成时打开全屏页，保存完成后当前路由也必须换图。
    await saveAndWait(
      tester,
      path,
      beforeBytes,
      afterStart: () async {
        await tester.tap(find.byTooltip('分镜表全屏'));
        await tester.pumpAndSettle();
        expect(find.text('分镜表 · B18A'), findsOneWidget);
      },
    );
    await tester.pumpAndSettle();

    final cameraPath = path.replaceAll('-top.png', '-camera.png');
    expect(
      listEquals(storage.thumbnailFile(cameraPath).readAsBytesSync(), beforeBytes),
      isFalse,
    );
    final savedImageInFullscreen = tester.widget<Image>(find.byType(Image));
    expect(savedImageInFullscreen.key, isNot(equals(savedImage.key)));
    expect(listEquals(await visibleImagePixels(tester), savedPixels), isFalse);
  });

  testWidgets('新建分镜调整视角后仍显示临时缩略图，保存后才更新', (tester) async {
    final session = await sessionWithCloseupActor();
    final firstShotId = session.shots.single.id;
    await pregenerate(
      tester,
      ShotToolService(storage),
      session,
      firstShotId,
      ViewMode.camera,
    );

    tester.view.physicalSize = const Size(1600, 1000);
    tester.view.devicePixelRatio = 1.0;
    await tester.pumpWidget(
      MaterialApp(
        home: SessionPage(
          storage: storage,
          projectId: session.projectId,
          configLoader: () => throw const MissingApiKeyException(),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();

    // 新建分镜：草稿立即补出临时缩略图（写真实文件，但不持久化会话）。
    await tester.tap(find.byTooltip('新建分镜'));
    await tester.pump();
    final thumbnailsDir = Directory('${tempDir.path}/thumbnails');
    late String newPath;
    await tester.runAsync(() async {
      final deadline = DateTime.now().add(const Duration(seconds: 20));
      while (DateTime.now().isBefore(deadline)) {
        final names = thumbnailsDir
            .listSync()
            .whereType<File>()
            .map((file) => file.uri.pathSegments.last)
            .toSet();
        if (names.length > 1) {
          // 新契约下文件名带视图后缀（-top.png / -camera.png），
          // 用 startsWith 排除所有属于 firstShotId 的文件。
          final name = names.firstWhere(
            (item) => !item.startsWith('$firstShotId-'),
          );
          newPath = 'thumbnails/$name';
          return;
        }
        await Future.delayed(const Duration(milliseconds: 20));
      }
      throw StateError('新建分镜的临时缩略图未在限定时间内生成');
    });
    await tester.pump();
    await tester.pump();

    // 新契约下文件名带视图后缀，用正则提取纯 shotId。
    final filename = newPath.substring('thumbnails/'.length);
    final newShotId = filename.replaceAll(RegExp(r'-(top|camera)\.png$'), '');
    Image newShotImage() => tester
        .widgetList<Image>(find.byType(Image))
        .firstWhere(
          (image) => (image.key as ValueKey<String>).value.contains(newShotId),
        );
    final beforeBytes = storage.thumbnailFile(newPath).readAsBytesSync();
    expect(beforeBytes.length, greaterThan(50));
    final beforeImage = newShotImage();

    // 调整视角只改草稿：新建分镜仍显示创建时补出的临时缩略图，不能退回占位图。
    await tester.drag(find.byType(PerspectiveView), const Offset(140, 20));
    await tester.pump();
    await tester.pump();
    expect(find.byKey(beforeImage.key!), findsOneWidget);
    expect(
      listEquals(storage.thumbnailFile(newPath).readAsBytesSync(), beforeBytes),
      isTrue,
    );
    // 会话仍未落盘：磁盘上依旧只有分镜 1。
    expect((await storage.loadSession(session.id)).shots, hasLength(1));

    // 手动保存后才写入会话，并换成本次保存的画面。
    await saveAndWait(tester, newPath, beforeBytes);
    expect(
      listEquals(storage.thumbnailFile(newPath).readAsBytesSync(), beforeBytes),
      isFalse,
    );
    expect((await storage.loadSession(session.id)).shots, hasLength(2));
    expect(newShotImage().key, isNot(equals(beforeImage.key)));
  });
}

/// 同步存储：会话/项目走内存（让 pump 能推进 widget 内部异步），
/// 缩略图同步写入真实临时文件（便于断言文件内容变化，且 Image.file 可加载）。
class _B18AStorage extends JsonStorage {
  _B18AStorage(super.dataDirectory);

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
}
