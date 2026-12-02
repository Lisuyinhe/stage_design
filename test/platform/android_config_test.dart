import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('Android 工程配置竖屏、中文应用名与包名', () {
    final manifest = File(
      'android/app/src/main/AndroidManifest.xml',
    ).readAsStringSync();
    expect(manifest, contains('android:screenOrientation="portrait"'));
    expect(manifest, contains('android:label="@string/app_name"'));
    expect(manifest, contains('android:icon="@mipmap/ic_launcher"'));

    final strings = File(
      'android/app/src/main/res/values/strings.xml',
    ).readAsStringSync();
    expect(strings, contains('舞台走位导演助理'));

    final gradle = File('android/app/build.gradle.kts').readAsStringSync();
    expect(gradle, contains('applicationId = "com.stagedesign.stage_design"'));
    expect(gradle, contains('namespace = "com.stagedesign.stage_design"'));

    for (final density in [
      'mdpi',
      'hdpi',
      'xhdpi',
      'xxhdpi',
      'xxxhdpi',
    ]) {
      expect(
        File(
          'android/app/src/main/res/mipmap-$density/ic_launcher.png',
        ).existsSync(),
        isTrue,
      );
    }
  });

  test('移动端目录使用 path_provider，桌面端保留 LOCALAPPDATA', () {
    final storage = File('lib/data/json_storage.dart').readAsStringSync();
    expect(storage, contains('getApplicationSupportDirectory'));
    expect(storage, contains("Platform.environment['LOCALAPPDATA']"));
    expect(storage, contains("p.join(support.path, 'StageDesign', 'data')"));

    final pubspec = File('pubspec.yaml').readAsStringSync();
    expect(pubspec, contains('path_provider:'));
  });

  test('Android 导出使用 FileProvider 与系统分享通道', () {
    final activity = File(
      'android/app/src/main/kotlin/com/stagedesign/stage_design/MainActivity.kt',
    ).readAsStringSync();
    expect(activity, contains('stage_design/share'));
    expect(activity, contains('FileProvider.getUriForFile'));
    expect(activity, contains('Intent.ACTION_SEND'));

    final manifest = File(
      'android/app/src/main/AndroidManifest.xml',
    ).readAsStringSync();
    expect(manifest, contains('androidx.core.content.FileProvider'));
    expect(manifest, contains(r'${applicationId}.fileprovider'));
    expect(
      File('android/app/src/main/res/xml/file_paths.xml').existsSync(),
      isTrue,
    );

    final share = File('lib/data/android_share.dart').readAsStringSync();
    expect(share, contains("MethodChannel('stage_design/share')"));
    expect(share, contains("'shareFiles'"));
  });
}
