import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:stage_design/data/json_storage.dart';
import 'package:stage_design/domain/actor.dart';
import 'package:stage_design/domain/position2d.dart';
import 'package:stage_design/domain/session.dart';
import 'package:stage_design/domain/stage_state.dart';
import 'package:stage_design/project_manager.dart';
import 'package:stage_design/session_manager.dart';

void main() {
  late Directory tempDir;
  late JsonStorage storage;
  late ProjectManager projectManager;
  late SessionManager manager;
  late Session session;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('stage_design_sessions_');
    storage = JsonStorage(tempDir);
    await storage.initialize();
    projectManager = ProjectManager(storage);
    manager = SessionManager(storage);
    final project = await projectManager.createProject('分镜测试项目');
    session = await storage.loadSession(project.activeSessionId);
  });

  tearDown(() async {
    await tempDir.delete(recursive: true);
  });

  test('新建分镜复制当前状态并插入激活分镜之后', () async {
    final firstShot = session.shots.single;
    await storage.saveSession(
      Session(
        id: session.id,
        projectId: session.projectId,
        title: session.title,
        activeShotId: firstShot.id,
        shots: [
          firstShot.copyWith(
            stageState: StageState(
              viewMode: ViewMode.camera,
              actors: const [
                Actor(
                  id: 'actor_a',
                  label: 'A',
                  color: '#FF0000',
                  position: Position2D(x: 0, z: 0),
                  facingDeg: 0,
                ),
              ],
              camera: firstShot.stageState.camera,
            ),
          ),
        ],
        messages: session.messages,
      ),
    );
    final sessionWithActor = await storage.loadSession(session.id);

    final updated = await manager.createShot(sessionWithActor);

    expect(updated.shots, hasLength(2));
    expect(updated.shots.map((shot) => shot.orderIndex), [1, 2]);
    expect(updated.shots[1].title, '分镜 2');
    expect(updated.shots[1].stageState.actors.single.label, 'A');
    expect(updated.activeShotId, updated.shots[1].id);
    expect(updated.shots[1].note, '');
    expect(updated.shots[1].cameraThumbnailPath, isNull);
    // v0.2：新建分镜是草稿，未保存前磁盘不变；save 后才落盘。
    expect((await storage.loadSession(session.id)).shots, hasLength(1));
    await manager.save(updated);
    expect((await storage.loadSession(session.id)).toJson(), updated.toJson());
  });

  test('在中间新建分镜时插入激活分镜之后并重新编号', () async {
    final once = await manager.createShot(session);
    final twice = await manager.createShot(once);
    final firstShot = twice.shots.first;
    final lastShot = twice.shots.last;
    final activated = await manager.activateShot(twice, firstShot.id);

    final inserted = await manager.createShot(activated);

    expect(inserted.shots.map((shot) => shot.orderIndex), [1, 2, 3, 4]);
    expect(inserted.shots[1].title, '分镜 2');
    expect(inserted.shots[1].id, inserted.activeShotId);
    expect(inserted.shots[3].id, lastShot.id);
  });

  test('切换分镜只更新激活项，不追加系统消息', () async {
    final created = await manager.createShot(session);
    final firstShot = created.shots.first;
    final secondShot = created.shots.last;

    expect(created.activeShotId, secondShot.id);

    final switched = await manager.activateShot(created, firstShot.id);

    expect(switched.activeShotId, firstShot.id);
    // v0.3：界面点击切换不产生聊天消息，确认消息由 Agent 层追加（B-68、B-69）。
    expect(switched.messages, isEmpty);
    // v0.2：切换分镜是草稿，未保存前磁盘仍是原始单帧；save 后才落盘两帧并更新激活项。
    final diskBefore = await storage.loadSession(session.id);
    expect(diskBefore.shots, hasLength(1));
    await manager.save(switched);
    final diskAfter = await storage.loadSession(session.id);
    expect(diskAfter.shots, hasLength(2));
    expect(diskAfter.activeShotId, firstShot.id);

    final repeated = await manager.activateShot(switched, firstShot.id);
    expect(repeated.messages, isEmpty);
  });

  test('修改标题与备注只更新元信息且允许重名', () async {
    final created = await manager.createShot(session);
    final firstShot = created.shots.first;
    final secondShot = created.shots.last;
    final originalState = firstShot.stageState.toJson();

    final renamed = await manager.updateShot(
      created,
      firstShot.id,
      title: '  开场  ',
      note: '  演员从左侧进入  ',
    );

    final updatedFirst = renamed.shots.first;
    expect(updatedFirst.title, '开场');
    expect(updatedFirst.note, '演员从左侧进入');
    expect(updatedFirst.orderIndex, firstShot.orderIndex);
    expect(updatedFirst.stageState.toJson(), originalState);
    expect(renamed.activeShotId, secondShot.id);

    final duplicated = await manager.updateShot(
      renamed,
      secondShot.id,
      title: '开场',
      note: '',
    );
    expect(duplicated.shots.map((shot) => shot.title), ['开场', '开场']);
    await expectLater(
      manager.updateShot(duplicated, secondShot.id, title: '   ', note: ''),
      throwsArgumentError,
    );
  });

  test('删除分镜后序号连续并激活前一帧', () async {
    final once = await manager.createShot(session);
    final twice = await manager.createShot(once);
    final middleShot = twice.shots[1];
    final activated = await manager.activateShot(twice, middleShot.id);

    final deleted = await manager.deleteShot(activated, middleShot.id);

    expect(deleted.shots, hasLength(2));
    expect(deleted.shots.map((shot) => shot.orderIndex), [1, 2]);
    expect(deleted.activeShotId, deleted.shots.first.id);
    expect(deleted.shots.any((shot) => shot.id == middleShot.id), isFalse);
    // v0.2：删除是草稿，未保存前磁盘仍是原始单帧；save 后才落盘为 2 帧。
    expect((await storage.loadSession(session.id)).shots, hasLength(1));
    await manager.save(deleted);
    expect((await storage.loadSession(session.id)).shots, hasLength(2));
  });

  test('删除最后一个分镜自动创建空分镜 1', () async {
    final onlyShot = session.shots.single;

    final deleted = await manager.deleteShot(session, onlyShot.id);

    expect(deleted.shots, hasLength(1));
    expect(deleted.shots.single.title, '分镜 1');
    expect(deleted.shots.single.orderIndex, 1);
    expect(deleted.shots.single.stageState.actors, isEmpty);
    expect(deleted.shots.single.stageState.viewMode, ViewMode.camera);
    expect(deleted.shots.single.id, isNot(onlyShot.id));
    expect(deleted.activeShotId, deleted.shots.single.id);
    // v0.2：删除是草稿，未保存前磁盘仍是原分镜；save 后才替换为新建的空分镜 1。
    expect(
      (await storage.loadSession(session.id)).shots.single.id,
      onlyShot.id,
    );
    await manager.save(deleted);
    expect(
      (await storage.loadSession(session.id)).shots.single.id,
      deleted.shots.single.id,
    );
  });
}
