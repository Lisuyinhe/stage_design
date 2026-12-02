import 'dart:typed_data';
import 'dart:ui' as ui;

/// 背景图大小上限：10 MiB。
const int maxBackgroundBytes = 10 * 1024 * 1024;

/// 背景图单边像素上限。
const int maxBackgroundSidePx = 4096;

/// 背景图不合法时抛出，message 直接用于界面提示。
class BackgroundImageException implements Exception {
  BackgroundImageException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// 背景图解码入口；测试可注入替身，避免在 fake async 下等待引擎解码。
typedef BackgroundImageDecoder = Future<ui.Image> Function(Uint8List bytes);

/// 从文件扩展名取背景图格式；支持 png、jpg、jpeg（jpeg 存为 jpg）。
String? backgroundExtension(String path) {
  final dot = path.lastIndexOf('.');
  if (dot < 0) {
    return null;
  }
  final extension = path.substring(dot + 1).toLowerCase();
  if (extension == 'png') {
    return 'png';
  }
  if (extension == 'jpg' || extension == 'jpeg') {
    return 'jpg';
  }
  return null;
}

/// 解码背景图并校验单边像素上限；失败时抛出 [BackgroundImageException]。
Future<ui.Image> decodeBackgroundImage(Uint8List bytes) async {
  final ui.Codec codec;
  try {
    codec = await ui.instantiateImageCodec(bytes);
  } catch (_) {
    throw BackgroundImageException('无法解码背景图，请选择有效的 png 或 jpg 文件');
  }
  try {
    final frame = await codec.getNextFrame();
    final image = frame.image;
    if (image.width > maxBackgroundSidePx ||
        image.height > maxBackgroundSidePx) {
      image.dispose();
      throw BackgroundImageException(
        '背景图单边不能超过 $maxBackgroundSidePx 像素',
      );
    }
    return image;
  } catch (error) {
    if (error is BackgroundImageException) {
      rethrow;
    }
    throw BackgroundImageException('无法解码背景图，请选择有效的 png 或 jpg 文件');
  } finally {
    codec.dispose();
  }
}
