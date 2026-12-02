import 'dart:typed_data';
import 'dart:ui' as ui;

import '../data/json_storage.dart';
import '../domain/app_settings.dart';
import '../domain/camera_solver.dart';
import '../domain/project.dart';
import '../domain/session.dart';
import '../domain/shot.dart';
import '../domain/stage_geometry.dart';
import '../domain/stage_state.dart';
import '../rendering/thumbnail.dart';
import '../session_manager.dart';
import 'stage_tools.dart';

/// 分镜工具错误码。
abstract final class ShotToolCodes {
  static const String shotNotFound = 'SHOT_NOT_FOUND';
  static const String ambiguousShotReference = 'AMBIGUOUS_SHOT_REFERENCE';
  static const String confirmationRequired = 'CONFIRMATION_REQUIRED';
  static const String invalidArgument = 'INVALID_ARGUMENT';
  static const String thumbnailFailed = 'THUMBNAIL_FAILED';
}

/// 分镜工具执行结果：更新后的会话与工具返回值。
class ShotToolOutcome {
  const ShotToolOutcome(this.session, this.result);

  final Session session;
  final ToolResult result;
}

/// 分镜工具层：新建、改名、删除、跳转与缩略图生成。
class ShotToolService {
  ShotToolService(
    this.storage, {
    this.stageWidthM = defaultStageWidthM,
    this.stageDepthM = defaultStageDepthM,
    this.stageLengthCells = defaultStageLengthCells,
    this.stageWidthCells = defaultStageWidthCells,
    this.aspectRatio,
    this.direction = DirectionPreference.defaults,
    this.backgroundImage,
    this.backgroundFit = BackgroundFit.keepRatio,
  }) : manager = SessionManager(storage),
       stageTools = StageToolService(
         stageWidthM: stageWidthM,
         stageDepthM: stageDepthM,
         stageLengthCells: stageLengthCells,
         stageWidthCells: stageWidthCells,
         direction: direction,
         aspectRatio: aspectRatio ?? defaultAspectRatio,
       );

  final JsonStorage storage;
  final SessionManager manager;

  /// 复用舞台工具层的机位求解，避免摄像机视图缩略图重复实现取景逻辑。
  final StageToolService stageTools;
  final double stageWidthM;
  final double stageDepthM;
  final int stageLengthCells;
  final int stageWidthCells;

  /// 预览画幅比例；为空表示自由模式，缩略图沿用舞台宽深比。
  final double? aspectRatio;

  /// 方向偏好：格子步进与规则兜底共用。
  final DirectionPreference direction;

  /// 缩略图使用的项目背景图与适配方式；由会话页在项目/背景变化时更新。
  ui.Image? backgroundImage;
  BackgroundFit backgroundFit;

  /// 仅用于测试：替换缩略图渲染函数，避免在无 GPU 的测试环境中等待 Picture.toImage
  /// （该调用耗时可达数十秒且偶发）。为 null 时走真实的 renderShotThumbnail。
  /// 每个测试文件运行在独立进程，不会污染其它测试套件。
  static Future<Uint8List> Function(
    StageState state, {
    double stageWidthM,
    double stageDepthM,
    int stageLengthCells,
    int stageWidthCells,
    int width,
    double? aspectRatio,
    CameraSolution? solution,
    ui.Image? backgroundImage,
    BackgroundFit backgroundFit,
    bool showAxis,
    bool showCellLabels,
  })?
  debugRendererOverride;

  /// 新建分镜；缩略图由调用方通过 [generateThumbnail] 异步补齐。
  Future<ShotToolOutcome> createShot(
    Session session, {
    String? title,
    String note = '',
    String? insertAfter,
    bool copyState = true,
  }) async {
    String? anchorId;
    if (insertAfter != null) {
      final resolution = _resolve(session, insertAfter);
      if (resolution.error != null) {
        return ShotToolOutcome(session, ToolResult.failure(resolution.error!));
      }
      anchorId = resolution.shot!.id;
    }

    final updated = await manager.createShot(
      session,
      title: title,
      note: note,
      insertAfterShotId: anchorId,
      copyState: copyState,
    );
    final shot = _shotOf(updated, updated.activeShotId);
    return ShotToolOutcome(
      updated,
      ToolResult.success(
        data: {'shot': _shotJson(shot), 'activeShotId': updated.activeShotId},
      ),
    );
  }

  /// 把分镜移动到目标位置：整体重排一次，缩略图与标题随分镜移动。
  Future<ShotToolOutcome> reorderShot(
    Session session, {
    required String shotRef,
    required int toPosition,
  }) async {
    final resolution = _resolve(session, shotRef);
    if (resolution.shot == null) {
      return ShotToolOutcome(session, ToolResult.failure(resolution.error!));
    }
    if (toPosition < 1 || toPosition > session.shots.length) {
      return ShotToolOutcome(
        session,
        ToolResult.failure(
          ToolError(
            ShotToolCodes.invalidArgument,
            '目标位置应在 1 到 ${session.shots.length} 之间',
          ),
        ),
      );
    }
    final updated = await manager.reorderShot(
      session,
      shotId: resolution.shot!.id,
      toPosition: toPosition,
    );
    return ShotToolOutcome(
      updated,
      ToolResult.success(
        data: {
          'shots': _shotsJson(updated),
          'activeShotId': updated.activeShotId,
        },
      ),
    );
  }

  /// 粘贴分镜剪贴板：把快照插入指定分镜之后并激活，缩略图由调用方异步补齐。
  Future<ShotToolOutcome> pasteShot(
    Session session, {
    required String afterShotId,
    required String title,
    required StageState stageState,
  }) async {
    if (!session.shots.any((shot) => shot.id == afterShotId)) {
      return ShotToolOutcome(
        session,
        ToolResult.failure(
          ToolError(ShotToolCodes.shotNotFound, '分镜不存在：$afterShotId'),
        ),
      );
    }
    final updated = await manager.createShot(
      session,
      title: title,
      insertAfterShotId: afterShotId,
      state: stageState,
    );
    final shot = _shotOf(updated, updated.activeShotId);
    return ShotToolOutcome(
      updated,
      ToolResult.success(
        data: {'shot': _shotJson(shot), 'activeShotId': updated.activeShotId},
      ),
    );
  }

  /// 渲染并保存分镜缩略图；失败时保留分镜，只返回错误供界面显示占位。
  /// [view] 指定本次生成的缩略图视角；调用方负责依次生成顶视图与机位视图。
  /// [mode] 省略时按分镜自身的视图模式渲染，粘贴/新建分镜因此与来源画面一致。
  Future<ShotToolOutcome> generateThumbnail(
    Session session, {
    String? shotId,
    required ThumbnailView view,
    ViewMode? mode,
    StageState? stateOverride,
  }) async {
    final targetId = shotId ?? session.activeShotId;
    final shot = _shotOf(session, targetId);
    // 传入 stateOverride 时按调用方正在展示的画面渲染，否则使用分镜当前状态。
    final state = stateOverride ?? shot.stageState;
    final renderMode = view == ThumbnailView.camera
        ? (mode ?? state.viewMode)
        : ViewMode.top;
    try {
      // 摄像机视图无法取景时退回顶视图，保证缩略图始终可生成。
      final solution = renderMode == ViewMode.camera
          ? stageTools.solveCamera(state)
          : null;
      final renderer = debugRendererOverride ?? renderShotThumbnail;
      final bytes = await renderer(
        state,
        stageWidthM: stageWidthM,
        stageDepthM: stageDepthM,
        stageLengthCells: stageLengthCells,
        stageWidthCells: stageWidthCells,
        aspectRatio: aspectRatio,
        solution: solution,
        backgroundImage: backgroundImage,
        backgroundFit: backgroundFit,
        showAxis: false,
        showCellLabels: true,
      );
      final path = await storage.saveThumbnail(shot.id, view, bytes);
      // 草稿边界：缩略图文件已写出，但只在传入会话的内存中回填路径，不持久化会话；
      // 持久化由调用方在"保存到缩略图"时合并完成。
      if (!session.shots.any((item) => item.id == shot.id)) {
        return ShotToolOutcome(
          session,
          ToolResult.failure(
            ToolError(ShotToolCodes.thumbnailFailed, '分镜已删除，跳过缩略图'),
          ),
        );
      }
      final updated = await manager.setThumbnail(session, shot.id, view, path);
      return ShotToolOutcome(
        updated,
        ToolResult.success(
          data: {
            'shot': _shotJson(_shotOf(updated, shot.id)),
            'thumbnailView': view.jsonValue,
            'thumbnailPath': path,
          },
        ),
      );
    } catch (error) {
      return ShotToolOutcome(
        session,
        ToolResult.failure(
          ToolError(ShotToolCodes.thumbnailFailed, '缩略图生成失败：$error'),
        ),
      );
    }
  }

  /// 跨帧复制舞台状态：把来源分镜的完整快照写入目标分镜，复制后不再联动。
  Future<ShotToolOutcome> copyStageState(
    Session session, {
    required String targetRef,
    required String sourceRef,
  }) async {
    final target = _resolve(session, targetRef);
    if (target.error != null) {
      return ShotToolOutcome(session, ToolResult.failure(target.error!));
    }
    final source = _resolve(session, sourceRef);
    if (source.error != null) {
      return ShotToolOutcome(session, ToolResult.failure(source.error!));
    }
    final targetShot = target.shot!;
    if (targetShot.id == source.shot!.id) {
      return ShotToolOutcome(
        session,
        ToolResult.failure(
          const ToolError(ShotToolCodes.invalidArgument, '来源与目标是同一分镜，无需复制'),
        ),
      );
    }
    final updated = await manager.setShotStageState(
      session,
      targetShot.id,
      source.shot!.stageState,
    );
    // 草稿边界：复制舞台状态只改草稿，不重绘、不持久化缩略图；缩略图仅在保存时更新。
    return ShotToolOutcome(
      updated,
      ToolResult.success(
        data: {'shot': _shotJson(_shotOf(updated, targetShot.id))},
      ),
    );
  }

  /// 修改标题或备注；未提供 `shotRef` 时作用于激活分镜。
  Future<ShotToolOutcome> updateShot(
    Session session, {
    String? shotRef,
    String? title,
    String? note,
  }) async {
    final Shot shot;
    final reference = shotRef?.trim();
    if (reference == null || reference.isEmpty) {
      shot = _shotOf(session, session.activeShotId);
    } else {
      final resolution = _resolve(session, reference);
      if (resolution.error != null) {
        return ShotToolOutcome(session, ToolResult.failure(resolution.error!));
      }
      shot = resolution.shot!;
    }

    final nextTitle = title == null ? shot.title : title.trim();
    if (nextTitle.isEmpty) {
      return ShotToolOutcome(
        session,
        ToolResult.failure(
          const ToolError(ShotToolCodes.invalidArgument, '分镜标题不能为空'),
        ),
      );
    }
    final updated = await manager.updateShot(
      session,
      shot.id,
      title: nextTitle,
      note: note ?? shot.note,
    );
    return ShotToolOutcome(
      updated,
      ToolResult.success(data: {'shot': _shotJson(_shotOf(updated, shot.id))}),
    );
  }

  /// 删除分镜；未确认时返回待确认结果，不产生任何修改。
  Future<ShotToolOutcome> deleteShot(
    Session session, {
    required String shotRef,
    bool confirmed = false,
  }) async {
    final resolution = _resolve(session, shotRef);
    if (resolution.error != null) {
      return ShotToolOutcome(session, ToolResult.failure(resolution.error!));
    }
    final shot = resolution.shot!;
    if (!confirmed) {
      return ShotToolOutcome(
        session,
        ToolResult.failure(
          ToolError(
            ShotToolCodes.confirmationRequired,
            '确认删除第 ${shot.orderIndex} 帧「${shot.title}」吗？',
            details: {'shot': _shotJson(shot)},
          ),
        ),
      );
    }
    final updated = await manager.deleteShot(session, shot.id);
    return ShotToolOutcome(
      updated,
      ToolResult.success(
        data: {
          'deleted': _shotJson(shot),
          'activeShotId': updated.activeShotId,
          'shots': _shotsJson(updated),
        },
      ),
    );
  }

  /// 切换激活分镜，只更新激活标识，不返回提示文案。
  /// 切换确认消息由 Agent 层在成功且目标变化时统一追加（B-69）。
  Future<ShotToolOutcome> gotoShot(
    Session session, {
    required String shotRef,
  }) async {
    final resolution = _resolve(session, shotRef);
    if (resolution.error != null) {
      return ShotToolOutcome(session, ToolResult.failure(resolution.error!));
    }
    final shot = resolution.shot!;
    final updated = await manager.activateShot(session, shot.id);
    return ShotToolOutcome(
      updated,
      ToolResult.success(
        data: {
          'shot': _shotJson(_shotOf(updated, shot.id)),
          'activeShotId': updated.activeShotId,
        },
      ),
    );
  }

  Shot _shotOf(Session session, String shotId) {
    return session.shots.firstWhere((shot) => shot.id == shotId);
  }

  /// 解析分镜引用：先按序号，再按标题；重名时要求澄清。
  _ShotResolution _resolve(Session session, String reference) {
    final ref = reference.trim();
    if (ref.isEmpty) {
      return _ShotResolution.failed(
        const ToolError(ShotToolCodes.invalidArgument, '分镜引用不能为空'),
      );
    }
    final orderIndex = int.tryParse(ref);
    if (orderIndex != null) {
      for (final shot in session.shots) {
        if (shot.orderIndex == orderIndex) {
          return _ShotResolution.found(shot);
        }
      }
    }
    final matches = session.shots
        .where((shot) => shot.title.trim() == ref)
        .toList(growable: false);
    if (matches.length == 1) {
      return _ShotResolution.found(matches.single);
    }
    if (matches.length > 1) {
      return _ShotResolution.failed(
        ToolError(
          ShotToolCodes.ambiguousShotReference,
          '有 ${matches.length} 个「$ref」，您指第几个？',
          details: {
            'reference': ref,
            'candidates': matches.map(_shotJson).toList(growable: false),
          },
        ),
      );
    }
    return _ShotResolution.failed(
      ToolError(
        ShotToolCodes.shotNotFound,
        '未找到分镜：$ref',
        details: {'reference': ref, 'shots': _shotsJson(session)},
      ),
    );
  }

  Map<String, dynamic> _shotJson(Shot shot) {
    return {
      'id': shot.id,
      'orderIndex': shot.orderIndex,
      'title': shot.title,
      'note': shot.note,
      'topThumbnailPath': shot.topThumbnailPath,
      'cameraThumbnailPath': shot.cameraThumbnailPath,
      'thumbnailView': shot.thumbnailView.jsonValue,
    };
  }

  List<Map<String, dynamic>> _shotsJson(Session session) {
    return [
      for (final shot in session.shots)
        {
          'id': shot.id,
          'orderIndex': shot.orderIndex,
          'title': shot.title,
          'active': shot.id == session.activeShotId,
        },
    ];
  }
}

class _ShotResolution {
  _ShotResolution.found(Shot this.shot) : error = null;

  _ShotResolution.failed(ToolError this.error) : shot = null;

  final Shot? shot;
  final ToolError? error;
}
