import 'package:flutter_test/flutter_test.dart';
import 'package:stage_design/domain/actor.dart';
import 'package:stage_design/domain/actor_pose.dart';
import 'package:stage_design/domain/height_tier.dart';
import 'package:stage_design/domain/position2d.dart';

void main() {
  test('三档姿态高度与足迹比例', () {
    const actor = Actor(
      id: 'a',
      label: 'A',
      color: '#E4572E',
      heightTier: HeightTier.man180,
      position: Position2D(x: 0, z: 0),
      facingDeg: 0,
    );
    expect(actor.poseHeightM, closeTo(1.80, 1e-9));
    expect(
      actor.copyWith(pose: ActorPose.sittingCrossLegged).poseHeightM,
      closeTo(1.80 * 0.46, 1e-9),
    );
    expect(
      actor.copyWith(pose: ActorPose.kneelingOneKnee).poseHeightM,
      closeTo(1.80 * 0.66, 1e-9),
    );
    expect(actor.footprintWidthM, closeTo(0.475, 1e-9));
    expect(
      actor
          .copyWith(pose: ActorPose.sittingCrossLegged)
          .footprintWidthM,
      closeTo(0.475 * 1.2, 1e-9),
    );
  });

  test('姿态 JSON 往返；旧数据默认站立', () {
    const actor = Actor(
      id: 'a',
      label: 'A',
      color: '#E4572E',
      heightTier: HeightTier.boy165,
      pose: ActorPose.kneelingOneKnee,
      position: Position2D(x: 1, z: 2),
      facingDeg: 0,
    );
    final restored = Actor.fromJson(actor.toJson());
    expect(restored.pose, ActorPose.kneelingOneKnee);
    expect(restored.heightTier, HeightTier.boy165);

    final old = Actor.fromJson({
      'id': 'a',
      'label': 'A',
      'color': '#E4572E',
      'position': {'x': 0, 'z': 0},
      'facingDeg': 0,
    });
    expect(old.pose, ActorPose.standing);
  });
}
