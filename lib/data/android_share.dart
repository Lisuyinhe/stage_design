import 'dart:io';

import 'package:flutter/services.dart';

/// Android 系统分享：把应用缓存中的导出文件交给系统分享面板。
class AndroidShare {
  static const MethodChannel _channel = MethodChannel('stage_design/share');

  static Future<bool> shareFiles(List<String> paths) async {
    if (!Platform.isAndroid || paths.isEmpty) {
      return false;
    }
    try {
      final result = await _channel.invokeMethod<bool>(
        'shareFiles',
        {'paths': paths},
      );
      return result ?? false;
    } on PlatformException {
      return false;
    }
  }
}
