import 'package:flutter_test/flutter_test.dart';
import 'package:stage_design/domain/character_profile.dart';
import 'package:stage_design/domain/height_tier.dart';

void main() {
  test('角色档案 JSON 往返', () {
    const profile = CharacterProfile(
      id: 'actor_A',
      label: 'A',
      color: '#E4572E',
      heightTier: HeightTier.man180,
    );
    final restored = CharacterProfile.fromJson(profile.toJson());
    expect(restored.id, 'actor_A');
    expect(restored.label, 'A');
    expect(restored.color, '#E4572E');
    expect(restored.heightTier, HeightTier.man180);
  });

  test('角色档案拒绝非法颜色与档位', () {
    expect(
      () => CharacterProfile.fromJson({
        'id': 'a',
        'label': 'A',
        'color': 'red',
        'heightTier': 'WOMAN_175',
      }),
      throwsFormatException,
    );
    expect(
      () => CharacterProfile.fromJson({
        'id': 'a',
        'label': 'A',
        'color': '#FFFFFF',
        'heightTier': 'UNKNOWN',
      }),
      throwsFormatException,
    );
  });
}
