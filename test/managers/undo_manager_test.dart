import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:stage_design/data/json_storage.dart';
import 'package:stage_design/domain/session.dart';
import 'package:stage_design/domain/shot.dart';
import 'package:stage_design/domain/stage_state.dart';
import 'package:stage_design/project_manager.dart';
import 'package:stage_design/session_manager.dart';
import 'package:stage_design/tools/stage_tools.dart';
import 'package:stage_design/undo_manager.dart';

void main() {
  late Directory tempDir;
  late JsonStorage storage;
  late UndoManager undo;
  late StageToolService tools;
  late Session session;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('stage_design_undo_');
    storage = JsonStorage(tempDir);
    await storage.initialize();
    final project = await ProjectManager(storage).createProject('撤销项目');
    session = await storage.loadSession(project.activeSessionId);
    undo = UndoManager(storage);
    tools = StageToolService();
  });

  tearDown(() async {
    await tempDir.delete(recursive: true);
  });

  test('同一分镜连续操作可逐步撤销与重做', () async {
    final shotId = session.activeShotId;

    final placed = tools.placeActors(
      session.shots.single.stageState,
      actors: const ['A'],
    );
    expect(undo.beginSequence(session).ok, isTrue);
    var current = await _saveState(storage, session, placed.state);
    expect(undo.commitSequence().ok, isTrue);

    final moved = tools.moveActor(
      current.shots.single.stageState,
      actor: 'A',
      target: const MoveTarget.delta(dx: 1, dz: 0),
    );
    expect(undo.beginSequence(current).ok, isTrue);
    current = await _saveState(storage, current, moved.state);
    expect(undo.commitSequence().ok, isTrue);
    expect(_actorX(current, 'A'), 1);

    final undoMove = await undo.undo(current);
    expect(undoMove.result.ok, isTrue);
    current = undoMove.session;
    expect(_actorX(current, 'A'), 0);
    expect(undo.canUndo(shotId), isTrue);

    final undoPlace = await undo.undo(current);
    expect(undoPlace.result.ok, isTrue);
    current = undoPlace.session;
    expect(current.shots.single.stageState.actors, isEmpty);
    expect(undo.canUndo(shotId), isFalse);

    final nothingToUndo = await undo.undo(current);
    expect(nothingToUndo.result.ok, isFalse);
    expect(nothingToUndo.result.error!.code, UndoErrorCodes.nothingToUndo);

    final redoPlace = await undo.redo(current);
    expect(redoPlace.result.ok, isTrue);
    current = redoPlace.session;
    expect(_actorX(current, 'A'), 0);

    final redoMove = await undo.redo(current);
    expect(redoMove.result.ok, isTrue);
    current = redoMove.session;
    expect(_actorX(current, 'A'), 1);
    expect(undo.canRedo(shotId), isFalse);

    final nothingToRedo = await undo.redo(current);
    expect(nothingToRedo.result.ok, isFalse);
    expect(nothingToRedo.result.error!.code, UndoErrorCodes.nothingToRedo);

    final reloaded = await storage.loadSession(session.id);
    expect(_actorX(reloaded, 'A'), 1);
  });

  test('各分镜的撤销栈互相独立', () async {
    final shot1Id = session.activeShotId;
    final shotManager = SessionManager(storage);

    var current = await _runWithUndo(
      undo,
      storage,
      session,
      tools.placeActors(session.shots.single.stageState, actors: const ['A']),
    );
    current = await _runWithUndo(
      undo,
      storage,
      current,
      tools.moveActor(
        current.shots.single.stageState,
        actor: 'A',
        target: const MoveTarget.delta(dx: 1, dz: 0),
      ),
    );

    current = await shotManager.createShot(current);
    final shot2Id = current.activeShotId;
    final shot2State = current.shots.firstWhere((shot) => shot.id == shot2Id);
    current = await _runWithUndo(
      undo,
      storage,
      current,
      tools.placeActors(shot2State.stageState, actors: const ['B']),
    );
    current = await _runWithUndo(
      undo,
      storage,
      current,
      tools.moveActor(
        current.shots.firstWhere((shot) => shot.id == shot2Id).stageState,
        actor: 'B',
        target: const MoveTarget.delta(dx: 0, dz: 1),
      ),
    );

    final shot2Undo = await undo.undo(current);
    current = shot2Undo.session;
    expect(shot2Undo.result.ok, isTrue);
    expect(_actorX(current, 'B'), 0);
    expect(_actorX(current, 'A'), 1);

    final storedAfterShot2Undo = await storage.loadSession(session.id);
    final storedShot1 = storedAfterShot2Undo.shots.firstWhere(
      (shot) => shot.id == shot1Id,
    );
    expect(
      storedShot1.stageState.actors
          .firstWhere((actor) => actor.label == 'A')
          .position
          .x,
      1,
    );

    current = await shotManager.activateShot(current, shot1Id);
    final shot1Undo = await undo.undo(current);
    current = shot1Undo.session;
    expect(_actorX(current, 'A'), 0);
    expect(
      current.shots
          .firstWhere((shot) => shot.id == shot2Id)
          .stageState
          .actors
          .length,
      2,
    );

    current = await shotManager.activateShot(current, shot2Id);
    final shot2UndoAgain = await undo.undo(current);
    expect(shot2UndoAgain.session.activeShotId, shot2Id);
    expect(
      shot2UndoAgain.session.shots
          .firstWhere((shot) => shot.id == shot2Id)
          .stageState
          .actors
          .map((actor) => actor.label),
      ['A'],
    );
    expect(_actorX(shot2UndoAgain.session, 'A'), 1);
  });

  test('序列中途失败时整段回滚且不进入撤销栈', () async {
    final shotId = session.activeShotId;
    final originalJson = session.toJson();

    expect(undo.beginSequence(session).ok, isTrue);
    final placed = tools.placeActors(
      session.shots.single.stageState,
      actors: const ['A'],
    );
    var current = await _saveState(storage, session, placed.state);
    final afterPlaceJson = current.toJson();
    final failed = tools.moveActor(
      current.shots.single.stageState,
      actor: '不存在',
      target: const MoveTarget.delta(dx: 1, dz: 0),
    );
    expect(failed.result.ok, isFalse);

    final rolledBack = await undo.rollbackSequence(current);

    expect(rolledBack.result.ok, isTrue);
    expect(rolledBack.session.toJson(), originalJson);
    expect(undo.canUndo(shotId), isFalse);
    // v0.2：rollbackSequence 只回滚内存、不写盘；磁盘保留回滚前已保存的状态。
    expect((await storage.loadSession(session.id)).toJson(), afterPlaceJson);
  });

  test('成功的多步序列只产生一个撤销步', () async {
    final shotId = session.activeShotId;

    expect(undo.beginSequence(session).ok, isTrue);
    var current = await _saveState(
      storage,
      session,
      tools
          .placeActors(session.shots.single.stageState, actors: const ['A'])
          .state,
    );
    current = await _saveState(
      storage,
      current,
      tools
          .moveActor(
            current.shots.single.stageState,
            actor: 'A',
            target: const MoveTarget.delta(dx: 1, dz: 0),
          )
          .state,
    );
    expect(undo.commitSequence().ok, isTrue);
    expect(_actorX(current, 'A'), 1);

    final undone = await undo.undo(current);
    expect(undone.session.shots.single.stageState.actors, isEmpty);
    expect(undo.canUndo(shotId), isFalse);

    final redone = await undo.redo(undone.session);
    expect(_actorX(redone.session, 'A'), 1);
  });

  test('AC-36 三名演员同时向后一步，撤销一次即全部恢复', () async {
    final placed = tools.placeActors(
      session.shots.single.stageState,
      actors: const ['A', 'B', 'C'],
    );
    var current = await _runWithUndo(undo, storage, session, placed);
    final before = {
      for (final label in const ['A', 'B', 'C']) label: _actorZ(current, label),
    };

    // 一次批量指令让三人同时向后一步（沿 z 轴负方向）。
    final moved = tools.moveActors(
      current.shots.single.stageState,
      actors: const ['A', 'B', 'C'],
      target: const MoveTarget.delta(dx: 0, dz: -1),
    );
    expect(moved.result.ok, isTrue);
    current = await _runWithUndo(undo, storage, current, moved);

    for (final entry in before.entries) {
      expect(_actorZ(current, entry.key), closeTo(entry.value - 1, 1e-9));
    }

    // 批量移动只产生一个撤销步，撤销一次三人全部回到原位。
    final undone = await undo.undo(current);
    expect(undone.result.ok, isTrue);
    for (final entry in before.entries) {
      expect(_actorZ(undone.session, entry.key), closeTo(entry.value, 1e-9));
    }
  });

  test('未开启或重复开启序列时返回明确错误且不修改状态', () async {
    final missing = await undo.rollbackSequence(session);
    expect(missing.result.error!.code, UndoErrorCodes.noOpenSequence);
    expect(missing.session, same(session));

    expect(undo.beginSequence(session).ok, isTrue);
    final duplicated = undo.beginSequence(session);
    expect(duplicated.ok, isFalse);
    expect(duplicated.error!.code, UndoErrorCodes.sequenceAlreadyOpen);

    expect(undo.commitSequence().ok, isTrue);
    final committedAgain = undo.commitSequence();
    expect(committedAgain.ok, isFalse);
    expect(committedAgain.error!.code, UndoErrorCodes.noOpenSequence);
  });
}

/// 将工具产出的舞台状态写回激活分镜，模拟一次操作落盘。
Future<Session> _saveState(
  JsonStorage storage,
  Session session,
  StageState state,
) async {
  final shots = [...session.shots];
  final index = shots.indexWhere((shot) => shot.id == session.activeShotId);
  final Shot shot = shots[index];
  shots[index] = shot.copyWith(stageState: state);
  final updated = Session(
    id: session.id,
    projectId: session.projectId,
    title: session.title,
    activeShotId: session.activeShotId,
    shots: shots,
    messages: session.messages,
  );
  await storage.saveSession(updated);
  return updated;
}

/// 开始序列、写入操作结果并提交。
Future<Session> _runWithUndo(
  UndoManager undo,
  JsonStorage storage,
  Session session,
  StageToolOutcome outcome,
) async {
  expect(outcome.result.ok, isTrue);
  expect(undo.beginSequence(session).ok, isTrue);
  final updated = await _saveState(storage, session, outcome.state);
  expect(undo.commitSequence().ok, isTrue);
  return updated;
}

double _actorX(Session session, String label) {
  return session.shots
      .firstWhere((shot) => shot.id == session.activeShotId)
      .stageState
      .actors
      .firstWhere((actor) => actor.label == label)
      .position
      .x;
}

double _actorZ(Session session, String label) {
  return session.shots
      .firstWhere((shot) => shot.id == session.activeShotId)
      .stageState
      .actors
      .firstWhere((actor) => actor.label == label)
      .position
      .z;
}
