import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:stage_design/data/json_storage.dart';
import 'package:stage_design/domain/actor.dart';
import 'package:stage_design/domain/camera_state.dart';
import 'package:stage_design/domain/chat_message.dart';
import 'package:stage_design/domain/position2d.dart';
import 'package:stage_design/domain/preview_aspect.dart';
import 'package:stage_design/domain/project.dart';
import 'package:stage_design/domain/session.dart';
import 'package:stage_design/domain/shot.dart';
import 'package:stage_design/domain/stage_state.dart';

void main() {
  late Directory tempDir;
  late JsonStorage storage;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('stage_design_storage_');
    storage = JsonStorage(tempDir);
    await storage.initialize();
  });

  tearDown(() async {
    await tempDir.delete(recursive: true);
  });

  test('首次加载返回空项目索引', () async {
    final index = await storage.loadIndex();

    expect(index.projects, isEmpty);
  });

  test('项目索引、项目详情与会话按约定目录保存并可恢复', () async {
    final project = _buildProject();
    final session = _buildSession();

    await storage.saveIndex(
      ProjectsIndex(
        projects: [
          ProjectSummary(
            id: project.id,
            name: project.name,
            updatedAt: DateTime.parse('2026-11-18T10:00:00+08:00'),
          ),
        ],
      ),
    );
    await storage.saveProject(project);
    await storage.saveSession(session);

    expect(File(p.join(tempDir.path, 'projects.json')).existsSync(), isTrue);
    expect(
      File(p.join(tempDir.path, 'projects', 'project_01.json')).existsSync(),
      isTrue,
    );
    expect(
      File(p.join(tempDir.path, 'sessions', 'session_01.json')).existsSync(),
      isTrue,
    );
    expect(
      tempDir
          .listSync(recursive: true)
          .whereType<File>()
          .where((file) => file.path.endsWith('.sqlite')),
      isEmpty,
    );

    final reloaded = JsonStorage(tempDir);
    expect(
      (await reloaded.loadIndex()).toJson(),
      (await storage.loadIndex()).toJson(),
    );
    expect(
      (await reloaded.loadProject('project_01')).toJson(),
      project.toJson(),
    );
    expect(
      (await reloaded.loadSession('session_01')).toJson(),
      session.toJson(),
    );
  });

  test('存储目录只包含项目索引、每项目一个文件、每会话一个文件与缩略图目录', () async {
    await storage.saveIndex(
      ProjectsIndex(
        projects: [
          ProjectSummary(
            id: 'project_01',
            name: '第三幕',
            updatedAt: DateTime.parse('2026-11-18T10:00:00+08:00'),
          ),
          ProjectSummary(
            id: 'project_02',
            name: '第四幕',
            updatedAt: DateTime.parse('2026-11-18T11:00:00+08:00'),
          ),
        ],
      ),
    );
    await storage.saveProject(_buildProject());
    await storage.saveProject(
      const Project(
        id: 'project_02',
        name: '第四幕',
        stageLengthCells: 3,
        stageWidthCells: 3,
        previewAspect: PreviewAspect.free,
        sessionIds: ['session_02'],
        activeSessionId: 'session_02',
      ),
    );
    await storage.saveSession(_buildSession());
    await storage.saveSession(_buildSession(id: 'session_02'));
    await storage.saveThumbnail('shot_01', ThumbnailView.camera, Uint8List.fromList([1, 2, 3]));

    final topLevel =
        tempDir.listSync().map((entity) => p.basename(entity.path)).toList()
          ..sort();
    expect(topLevel, ['projects', 'projects.json', 'sessions', 'thumbnails']);
    expect(_fileNames(p.join(tempDir.path, 'projects')), [
      'project_01.json',
      'project_02.json',
    ]);
    expect(_fileNames(p.join(tempDir.path, 'sessions')), [
      'session_01.json',
      'session_02.json',
    ]);
    expect(_fileNames(p.join(tempDir.path, 'thumbnails')), ['shot_01-camera.png']);

    // 不生成任何 SQLite 数据库文件。
    final databaseFiles = tempDir
        .listSync(recursive: true)
        .whereType<File>()
        .where(
          (file) => RegExp(r'\.(db|sqlite|sqlite3|db3)$').hasMatch(file.path),
        );
    expect(databaseFiles, isEmpty);
  });

  test('并发写入按队列顺序完成，最终内容为最后一次写入且可解析', () async {
    final futures = <Future<void>>[
      for (var i = 0; i < 10; i++)
        storage.saveSession(_buildSession(title: '分镜表 $i')),
    ];

    await Future.wait(futures);

    final file = File(p.join(tempDir.path, 'sessions', 'session_01.json'));
    final decoded = jsonDecode(await file.readAsString());
    // 队列按调用顺序落盘，最后一次写入即最终内容，且文件始终可完整解析。
    expect(decoded, _buildSession(title: '分镜表 9').toJson());
  });

  test('写入后不残留临时文件', () async {
    await storage.saveSession(_buildSession());

    final leftovers = tempDir
        .listSync(recursive: true)
        .whereType<File>()
        .where((file) => file.path.endsWith('.tmp'));
    expect(leftovers, isEmpty);
  });

  test('进程中断遗留的临时文件不影响读取，初始化时被清理', () async {
    await storage.saveSession(_buildSession());
    final target = File(p.join(tempDir.path, 'sessions', 'session_01.json'));
    final original = await target.readAsString();
    final staleTemp = File('${target.path}.tmp');
    await staleTemp.writeAsString('{"schemaVersion": 1, "id":');

    expect(
      (await storage.loadSession('session_01')).toJson(),
      _buildSession().toJson(),
    );
    expect(await target.readAsString(), original);

    await storage.initialize();
    expect(staleTemp.existsSync(), isFalse);
  });

  test('临时文件写入失败时原文件保持完整', () async {
    await storage.saveSession(_buildSession());
    final target = File(p.join(tempDir.path, 'sessions', 'session_01.json'));
    final original = await target.readAsString();
    final tempPath = '${target.path}.tmp';
    await Directory(tempPath).create();

    await expectLater(
      storage.saveSession(_buildSession(title: '新标题')),
      throwsA(isA<StorageException>()),
    );
    expect(await target.readAsString(), original);
  });

  test('损坏的会话文件尽量修复并写回，原文件生成 .bak', () async {
    final file = File(p.join(tempDir.path, 'sessions', 'session_01.json'));
    await file.parent.create(recursive: true);
    const broken = '{"schemaVersion": 1, "shots": [}';
    await file.writeAsString(broken);

    final repaired = await storage.loadSession(
      'session_01',
      projectId: 'project_01',
    );
    expect(repaired.projectId, 'project_01');
    expect(repaired.shots, hasLength(1));
    expect(await File('${file.path}.bak').exists(), isTrue);
    expect(await file.readAsString(), isNot(broken));
    expect((jsonDecode(await file.readAsString()) as Map)['schemaVersion'], 1);
  });

  test('未知 schemaVersion 按 1 修复并写回', () async {
    final file = File(p.join(tempDir.path, 'sessions', 'session_01.json'));
    await file.parent.create(recursive: true);
    await file.writeAsString(
      jsonEncode(_buildSession().toJson()..['schemaVersion'] = 99),
    );

    final repaired = await storage.loadSession(
      'session_01',
      projectId: 'project_01',
    );
    expect(repaired.id, 'session_01');
    final decoded = jsonDecode(await file.readAsString()) as Map;
    expect(decoded['schemaVersion'], 1);
  });

  test('文件不存在时读取失败', () async {
    await expectLater(
      storage.loadProject('project_404'),
      throwsA(isA<StorageException>()),
    );
  });

  test('非法标识被拒绝', () async {
    await expectLater(
      storage.loadSession('../escape'),
      throwsA(isA<StorageException>()),
    );
  });
}

Project _buildProject() {
  return const Project(
    id: 'project_01',
    name: '第三幕',
    stageLengthCells: 3,
    stageWidthCells: 3,
    previewAspect: PreviewAspect.free,
    sessionIds: ['session_01'],
    activeSessionId: 'session_01',
  );
}

List<String> _fileNames(String directory) {
  return Directory(directory)
      .listSync()
      .whereType<File>()
      .map((file) => p.basename(file.path))
      .toList()
    ..sort();
}

Session _buildSession({String title = '第三幕', String id = 'session_01'}) {
  return Session(
    id: id,
    projectId: 'project_01',
    title: title,
    activeShotId: 'shot_01',
    shots: [
      Shot(
        id: 'shot_01',
        orderIndex: 1,
        title: '开场',
        note: '',
        topThumbnailPath: null,
        cameraThumbnailPath: null,
        thumbnailView: ThumbnailView.camera,
        stageState: StageState(
          viewMode: ViewMode.camera,
          actors: const [
            Actor(
              id: 'actor_a',
              label: 'A',
              color: '#E4572E',
              position: Position2D(x: -1.2, z: 0.8),
              facingDeg: 0,
            ),
          ],
          camera: const CameraState(
            target: CameraTarget(
              type: CameraTargetType.actor,
              actorIds: ['actor_a'],
            ),
            framing: CameraFraming.closeUp,
            angle: CameraAngle.eyeLevel,
            pitchDeg: 5,
            yawDeg: 0,
            distanceM: 1.24,
            fovDeg: 40,
            heightM: 1.6,
            follow: false,
          ),
        ),
      ),
    ],
    messages: [
      ChatMessage(
        id: 'msg_01',
        role: ChatRole.user,
        type: 'text',
        content: '以演员 A 为中心，平视，特写',
        createdAt: DateTime.parse('2026-11-18T10:00:00+08:00'),
      ),
    ],
  );
}
