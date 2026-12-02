import 'package:flutter_test/flutter_test.dart';
import 'package:stage_design/domain/actor.dart';
import 'package:stage_design/domain/height_tier.dart';
import 'package:stage_design/domain/position2d.dart';

void main() {
  test('角色默认成女档并可 JSON 往返身高档', () {
    const actor = Actor(
      id: 'actor_A',
      label: 'A',
      color: '#E4572E',
      position: Position2D(x: 1, z: 2),
      facingDeg: 0,
    );
    expect(actor.heightTier, HeightTier.woman175);

    final tall = actor.copyWith(heightTier: HeightTier.man180);
    final restored = Actor.fromJson(tall.toJson());
    expect(restored.heightTier, HeightTier.man180);
    expect(restored.color, '#E4572E');
  });

  test('旧 JSON 缺少 heightTier 时默认成女', () {
    final actor = Actor.fromJson({
      'id': 'actor_A',
      'label': 'A',
      'color': '#E4572E',
      'position': {'x': 0, 'z': 0},
      'facingDeg': 0,
    });
    expect(actor.heightTier, HeightTier.woman175);
  });
}
