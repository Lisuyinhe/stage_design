import 'data/json_storage.dart';
import 'domain/session.dart';
import 'domain/shot.dart';
import 'domain/stage_state.dart';
import 'tools/stage_tools.dart';

/// 撤销/重做与序列回滚的错误码。
abstract final class UndoErrorCodes {
  static const String nothingToUndo = 'NOTHING_TO_UNDO';
  static const String nothingToRedo = 'NOTHING_TO_REDO';
  static const String noOpenSequence = 'NO_OPEN_SEQUENCE';
  static const String sequenceAlreadyOpen = 'SEQUENCE_ALREADY_OPEN';
}

/// 撤销/重做执行结果：更新后的会话与工具返回值。
class UndoOutcome {
  const UndoOutcome(this.session, this.result);

  final Session session;
  final ToolResult result;
}

/// 每分镜独立的撤销/重做栈，以及多步指令的序列回滚。
///
/// 序列开始时保存整份会话快照，失败回滚直接恢复该快照且不写入撤销栈；
/// 序列成功后只把起始分镜的舞台状态推入其撤销栈，保证各分镜互不影响。
class UndoManager {
  UndoManager(this.storage);

  final JsonStorage storage;

  final Map<String, List<StageState>> _undoStacks = {};
  final Map<String, List<StageState>> _redoStacks = {};
  _OpenSequence? _openSequence;

  bool canUndo(String shotId) => _undoStacks[shotId]?.isNotEmpty ?? false;

  bool canRedo(String shotId) => _redoStacks[shotId]?.isNotEmpty ?? false;

  /// 清空指定分镜的撤销栈与重做栈；保存成功后调用，保证保存后的操作从头累计。
  void clearShot(String shotId) {
    _undoStacks.remove(shotId);
    _redoStacks.remove(shotId);
  }

  /// 清空所有分镜的撤销栈与重做栈；保存项目后整体重置。
  void clearAll() {
    _undoStacks.clear();
    _redoStacks.clear();
  }

  /// 开始一段工具序列，记录执行前的完整会话快照。
  ToolResult beginSequence(Session session) {
    if (_openSequence != null) {
      return ToolResult.failure(
        const ToolError(UndoErrorCodes.sequenceAlreadyOpen, '已存在未结束的序列'),
      );
    }
    final shot = _activeShot(session);
    _openSequence = _OpenSequence(session, shot.id, shot.stageState);
    return ToolResult.success(data: {'shotId': shot.id});
  }

  /// 序列成功后提交：把执行前快照推入起始分镜的撤销栈并清空其重做栈。
  ToolResult commitSequence() {
    final sequence = _openSequence;
    if (sequence == null) {
      return ToolResult.failure(
        const ToolError(UndoErrorCodes.noOpenSequence, '没有待提交的序列'),
      );
    }
    _openSequence = null;
    _undoStacks
        .putIfAbsent(sequence.shotId, () => <StageState>[])
        .add(sequence.stageState);
    _redoStacks.remove(sequence.shotId);
    return ToolResult.success(
      data: {
        'shotId': sequence.shotId,
        'undoDepth': _undoStacks[sequence.shotId]!.length,
      },
    );
  }

  /// 序列失败后回滚到执行前状态，不写入撤销栈。
  Future<UndoOutcome> rollbackSequence(Session session) async {
    final sequence = _openSequence;
    if (sequence == null) {
      return UndoOutcome(
        session,
        ToolResult.failure(
          const ToolError(UndoErrorCodes.noOpenSequence, '没有待回滚的序列'),
        ),
      );
    }
    _openSequence = null;
    // 草稿边界：回滚只恢复内存快照，不写盘；调用方把返回会话写回草稿即可。
    return UndoOutcome(
      sequence.session,
      ToolResult.success(data: {'shotId': sequence.shotId, 'rolledBack': true}),
    );
  }

  /// 撤销激活分镜的上一次操作。
  Future<UndoOutcome> undo(Session session) async {
    final shot = _activeShot(session);
    final stack = _undoStacks[shot.id];
    if (stack == null || stack.isEmpty) {
      return UndoOutcome(
        session,
        ToolResult.failure(
          const ToolError(UndoErrorCodes.nothingToUndo, '当前分镜没有可撤销的操作'),
        ),
      );
    }
    final current = shot.stageState;
    final target = stack.last;
    final updated = await _applyState(session, shot.id, target);
    stack.removeLast();
    _redoStacks.putIfAbsent(shot.id, () => <StageState>[]).add(current);
    return UndoOutcome(
      updated,
      ToolResult.success(
        data: {'shotId': shot.id, 'orderIndex': shot.orderIndex},
      ),
    );
  }

  /// 重做激活分镜被撤销的操作。
  Future<UndoOutcome> redo(Session session) async {
    final shot = _activeShot(session);
    final stack = _redoStacks[shot.id];
    if (stack == null || stack.isEmpty) {
      return UndoOutcome(
        session,
        ToolResult.failure(
          const ToolError(UndoErrorCodes.nothingToRedo, '当前分镜没有可重做的操作'),
        ),
      );
    }
    final current = shot.stageState;
    final target = stack.last;
    final updated = await _applyState(session, shot.id, target);
    stack.removeLast();
    _undoStacks.putIfAbsent(shot.id, () => <StageState>[]).add(current);
    return UndoOutcome(
      updated,
      ToolResult.success(
        data: {'shotId': shot.id, 'orderIndex': shot.orderIndex},
      ),
    );
  }

  /// 应用舞台快照到内存草稿；舞台已变化，旧缩略图路径一并清空。不写盘。
  Future<Session> _applyState(
    Session session,
    String shotId,
    StageState state,
  ) async {
    final shots = [...session.shots];
    final index = shots.indexWhere((shot) => shot.id == shotId);
    final Shot shot = shots[index];
    shots[index] = shot
        .withBothThumbnails(top: null, camera: null)
        .copyWith(stageState: state);
    return Session(
      id: session.id,
      projectId: session.projectId,
      title: session.title,
      activeShotId: session.activeShotId,
      shots: shots,
      messages: session.messages,
    );
  }

  Shot _activeShot(Session session) {
    return session.shots.firstWhere((shot) => shot.id == session.activeShotId);
  }
}

class _OpenSequence {
  const _OpenSequence(this.session, this.shotId, this.stageState);

  final Session session;
  final String shotId;
  final StageState stageState;
}
