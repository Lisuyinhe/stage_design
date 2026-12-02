import 'package:flutter_test/flutter_test.dart';
import 'package:stage_design/domain/character_profile.dart';
import 'package:stage_design/domain/height_tier.dart';
import 'package:stage_design/domain/preview_aspect.dart';
import 'package:stage_design/domain/project.dart';

void main() {
  test('项目角色档案 JSON 往返并保留背景字段', () {
    final project = Project(
      id: 'p1',
      name: '项目',
      stageLengthCells: 3,
      stageWidthCells: 3,
      previewAspect: PreviewAspect.free,
      sessionIds: const ['s1'],
      activeSessionId: 's1',
      characters: const [
        CharacterProfile(
          id: 'actor_A',
          label: 'A',
          color: '#E4572E',
          heightTier: HeightTier.girl155,
        ),
      ],
    );
    final restored = Project.fromJson(project.toJson());
    expect(restored.characters, hasLength(1));
    expect(restored.characters.single.id, 'actor_A');
    expect(restored.characters.single.heightTier, HeightTier.girl155);
  });
}
