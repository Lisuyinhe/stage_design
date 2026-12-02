import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:stage_design/data/json_storage.dart';
import 'package:stage_design/domain/actor.dart';
import 'package:stage_design/domain/position2d.dart';
import 'package:stage_design/domain/session.dart';
import 'package:stage_design/domain/shot.dart';
import 'package:stage_design/domain/stage_state.dart';
import 'package:stage_design/rendering/thumbnail.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final state = StageState(
    viewMode: ViewMode.top,
    actors: [
      Actor(
        id: 'actor_a',
        label: 'A',
        color: '#E4572E',
        position: Position2D(x: 0, z: 0),
        facingDeg: 0,
      ),
    ],
    camera: StageState.empty.camera,
  );

  test('缩略图为 480 宽的 PNG', () async {
    final bytes = await renderShotThumbnail(state);

    expect(bytes.sublist(0, 8), [137, 80, 78, 71, 13, 10, 26, 10]);
    expect(_pngInt(bytes, 16), 480);
    expect(_pngInt(bytes, 20), 360);
    expect(bytes.length, greaterThan(100));
  });

  test('缩略图按舞台格数换算宽深比与参考线', () async {
    final wide = await renderShotThumbnail(
      state,
      stageWidthM: 24,
      stageDepthM: 12,
      stageLengthCells: 6,
      stageWidthCells: 4,
    );
    final coarse = await renderShotThumbnail(
      state,
      stageWidthM: 24,
      stageDepthM: 12,
    );

    expect(_pngInt(wide, 16), 480);
    expect(_pngInt(wide, 20), 240);
    expect(wide, isNot(equals(coarse)));
  });

  test('缩略图按预览画幅输出固定比例尺寸', () async {
    final widescreen = await renderShotThumbnail(state, aspectRatio: 16 / 9);
    final classic = await renderShotThumbnail(state, aspectRatio: 4 / 3);

    expect(_pngInt(widescreen, 16), 480);
    expect(_pngInt(widescreen, 20), 270);
    expect(_pngInt(classic, 16), 480);
    expect(_pngInt(classic, 20), 360);
  });

  group('缩略图存储', () {
    late Directory tempDir;
    late JsonStorage storage;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('stage_design_thumbs_');
      storage = JsonStorage(tempDir);
      await storage.initialize();
    });

    tearDown(() async {
      await tempDir.delete(recursive: true);
    });

    test('按 shotId 保存到 thumbnails 目录且不残留临时文件', () async {
      final bytes = await renderShotThumbnail(state);

      final path = await storage.saveThumbnail('shot_1', ThumbnailView.camera, bytes);

      expect(path, 'thumbnails/shot_1-camera.png');
      expect(await storage.thumbnailExists(path), isTrue);
      expect(await storage.thumbnailFile(path).readAsBytes(), bytes);
      final leftovers = tempDir
          .listSync(recursive: true)
          .whereType<File>()
          .where((file) => file.path.endsWith('.tmp'));
      expect(leftovers, isEmpty);
    });

    test('启动清理删除孤儿缩略图并保留被引用文件', () async {
      await storage.saveThumbnail('shot_1', ThumbnailView.camera, await renderShotThumbnail(state));
      await storage.saveThumbnail('shot_2', ThumbnailView.camera, await renderShotThumbnail(state));
      await storage.saveSession(
        Session(
          id: 'session_1',
          projectId: 'project_1',
          title: 'S1',
          activeShotId: 'shot_1',
          shots: const [
            Shot(
              id: 'shot_1',
              orderIndex: 1,
              title: '开场',
              note: '',
              topThumbnailPath: null,
              cameraThumbnailPath: 'thumbnails/shot_1-camera.png',
              thumbnailView: ThumbnailView.camera,
              stageState: StageState.empty,
            ),
          ],
          messages: const [],
        ),
      );

      final deleted = await storage.cleanupOrphanThumbnails();

      expect(deleted, ['thumbnails/shot_2-camera.png']);
      expect(await storage.thumbnailExists('thumbnails/shot_1-camera.png'), isTrue);
      expect(await storage.thumbnailExists('thumbnails/shot_2-camera.png'), isFalse);
    });

    test('删除不存在的缩略图不抛错', () async {
      await storage.deleteThumbnail('thumbnails/shot_404-camera.png');
      await storage.deleteThumbnail(null);

      expect(await storage.thumbnailExists('thumbnails/shot_404-camera.png'), isFalse);
    });
  });
}

int _pngInt(List<int> bytes, int offset) {
  return (bytes[offset] << 24) |
      (bytes[offset + 1] << 16) |
      (bytes[offset + 2] << 8) |
      bytes[offset + 3];
}
