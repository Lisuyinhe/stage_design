import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import '../domain/camera_solver.dart';
import '../domain/platform_geometry.dart';
import '../domain/project.dart';
import '../domain/stage_geometry.dart';
import '../domain/stage_state.dart';
import 'perspective_view.dart';
import 'top_view.dart';

/// 缩略图固定宽度，高度按舞台宽深比计算。
const int defaultThumbnailWidth = 480;

/// 将分镜的舞台状态离屏渲染为 PNG：默认顶视图，传入机位解时渲染摄像机视图。
/// 传入 [aspectRatio] 时按该画幅输出高度，否则高度沿用舞台宽深比。
Future<Uint8List> renderShotThumbnail(
  StageState state, {
  double stageWidthM = defaultStageWidthM,
  double stageDepthM = defaultStageDepthM,
  int stageLengthCells = defaultStageLengthCells,
  int stageWidthCells = defaultStageWidthCells,
  int width = defaultThumbnailWidth,
  double? aspectRatio,
  CameraSolution? solution,
  ui.Image? backgroundImage,
  BackgroundFit backgroundFit = BackgroundFit.keepRatio,
  bool showAxis = false,
  bool showCellLabels = true,
}) async {
  final height = aspectRatio == null
      ? (width * stageDepthM / stageWidthM).round()
      : (width / aspectRatio).round();
  final size = Size(width.toDouble(), height.toDouble());
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  canvas.drawRect(Offset.zero & size, Paint()..color = const Color(0xFFFFFFFF));

  if (solution != null) {
    PerspectivePainter(
      scene: PerspectiveScene(
        size: size,
        solution: solution,
        actors: state.actors,
      ),
      stageWidthM: stageWidthM,
      stageDepthM: stageDepthM,
      lengthCells: stageLengthCells,
      widthCells: stageWidthCells,
      paintLabels: true,
      backgroundImage: backgroundImage,
      backgroundFit: backgroundFit,
      showAxis: showAxis,
      showCellLabels: showCellLabels,
      platformParts: layoutPlatforms(state.actors).parts,
    ).paint(canvas, size);
  } else {
    final camera = TopViewCamera.fromState(
      camera: state.camera,
      actors: state.actors,
      aspectRatio: size.width / size.height,
    );
    final projection = TopViewProjection.fit(
      size: size,
      stageWidthM: stageWidthM,
      stageDepthM: stageDepthM,
      padding: 16,
      extraPoints: [camera.position],
    );
    TopViewPainter(
      state: state,
      projection: projection,
      camera: camera,
      showGrid: true,
      lengthCells: stageLengthCells,
      widthCells: stageWidthCells,
      showCellLabels: showCellLabels,
    ).paint(canvas, size);
  }

  final picture = recorder.endRecording();
  final image = await picture.toImage(width, height);
  final data = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  picture.dispose();
  if (data == null) {
    throw StateError('缩略图编码失败');
  }
  return data.buffer.asUint8List();
}
