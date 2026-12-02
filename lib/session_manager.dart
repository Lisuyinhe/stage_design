import 'data/json_storage.dart';
import 'domain/chat_message.dart';
import 'domain/id_generator.dart';
import 'domain/session.dart';
import 'domain/shot.dart';
import 'domain/stage_state.dart';

/// 会话内的分镜用例：新建、切换、修改元信息与删除。
///
/// v0.2 草稿边界：所有变更方法只在内存中返回更新后的会话，不写盘；
/// 只有显式调用 [save] 才把会话持久化到项目文件。保留异步签名是为了
/// 与既有调用点兼容，方法体本身不做 IO。
class SessionManager {
  SessionManager(this.storage);

  final JsonStorage storage;

  /// 复制指定分镜的舞台状态（或使用空舞台），插入其后并自动激活。
  Future<Session> createShot(
    Session session, {
    String? title,
    String note = '',
    String? insertAfterShotId,
    bool copyState = true,
    StageState? state,
  }) async {
    final anchorId = insertAfterShotId ?? session.activeShotId;
    final anchorIndex = session.shots.indexWhere((shot) => shot.id == anchorId);
    if (anchorIndex < 0) {
      throw ArgumentError('分镜不存在：$anchorId');
    }
    final anchor = session.shots[anchorIndex];
    final newShotId = newId('shot');
    final inserted = [...session.shots]
      ..insert(
        anchorIndex + 1,
        Shot(
          id: newShotId,
          orderIndex: anchor.orderIndex,
          title: '',
          note: '',
          topThumbnailPath: null,
          cameraThumbnailPath: null,
          thumbnailView: ThumbnailView.camera,
          stageState:
              state ?? (copyState ? anchor.stageState : StageState.empty),
        ),
      );
    final providedTitle = title?.trim();
    final shots = _renumber(inserted)
        .map((shot) {
          if (shot.id != newShotId) {
            return shot;
          }
          final shotTitle = providedTitle == null || providedTitle.isEmpty
              ? '分镜 ${shot.orderIndex}'
              : providedTitle;
          return shot.copyWith(title: shotTitle, note: note.trim());
        })
        .toList(growable: false);
    return Session(
      id: session.id,
      projectId: session.projectId,
      title: session.title,
      activeShotId: newShotId,
      shots: shots,
      messages: session.messages,
    );
  }

  /// 设置指定视角的缩略图路径，仅在内存中更新；持久化由调用方在保存时统一完成。
  Future<Session> setThumbnail(
    Session session,
    String shotId,
    ThumbnailView view,
    String? thumbnailPath,
  ) async {
    final index = session.shots.indexWhere((shot) => shot.id == shotId);
    if (index < 0) {
      throw ArgumentError('分镜不存在：$shotId');
    }
    final shots = [...session.shots];
    shots[index] = view == ThumbnailView.top
        ? shots[index].withTopThumbnail(thumbnailPath)
        : shots[index].withCameraThumbnail(thumbnailPath);
    return Session(
      id: session.id,
      projectId: session.projectId,
      title: session.title,
      activeShotId: session.activeShotId,
      shots: shots,
      messages: session.messages,
    );
  }

  /// 切换激活分镜，只更新激活标识（仅内存）。
  /// 界面点击切换不产生聊天消息；聊天指令的确认消息由 Agent 层追加（B-68、B-69）。
  Future<Session> activateShot(Session session, String shotId) async {
    if (session.activeShotId == shotId) {
      return session;
    }
    final index = session.shots.indexWhere((shot) => shot.id == shotId);
    if (index < 0) {
      throw ArgumentError('分镜不存在：$shotId');
    }
    return Session(
      id: session.id,
      projectId: session.projectId,
      title: session.title,
      activeShotId: shotId,
      shots: session.shots,
      messages: session.messages,
    );
  }

  /// 只修改标题与备注，不改动序号与舞台状态（仅内存）。
  Future<Session> updateShot(
    Session session,
    String shotId, {
    required String title,
    required String note,
  }) async {
    final trimmedTitle = title.trim();
    if (trimmedTitle.isEmpty) {
      throw ArgumentError('分镜标题不能为空');
    }
    final index = session.shots.indexWhere((shot) => shot.id == shotId);
    if (index < 0) {
      throw ArgumentError('分镜不存在：$shotId');
    }
    final shots = [...session.shots];
    shots[index] = shots[index].copyWith(
      title: trimmedTitle,
      note: note.trim(),
    );
    return Session(
      id: session.id,
      projectId: session.projectId,
      title: session.title,
      activeShotId: session.activeShotId,
      shots: shots,
      messages: session.messages,
    );
  }

  /// 用快照替换指定分镜的舞台状态；激活分镜保持不变（仅内存）。
  Future<Session> setShotStageState(
    Session session,
    String shotId,
    StageState state,
  ) async {
    final index = session.shots.indexWhere((shot) => shot.id == shotId);
    if (index < 0) {
      throw ArgumentError('分镜不存在：$shotId');
    }
    final shots = [...session.shots];
    shots[index] = shots[index].copyWith(stageState: state);
    return Session(
      id: session.id,
      projectId: session.projectId,
      title: session.title,
      activeShotId: session.activeShotId,
      shots: shots,
      messages: session.messages,
    );
  }

  /// 把分镜移动到目标位置（1 起）并重新编号；激活分镜跟随被移动的分镜（仅内存）。
  Future<Session> reorderShot(
    Session session, {
    required String shotId,
    required int toPosition,
  }) async {
    final from = session.shots.indexWhere((shot) => shot.id == shotId);
    if (from < 0) {
      throw ArgumentError('分镜不存在：$shotId');
    }
    if (toPosition < 1 || toPosition > session.shots.length) {
      throw ArgumentError('目标位置超出范围：$toPosition');
    }
    final reordered = [...session.shots];
    final shot = reordered.removeAt(from);
    reordered.insert(toPosition - 1, shot);
    return Session(
      id: session.id,
      projectId: session.projectId,
      title: session.title,
      activeShotId: shotId,
      shots: _renumber(reordered),
      messages: session.messages,
    );
  }

  /// 删除分镜并重新编号；删除全部分镜后重建空"分镜 1"（仅内存）。
  /// 被删分镜的缩略图文件在保存合并时由调用方清理。
  Future<Session> deleteShot(Session session, String shotId) async {
    final index = session.shots.indexWhere((shot) => shot.id == shotId);
    if (index < 0) {
      throw ArgumentError('分镜不存在：$shotId');
    }
    final remaining = [...session.shots]..removeAt(index);
    if (remaining.isEmpty) {
      final newShotId = newId('shot');
      return Session(
        id: session.id,
        projectId: session.projectId,
        title: session.title,
        activeShotId: newShotId,
        shots: [
          Shot(
            id: newShotId,
            orderIndex: 1,
            title: '分镜 1',
            note: '',
            topThumbnailPath: null,
            cameraThumbnailPath: null,
            thumbnailView: ThumbnailView.camera,
            stageState: StageState.empty,
          ),
        ],
        messages: session.messages,
      );
    }
    final activeShotId = session.activeShotId == shotId
        ? remaining[index > 0 ? index - 1 : 0].id
        : session.activeShotId;
    return Session(
      id: session.id,
      projectId: session.projectId,
      title: session.title,
      activeShotId: activeShotId,
      shots: _renumber(remaining),
      messages: session.messages,
    );
  }

  /// 替换激活分镜的舞台状态（仅内存）。
  /// 草稿缩略图路径保留：从未保存的新分镜没有已保存快照，调整视角后仍需靠它
  /// 显示临时缩略图；已保存分镜的卡片与导出都以已保存快照为准，不受草稿路径影响。
  Future<Session> updateStageState(Session session, StageState state) async {
    final index = session.shots.indexWhere(
      (shot) => shot.id == session.activeShotId,
    );
    final shots = [...session.shots];
    shots[index] = shots[index].copyWith(stageState: state);
    return Session(
      id: session.id,
      projectId: session.projectId,
      title: session.title,
      activeShotId: session.activeShotId,
      shots: shots,
      messages: session.messages,
    );
  }

  /// 追加聊天消息，仅在内存中返回包含新消息的会话。
  /// 消息的即时持久化由调用方用已保存快照合并后调用 [save] 完成。
  Future<Session> appendMessages(
    Session session,
    List<ChatMessage> messages,
  ) async {
    if (messages.isEmpty) {
      return session;
    }
    return Session(
      id: session.id,
      projectId: session.projectId,
      title: session.title,
      activeShotId: session.activeShotId,
      shots: session.shots,
      messages: [...session.messages, ...messages],
    );
  }

  /// 显式持久化会话：清理已缺失的缩略图路径后写入磁盘。
  /// 这是草稿层唯一的会话落盘入口。
  Future<Session> save(Session session) async {
    final shots = <Shot>[];
    for (final shot in session.shots) {
      var updated = shot;
      if (shot.topThumbnailPath != null &&
          !await storage.thumbnailExists(shot.topThumbnailPath!)) {
        updated = updated.withTopThumbnail(null);
      }
      if (shot.cameraThumbnailPath != null &&
          !await storage.thumbnailExists(shot.cameraThumbnailPath!)) {
        updated = updated.withCameraThumbnail(null);
      }
      shots.add(updated);
    }
    final sanitized = Session(
      id: session.id,
      projectId: session.projectId,
      title: session.title,
      activeShotId: session.activeShotId,
      shots: shots,
      messages: session.messages,
    );
    await storage.saveSession(sanitized);
    return sanitized;
  }

  /// 按列表顺序重排序号，保证从 1 开始连续。
  List<Shot> _renumber(List<Shot> shots) {
    return [
      for (var index = 0; index < shots.length; index++)
        shots[index].copyWith(orderIndex: index + 1),
    ];
  }
}
