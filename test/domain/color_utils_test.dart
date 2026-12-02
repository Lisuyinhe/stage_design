import 'package:flutter_test/flutter_test.dart';
import 'package:stage_design/domain/color_utils.dart';

void main() {
  test('十六进制规范化支持 #RGB 与 #RRGGBB', () {
    expect(normalizeHexColor('#abc'), '#AABBCC');
    expect(normalizeHexColor('a1b2c3'), '#A1B2C3');
    expect(normalizeHexColor('#123456'), '#123456');
    expect(normalizeHexColor('12'), isNull);
    expect(normalizeHexColor('#GGGGGG'), isNull);
  });

  test('命名色解析与十六进制一致', () {
    expect(resolveActorColor('红色'), '#E4572E');
    expect(resolveActorColor('红'), '#E4572E');
    expect(resolveActorColor('肤色'), '#E8B89B');
    expect(resolveActorColor('蓝色色'), '#2E86AB');
    expect(resolveActorColor('未知'), isNull);
  });
}
