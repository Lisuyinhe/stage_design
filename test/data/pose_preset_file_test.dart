import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:stage_design/data/pose_preset_file.dart';
import 'package:stage_design/domain/actor_pose.dart';
import 'package:stage_design/domain/height_tier.dart';
import 'package:stage_design/domain/pose_preset.dart';

void main() {
  test('姿态预设文件可保存并重新载入', () async {
    final dir = await Directory.systemTemp.createTemp('pose_presets_');
    addTearDown(() => dir.delete(recursive: true));
    final path = '${dir.path}/pose_presets.json';
    final table = PosePresetTable({}).withPose(
      ActorPose.kneelingOneKnee,
      HeightTier.woman175,
      PoseParameters({
        PoseJoint.hip: const JointPose(y: -0.3),
        PoseJoint.rightKnee: const JointPose(rx: 75),
      }),
    );
    await savePosePresets(table, path: path);
    expect(File(path).existsSync(), isTrue);
    final loaded = await loadPosePresets(path: path);
    expect(loaded, isNotNull);
    expect(
      loaded!
          .forPose(ActorPose.kneelingOneKnee, HeightTier.woman175)
          .joint(PoseJoint.rightKnee)
          .rx,
      75,
    );
  });
}
