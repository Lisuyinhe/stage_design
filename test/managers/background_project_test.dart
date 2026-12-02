import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:stage_design/data/json_storage.dart';
import 'package:stage_design/domain/app_settings.dart';
import 'package:stage_design/domain/preview_aspect.dart';
import 'package:stage_design/domain/project.dart';
import 'package:stage_design/project_manager.dart';

void main() {
  late Directory tempDir;
  late JsonStorage storage;
  late ProjectManager manager;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('stage_background_manager_');
    storage = JsonStorage(tempDir);
    await storage.initialize();
    manager = ProjectManager(storage);
  });

  tearDown(() async {
    try {
      await tempDir.delete(recursive: true);
    } catch (_) {}
  });

  Future<Project> createWithBackground({
    BackgroundFit fit = BackgroundFit.keepRatio,
  }) async {
    final project = await manager.createProject('背景项目');
    final source = File(p.join(tempDir.path, 'source.png'));
    await source.writeAsBytes(Uint8List.fromList(const [9, 8, 7]));
    final temp = await storage.stageBackground(
      projectId: project.id,
      source: source,
      extension: 'png',
    );
    final saved = await storage.commitBackground(temp);
    final updated = manager.updateBackground(
      project,
      backgroundPath: saved,
      backgroundFit: fit,
    );
    await manager.saveProject(updated);
    return updated;
  }

  test('背景字段写入项目 JSON 并可读回', () async {
    final project = await createWithBackground(fit: BackgroundFit.stretch);

    final reloaded = await storage.loadProject(project.id);
    expect(reloaded.backgroundPath, project.backgroundPath);
    expect(reloaded.backgroundFit, BackgroundFit.stretch);
    expect(reloaded.toJson()['backgroundPath'], project.backgroundPath);
    expect(reloaded.toJson()['backgroundFit'], 'STRETCH');
  });

  test('重命名、改画幅与改舞台尺寸保留背景配置', () async {
    final project = await createWithBackground();

    final renamed = await manager.renameProject(project.id, '新名称');
    expect(renamed.backgroundPath, project.backgroundPath);
    expect(renamed.backgroundFit, project.backgroundFit);

    final aspect = manager.updatePreviewAspect(renamed, PreviewAspect.ratio16x9);
    expect(aspect.backgroundPath, project.backgroundPath);
    expect(aspect.backgroundFit, project.backgroundFit);

    final session = await storage.loadSession(aspect.activeSessionId);
    final size = manager.updateStageCells(
      aspect,
      session,
      lengthCells: 5,
      widthCells: 4,
    );
    expect(size.project.backgroundPath, project.backgroundPath);
    expect(size.project.backgroundFit, project.backgroundFit);
  });

  test('另存为复制已保存背景到新项目前缀', () async {
    final sourceProject = await createWithBackground();

    final copy = await manager.copyProject(sourceProject.id, '背景副本');
    expect(copy.backgroundMissing, isFalse);
    expect(copy.project.backgroundPath, isNotNull);
    expect(copy.project.backgroundPath, startsWith('backgrounds/${copy.project.id}-'));
    expect(copy.project.backgroundFit, sourceProject.backgroundFit);
    expect(
      await storage.readBackgroundBytes(copy.project.backgroundPath!),
      [9, 8, 7],
    );
    expect(await storage.backgroundFile(sourceProject.backgroundPath!).exists(), isTrue);
  });

  test('已保存背景缺失时副本不写背景并返回提示标记', () async {
    final project = await manager.createProject('缺失背景项目');
    final missing = manager.updateBackground(
      project,
      backgroundPath: 'backgrounds/${project.id}-missing.png',
      backgroundFit: BackgroundFit.keepRatio,
    );
    await manager.saveProject(missing);

    final copy = await manager.copyProject(project.id, '缺失副本');
    expect(copy.backgroundMissing, isTrue);
    expect(copy.project.backgroundPath, isNull);
  });

  test('项目 JSON 默认背景为空且适配方式为保持比例', () async {
    final project = await manager.createProject('默认背景项目');
    final reloaded = await storage.loadProject(project.id);
    expect(reloaded.backgroundPath, isNull);
    expect(reloaded.backgroundFit, BackgroundFit.keepRatio);
    expect(reloaded.backgroundFit, BackgroundFit.fromWire(null));
    expect(AppSettings.defaults.showAxisAndCellLabels, isTrue);
  });
}
