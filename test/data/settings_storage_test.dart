import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:stage_design/data/json_storage.dart';
import 'package:stage_design/domain/app_settings.dart';

void main() {
  late Directory tempDir;
  late JsonStorage storage;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('stage_settings_');
    storage = JsonStorage(tempDir);
    await storage.initialize();
  });

  tearDown(() async {
    try {
      await tempDir.delete(recursive: true);
    } catch (_) {}
  });

  test('没有 settings.json 时返回默认设置且不创建文件', () async {
    final settings = await storage.loadSettings();
    expect(settings, AppSettings.defaults);
    expect(await File(p.join(tempDir.path, 'settings.json')).exists(), isFalse);
  });

  test('保存后重新读取得到相同设置', () async {
    const settings = AppSettings(
      reverseLeftRight: true,
      reverseFrontBack: true,
      showAxisAndCellLabels: false,
    );
    await storage.saveSettings(settings);

    final loaded = await storage.loadSettings();
    expect(loaded.toJson(), settings.toJson());
  });

  test('settings.json 语法损坏时回默认值并立即写回，不生成备份', () async {
    final file = File(p.join(tempDir.path, 'settings.json'));
    await file.writeAsString('{ reverseLeftRight: true, ');

    final loaded = await storage.loadSettings();
    expect(loaded, AppSettings.defaults);

    final decoded = jsonDecode(await file.readAsString());
    expect(decoded, AppSettings.defaults.toJson());
    expect(await File('${file.path}.bak').exists(), isFalse);
  });

  test('settings.json 字段类型错误时按默认值修复并写回', () async {
    final file = File(p.join(tempDir.path, 'settings.json'));
    await file.writeAsString(
      jsonEncode({
        'schemaVersion': 1,
        'reverseLeftRight': 'on',
        'reverseFrontBack': true,
        'showAxisAndCellLabels': 0,
      }),
    );

    final loaded = await storage.loadSettings();
    expect(loaded.reverseLeftRight, isFalse);
    expect(loaded.reverseFrontBack, isTrue);
    expect(loaded.showAxisAndCellLabels, isTrue);

    final decoded = jsonDecode(await file.readAsString());
    expect(decoded, {
      'schemaVersion': 1,
      'reverseLeftRight': false,
      'reverseFrontBack': true,
      'showAxisAndCellLabels': true,
      'favoriteColors': <String>[],
    });
  });
}
