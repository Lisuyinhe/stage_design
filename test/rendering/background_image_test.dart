import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:stage_design/rendering/background_image.dart';

import '../support/test_images.dart';

void main() {
  test('png / jpg / jpeg 扩展名映射为 png / jpg', () {
    expect(backgroundExtension('a.png'), 'png');
    expect(backgroundExtension('a.PNG'), 'png');
    expect(backgroundExtension('a.jpg'), 'jpg');
    expect(backgroundExtension('a.jpeg'), 'jpg');
    expect(backgroundExtension('a.gif'), isNull);
    expect(backgroundExtension('a'), isNull);
  });

  test('合法 PNG 可解码', () async {
    final image = await decodeBackgroundImage(await onePixelPng());
    expect(image.width, 1);
    expect(image.height, 1);
    image.dispose();
  });

  test('非法字节拒绝解码并给出提示', () async {
    await expectLater(
      decodeBackgroundImage(Uint8List.fromList(const [1, 2, 3])),
      throwsA(isA<BackgroundImageException>()),
    );
  });

  test('单边超过 4096px 拒绝解码', () async {
    final bytes = await pngOfSize(4097, 1);
    await expectLater(
      decodeBackgroundImage(bytes),
      throwsA(isA<BackgroundImageException>()),
    );
  });
}
