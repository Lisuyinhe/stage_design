import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:stage_design/data/json_storage.dart';

void main() {
  late Directory tempDir;
  late JsonStorage storage;
  late File source;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('stage_background_');
    storage = JsonStorage(tempDir);
    await storage.initialize();
    source = File(p.join(tempDir.path, 'source.png'));
    await source.writeAsBytes(Uint8List.fromList(const [1, 2, 3, 4]));
    await Directory(p.join(tempDir.path, 'backgrounds')).create(recursive: true);
  });

  tearDown(() async {
    try {
      await tempDir.delete(recursive: true);
    } catch (_) {}
  });

  test('暂存背景写入 backgrounds 目录并可用相对路径读取', () async {
    final tempPath = await storage.stageBackground(
      projectId: 'project_a',
      source: source,
      extension: 'png',
    );

    expect(tempPath, startsWith('backgrounds/project_a-'));
    expect(tempPath, endsWith('.png.tmp'));
    final tempFile = storage.backgroundTempFile(tempPath);
    expect(await tempFile.exists(), isTrue);
    expect(await storage.readBackgroundBytes(tempPath), [1, 2, 3, 4]);
    expect(p.dirname(tempFile.path), p.join(tempDir.path, 'backgrounds'));
  });

  test('提交后暂存文件变为正式文件，回退可恢复暂存路径', () async {
    final tempPath = await storage.stageBackground(
      projectId: 'project_a',
      source: source,
      extension: 'png',
    );
    final finalPath = await storage.commitBackground(tempPath);

    expect(finalPath, isNot(endsWith('.tmp')));
    expect(await storage.backgroundTempFile(tempPath).exists(), isFalse);
    expect(await storage.backgroundFile(finalPath).exists(), isTrue);
    expect(await storage.readBackgroundBytes(finalPath), [1, 2, 3, 4]);

    await storage.rollbackBackground(
      tempRelativePath: tempPath,
      finalRelativePath: finalPath,
    );
    expect(await storage.backgroundTempFile(tempPath).exists(), isTrue);
    expect(await storage.backgroundFile(finalPath).exists(), isFalse);
  });

  test('复制背景到新项目前缀，源缺失返回 null', () async {
    final tempPath = await storage.stageBackground(
      projectId: 'project_a',
      source: source,
      extension: 'png',
    );
    final finalPath = await storage.commitBackground(tempPath);

    final copied = await storage.copyBackground(
      sourceRelativePath: finalPath,
      projectId: 'project_b',
    );
    expect(copied, isNotNull);
    expect(copied, startsWith('backgrounds/project_b-'));
    expect(copied, endsWith('.png'));
    expect(await storage.readBackgroundBytes(copied!), [1, 2, 3, 4]);
    expect(await storage.backgroundFile(finalPath).exists(), isTrue);

    final missing = await storage.copyBackground(
      sourceRelativePath: 'backgrounds/project_a-missing.png',
      projectId: 'project_b',
    );
    expect(missing, isNull);
  });

  test('删除项目按前缀清理背景正式文件与暂存文件', () async {
    final tempA = await storage.stageBackground(
      projectId: 'project_a',
      source: source,
      extension: 'png',
    );
    final finalA = await storage.commitBackground(tempA);
    await storage.stageBackground(
      projectId: 'project_a',
      source: source,
      extension: 'png',
    );
    final finalB = await storage.commitBackground(
      await storage.stageBackground(
        projectId: 'project_b',
        source: source,
        extension: 'png',
      ),
    );

    await storage.deleteProject('project_a');

    expect(await storage.backgroundFile(finalA).exists(), isFalse);
    expect(await storage.backgroundFile(finalB).exists(), isTrue);
    final remaining = await Directory(
      p.join(tempDir.path, 'backgrounds'),
    ).list().where((entity) => entity is File).toList();
    expect(
      remaining.where((entity) => p.basename(entity.path).startsWith('project_a-')),
      isEmpty,
    );
    expect(remaining, hasLength(1));
  });

  test('非法背景路径被拒绝', () async {
    expect(
      () => storage.backgroundFile('thumbnails/a-top.png'),
      throwsA(isA<StorageException>()),
    );
    expect(
      () => storage.backgroundFile('backgrounds/a.gif'),
      throwsA(isA<StorageException>()),
    );
    expect(
      () => storage.backgroundTempFile('backgrounds/a.png'),
      throwsA(isA<StorageException>()),
    );
  });

  test('不支持的扩展名拒绝暂存', () async {
    await expectLater(
      storage.stageBackground(
        projectId: 'project_a',
        source: source,
        extension: 'gif',
      ),
      throwsA(isA<StorageException>()),
    );
  });
}
