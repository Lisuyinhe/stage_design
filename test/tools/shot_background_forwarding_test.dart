import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:stage_design/data/json_storage.dart';
import 'package:stage_design/domain/camera_solver.dart';
import 'package:stage_design/domain/project.dart';
import 'package:stage_design/domain/session.dart';
import 'package:stage_design/domain/shot.dart';
import 'package:stage_design/domain/stage_state.dart';
import 'package:stage_design/project_manager.dart';
import 'package:stage_design/rendering/background_image.dart';
import 'package:stage_design/tools/shot_tools.dart';

import '../support/test_images.dart';

void main() {
  late Directory tempDir;
  late JsonStorage storage;
  late Session session;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('stage_shot_bg_');
    storage = JsonStorage(tempDir);
    await storage.initialize();
    final project = await ProjectManager(storage).createProject('背景缩略图项目');
    session = await storage.loadSession(project.activeSessionId);
  });

  tearDown(() async {
    try {
      await tempDir.delete(recursive: true);
    } catch (_) {}
  });

  test('生成缩略图时把背景与行列号参数传给渲染器', () async {
    final image = await decodeBackgroundImage(await onePixelPng());
    final tools = ShotToolService(
      storage,
      backgroundImage: image,
      backgroundFit: BackgroundFit.stretch,
    );
    final previous = ShotToolService.debugRendererOverride;
    ui.Image? capturedImage;
    BackgroundFit? capturedFit;
    bool? capturedAxis;
    bool? capturedLabels;
    ShotToolService.debugRendererOverride = (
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
      capturedImage = backgroundImage;
      capturedFit = backgroundFit;
      capturedAxis = showAxis;
      capturedLabels = showCellLabels;
      return Uint8List.fromList(const [137, 80, 78, 71, 13, 10, 26, 10]);
    };
    try {
      final outcome = await tools.generateThumbnail(
        session,
        view: ThumbnailView.camera,
      );
      expect(outcome.result.ok, isTrue);
    } finally {
      ShotToolService.debugRendererOverride = previous;
      image.dispose();
    }

    expect(capturedImage, same(image));
    expect(capturedFit, BackgroundFit.stretch);
    expect(capturedAxis, isFalse);
    expect(capturedLabels, isTrue);
  });
}
