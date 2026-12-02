import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:stage_design/data/json_storage.dart';
import 'package:stage_design/domain/actor.dart';
import 'package:stage_design/domain/chat_message.dart';
import 'package:stage_design/domain/position2d.dart';
import 'package:stage_design/domain/preview_aspect.dart';
import 'package:stage_design/domain/session.dart';
import 'package:stage_design/domain/shot.dart';
import 'package:stage_design/domain/stage_state.dart';
import 'package:stage_design/project_manager.dart';
import 'package:stage_design/session_manager.dart';

/// 在会话上追加一条用户消息，便于验证清理缓存只动聊天记录。
Session _withMessage(Session session, String id, String content, DateTime at) {
  return Session(
    id: session.id,
    projectId: session.projectId,
    title: session.title,
    activeShotId: session.activeShotId,
    shots: session.shots,
    messages: [
      ChatMessage(
        id: id,
        role: ChatRole.user,
        type: 'text',
        content: content,
        createdAt: at,
      ),
    ],
  );
}

void main() {
  late Directory tempDir;
  late JsonStorage storage;
  late ProjectManager manager;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('stage_design_projects_');
    storage = JsonStorage(tempDir);
    await storage.initialize();
    manager = ProjectManager(storage);
  });

  tearDown(() async {
    await tempDir.delete(recursive: true);
  });

  test('新建项目会持久化默认会话和激活的分镜 1', () async {
    final project = await manager.createProject('  毕业戏第三幕  ');

    expect(project.name, '毕业戏第三幕');
    expect(project.stageLengthCells, 3);
    expect(project.stageWidthCells, 3);
    expect(project.previewAspect, PreviewAspect.free);
    expect(project.stageWidthM, 12);
    expect(project.stageDepthM, 9);
    expect(project.sessionIds, [project.activeSessionId]);

    final session = await storage.loadSession(project.activeSessionId);
    expect(session.projectId, project.id);
    expect(session.shots, hasLength(1));
    expect(session.shots.single.title, '分镜 1');
    expect(session.shots.single.orderIndex, 1);
    expect(session.activeShotId, session.shots.single.id);
    expect(session.shots.single.stageState.actors, isEmpty);
    expect(session.shots.single.stageState.viewMode, ViewMode.camera);
    expect(session.messages, isEmpty);

    final reloadedStorage = JsonStorage(tempDir);
    final restoredProject = await reloadedStorage.loadProject(project.id);
    final restoredSession = await reloadedStorage.loadSession(session.id);
    expect(restoredProject.toJson(), project.toJson());
    expect(restoredSession.toJson(), session.toJson());
    expect((await reloadedStorage.loadIndex()).projects.single.name, '毕业戏第三幕');
  });

  test('新建项目按预计人数初始化舞台格数', () async {
    final project = await manager.createProject('群戏', expectedPeople: 12);

    expect(project.stageLengthCells, 6);
    expect(project.stageWidthCells, 4);
    expect(project.stageWidthM, 24);
    expect(project.stageDepthM, 12);
  });

  test('预计人数超出 1–24 时拒绝新建项目', () async {
    await expectLater(
      manager.createProject('群戏', expectedPeople: 0),
      throwsArgumentError,
    );
    await expectLater(
      manager.createProject('群戏', expectedPeople: 25),
      throwsArgumentError,
    );
    expect((await storage.loadIndex()).projects, isEmpty);
  });

  test('空白项目名在新建和重命名时都会被拒绝', () async {
    final project = await manager.createProject('原项目');

    await expectLater(manager.createProject('   '), throwsArgumentError);
    await expectLater(
      manager.renameProject(project.id, '\t\n'),
      throwsArgumentError,
    );
    expect((await storage.loadIndex()).projects, hasLength(1));
    expect((await storage.loadProject(project.id)).name, '原项目');
  });

  test('重命名同步更新项目文件和项目索引', () async {
    final project = await manager.createProject('旧名称');
    final originalSessionId = project.activeSessionId;

    final renamed = await manager.renameProject(project.id, '  新名称  ');

    expect(renamed.name, '新名称');
    expect(renamed.activeSessionId, originalSessionId);
    expect((await storage.loadProject(project.id)).name, '新名称');
    expect((await storage.loadIndex()).projects.single.name, '新名称');
    expect(
      (await storage.loadSession(originalSessionId)).projectId,
      project.id,
    );
  });

  test('修改舞台尺寸并按新边界钳制越界演员', () async {
    final project = await manager.createProject('群戏');
    final session = await storage.loadSession(project.activeSessionId);
    final shot = session.shots.single;
    await storage.saveSession(
      Session(
        id: session.id,
        projectId: session.projectId,
        title: session.title,
        activeShotId: session.activeShotId,
        shots: [
          shot.copyWith(
            stageState: StageState(
              viewMode: shot.stageState.viewMode,
              camera: shot.stageState.camera,
              actors: const [
                Actor(
                  id: 'actor_1',
                  label: '演员A',
                  color: '#336699',
                  position: Position2D(x: 7.9, z: 4.3),
                  facingDeg: 0,
                ),
                Actor(
                  id: 'actor_2',
                  label: '演员B',
                  color: '#993366',
                  position: Position2D(x: 0, z: 0),
                  facingDeg: 0,
                ),
              ],
            ),
          ),
        ],
        messages: session.messages,
      ),
    );

    final actorSession = await storage.loadSession(session.id);
    final result = manager.updateStageCells(
      project,
      actorSession,
      lengthCells: 4,
      widthCells: 3,
    );

    expect(result.project.stageLengthCells, 4);
    expect(result.project.stageWidthCells, 3);
    expect(result.clampedActors, ['第1帧 演员A']);

    // 钳制结果先体现在内存草稿中，未保存前不会落盘。
    final draftActors = result.session.shots.single.stageState.actors;
    expect(draftActors.first.position.x, closeTo(7.7, 1e-9));
    expect(draftActors.first.position.z, closeTo(4.2, 1e-9));
    expect(draftActors.last.position.x, 0);
    expect(draftActors.last.position.z, 0);

    // 显式保存后才落盘。
    await manager.saveProject(result.project);
    await SessionManager(storage).save(result.session);

    final restored = await storage.loadProject(project.id);
    expect(restored.stageLengthCells, 4);
    expect(restored.stageWidthCells, 3);
    expect(restored.stageWidthM, 16);
    expect(restored.stageDepthM, 9);

    final restoredSession = await storage.loadSession(session.id);
    expect(restoredSession.shots, hasLength(1));
    expect(restoredSession.shots.single.orderIndex, 1);
    final actors = restoredSession.shots.single.stageState.actors;
    expect(actors.first.position.x, closeTo(7.7, 1e-9));
    expect(actors.first.position.z, closeTo(4.2, 1e-9));
    expect(actors.last.position.x, 0);
    expect(actors.last.position.z, 0);
  });

  test('舞台格数超出 3–12 时拒绝修改', () async {
    final project = await manager.createProject('群戏');
    final session = await storage.loadSession(project.activeSessionId);

    expect(
      () => manager.updateStageCells(
        project,
        session,
        lengthCells: 2,
        widthCells: 3,
      ),
      throwsArgumentError,
    );
    expect(
      () => manager.updateStageCells(
        project,
        session,
        lengthCells: 3,
        widthCells: 13,
      ),
      throwsArgumentError,
    );

    final restored = await storage.loadProject(project.id);
    expect(restored.stageLengthCells, 3);
    expect(restored.stageWidthCells, 3);
  });

  test('修改预览画幅并持久化', () async {
    final project = await manager.createProject('群戏');
    expect(project.previewAspect, PreviewAspect.free);

    final updated = manager.updatePreviewAspect(
      project,
      PreviewAspect.ratio16x9,
    );
    expect(updated.previewAspect, PreviewAspect.ratio16x9);

    // v0.2：画幅改动是草稿，显式保存后才落盘。
    await manager.saveProject(updated);
    final restored = await storage.loadProject(project.id);
    expect(restored.previewAspect, PreviewAspect.ratio16x9);
  });

  test('删除项目会同步删除会话和分镜缩略图', () async {
    final project = await manager.createProject('待删除项目');
    final session = await storage.loadSession(project.activeSessionId);
    final shot = session.shots.single;
    final thumbnailPath = 'thumbnails/${shot.id}-camera.png';
    final thumbnail = File(p.join(tempDir.path, thumbnailPath));
    await thumbnail.parent.create(recursive: true);
    await thumbnail.writeAsBytes([1, 2, 3]);
    await storage.saveSession(
      Session(
        id: session.id,
        projectId: session.projectId,
        title: session.title,
        activeShotId: session.activeShotId,
        shots: [
          Shot(
            id: shot.id,
            orderIndex: shot.orderIndex,
            title: shot.title,
            note: shot.note,
            topThumbnailPath: null,
            cameraThumbnailPath: thumbnailPath,
            thumbnailView: ThumbnailView.camera,
            stageState: shot.stageState,
          ),
        ],
        messages: session.messages,
      ),
    );

    await manager.deleteProject(project.id);

    expect((await storage.loadIndex()).projects, isEmpty);
    expect(
      File(p.join(tempDir.path, 'projects', '${project.id}.json')).existsSync(),
      isFalse,
    );
    expect(
      File(p.join(tempDir.path, 'sessions', '${session.id}.json')).existsSync(),
      isFalse,
    );
    expect(thumbnail.existsSync(), isFalse);
  });

  test('清理缓存清空所有会话聊天记录，分镜与项目配置不变', () async {
    final first = await manager.createProject('项目一');
    final second = await manager.createProject('项目二', expectedPeople: 8);
    final firstSession = await storage.loadSession(first.activeSessionId);
    final secondSession = await storage.loadSession(second.activeSessionId);
    final now = DateTime(2026, 11, 20, 10);
    await storage.saveSession(_withMessage(firstSession, 'm1', '第一次对话', now));
    await storage.saveSession(_withMessage(secondSession, 'm2', '第二次对话', now));

    expect(await manager.clearAllChatMessages(), 2);

    final restoredFirst = await storage.loadSession(firstSession.id);
    final restoredSecond = await storage.loadSession(secondSession.id);
    expect(restoredFirst.messages, isEmpty);
    expect(restoredSecond.messages, isEmpty);
    expect(
      restoredFirst.shots.single.toJson(),
      firstSession.shots.single.toJson(),
    );
    expect((await storage.loadProject(first.id)).toJson(), first.toJson());

    // 再清理一次没有可清理内容。
    expect(await manager.clearAllChatMessages(), 0);
  });

  test('项目 JSON 无法解析时仍可删除（B-61）', () async {
    final project = await manager.createProject('损坏项目');
    final session = await storage.loadSession(project.activeSessionId);

    // 覆写项目文件为无法解析的内容，模拟旧版生成的损坏文件。
    final projectFile = File(
      p.join(tempDir.path, 'projects', '${project.id}.json'),
    );
    await projectFile.writeAsString('{ 这不是合法 JSON ');

    // 删除不应因项目 JSON 解析失败而抛错。
    await manager.deleteProject(project.id);

    expect((await storage.loadIndex()).projects, isEmpty);
    expect(projectFile.existsSync(), isFalse);
    // 会话文件本身有效，应通过扫描归属被一并删除。
    expect(
      File(p.join(tempDir.path, 'sessions', '${session.id}.json')).existsSync(),
      isFalse,
    );
  });
}
