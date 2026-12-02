import 'package:flutter_test/flutter_test.dart';
import 'package:stage_design/data/json_repair.dart';

void main() {
  test('项目修复保留合法角色档案并丢弃损坏项', () {
    final file = FileRepairReport('p1.json');
    final normalized = normalizeProjectJson(
      {
        'schemaVersion': 1,
        'id': 'p1',
        'name': '项目',
        'stageLengthCells': 3,
        'stageWidthCells': 3,
        'previewAspect': 'FREE',
        'sessionIds': ['s1'],
        'activeSessionId': 's1',
        'characters': [
          {
            'id': 'actor_A',
            'label': 'A',
            'color': '#E4572E',
            'heightTier': 'MAN_180',
          },
          {'id': 'broken'},
        ],
      },
      fallbackId: 'p1',
      fileName: 'p1.json',
      sessionIds: const ['s1'],
      activeSessionId: 's1',
      report: file,
    );
    expect(normalized['characters'], hasLength(1));
    expect((normalized['characters'] as List).single['id'], 'actor_A');
    expect(file.dropped, 1);
    expect(file.changed, isTrue);
  });

  test('角色修复默认姿态、身高与平台字段，并钳制平台高度', () {
    final report = FileRepairReport('s1.json');
    final normalized = normalizeActorJson(
      {
        'id': 'actor_A',
        'label': 'A',
        'color': '#E4572E',
        'position': {'x': 1, 'z': 2},
        'facingDeg': 0,
        'platformHeightM': 9,
      },
      index: 0,
      report: report,
    );
    expect(normalized['heightTier'], 'WOMAN_175');
    expect(normalized['pose'], 'STANDING');
    expect(normalized['platformHeightM'], 3.0);
    expect(normalized['platformGroupId'], isNull);
    expect(report.changed, isTrue);
  });
}
