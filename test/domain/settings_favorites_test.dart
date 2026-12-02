import 'package:flutter_test/flutter_test.dart';
import 'package:stage_design/domain/app_settings.dart';

void main() {
  test('常用颜色去重、规范化并过滤非法值', () {
    final settings = AppSettings.fromJson({
      'favoriteColors': ['#e4572e', '#E4572E', 'red', '#123'],
    });
    expect(settings.favoriteColors, ['#E4572E']);
    final json = settings.toJson();
    expect(json['favoriteColors'], ['#E4572E']);
  });

  test('常用颜色参与设置相等与 copyWith', () {
    const settings = AppSettings(favoriteColors: ['#E4572E']);
    expect(settings.copyWith(), settings);
    expect(
      settings.copyWith(favoriteColors: ['#2E86AB']).favoriteColors,
      ['#2E86AB'],
    );
  });
}
