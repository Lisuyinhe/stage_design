import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:stage_design/data/json_repair.dart';
import 'package:stage_design/data/json_storage.dart';
import 'package:stage_design/domain/chat_message.dart';
import 'package:stage_design/domain/camera_state.dart';
import 'package:stage_design/domain/preview_aspect.dart';
import 'package:stage_design/domain/project.dart';
import 'package:stage_design/domain/shot.dart';
import 'package:stage_design/domain/stage_geometry.dart';
import 'package:stage_design/domain/stage_state.dart';
import 'package:stage_design/project_manager.dart';

void main() {
  group('容错解析', () {
    test('缺逗号、多逗号、单引号、注释、未加引号键与尾部截断可抢救', () {
      final cases = <String, Map<String, dynamic>>{
        '{"a":1 "b":2}': {'a': 1, 'b': 2},
        '{"a":1,}': {'a': 1},
        "{'a':1,'b':'x'}": {'a': 1, 'b': 'x'},
        '{/* c */"a":1,// x\n"b":2}': {'a': 1, 'b': 2},
        '{a:1,b:2}': {'a': 1, 'b': 2},
        '{"a":1,"b":2': {'a': 1, 'b': 2},
      };
      for (final entry in cases.entries) {
        final parsed = parseJsonLenient(entry.key);
        expect(parsed, isNotNull, reason: entry.key);
        for (final expected in entry.value.entries) {
          expect(parsed![expected.key], expected.value, reason: entry.key);
        }
      }
    });

    test('完全不可读时返回 null', () {
      expect(parseJsonLenient('这不是 JSON'), isNull);
      expect(parseJsonLenient(''), isNull);
    });
  });

  group('项目/会话修复', () {
    late Directory tempDir;
    late JsonStorage storage;
    late ProjectManager manager;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('stage_repair_');
      storage = JsonStorage(tempDir);
      await storage.initialize();
      manager = ProjectManager(storage);
    });

    tearDown(() async {
      try {
        await tempDir.delete(recursive: true);
      } catch (_) {}
    });

    File sessionFile(String sessionId) =>
        File(p.join(tempDir.path, 'sessions', '$sessionId.json'));
    File projectFile(String projectId) =>
        File(p.join(tempDir.path, 'projects', '$projectId.json'));

    test('会话字段缺失/类型错误按默认值修复，非对象元素丢弃并生成 .bak', () async {
      final project = await manager.createProject('修复项目');
      final session = await storage.loadSession(project.activeSessionId);
      await sessionFile(session.id).writeAsString(
        jsonEncode({
          'schemaVersion': 99,
          'id': session.id,
          'projectId': project.id,
          'title': '',
          'activeShotId': 'missing',
          'shots': [
            {
              'id': 'shot_fixed',
              'orderIndex': 9,
              'title': '',
              'note': 123,
              'thumbnailView': 'BAD',
              'stageState': {
                'viewMode': 'BAD',
                'actors': [
                  {'id': 'actor_a', 'label': '', 'color': 'bad'},
                  'junk',
                ],
                'camera': {
                  'target': {
                    'type': 'ACTOR',
                    'actorIds': ['missing'],
                  },
                  'framing': 'BAD',
                  'angle': 'BAD',
                  'pitchDeg': 'x',
                },
              },
            },
            'junk',
          ],
          'messages': [
            {'id': 'm1', 'role': 'BAD', 'type': '', 'content': 5},
            'junk',
          ],
        }),
      );
      final report = RepairReport();
      final repaired = await storage.loadSession(
        session.id,
        projectId: project.id,
        report: report,
      );

      expect(repaired.shots, hasLength(1));
      final shot = repaired.shots.single;
      expect(shot.orderIndex, 1);
      expect(shot.title, '分镜 1');
      expect(shot.note, '');
      expect(shot.thumbnailView, ThumbnailView.camera);
      expect(shot.stageState.viewMode, ViewMode.camera);
      expect(shot.stageState.actors, hasLength(1));
      expect(shot.stageState.actors.single.label, '角色 1');
      expect(shot.stageState.actors.single.color, actorColorPalette.first);
      expect(shot.stageState.camera.target.type, CameraTargetType.stage);
      expect(shot.stageState.camera.framing, CameraFraming.wide);
      expect(shot.stageState.camera.angle, CameraAngle.eyeLevel);
      expect(repaired.messages, hasLength(1));
      expect(repaired.messages.single.role, ChatRole.user);

      final backup = File('${sessionFile(session.id).path}.bak');
      expect(await backup.exists(), isTrue);
      final written = jsonDecode(await sessionFile(session.id).readAsString());
      expect(written['schemaVersion'], 1);
      expect(report.isNotEmpty, isTrue);
      expect(report.changedFiles.single.dropped, 3);
    });

    test('完全不可读的会话重建空分镜并写回', () async {
      final project = await manager.createProject('重建会话项目');
      final session = await storage.loadSession(project.activeSessionId);
      await sessionFile(session.id).writeAsString('{{not json');
      final report = RepairReport();

      final repaired = await storage.loadSession(
        session.id,
        projectId: project.id,
        report: report,
      );
      expect(repaired.projectId, project.id);
      expect(repaired.title, '恢复的会话');
      expect(repaired.shots, hasLength(1));
      expect(repaired.shots.single.title, '分镜 1');
      expect(repaired.shots.single.stageState.actors, isEmpty);
      expect(await File('${sessionFile(session.id).path}.bak').exists(), isTrue);
      expect(report.changedFiles.single.rebuilt, isTrue);
    });

    test('项目 sessionIds 缺失时先扫描会话恢复', () async {
      final project = await manager.createProject('扫描会话项目');
      final session = await storage.loadSession(project.activeSessionId);
      final raw = jsonDecode(await projectFile(project.id).readAsString())
          as Map<String, dynamic>;
      raw.remove('sessionIds');
      raw.remove('activeSessionId');
      await projectFile(project.id).writeAsString(jsonEncode(raw));
      final report = RepairReport();

      final repaired = await storage.loadProject(project.id, report: report);
      expect(repaired.sessionIds, [session.id]);
      expect(repaired.activeSessionId, session.id);
      expect(
        await File('${projectFile(project.id).path}.bak').exists(),
        isTrue,
      );
      expect(report.isNotEmpty, isTrue);
    });

    test('完全不可读的项目重建 3×3 自由画幅并更新索引摘要', () async {
      final project = await manager.createProject('毁坏项目');
      await projectFile(project.id).writeAsString('{{{');
      final report = RepairReport();

      final repaired = await storage.loadProject(project.id, report: report);
      expect(repaired.id, project.id);
      expect(repaired.name, '恢复的项目');
      expect(repaired.stageLengthCells, minStageCells);
      expect(repaired.stageWidthCells, minStageCells);
      expect(repaired.previewAspect, PreviewAspect.free);
      expect(repaired.sessionIds, hasLength(1));
      expect(repaired.backgroundPath, isNull);
      expect(repaired.backgroundFit, BackgroundFit.keepRatio);
      expect(await sessionFile(repaired.activeSessionId).exists(), isTrue);
      expect(await File('${projectFile(project.id).path}.bak').exists(), isTrue);

      final index = await storage.loadIndex();
      final summary = index.projects.firstWhere((item) => item.id == project.id);
      expect(summary.name, '恢复的项目');
      expect(report.changedFiles.single.rebuilt, isTrue);
    });

    test('项目索引不可读时扫描 projects/*.json 重建，只写索引', () async {
      final first = await manager.createProject('索引项目一');
      final second = await manager.createProject('索引项目二');
      final projectOneBefore = await projectFile(first.id).readAsString();
      final projectTwoBefore = await projectFile(second.id).readAsString();
      final indexFile = File(p.join(tempDir.path, 'projects.json'));
      await indexFile.writeAsString('{{{');
      final report = RepairReport();

      final index = await storage.loadIndex(report: report);
      expect(index.projects.map((item) => item.name), containsAll(['索引项目一', '索引项目二']));
      expect(index.projects, hasLength(2));
      expect(await File('${indexFile.path}.bak').exists(), isTrue);
      expect(await projectFile(first.id).readAsString(), projectOneBefore);
      expect(await projectFile(second.id).readAsString(), projectTwoBefore);
      expect(report.changedFiles.single.rebuilt, isTrue);
    });

    test('索引中缺失名称与时间时按文件名与文件修改时间回退', () async {
      final project = await manager.createProject('回退项目');
      final indexFile = File(p.join(tempDir.path, 'projects.json'));
      await indexFile.writeAsString(
        jsonEncode({
          'schemaVersion': 1,
          'projects': [
            {'id': project.id},
          ],
        }),
      );
      final report = RepairReport();

      final index = await storage.loadIndex(report: report);
      expect(index.projects.single.name, '恢复的项目');
      expect(index.projects.single.updatedAt, isNotNull);
      expect(report.isNotEmpty, isTrue);
    });
  });
}
