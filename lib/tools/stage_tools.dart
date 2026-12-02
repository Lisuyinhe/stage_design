import 'dart:math' as math;

import '../domain/actor.dart';
import '../domain/actor_distribution.dart';
import '../domain/actor_pose.dart';
import '../domain/app_settings.dart';
import '../domain/camera_solver.dart';
import '../domain/camera_state.dart';
import '../domain/id_generator.dart';
import '../domain/platform_geometry.dart';
import '../domain/position2d.dart';
import '../domain/session.dart';
import '../domain/stage_geometry.dart';
import '../domain/stage_state.dart';

/// 舞台工具错误码，统一使用"领域_原因"形式。
abstract final class StageToolCodes {
  static const String actorNotFound = 'ACTOR_NOT_FOUND';
  static const String actorLabelConflict = 'ACTOR_LABEL_CONFLICT';
  static const String positionOutOfStage = 'POSITION_OUT_OF_STAGE';
  static const String formationOutsideArea = 'FORMATION_OUTSIDE_AREA';
  static const String invalidArgument = 'INVALID_ARGUMENT';
  static const String invalidDistance = 'INVALID_DISTANCE';
  static const String invalidFov = 'INVALID_FOV';
  static const String emptyStageForWide = 'EMPTY_STAGE_FOR_WIDE';
  static const String multiTargetCloseUp = 'MULTI_TARGET_CLOSE_UP';
  static const String stageRequiresWide = 'STAGE_REQUIRES_WIDE';
}

/// 工具返回的错误对象，对应 `{ ok:false, error:{ code, message, details } }`。
class ToolError {
  const ToolError(this.code, this.message, {this.details});

  final String code;
  final String message;
  final Map<String, dynamic>? details;

  Map<String, dynamic> toJson() {
    return {
      'code': code,
      'message': message,
      if (details != null) 'details': details,
    };
  }
}

/// 工具统一返回结构，成功时携带 data 与 warnings。
class ToolResult {
  ToolResult.success({this.data = const {}, this.warnings = const []})
    : ok = true,
      error = null;

  ToolResult.failure(ToolError this.error)
    : ok = false,
      data = const {},
      warnings = const [];

  final bool ok;
  final Map<String, dynamic> data;
  final List<String> warnings;
  final ToolError? error;

  Map<String, dynamic> toJson() {
    if (!ok) {
      return {'ok': false, 'error': error!.toJson()};
    }
    return {'ok': true, 'data': data, 'warnings': warnings};
  }
}

/// 舞台工具执行结果：更新后的舞台状态与工具返回值。
class StageToolOutcome {
  const StageToolOutcome(this.state, this.result);

  final StageState state;
  final ToolResult result;
}

/// 移动目标：九宫格区域、绝对坐标、相对位移、格子或整格步进。
enum MoveTargetKind { area, point, delta, cell, step }

/// 整格步进方向，取用户原话方向，由工具层按方向设置换算。
enum StepDirection {
  left('LEFT'),
  right('RIGHT'),
  front('FRONT'),
  back('BACK');

  const StepDirection(this.wireValue);

  final String wireValue;

  static StepDirection fromWire(String value) {
    for (final direction in values) {
      if (direction.wireValue == value) {
        return direction;
      }
    }
    throw FormatException('未知的步进方向：$value');
  }
}

class MoveTarget {
  const MoveTarget.area(StageArea this.area)
    : kind = MoveTargetKind.area,
      position = null,
      dx = 0,
      dz = 0,
      column = 0,
      row = 0,
      direction = null,
      count = 1;

  const MoveTarget.point(Position2D this.position)
    : kind = MoveTargetKind.point,
      area = null,
      dx = 0,
      dz = 0,
      column = 0,
      row = 0,
      direction = null,
      count = 1;

  const MoveTarget.delta({required this.dx, required this.dz})
    : kind = MoveTargetKind.delta,
      area = null,
      position = null,
      column = 0,
      row = 0,
      direction = null,
      count = 1;

  const MoveTarget.cell({required this.column, required this.row})
    : kind = MoveTargetKind.cell,
      area = null,
      position = null,
      dx = 0,
      dz = 0,
      direction = null,
      count = 1;

  const MoveTarget.step({
    required StepDirection this.direction,
    this.count = 1,
  }) : kind = MoveTargetKind.step,
       area = null,
       position = null,
       dx = 0,
       dz = 0,
       column = 0,
       row = 0;

  final MoveTargetKind kind;
  final StageArea? area;
  final Position2D? position;
  final double dx;
  final double dz;
  final int column;
  final int row;
  final StepDirection? direction;
  final int count;
}

/// 渲染控制：通过递增修订号驱动重绘；画面始终实时渲染，无暂停机制。
class RenderControl {
  int _revision = 0;

  int get revision => _revision;

  /// 强制刷新：递增修订号驱动重绘，不修改舞台状态。
  void refresh() {
    _revision++;
  }

  /// 舞台状态发生变更时调用：递增修订号驱动重绘。
  void stateChanged() {
    _revision++;
  }
}

const List<String> _actorColors = actorColorPalette;

/// 舞台工具层：查询、放置、移动、朝向、清空、视图切换、机位与渲染控制。
class StageToolService {
  StageToolService({
    double stageWidthM = defaultStageWidthM,
    double stageDepthM = defaultStageDepthM,
    this.stageLengthCells = defaultStageLengthCells,
    this.stageWidthCells = defaultStageWidthCells,
    this.direction = DirectionPreference.defaults,
    this.aspectRatio = defaultAspectRatio,
  }) : stageWidthM = stageWidthM,
       stageDepthM = stageDepthM,
       geometry = StageGeometry(widthM: stageWidthM, depthM: stageDepthM),
       grid = StageCellGrid(
         stageWidthM: stageWidthM,
         stageDepthM: stageDepthM,
         lengthCells: stageLengthCells,
         widthCells: stageWidthCells,
       ),
       solver = CameraSolver(
         stageWidthM: stageWidthM,
         stageDepthM: stageDepthM,
       );

  final double stageWidthM;
  final double stageDepthM;
  final int stageLengthCells;
  final int stageWidthCells;
  final DirectionPreference direction;
  final double aspectRatio;
  final StageGeometry geometry;
  final StageCellGrid grid;
  final CameraSolver solver;
  final RenderControl render = RenderControl();

  // 查询工具：只读取状态，不产生副作用。

  ToolResult getStageState(StageState state) {
    return ToolResult.success(data: state.toJson());
  }

  ToolResult getActorList(StageState state) {
    return ToolResult.success(data: {'actors': _actorsJson(state.actors)});
  }

  ToolResult getCameraState(StageState state) {
    return ToolResult.success(
      data: {
        'viewMode': state.viewMode.wireValue,
        'camera': state.camera.toJson(),
      },
    );
  }

  ToolResult getShotList(Session session) {
    return ToolResult.success(
      data: {
        'activeShotId': session.activeShotId,
        'shots': [
          for (final shot in session.shots)
            {
              'id': shot.id,
              'orderIndex': shot.orderIndex,
              'title': shot.title,
              'active': shot.id == session.activeShotId,
            },
        ],
      },
    );
  }

  /// 设置角色姿态；只改变当前分镜。
  StageToolOutcome setActorPose(
    StageState state, {
    required List<String> actors,
    required ActorPose pose,
  }) {
    final targets = _resolveActorIds(state, actors);
    if (targets.error != null) {
      return _failure(state, targets.error!.code, targets.error!.message);
    }
    return _changed(
      StageState(
        viewMode: state.viewMode,
        actors: [
          for (final actor in state.actors)
            targets.ids.contains(actor.id)
                ? actor.copyWith(pose: pose)
                : actor,
        ],
        camera: state.camera,
      ),
      ToolResult.success(data: {'actors': actors, 'pose': pose.wireValue}),
    );
  }

  /// 设置角色脚下平台；高度 0 移除平台。
  StageToolOutcome setActorPlatform(
    StageState state, {
    required List<String> actors,
    required double heightM,
    bool smooth = false,
    bool connected = false,
  }) {
    if (!heightM.isFinite || heightM < 0 || heightM > 3) {
      return _failure(
        state,
        StageToolCodes.invalidArgument,
        '平台高度应在 0–3m 之间',
      );
    }
    final targets = _resolveActorIds(state, actors);
    if (targets.error != null) {
      return _failure(state, targets.error!.code, targets.error!.message);
    }
    final rounded = (heightM * 10).round() / 10;
    final groupId = rounded <= 0
        ? null
        : (connected && targets.ids.length > 1
              ? newId('platform')
              : null);
    final updatedActors = [
      for (final actor in state.actors)
        if (targets.ids.contains(actor.id))
          rounded <= 0
              ? actor.copyWith(
                  platformHeightM: 0,
                  platformSmooth: false,
                  platformConnected: false,
                  clearPlatformGroup: true,
                )
              : actor.copyWith(
                  platformHeightM: rounded,
                  platformSmooth: smooth,
                  platformConnected: connected,
                  platformGroupId: groupId ?? 'platform_${actor.id}',
                )
        else
          actor,
    ];
    if (connected && targets.ids.length > 1) {
      final layout = layoutPlatforms(updatedActors);
      if (layout.warnings.contains('无法连接')) {
        return _failure(state, StageToolCodes.invalidArgument, '无法连接');
      }
    }
    return _changed(
      StageState(
        viewMode: state.viewMode,
        actors: updatedActors,
        camera: state.camera,
      ),
      ToolResult.success(
        data: {
          'actors': actors,
          'heightM': rounded,
          'smooth': smooth,
          'connected': connected,
        },
      ),
    );
  }

  // 舞台工具

  /// 按队形放置一组演员。标签已存在时返回冲突错误，不产生同名演员。
  StageToolOutcome placeActors(
    StageState state, {
    required List<String> actors,
    Formation formation = Formation.horizontalLine,
    StageArea anchor = StageArea.center,
    double spacingM = defaultSpacingM,
    double facingDeg = 0,
  }) {
    final labels = actors.map((value) => value.trim()).toList(growable: false);
    if (labels.isEmpty || labels.any((label) => label.isEmpty)) {
      return _failure(state, StageToolCodes.invalidArgument, '演员标签不能为空');
    }
    if (labels.toSet().length != labels.length) {
      return _failure(state, StageToolCodes.invalidArgument, '演员标签不能重复');
    }
    final existingLabels = state.actors.map((actor) => actor.label).toSet();
    final conflicts = labels
        .where(existingLabels.contains)
        .toList(growable: false);
    if (conflicts.isNotEmpty) {
      return _failure(
        state,
        StageToolCodes.actorLabelConflict,
        '演员标签已存在：${conflicts.join('、')}',
        {
          'labels': conflicts,
          'availableLabels': state.actors
              .map((actor) => actor.label)
              .toList(growable: false),
        },
      );
    }

    final List<Position2D> positions;
    try {
      positions = geometry.formationPositions(
        formation: formation,
        count: labels.length,
        anchor: anchor,
        spacingM: spacingM,
      );
    } on StageGeometryException catch (error) {
      return _failure(state, _geometryCode(error.code), error.message);
    }

    final usedIds = state.actors.map((actor) => actor.id).toSet();
    final created = <Actor>[];
    for (var index = 0; index < labels.length; index++) {
      final label = labels[index];
      final actor = Actor(
        id: _allocateActorId(label, usedIds),
        label: label,
        color:
            _actorColors[(state.actors.length + index) % _actorColors.length],
        position: positions[index],
        facingDeg: facingDeg,
      );
      usedIds.add(actor.id);
      created.add(actor);
    }

    final updated = StageState(
      viewMode: state.viewMode,
      actors: [...state.actors, ...created],
      camera: state.camera,
    );
    return _changed(
      updated,
      ToolResult.success(
        data: {'created': labels, 'actors': _actorsJson(created)},
      ),
    );
  }

  /// 移动单个演员，可同时更新朝向；跟随时重新取景。
  StageToolOutcome moveActor(
    StageState state, {
    required String actor,
    required MoveTarget target,
    double? facingDeg,
  }) {
    final index = _findActorIndex(state.actors, actor);
    if (index < 0) {
      return _actorNotFound(state, actor);
    }
    final current = state.actors[index];
    final warnings = <String>[];
    var next = current.position;
    switch (target.kind) {
      case MoveTargetKind.area:
        next = geometry.rectFor(target.area!).center;
      case MoveTargetKind.point:
        next = target.position!;
        if (!geometry.isInsideStage(next)) {
          return _failure(
            state,
            StageToolCodes.positionOutOfStage,
            '目标位置超出舞台边界',
            {'position': next.toJson()},
          );
        }
      case MoveTargetKind.delta:
        next = Position2D(
          x: current.position.x + target.dx,
          z: current.position.z + target.dz,
        );
        if (!geometry.isInsideStage(next)) {
          return _failure(
            state,
            StageToolCodes.positionOutOfStage,
            '目标位置超出舞台边界',
            {'position': next.toJson()},
          );
        }
      case MoveTargetKind.cell:
        final column = target.column.clamp(1, stageLengthCells).toInt();
        final row = target.row.clamp(1, stageWidthCells).toInt();
        if (column != target.column) {
          warnings.add('列号超出范围，已钳制到第 $column 列');
        }
        if (row != target.row) {
          warnings.add('行号超出范围，已钳制到第 $row 行');
        }
        next = grid.centerOf(StageCellCoordinate(column, row));
      case MoveTargetKind.step:
        if (target.count < 1) {
          return _failure(
            state,
            StageToolCodes.invalidArgument,
            '步进格数必须是正整数',
          );
        }
        final step = _stepDelta(target.direction!, target.count);
        final requested = Position2D(
          x: current.position.x + step.x,
          z: current.position.z + step.z,
        );
        final rect = geometry.stageRect;
        const margin = actorShoulderRadiusM;
        next = Position2D(
          x: requested.x.clamp(rect.minX + margin, rect.maxX - margin),
          z: requested.z.clamp(rect.minZ + margin, rect.maxZ - margin),
        );
        if (next.x != requested.x || next.z != requested.z) {
          warnings.add('已移动到舞台边界');
        }
    }

    final others = [...state.actors]..removeAt(index);
    final placement = placeWithDistribution(
      grid: grid,
      actors: others,
      moverPosition: current.position,
      target: next,
    );
    next = placement.position;
    if (placement.warning != null) {
      warnings.add(placement.warning!);
    }

    final movedActor = current.copyWith(position: next, facingDeg: facingDeg);
    final actors = [...state.actors]..[index] = movedActor;
    var camera = state.camera;
    if (camera.follow &&
        state.viewMode == ViewMode.camera &&
        camera.target.actorIds.contains(movedActor.id)) {
      camera = _resolveFollowCamera(camera, actors);
    }

    final updated = StageState(
      viewMode: state.viewMode,
      actors: actors,
      camera: camera,
    );
    return _changed(
      updated,
      ToolResult.success(
        data: {
          'from': current.position.toJson(),
          'to': next.toJson(),
          'actor': movedActor.toJson(),
          'camera': camera.toJson(),
        },
        warnings: warnings,
      ),
    );
  }

  /// 把用户原话方向换算为物理位移，应用左右/前后反转。
  Position2D _stepDelta(StepDirection direction, int count) {
    final leftReversed = this.direction.leftRightReversed;
    final frontReversed = this.direction.frontBackReversed;
    switch (direction) {
      case StepDirection.left:
        return Position2D(
          x: (leftReversed ? 1 : -1) * stageCellWidthM * count,
          z: 0,
        );
      case StepDirection.right:
        return Position2D(
          x: (leftReversed ? -1 : 1) * stageCellWidthM * count,
          z: 0,
        );
      case StepDirection.front:
        return Position2D(
          x: 0,
          z: (frontReversed ? -1 : 1) * stageCellDepthM * count,
        );
      case StepDirection.back:
        return Position2D(
          x: 0,
          z: (frontReversed ? 1 : -1) * stageCellDepthM * count,
        );
    }
  }

  /// 批量移动演员：逐条尝试，成功项保留、失败项列出原因，不做回滚。
  StageToolOutcome moveActors(
    StageState state, {
    required List<String> actors,
    required MoveTarget target,
    double? facingDeg,
  }) {
    if (actors.isEmpty) {
      return _failure(state, StageToolCodes.invalidArgument, '演员列表不能为空');
    }
    var current = state;
    final moved = <String>[];
    final failed = <Map<String, dynamic>>[];
    final warnings = <String>[];
    for (final reference in actors) {
      final index = _findActorIndex(current.actors, reference);
      if (index < 0) {
        failed.add({'actor': reference, 'reason': '未找到演员'});
        continue;
      }
      final label = current.actors[index].label;
      final outcome = moveActor(
        current,
        actor: label,
        target: target,
        facingDeg: facingDeg,
      );
      if (!outcome.result.ok) {
        failed.add({'actor': label, 'reason': outcome.result.error!.message});
        continue;
      }
      current = outcome.state;
      moved.add(label);
      warnings.addAll(outcome.result.warnings);
    }
    if (moved.isEmpty) {
      return _failure(state, StageToolCodes.actorNotFound, '没有演员被移动', {
        'failed': failed,
      });
    }
    return _changed(
      current,
      ToolResult.success(
        data: {
          'moved': moved,
          'failed': failed,
          'actors': _actorsJson(current.actors),
        },
        warnings: [
          ...warnings,
          for (final item in failed) '${item['actor']}：${item['reason']}',
        ],
      ),
    );
  }

  /// 设置演员朝向：绝对角度优先，其次朝向指定演员。
  StageToolOutcome faceActor(
    StageState state, {
    required String actor,
    double? facingDeg,
    String? towardActor,
  }) {
    final index = _findActorIndex(state.actors, actor);
    if (index < 0) {
      return _actorNotFound(state, actor);
    }

    final double angle;
    if (facingDeg != null) {
      angle = facingDeg;
    } else if (towardActor != null) {
      final targetIndex = _findActorIndex(state.actors, towardActor);
      if (targetIndex < 0) {
        return _actorNotFound(state, towardActor);
      }
      final from = state.actors[index].position;
      final to = state.actors[targetIndex].position;
      final dx = to.x - from.x;
      final dz = to.z - from.z;
      if (dx.abs() < 1e-9 && dz.abs() < 1e-9) {
        return _failure(
          state,
          StageToolCodes.invalidArgument,
          '演员与目标演员位置重合，无法确定朝向',
        );
      }
      angle = math.atan2(dx, dz) * 180 / math.pi;
    } else {
      return _failure(state, StageToolCodes.invalidArgument, '需要提供朝向角度或目标演员');
    }

    final updatedActor = state.actors[index].copyWith(facingDeg: angle);
    final actors = [...state.actors]..[index] = updatedActor;
    final updated = StageState(
      viewMode: state.viewMode,
      actors: actors,
      camera: state.camera,
    );
    return _changed(
      updated,
      ToolResult.success(
        data: {'actor': updatedActor.toJson(), 'facingDeg': angle},
      ),
    );
  }

  /// 清空演员；若机位取景目标是演员，则回退到舞台中心。
  StageToolOutcome clearStage(StageState state) {
    final removed = state.actors.length;
    var camera = state.camera;
    final warnings = <String>[];
    if (camera.target.type == CameraTargetType.actor) {
      camera = _fallbackCameraToStage(camera);
      warnings.add('取景目标已回退到舞台中心');
    }

    final updated = StageState(
      viewMode: state.viewMode,
      actors: const [],
      camera: camera,
    );
    return _changed(
      updated,
      ToolResult.success(
        data: {'removed': removed, 'camera': camera.toJson()},
        warnings: warnings,
      ),
    );
  }

  /// 批量删除演员：按标签或标识定位，机位按整批判定一次（B-66）。
  ///
  /// - 取景目标全部被删：回退舞台中心并改为全景，保留角度、视场与高度；
  /// - 取景目标部分被删：按剩余目标重新取景，取景范围与角度保持；
  /// - 取景目标不含被删演员：机位不变。
  StageToolOutcome removeActors(
    StageState state, {
    required List<String> actors,
  }) {
    if (actors.isEmpty) {
      return _failure(state, StageToolCodes.invalidArgument, '演员列表不能为空');
    }
    final removedIds = <String>{};
    final removedLabels = <String>[];
    final missing = <String>[];
    for (final reference in actors) {
      final index = _findActorIndex(state.actors, reference);
      if (index < 0) {
        missing.add(reference);
        continue;
      }
      final actor = state.actors[index];
      if (removedIds.add(actor.id)) {
        removedLabels.add(actor.label);
      }
    }
    if (removedIds.isEmpty) {
      return _failure(
        state,
        StageToolCodes.actorNotFound,
        '未找到演员：${missing.join('、')}',
        {
          'labels': missing,
          'availableLabels': state.actors
              .map((actor) => actor.label)
              .toList(growable: false),
        },
      );
    }

    final remaining = [
      for (final actor in state.actors)
        if (!removedIds.contains(actor.id)) actor,
    ];
    var camera = state.camera;
    final warnings = <String>[];
    if (camera.target.type == CameraTargetType.actor) {
      final targetIds = camera.target.actorIds;
      final removedTargets = targetIds
          .where(removedIds.contains)
          .toList(growable: false);
      if (targetIds.isNotEmpty && removedTargets.length == targetIds.length) {
        camera = _fallbackCameraToStage(camera);
        warnings.add('取景目标已回退到舞台中心');
      } else if (removedTargets.isNotEmpty) {
        camera = _resolveFollowCamera(
          CameraState(
            target: CameraTarget(
              type: CameraTargetType.actor,
              actorIds: [
                for (final id in targetIds)
                  if (!removedIds.contains(id)) id,
              ],
            ),
            framing: camera.framing,
            angle: camera.angle,
            pitchDeg: camera.pitchDeg,
            yawDeg: camera.yawDeg,
            distanceM: camera.distanceM,
            fovDeg: camera.fovDeg,
            heightM: camera.heightM,
            follow: camera.follow,
            panRightM: camera.panRightM,
            panUpM: camera.panUpM,
          ),
          remaining,
        );
      }
    }

    final updated = StageState(
      viewMode: state.viewMode,
      actors: remaining,
      camera: camera,
    );
    return _changed(
      updated,
      ToolResult.success(
        data: {
          'removed': removedLabels,
          'missing': missing,
          'actors': _actorsJson(remaining),
          'camera': camera.toJson(),
        },
        warnings: warnings,
      ),
    );
  }

  /// 删除单个演员，供需要单人语义的调用方使用。
  StageToolOutcome removeActor(StageState state, {required String actor}) {
    return removeActors(state, actors: [actor]);
  }

  // 摄像机与渲染工具

  /// 只切换视图模式，不修改任何机位参数。
  StageToolOutcome setView(StageState state, {required ViewMode view}) {
    if (state.viewMode == view) {
      return StageToolOutcome(
        state,
        ToolResult.success(data: {'viewMode': view.wireValue}),
      );
    }
    final updated = StageState(
      viewMode: view,
      actors: state.actors,
      camera: state.camera,
    );
    return _changed(
      updated,
      ToolResult.success(data: {'viewMode': view.wireValue}),
    );
  }

  /// 设置取景目标与机位。未提供的参数保持当前值。
  StageToolOutcome setCamera(
    StageState state, {
    List<String>? actorLabels,
    bool allActors = false,
    bool stageTarget = false,
    CameraFraming? framing,
    CameraAngle? angle,
    double? pitchDeg,
    double? yawDeg,
    double? distanceM,
    double? fovDeg,
    bool? follow,
  }) {
    final targetForms = [
      actorLabels != null,
      allActors,
      stageTarget,
    ].where((selected) => selected).length;
    if (targetForms > 1) {
      return _failure(
        state,
        StageToolCodes.invalidArgument,
        '取景目标只能指定演员、全部演员或舞台之一',
      );
    }

    final CameraTarget target;
    var effectiveFraming = framing ?? state.camera.framing;
    if (stageTarget) {
      target = const CameraTarget(type: CameraTargetType.stage);
    } else if (allActors) {
      if (state.actors.isEmpty) {
        return _failure(state, StageToolCodes.emptyStageForWide, '当前舞台没有演员');
      }
      target = CameraTarget(
        type: CameraTargetType.actor,
        actorIds: state.actors.map((actor) => actor.id).toList(growable: false),
      );
      effectiveFraming = framing ?? CameraFraming.wide;
    } else if (actorLabels != null) {
      if (actorLabels.isEmpty) {
        return _failure(state, StageToolCodes.invalidArgument, '取景目标演员不能为空');
      }
      final actorIds = <String>[];
      final missing = <String>[];
      for (final label in actorLabels) {
        final index = _findActorIndex(state.actors, label);
        if (index < 0) {
          missing.add(label);
        } else {
          actorIds.add(state.actors[index].id);
        }
      }
      if (missing.isNotEmpty) {
        return _failure(
          state,
          StageToolCodes.actorNotFound,
          '未找到演员：${missing.join('、')}',
          {
            'labels': missing,
            'availableLabels': state.actors
                .map((actor) => actor.label)
                .toList(growable: false),
          },
        );
      }
      target = CameraTarget(type: CameraTargetType.actor, actorIds: actorIds);
    } else {
      target = state.camera.target;
    }

    final effectiveAngle = angle ?? state.camera.angle;
    final effectivePitch =
        pitchDeg ?? (angle == null ? state.camera.pitchDeg : null);
    final effectiveYaw = yawDeg ?? state.camera.yawDeg;
    final effectiveFov = fovDeg ?? state.camera.fovDeg;
    var effectiveFollow = follow ?? state.camera.follow;
    if (target.type == CameraTargetType.stage) {
      effectiveFollow = false;
    }

    final CameraSolution solution;
    try {
      solution = solver.solve(
        target: target,
        actors: state.actors,
        framing: effectiveFraming,
        angle: effectiveAngle,
        aspectRatio: aspectRatio,
        explicitDistanceM: distanceM,
        pitchDegOverride: effectivePitch,
        yawDeg: effectiveYaw,
        fovDeg: effectiveFov,
      );
    } on CameraSolveException catch (error) {
      return _cameraFailure(state, error);
    }

    final camera = CameraState(
      target: target,
      framing: solution.framing,
      angle: effectiveAngle,
      pitchDeg: solution.pitchDeg,
      yawDeg: solution.yawDeg,
      distanceM: solution.distanceM,
      fovDeg: solution.fovDeg,
      heightM: solution.heightM,
      follow: effectiveFollow,
    );
    final updated = StageState(
      viewMode: state.viewMode,
      actors: state.actors,
      camera: camera,
    );
    return _changed(
      updated,
      ToolResult.success(
        data: {
          'camera': camera.toJson(),
          'position': _vectorJson(solution.position),
          'lookAt': _vectorJson(solution.lookAt),
        },
      ),
    );
  }

  /// 按当前机位参数求解透视机位；空舞台全景等无法取景时返回 null。
  CameraSolution? solveCamera(StageState state) {
    final camera = state.camera;
    try {
      return solver.solve(
        target: camera.target,
        actors: state.actors,
        framing: camera.framing,
        angle: camera.angle,
        aspectRatio: aspectRatio,
        explicitDistanceM: camera.framing == CameraFraming.custom
            ? camera.distanceM
            : null,
        pitchDegOverride: camera.pitchDeg,
        yawDeg: camera.yawDeg,
        fovDeg: camera.fovDeg,
        panRightM: camera.panRightM,
        panUpM: camera.panUpM,
      );
    } on CameraSolveException {
      return null;
    }
  }

  /// 强制刷新当前视图；幂等，不修改舞台状态。
  ToolResult refreshView(StageState state) {
    render.refresh();
    return ToolResult.success(
      data: {'viewMode': state.viewMode.wireValue, 'revision': render.revision},
    );
  }

  // 内部辅助

  StageToolOutcome _changed(StageState state, ToolResult result) {
    render.stateChanged();
    return StageToolOutcome(state, result);
  }

  StageToolOutcome _failure(
    StageState state,
    String code,
    String message, [
    Map<String, dynamic>? details,
  ]) {
    return StageToolOutcome(
      state,
      ToolResult.failure(ToolError(code, message, details: details)),
    );
  }

  StageToolOutcome _actorNotFound(StageState state, String reference) {
    return _failure(state, StageToolCodes.actorNotFound, '未找到演员：$reference', {
      'actor': reference,
      'availableLabels': state.actors
          .map((actor) => actor.label)
          .toList(growable: false),
    });
  }

  StageToolOutcome _cameraFailure(
    StageState state,
    CameraSolveException error,
  ) {
    final code = switch (error.code) {
      CameraSolveError.actorNotFound => StageToolCodes.actorNotFound,
      CameraSolveError.emptyStageForWide => StageToolCodes.emptyStageForWide,
      CameraSolveError.multiTargetCloseUp => StageToolCodes.multiTargetCloseUp,
      CameraSolveError.invalidFov => StageToolCodes.invalidFov,
      CameraSolveError.invalidAspect => StageToolCodes.invalidArgument,
      CameraSolveError.invalidDistance => StageToolCodes.invalidDistance,
      CameraSolveError.stageRequiresWide => StageToolCodes.stageRequiresWide,
    };
    return _failure(state, code, error.message);
  }

  String _geometryCode(StageGeometryError error) {
    return switch (error) {
      StageGeometryError.invalidCount => StageToolCodes.invalidArgument,
      StageGeometryError.invalidSpacing => StageToolCodes.invalidArgument,
      StageGeometryError.formationOutsideArea =>
        StageToolCodes.formationOutsideArea,
      StageGeometryError.positionOutsideStage =>
        StageToolCodes.positionOutOfStage,
    };
  }

  /// 取景目标被删空时回退到舞台中心：保留角度、视场与高度，取景改为全景。
  /// 「清空舞台」与批量删除共用这一份回退实现，避免两份逻辑漂移。
  CameraState _fallbackCameraToStage(CameraState camera) {
    final base = CameraState(
      target: const CameraTarget(type: CameraTargetType.stage),
      framing: CameraFraming.wide,
      angle: camera.angle,
      pitchDeg: camera.pitchDeg,
      yawDeg: camera.yawDeg,
      distanceM: camera.distanceM,
      fovDeg: camera.fovDeg,
      heightM: camera.heightM,
      follow: false,
    );
    final solution = solver.solve(
      target: base.target,
      actors: const [],
      framing: CameraFraming.wide,
      angle: base.angle,
      aspectRatio: aspectRatio,
      pitchDegOverride: base.pitchDeg,
      yawDeg: base.yawDeg,
      fovDeg: base.fovDeg,
    );
    return _cameraFromSolution(base, solution);
  }

  /// 跟随目标变化后按原取景参数重新求解机位。
  CameraState _resolveFollowCamera(CameraState camera, List<Actor> actors) {
    final solution = solver.solve(
      target: camera.target,
      actors: actors,
      framing: camera.framing,
      angle: camera.angle,
      aspectRatio: aspectRatio,
      explicitDistanceM: camera.framing == CameraFraming.custom
          ? camera.distanceM
          : null,
      pitchDegOverride: camera.pitchDeg,
      yawDeg: camera.yawDeg,
      fovDeg: camera.fovDeg,
      panRightM: camera.panRightM,
      panUpM: camera.panUpM,
    );
    return _cameraFromSolution(camera, solution);
  }

  CameraState _cameraFromSolution(CameraState base, CameraSolution solution) {
    return CameraState(
      target: base.target,
      framing: solution.framing,
      angle: base.angle,
      pitchDeg: solution.pitchDeg,
      yawDeg: solution.yawDeg,
      distanceM: solution.distanceM,
      fovDeg: solution.fovDeg,
      heightM: solution.heightM,
      follow: base.follow,
      panRightM: base.panRightM,
      panUpM: base.panUpM,
    );
  }

  /// 参考既有的标签（先标签后标识）定位演员。
  ({Set<String> ids, ToolError? error}) _resolveActorIds(
    StageState state,
    List<String> actors,
  ) {
    final ids = <String>{};
    final missing = <String>[];
    for (final reference in actors) {
      final index = _findActorIndex(state.actors, reference);
      if (index < 0) {
        missing.add(reference);
      } else {
        ids.add(state.actors[index].id);
      }
    }
    if (missing.isNotEmpty) {
      return (
        ids: const {},
        error: ToolError(
          StageToolCodes.actorNotFound,
          '未找到演员：${missing.join('、')}',
          details: {
            'missing': missing,
            'availableLabels': state.actors
                .map((actor) => actor.label)
                .toList(growable: false),
          },
        ),
      );
    }
    return (ids: ids, error: null);
  }

  int _findActorIndex(List<Actor> actors, String reference) {
    for (var index = 0; index < actors.length; index++) {
      if (actors[index].label == reference) {
        return index;
      }
    }
    for (var index = 0; index < actors.length; index++) {
      if (actors[index].id == reference) {
        return index;
      }
    }
    return -1;
  }

  String _allocateActorId(String label, Set<String> usedIds) {
    final base = 'actor_$label';
    var candidate = base;
    var suffix = 2;
    while (usedIds.contains(candidate)) {
      candidate = '${base}_$suffix';
      suffix++;
    }
    return candidate;
  }

  List<Map<String, dynamic>> _actorsJson(List<Actor> actors) {
    return actors.map((actor) => actor.toJson()).toList(growable: false);
  }

  Map<String, double> _vectorJson(Vector3 vector) {
    return {'x': vector.x, 'y': vector.y, 'z': vector.z};
  }
}
