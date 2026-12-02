import 'package:flutter_test/flutter_test.dart';
import 'package:stage_design/domain/app_settings.dart';

void main() {
  test('默认设置：两个方向反转关闭，行列号默认开启', () {
    const settings = AppSettings.defaults;
    expect(settings.reverseLeftRight, isFalse);
    expect(settings.reverseFrontBack, isFalse);
    expect(settings.showAxisAndCellLabels, isTrue);
    expect(settings.direction.leftRightReversed, isFalse);
    expect(settings.direction.frontBackReversed, isFalse);
  });

  test('toJson 写入 schemaVersion 与三个开关', () {
    const settings = AppSettings(
      reverseLeftRight: true,
      reverseFrontBack: true,
      showAxisAndCellLabels: false,
    );
    expect(settings.toJson(), {
      'schemaVersion': 1,
      'reverseLeftRight': true,
      'reverseFrontBack': true,
      'showAxisAndCellLabels': false,
      'favoriteColors': <String>[],
    });
  });

  test('字段缺失或类型错误时按默认值修复', () {
    final settings = AppSettings.fromJson({
      'schemaVersion': 99,
      'reverseLeftRight': 'yes',
      'reverseFrontBack': null,
    });
    expect(settings.reverseLeftRight, isFalse);
    expect(settings.reverseFrontBack, isFalse);
    expect(settings.showAxisAndCellLabels, isTrue);
  });

  test('只读取布尔值，忽略未知字段', () {
    final settings = AppSettings.fromJson({
      'reverseLeftRight': true,
      'reverseFrontBack': false,
      'showAxisAndCellLabels': false,
      'unknown': 'x',
    });
    expect(settings.reverseLeftRight, isTrue);
    expect(settings.reverseFrontBack, isFalse);
    expect(settings.showAxisAndCellLabels, isFalse);
  });

  test('copyWith 只改传入字段', () {
    const settings = AppSettings.defaults;
    final next = settings.copyWith(reverseLeftRight: true);
    expect(next.reverseLeftRight, isTrue);
    expect(next.reverseFrontBack, isFalse);
    expect(next.showAxisAndCellLabels, isTrue);
  });
}
