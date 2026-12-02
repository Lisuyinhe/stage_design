import 'package:flutter_test/flutter_test.dart';
import 'package:stage_design/actor_panel.dart';
import 'package:stage_design/domain/actor.dart';
import 'package:stage_design/domain/app_settings.dart';
import 'package:stage_design/domain/direction_mapping.dart';
import 'package:stage_design/domain/position2d.dart';
import 'package:stage_design/domain/stage_geometry.dart';

void main() {
  const normal = DirectionPreference.defaults;
  const leftOnly = DirectionPreference(leftRightReversed: true);
  const frontOnly = DirectionPreference(frontBackReversed: true);
  const both = DirectionPreference(
    leftRightReversed: true,
    frontBackReversed: true,
  );

  test('B-91 映射表：默认状态', () {
    expect(resolveUserArea('左前', normal), StageArea.downstageLeft);
    expect(resolveUserArea('右前', normal), StageArea.downstageRight);
    expect(resolveUserArea('左后', normal), StageArea.upstageLeft);
    expect(resolveUserArea('右后', normal), StageArea.upstageRight);
    expect(resolveUserArea('左中', normal), StageArea.centerLeft);
    expect(resolveUserArea('右中', normal), StageArea.centerRight);
    expect(resolveUserArea('中前', normal), StageArea.downstageCenter);
    expect(resolveUserArea('中后', normal), StageArea.upstageCenter);
    expect(resolveUserArea('中心', normal), StageArea.center);
  });

  test('B-91 映射表：仅左右反转', () {
    expect(resolveUserArea('左前', leftOnly), StageArea.downstageRight);
    expect(resolveUserArea('右前', leftOnly), StageArea.downstageLeft);
    expect(resolveUserArea('左后', leftOnly), StageArea.upstageRight);
    expect(resolveUserArea('右后', leftOnly), StageArea.upstageLeft);
    expect(resolveUserArea('左中', leftOnly), StageArea.centerRight);
    expect(resolveUserArea('右中', leftOnly), StageArea.centerLeft);
    expect(resolveUserArea('中前', leftOnly), StageArea.downstageCenter);
    expect(resolveUserArea('中后', leftOnly), StageArea.upstageCenter);
    expect(resolveUserArea('中心', leftOnly), StageArea.center);
  });

  test('B-91 映射表：仅前后反转', () {
    expect(resolveUserArea('左前', frontOnly), StageArea.upstageLeft);
    expect(resolveUserArea('右前', frontOnly), StageArea.upstageRight);
    expect(resolveUserArea('左后', frontOnly), StageArea.downstageLeft);
    expect(resolveUserArea('右后', frontOnly), StageArea.downstageRight);
    expect(resolveUserArea('中前', frontOnly), StageArea.upstageCenter);
    expect(resolveUserArea('中后', frontOnly), StageArea.downstageCenter);
    expect(resolveUserArea('中心', frontOnly), StageArea.center);
  });

  test('B-91 映射表：都反转', () {
    expect(resolveUserArea('左前', both), StageArea.upstageRight);
    expect(resolveUserArea('右前', both), StageArea.upstageLeft);
    expect(resolveUserArea('左后', both), StageArea.downstageRight);
    expect(resolveUserArea('右后', both), StageArea.downstageLeft);
    expect(resolveUserArea('中心', both), StageArea.center);
  });

  test('物理区域反向生成用户方位词', () {
    expect(userAreaWord(StageArea.downstageLeft, normal), '左前');
    expect(userAreaWord(StageArea.downstageLeft, both), '右后');
    expect(userAreaWord(StageArea.center, both), '中心');
  });

  test('系统提示映射表覆盖九个方位词', () {
    final lines = directionMappingLines(both);
    expect(lines, hasLength(9));
    expect(lines, contains('左前→USR'));
    expect(lines, contains('中心→CS'));
  });

  test('角色面板方位文字按方向设置显示用户视角', () {
    const actor = Actor(
      id: 'actor_a',
      label: 'A',
      color: '#E4572E',
      position: Position2D(x: -4, z: 3),
      facingDeg: 0,
    );
    expect(actorDirectionLabel(actor, const StageGeometry(), both), '右后');
    expect(actorDirectionLabel(actor, const StageGeometry(), normal), '左前');
  });
}
