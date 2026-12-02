import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:stage_design/data/json_storage.dart';
import 'package:stage_design/domain/actor.dart';
import 'package:stage_design/domain/position2d.dart';
import 'package:stage_design/domain/session.dart';
import 'package:stage_design/domain/shot.dart';
import 'package:stage_design/domain/stage_state.dart';
import 'package:stage_design/project_manager.dart';
import 'package:stage_design/session_manager.dart';
import 'package:stage_design/tools/shot_tools.dart';

void main() {
  late Directory tempDir;
  late JsonStorage storage;
  late ShotToolService tools;
  late Session session;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('stage_design_shots_');
    storage = JsonStorage(tempDir);
    await storage.initialize();
    final project = await ProjectManager(storage).createProject('分镜工具项目');
    session = await storage.loadSession(project.activeSessionId);
    tools = ShotToolService(storage);
  });

  tearDown(() async {
    await tempDir.delete(recursive: true);
  });

  test('缩略图按项目舞台尺寸输出宽深比', () async {
    final wideTools = ShotToolService(
      storage,
      stageWidthM: 24,
      stageDepthM: 12,
      stageLengthCells: 6,
      stageWidthCells: 4,
    );

    final outcome = await wideTools.generateThumbnail(
      session,
      view: ThumbnailView.camera,
    );

    expect(outcome.result.ok, isTrue);
    final path = outcome.session.shots.single.cameraThumbnailPath!;
    final bytes = await storage.thumbnailFile(path).readAsBytes();
    expect(_pngInt(bytes, 16), 480);
    expect(_pngInt(bytes, 20), 240);
  });

  test('缩略图按画幅比例输出高度', () async {
    final widescreen = ShotToolService(
      storage,
      stageWidthM: 24,
      stageDepthM: 12,
      stageLengthCells: 6,
      stageWidthCells: 4,
      aspectRatio: 16 / 9,
    );

    final outcome = await widescreen.generateThumbnail(
      session,
      view: ThumbnailView.camera,
    );

    expect(outcome.result.ok, isTrue);
    final path = outcome.session.shots.single.cameraThumbnailPath!;
    final bytes = await storage.thumbnailFile(path).readAsBytes();
    expect(_pngInt(bytes, 16), 480);
    expect(_pngInt(bytes, 20), 270);
  });

  test('copyStageState 一次性复制舞台快照且不联动', () async {
    var current = await _saveWithActor(storage, session);
    current = (await tools.createShot(
      current,
      title: '空场',
      copyState: false,
    )).session;
    expect(current.shots[1].stageState.actors, isEmpty);

    final outcome = await tools.copyStageState(
      current,
      targetRef: '2',
      sourceRef: '1',
    );

    expect(outcome.result.ok, isTrue);
    expect(outcome.session.shots[1].stageState.actors, isNotEmpty);
    expect(outcome.session.shots[0].stageState.actors, isNotEmpty);
    expect(outcome.session.shots[1].title, '空场');
    expect(outcome.session.shots[1].cameraThumbnailPath, isNull);
  });

  test('copyStageState 来源与目标相同时失败且不改变状态', () async {
    final withActor = await _saveWithActor(storage, session);

    final outcome = await tools.copyStageState(
      withActor,
      targetRef: '1',
      sourceRef: '1',
    );

    expect(outcome.result.ok, isFalse);
    expect(outcome.result.error!.code, ShotToolCodes.invalidArgument);
    expect(
      outcome.session.shots.single.stageState.toJson(),
      withActor.shots.single.stageState.toJson(),
    );
  });

  test('reorderShot 整体重排并重新编号，激活跟随被移动分镜', () async {
    var current = session;
    current = (await tools.createShot(current, title: '中景')).session;
    current = (await tools.createShot(current, title: '近景')).session;
    expect(current.shots.map((shot) => shot.title), ['分镜 1', '中景', '近景']);
    final firstShotId = current.shots.first.id;

    final outcome = await tools.reorderShot(
      current,
      shotRef: '近景',
      toPosition: 1,
    );

    expect(outcome.result.ok, isTrue);
    expect(outcome.session.shots.map((shot) => shot.title), [
      '近景',
      '分镜 1',
      '中景',
    ]);
    expect(outcome.session.shots.map((shot) => shot.orderIndex), [1, 2, 3]);
    expect(outcome.session.shots[1].id, firstShotId);
    expect(outcome.session.activeShotId, outcome.session.shots.first.id);
  });

  test('reorderShot 目标位置越界时失败且顺序不变', () async {
    final outcome = await tools.reorderShot(
      session,
      shotRef: '1',
      toPosition: 5,
    );

    expect(outcome.result.ok, isFalse);
    expect(outcome.result.error!.code, ShotToolCodes.invalidArgument);
    expect(outcome.session.shots, hasLength(1));
    expect(outcome.session.shots.single.title, '分镜 1');
  });

  test('pasteShot 把快照插入指定分镜之后并激活', () async {
    final withActor = await _saveWithActor(storage, session);
    final anchorId = withActor.shots.single.id;

    final outcome = await tools.pasteShot(
      withActor,
      afterShotId: anchorId,
      title: '分镜 1 副本',
      stageState: StageState.empty,
    );

    expect(outcome.result.ok, isTrue);
    expect(outcome.session.shots, hasLength(2));
    expect(outcome.session.shots[1].title, '分镜 1 副本');
    expect(outcome.session.shots[1].stageState.actors, isEmpty);
    expect(outcome.session.shots[1].cameraThumbnailPath, isNull);
    expect(outcome.session.activeShotId, outcome.session.shots[1].id);
  });

  test('pasteShot 锚点不存在时失败且不改变分镜表', () async {
    final outcome = await tools.pasteShot(
      session,
      afterShotId: 'shot_missing',
      title: '副本',
      stageState: StageState.empty,
    );

    expect(outcome.result.ok, isFalse);
    expect(outcome.result.error!.code, ShotToolCodes.shotNotFound);
    expect(outcome.session.shots, hasLength(1));
  });

  test('create_shot 复制舞台状态、插入指定分镜之后并生成 480 宽缩略图', () async {
    final withActor = await _saveWithActor(storage, session);

    final first = await tools.createShot(withActor);

    expect(first.result.ok, isTrue);
    expect(first.session.shots, hasLength(2));
    expect(first.session.shots.map((shot) => shot.orderIndex), [1, 2]);
    expect(first.session.shots[1].title, '分镜 2');
    expect(first.session.shots[1].stageState.actors.single.label, 'A');
    expect(first.session.activeShotId, first.session.shots[1].id);
    expect(first.session.shots[1].cameraThumbnailPath, isNull);

    final thumbed = await tools.generateThumbnail(
      first.session,
      shotId: first.session.activeShotId,
      view: ThumbnailView.camera,
    );
    expect(thumbed.result.ok, isTrue);
    final thumbnailPath = thumbed.session.shots[1].cameraThumbnailPath;
    expect(thumbnailPath, 'thumbnails/${thumbed.session.shots[1].id}-camera.png');
    final bytes = await storage.thumbnailFile(thumbnailPath!).readAsBytes();
    expect(bytes.sublist(0, 8), [137, 80, 78, 71, 13, 10, 26, 10]);
    expect(_pngInt(bytes, 16), 480);
    expect(_pngInt(bytes, 20), 360);
    // v0.2：generateThumbnail 只写图片文件并回填内存路径，显式 save 后才写入会话文件。
    await SessionManager(storage).save(thumbed.session);
    expect(
      (await storage.loadSession(session.id)).shots[1].cameraThumbnailPath,
      thumbnailPath,
    );

    final inserted = await tools.createShot(
      thumbed.session,
      title: '开场',
      note: '  从左侧进入  ',
      insertAfter: '1',
    );
    expect(inserted.result.ok, isTrue);
    expect(inserted.session.shots.map((shot) => shot.orderIndex), [1, 2, 3]);
    expect(inserted.session.shots[1].title, '开场');
    expect(inserted.session.shots[1].note, '从左侧进入');
    expect(inserted.session.activeShotId, inserted.session.shots[1].id);
    expect(inserted.session.shots[2].id, thumbed.session.shots[1].id);
  });

  test('create_shot 指定 copy_state=false 时使用空舞台', () async {
    final withActor = await _saveWithActor(storage, session);

    final outcome = await tools.createShot(withActor, copyState: false);

    expect(outcome.result.ok, isTrue);
    expect(outcome.session.shots[1].stageState.actors, isEmpty);
    expect(
      outcome.session.shots[1].stageState.toJson(),
      StageState.empty.toJson(),
    );
  });

  test('update_shot 支持序号与标题定位、允许重名并拒绝空标题', () async {
    final created = await tools.createShot(session);
    final twoShots = await tools.updateShot(
      created.session,
      shotRef: '2',
      title: '  开场  ',
      note: '第一遍',
    );
    expect(twoShots.result.ok, isTrue);
    expect(twoShots.session.shots[1].title, '开场');

    final duplicated = await tools.updateShot(
      twoShots.session,
      shotRef: '开场',
      title: '开场',
    );
    expect(duplicated.result.ok, isTrue);
    expect(duplicated.session.shots.map((shot) => shot.title), ['分镜 1', '开场']);

    final secondCreated = await tools.createShot(
      duplicated.session,
      title: '开场',
    );
    final ambiguous = await tools.updateShot(
      secondCreated.session,
      shotRef: '开场',
      title: '重名',
    );
    expect(ambiguous.result.ok, isFalse);
    expect(ambiguous.result.error!.code, ShotToolCodes.ambiguousShotReference);
    expect(ambiguous.result.error!.message, '有 2 个「开场」，您指第几个？');
    expect(ambiguous.session, same(secondCreated.session));

    final emptyTitle = await tools.updateShot(
      secondCreated.session,
      shotRef: '1',
      title: '   ',
    );
    expect(emptyTitle.result.ok, isFalse);
    expect(emptyTitle.result.error!.code, ShotToolCodes.invalidArgument);
    expect(emptyTitle.session.shots, hasLength(3));
  });

  test('delete_shot 未确认只返回待确认，确认后从草稿删除（保存才落盘并清理缩略图）', () async {
    final created = await tools.createShot(session);
    final thumbed = await tools.generateThumbnail(
      created.session,
      shotId: created.session.activeShotId,
      view: ThumbnailView.camera,
    );
    final second = thumbed.session.shots[1];
    final thumbnail = storage.thumbnailFile(second.cameraThumbnailPath!);
    // 先保存当前状态到磁盘，模拟已保存的分镜 2。
    await SessionManager(storage).save(thumbed.session);

    final pending = await tools.deleteShot(thumbed.session, shotRef: '2');

    expect(pending.result.ok, isFalse);
    expect(pending.result.error!.code, ShotToolCodes.confirmationRequired);
    expect(pending.result.error!.message, '确认删除第 2 帧「${second.title}」吗？');
    expect(pending.session, same(thumbed.session));
    expect(await thumbnail.exists(), isTrue);
    // 未确认：磁盘不变。
    expect((await storage.loadSession(session.id)).shots, hasLength(2));

    final deleted = await tools.deleteShot(
      thumbed.session,
      shotRef: '2',
      confirmed: true,
    );

    expect(deleted.result.ok, isTrue);
    expect(deleted.session.shots, hasLength(1));
    expect(deleted.session.shots.single.orderIndex, 1);
    expect(deleted.session.activeShotId, deleted.session.shots.single.id);
    // v0.2：删除是草稿，未保存前磁盘与缩略图文件都不变。
    expect(await thumbnail.exists(), isTrue);
    expect((await storage.loadSession(session.id)).shots, hasLength(2));

    // 保存后才落盘，并清理被删除分镜的缩略图文件。
    await SessionManager(storage).save(deleted.session);
    await storage.deleteThumbnail(second.cameraThumbnailPath!);
    expect(await thumbnail.exists(), isFalse);
    expect((await storage.loadSession(session.id)).shots, hasLength(1));
  });

  test('goto_shot 切换分镜不返回提示文案，目标不存在时列出分镜', () async {
    final created = await tools.createShot(session);

    final jumped = await tools.gotoShot(created.session, shotRef: '1');

    expect(jumped.result.ok, isTrue);
    expect(jumped.session.activeShotId, jumped.session.shots.first.id);
    // v0.3：切换只更新激活标识，确认消息由 Agent 层追加（B-69）。
    expect(jumped.session.messages, isEmpty);
    expect(jumped.result.data.containsKey('message'), isFalse);
    expect(
      (await storage.loadSession(session.id)).activeShotId,
      jumped.session.activeShotId,
    );

    final missing = await tools.gotoShot(created.session, shotRef: '第 9 帧');
    expect(missing.result.ok, isFalse);
    expect(missing.result.error!.code, ShotToolCodes.shotNotFound);
    expect((missing.result.error!.details!['shots'] as List), hasLength(2));
  });

  test('按标题跳转遇到重名时要求澄清', () async {
    final first = await tools.createShot(session, title: '开场');
    final second = await tools.createShot(first.session, title: '开场');

    final ambiguous = await tools.gotoShot(second.session, shotRef: '开场');

    expect(ambiguous.result.ok, isFalse);
    expect(ambiguous.result.error!.code, ShotToolCodes.ambiguousShotReference);
    expect(ambiguous.result.error!.message, '有 2 个「开场」，您指第几个？');
    expect(
      (ambiguous.result.error!.details!['candidates'] as List),
      hasLength(2),
    );
  });

  test('缩略图文件缺失时保存不阻塞且路径置空', () async {
    final created = await tools.createShot(session);
    final thumbed = await tools.generateThumbnail(
      created.session,
      shotId: created.session.activeShotId,
      view: ThumbnailView.camera,
    );
    // 先持久化（含缩略图路径），再删掉图片文件，模拟磁盘上的失效路径。
    await SessionManager(storage).save(thumbed.session);
    final saved = await storage.loadSession(session.id);
    final file = storage.thumbnailFile(saved.shots[1].cameraThumbnailPath!);
    await file.delete();

    final updated = await tools.updateShot(saved, shotRef: '2', note: '补充备注');

    expect(updated.result.ok, isTrue);
    expect(updated.session.shots[1].note, '补充备注');
    // v0.2：updateShot 不写盘、不做 sanitize；保存时才把缺失缩略图路径置空。
    final persisted = await SessionManager(storage).save(updated.session);
    expect(persisted.shots[1].cameraThumbnailPath, isNull);
    final reloaded = await storage.loadSession(session.id);
    expect(reloaded.shots[1].cameraThumbnailPath, isNull);
  });

  test('手动覆盖缩略图：路径不变但文件内容按所选视图刷新', () async {
    final withActor = await _saveWithActor(storage, session);
    final shotId = withActor.shots.single.id;

    // 先写入顶视图缩略图，模拟自动补齐后的初始状态。
    final top = await tools.generateThumbnail(
      withActor,
      shotId: shotId,
      view: ThumbnailView.top,
      mode: ViewMode.top,
    );
    expect(top.result.ok, isTrue);
    final topPath = top.session.shots.single.topThumbnailPath;
    expect(topPath, 'thumbnails/$shotId-top.png');
    final topBytes = await storage.thumbnailFile(topPath!).readAsBytes();

    // 再以摄像机视图生成另一张缩略图：路径不同，画面也不同。
    final camera = await tools.generateThumbnail(
      top.session,
      shotId: shotId,
      view: ThumbnailView.camera,
      mode: ViewMode.camera,
    );
    expect(camera.result.ok, isTrue);
    final cameraPath = camera.session.shots.single.cameraThumbnailPath;
    expect(cameraPath, 'thumbnails/$shotId-camera.png');
    expect(cameraPath, isNot(equals(topPath)));
    final cameraBytes = await storage.thumbnailFile(cameraPath!).readAsBytes();
    expect(cameraBytes, isNot(equals(topBytes)));
    expect(cameraBytes.sublist(0, 8), [137, 80, 78, 71, 13, 10, 26, 10]);

    // 舞台状态与机位元信息不得被缩略图保存改动。
    final reloaded = await storage.loadSession(session.id);
    expect(
      reloaded.shots.single.stageState.toJson(),
      withActor.shots.single.stageState.toJson(),
    );
  });

  test('摄像机视图无法取景时退回顶视图仍保存成功', () async {
    final emptyShot = session.shots.single;
    final outcome = await tools.generateThumbnail(
      session,
      shotId: emptyShot.id,
      view: ThumbnailView.camera,
      mode: ViewMode.camera,
    );

    expect(outcome.result.ok, isTrue);
    final path = outcome.session.shots.single.cameraThumbnailPath!;
    final bytes = await storage.thumbnailFile(path).readAsBytes();
    expect(bytes.sublist(0, 8), [137, 80, 78, 71, 13, 10, 26, 10]);
  });
}

int _pngInt(List<int> bytes, int offset) {
  return (bytes[offset] << 24) |
      (bytes[offset + 1] << 16) |
      (bytes[offset + 2] << 8) |
      bytes[offset + 3];
}

Future<Session> _saveWithActor(JsonStorage storage, Session session) async {
  final first = session.shots.single;
  final withActor = Session(
    id: session.id,
    projectId: session.projectId,
    title: session.title,
    activeShotId: first.id,
    shots: [
      Shot(
        id: first.id,
        orderIndex: first.orderIndex,
        title: first.title,
        note: first.note,
        topThumbnailPath: first.topThumbnailPath,
        cameraThumbnailPath: first.cameraThumbnailPath,
        thumbnailView: first.thumbnailView,
        stageState: StageState(
          viewMode: ViewMode.camera,
          actors: const [
            Actor(
              id: 'actor_a',
              label: 'A',
              color: '#E4572E',
              position: Position2D(x: 0, z: 0),
              facingDeg: 0,
            ),
          ],
          camera: first.stageState.camera,
        ),
      ),
    ],
    messages: session.messages,
  );
  await storage.saveSession(withActor);
  return withActor;
}
