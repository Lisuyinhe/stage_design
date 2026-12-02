import 'package:flutter/services.dart';

/// Android 公共下载目录备份：卸载重装后仍可自动恢复项目数据。
class AndroidDataBackup {
  AndroidDataBackup._();

  static const MethodChannel _channel = MethodChannel('stage_design/backup');

  /// 读取备份；没有备份或平台不支持时返回 null。
  static Future<Uint8List?> load() async {
    try {
      final data = await _channel.invokeMethod<Uint8List>('loadBackup');
      return data;
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  /// 写入备份；失败时抛出 PlatformException，由调用方决定是否提示。
  static Future<void> save(Uint8List bytes) {
    return _channel.invokeMethod<void>('saveBackup', {'bytes': bytes});
  }
}
