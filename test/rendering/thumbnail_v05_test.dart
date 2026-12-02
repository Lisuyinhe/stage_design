import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter_test/flutter_test.dart';
import 'package:stage_design/domain/actor.dart';
import 'package:stage_design/domain/camera_solver.dart';
import 'package:stage_design/domain/camera_state.dart';
import 'package:stage_design/domain/position2d.dart';
import 'package:stage_design/domain/project.dart';
import 'package:stage_design/domain/stage_state.dart';
import 'package:stage_design/rendering/background_image.dart';
import 'package:stage_design/rendering/thumbnail.dart';
import 'package:stage_design/tools/stage_tools.dart';

import '../support/test_images.dart';

void main() {
  test('机位缩略图传入背景后画面变化，顶视图忽略背景', () async {
    final image = await decodeBackgroundImage(await onePixelPng());
    final state = StageState.empty;
    final solution = StageToolService().solveCamera(state);
    expect(solution, isNotNull);

    final cameraWithout = await renderShotThumbnail(
      state,
      solution: solution,
      width: 160,
      aspectRatio: 16 / 9,
      showCellLabels: false,
    );
    final cameraWith = await renderShotThumbnail(
      state,
      solution: solution,
      width: 160,
      aspectRatio: 16 / 9,
      backgroundImage: image,
      backgroundFit: BackgroundFit.stretch,
      showCellLabels: false,
    );
    expect(listEquals(cameraWithout, cameraWith), isFalse);

    final topWithout = await renderShotThumbnail(
      state,
      width: 160,
      aspectRatio: 16 / 9,
      showCellLabels: false,
    );
    final topWith = await renderShotThumbnail(
      state,
      width: 160,
      aspectRatio: 16 / 9,
      backgroundImage: image,
      backgroundFit: BackgroundFit.stretch,
      showCellLabels: false,
    );
    expect(listEquals(topWithout, topWith), isTrue);

    image.dispose();
  });

  test('机位贴近舞台、背景只可见一部分时仍绘制背景', () async {
    final image = await decodeBackgroundImage(await onePixelPng());
    final solution = const CameraSolver().solve(
      target: const CameraTarget(type: CameraTargetType.stage),
      actors: const [],
      framing: CameraFraming.custom,
      angle: CameraAngle.eyeLevel,
      explicitDistanceM: 1,
      pitchDegOverride: 5,
      yawDeg: 90,
      aspectRatio: 16 / 9,
    );
    final state = StageState.empty;
    final without = await renderShotThumbnail(
      state,
      solution: solution,
      width: 160,
      aspectRatio: 16 / 9,
      showCellLabels: false,
    );
    final withBackground = await renderShotThumbnail(
      state,
      solution: solution,
      width: 160,
      aspectRatio: 16 / 9,
      backgroundImage: image,
      backgroundFit: BackgroundFit.stretch,
      showCellLabels: false,
    );
    expect(listEquals(without, withBackground), isFalse);
    image.dispose();
  });

  test('平台在顶视图中绘制并改变画面', () async {
    const actor = Actor(
      id: 'actor_a',
      label: 'A',
      color: '#E4572E',
      position: Position2D(x: 0, z: 0),
      facingDeg: 0,
    );
    final plain = StageState(
      viewMode: ViewMode.top,
      actors: const [actor],
      camera: StageState.empty.camera,
    );
    final raised = StageState(
      viewMode: ViewMode.top,
      actors: [
        actor.copyWith(
          platformHeightM: 0.8,
          platformGroupId: 'platform_a',
        ),
      ],
      camera: StageState.empty.camera,
    );
    final without = await renderShotThumbnail(plain, width: 160);
    final withPlatform = await renderShotThumbnail(raised, width: 160);
    expect(listEquals(without, withPlatform), isFalse);
  });

  test('平台在机位视图中绘制并改变画面', () async {
    const actor = Actor(
      id: 'actor_a',
      label: 'A',
      color: '#E4572E',
      position: Position2D(x: 0, z: 0),
      facingDeg: 0,
    );
    final plain = StageState(
      viewMode: ViewMode.camera,
      actors: const [actor],
      camera: StageState.empty.camera,
    );
    final raised = StageState(
      viewMode: ViewMode.camera,
      actors: [
        actor.copyWith(
          platformHeightM: 0.8,
          platformGroupId: 'platform_a',
        ),
      ],
      camera: StageState.empty.camera,
    );
    final plainSolution = StageToolService().solveCamera(plain);
    final raisedSolution = StageToolService().solveCamera(raised);
    final without = await renderShotThumbnail(
      plain,
      solution: plainSolution,
      width: 160,
      aspectRatio: 16 / 9,
    );
    final withPlatform = await renderShotThumbnail(
      raised,
      solution: raisedSolution,
      width: 160,
      aspectRatio: 16 / 9,
    );
    expect(listEquals(without, withPlatform), isFalse);
  });

  test('机位缩略图开关坐标轴与行列号会改变画面', () async {
    final state = StageState.empty;
    final solution = StageToolService().solveCamera(state);

    final plain = await renderShotThumbnail(
      state,
      solution: solution,
      width: 160,
      aspectRatio: 16 / 9,
      showAxis: false,
      showCellLabels: false,
    );
    final labeled = await renderShotThumbnail(
      state,
      solution: solution,
      width: 160,
      aspectRatio: 16 / 9,
      showAxis: true,
      showCellLabels: true,
    );
    expect(listEquals(plain, labeled), isFalse);
  });

  test('缩略图默认包含行列号，不包含坐标轴', () async {
    final state = StageState.empty;
    final solution = StageToolService().solveCamera(state);
    final defaultRender = await renderShotThumbnail(
      state,
      solution: solution,
      width: 160,
      aspectRatio: 16 / 9,
    );
    final labelsOnly = await renderShotThumbnail(
      state,
      solution: solution,
      width: 160,
      aspectRatio: 16 / 9,
      showAxis: false,
      showCellLabels: true,
    );
    expect(listEquals(defaultRender, labelsOnly), isTrue);
  });
}
