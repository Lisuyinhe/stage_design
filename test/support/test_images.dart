import 'dart:typed_data';
import 'dart:ui' as ui;

/// 生成 1×1 PNG 字节，供背景图与缩略图相关测试使用。
Future<Uint8List> onePixelPng() => pngOfSize(1, 1);

/// 生成指定尺寸的纯色 PNG 字节。
Future<Uint8List> pngOfSize(int width, int height) async {
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder);
  canvas.drawRect(
    ui.Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()),
    ui.Paint()..color = const ui.Color(0xFFFF0000),
  );
  final picture = recorder.endRecording();
  final image = await picture.toImage(width, height);
  final data = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  picture.dispose();
  if (data == null) {
    throw StateError('测试 PNG 编码失败');
  }
  return data.buffer.asUint8List();
}
