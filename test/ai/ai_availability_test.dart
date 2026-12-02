import 'package:flutter_test/flutter_test.dart';
import 'package:stage_design/ai/ai_availability.dart';

void main() {
  test('Android 与 Windows 均启用 AI', () {
    expect(AiAvailability.enabledForPlatform(isAndroid: true), isTrue);
    expect(AiAvailability.enabledForPlatform(isAndroid: false), isTrue);
  });
}
