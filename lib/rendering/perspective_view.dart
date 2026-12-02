import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import '../domain/actor.dart';
import '../domain/camera_solver.dart';
import '../domain/platform_geometry.dart';
import '../domain/project.dart';
import '../domain/stage_geometry.dart';
import '../domain/stage_state.dart';
import 'actor_skeleton.dart';
import 'background_plane.dart';
import 'figure_paint.dart';
import 'projective.dart';
import 'top_view.dart' show actorFacingVector;

const Color _backgroundColor = Color(0xFF20242B);
const Color _stageFloorColor = Color(0xFFF3EDE3);
const Color _stageBorderColor = Color(0xFF5C4A38);
const Color _gridColor = Color(0xFFC9B99F);
const Color _shadowColor = Color(0x33000000);
const Color _labelBackgroundColor = Color(0xE61F1F1F);
const Color _labelTextColor = Color(0xFFFFFFFF);
const Color _axisColor = Color(0x995C4A38);
const Color _cellLabelColor = Color(0x995C4A38);
const Color _platformTopColor = Color(0xFFD8C7AE);
const Color _platformSideColor = Color(0xFFB89E7A);
const Color _platformBorderColor = Color(0x995C4A38);

enum PerspectiveQuality { high, low }

/// 已投影到屏幕的简化演员几何。
class ProjectedBone {
  const ProjectedBone({
    required this.start,
    required this.end,
    required this.startWidth,
    required this.endWidth,
    required this.isCylinder,
    required this.drawStartCap,
    required this.drawEndCap,
  });

  final Offset start;
  final Offset end;
  final double startWidth;
  final double endWidth;
  final bool isCylinder;
  final bool drawStartCap;
  final bool drawEndCap;
}

class ProjectedActor {
  const ProjectedActor({
    required this.actor,
    required this.bounds,
    required this.bodyRect,
    required this.headCenter,
    required this.headRadius,
    required this.bones,
    required this.groundCenter,
    required this.depth,
    required this.facingMark,
  });

  final Actor actor;
  final Rect bounds;
  final Rect bodyRect;
  final Offset headCenter;
  final double headRadius;
  final List<ProjectedBone> bones;
  final Offset groundCenter;
  final double depth;

  /// 鼻尖地面标记点：沿 facingDeg 前移后的地面投影，超出视野时为 null。
  final Offset? facingMark;
}

/// 使用取景求解结果进行针孔相机投影。
class PerspectiveProjection {
  factory PerspectiveProjection({
    required Size size,
    required CameraSolution solution,
  }) {
    final forward = _normalize(
      Vector3(
        x: solution.lookAt.x - solution.position.x,
        y: solution.lookAt.y - solution.position.y,
        z: solution.lookAt.z - solution.position.z,
      ),
    );
    final right = _normalize(_cross(forward, const Vector3(x: 0, y: 1, z: 0)));
    final up = _cross(right, forward);
    final focalPixels =
        (size.height / 2) / math.tan(solution.fovDeg * math.pi / 360);

    return PerspectiveProjection._(
      size: size,
      solution: solution,
      forward: forward,
      right: right,
      up: up,
      focalPixels: focalPixels,
    );
  }

  PerspectiveProjection._({
    required this.size,
    required this.solution,
    required this._forward,
    required this._right,
    required this._up,
    required this._focalPixels,
  });

  final Size size;
  final CameraSolution solution;
  final Vector3 _forward;
  final Vector3 _right;
  final Vector3 _up;
  final double _focalPixels;

  double cameraDepth(Vector3 point) {
    return _dot(_relative(point), _forward);
  }

  /// 把世界空间多边形裁剪到近平面后投影，保证相机贴近或进入舞台时
  /// 舞台平面仍有可见部分，而不是整块消失。
  List<Offset> projectClippedPolygon(
    List<Vector3> points, {
    double near = 0.02,
  }) {
    if (points.length < 3) {
      return const [];
    }
    final clipped = <Vector3>[];
    var previous = points.last;
    var previousDepth = cameraDepth(previous);
    var previousInside = previousDepth >= near;
    for (final current in points) {
      final currentDepth = cameraDepth(current);
      final currentInside = currentDepth >= near;
      if (currentInside != previousInside) {
        final t = (near - previousDepth) / (currentDepth - previousDepth);
        clipped.add(
          Vector3(
            x: previous.x + (current.x - previous.x) * t,
            y: previous.y + (current.y - previous.y) * t,
            z: previous.z + (current.z - previous.z) * t,
          ),
        );
      }
      if (currentInside) {
        clipped.add(current);
      }
      previous = current;
      previousDepth = currentDepth;
      previousInside = currentInside;
    }
    final projected = <Offset>[];
    for (final point in clipped) {
      final screen = project(point);
      if (screen != null) {
        projected.add(screen);
      }
    }
    return projected;
  }

  Offset? project(Vector3 point) {
    final relative = _relative(point);
    final depth = _dot(relative, _forward);
    if (depth <= 0.01) {
      return null;
    }
    return _projectAtDepth(relative, depth);
  }

  /// 允许负深度的投影，用于给裁剪后的背景面求完整的透视矩阵。
  Offset projectUnbounded(Vector3 point) {
    final relative = _relative(point);
    final depth = _dot(relative, _forward);
    return _projectAtDepth(relative, depth);
  }

  Offset _projectAtDepth(Vector3 relative, double depth) {
    final cameraX = _dot(relative, _right);
    final cameraY = _dot(relative, _up);
    return Offset(
      size.width / 2 + cameraX * _focalPixels / depth,
      size.height / 2 - cameraY * _focalPixels / depth,
    );
  }

  ProjectedActor? projectActor(Actor actor) {
    final x = actor.position.x;
    final z = actor.position.z;
    final baseY = actor.platformHeightM;
    final skeleton = buildActorSkeleton(actor);
    final headCenter = project(skeleton.headCenter);
    final ground = project(Vector3(x: x, y: baseY, z: z));
    if (headCenter == null || ground == null) {
      return null;
    }

    // 球形头部：分别测量世界 x/z 方向的投影直径，取较大者作为屏幕半径。
    final headLeft = project(
      Vector3(
        x: skeleton.headCenter.x - skeleton.headRadiusM,
        y: skeleton.headCenter.y,
        z: skeleton.headCenter.z,
      ),
    );
    final headRight = project(
      Vector3(
        x: skeleton.headCenter.x + skeleton.headRadiusM,
        y: skeleton.headCenter.y,
        z: skeleton.headCenter.z,
      ),
    );
    final headBack = project(
      Vector3(
        x: skeleton.headCenter.x,
        y: skeleton.headCenter.y,
        z: skeleton.headCenter.z - skeleton.headRadiusM,
      ),
    );
    final headFront = project(
      Vector3(
        x: skeleton.headCenter.x,
        y: skeleton.headCenter.y,
        z: skeleton.headCenter.z + skeleton.headRadiusM,
      ),
    );
    if (headLeft == null ||
        headRight == null ||
        headBack == null ||
        headFront == null) {
      return null;
    }
    final headRadius = math.max(
      1.0,
      math.max((headRight - headLeft).distance, (headFront - headBack).distance) /
          2,
    );
    final scale = headRadius / skeleton.headRadiusM;

    final projectedBones = <ProjectedBone>[];
    var left = headCenter.dx - headRadius;
    var right = headCenter.dx + headRadius;
    var top = headCenter.dy - headRadius;
    for (final bone in skeleton.bones) {
      final start = project(bone.start);
      final end = project(bone.end);
      if (start == null || end == null) {
        continue;
      }
      projectedBones.add(
        ProjectedBone(
          start: start,
          end: end,
          startWidth: math.max(1, bone.startWidthM * scale),
          endWidth: math.max(1, bone.endWidthM * scale),
          isCylinder: bone.isCylinder,
          drawStartCap: bone.isCylinder &&
              _capFacesCamera(bone.start, bone.end, solution.position, false),
          drawEndCap: bone.isCylinder &&
              _capFacesCamera(bone.start, bone.end, solution.position, true),
        ),
      );
      left = math.min(left, math.min(start.dx, end.dx));
      right = math.max(right, math.max(start.dx, end.dx));
      top = math.min(top, math.min(start.dy, end.dy));
    }

    final bottom = math.max(ground.dy, headCenter.dy + headRadius);
    final bodyRect = Rect.fromLTRB(
      left,
      top,
      math.max(left + 1, right),
      math.max(top + 1, bottom),
    );
    final bounds = bodyRect.expandToInclude(
      Rect.fromCircle(center: headCenter, radius: headRadius),
    ).expandToInclude(Rect.fromCircle(center: ground, radius: 0.5));

    final facing = actorFacingVector(actor.facingDeg);
    final facingMark = project(
      Vector3(
        x: x + facing.dx * actorShoulderRadiusM,
        y: baseY,
        z: z + facing.dy * actorShoulderRadiusM,
      ),
    );

    return ProjectedActor(
      actor: actor,
      bounds: bounds,
      bodyRect: bodyRect,
      headCenter: headCenter,
      headRadius: headRadius,
      bones: projectedBones,
      groundCenter: ground,
      depth: cameraDepth(Vector3(x: x, y: 0, z: z)),
      facingMark: facingMark,
    );
  }

  Vector3 _relative(Vector3 point) {
    return Vector3(
      x: point.x - solution.position.x,
      y: point.y - solution.position.y,
      z: point.z - solution.position.z,
    );
  }
}

/// 一帧透视画面，低画质只控制装饰绘制。
class PerspectiveScene {
  factory PerspectiveScene({
    required Size size,
    required CameraSolution solution,
    required List<Actor> actors,
    PerspectiveQuality quality = PerspectiveQuality.high,
    bool showFacingMark = true,
  }) {
    final projection = PerspectiveProjection(size: size, solution: solution);
    final projectedActors = <ProjectedActor>[];
    for (final actor in actors) {
      final projected = projection.projectActor(actor);
      if (projected != null) {
        projectedActors.add(projected);
      }
    }
    projectedActors.sort((a, b) => b.depth.compareTo(a.depth));

    return PerspectiveScene._(
      solution: solution,
      quality: quality,
      projection: projection,
      projectedActors: projectedActors,
      showFacingMark: showFacingMark,
    );
  }

  PerspectiveScene._({
    required this.solution,
    required this.quality,
    required this.projection,
    required this.projectedActors,
    required this.showFacingMark,
  });

  final CameraSolution solution;
  final PerspectiveQuality quality;
  final PerspectiveProjection projection;
  final List<ProjectedActor> projectedActors;

  /// 朝向标识总开关：控制鼻尖地面圆点是否绘制。
  final bool showFacingMark;

  bool get showGrid => quality == PerspectiveQuality.high;
  bool get showShadows => quality == PerspectiveQuality.high;
}

/// 基础透视摄像机视图，使用简化几何体和文字标签表示演员。
class PerspectiveView extends StatelessWidget {
  const PerspectiveView({
    super.key,
    required this.state,
    required this.solution,
    this.quality = PerspectiveQuality.high,
    this.stageWidthM = defaultStageWidthM,
    this.stageDepthM = defaultStageDepthM,
    this.stageLengthCells = defaultStageLengthCells,
    this.stageWidthCells = defaultStageWidthCells,
    this.showFacingMark = true,
    this.backgroundImage,
    this.backgroundFit = BackgroundFit.keepRatio,
    this.showAxis = false,
    this.showCellLabels = false,
    this.backgroundColor = _backgroundColor,
    this.platformParts = const [],
  });

  final StageState state;
  final CameraSolution solution;
  final PerspectiveQuality quality;
  final double stageWidthM;
  final double stageDepthM;
  final int stageLengthCells;
  final int stageWidthCells;

  /// 朝向标识总开关。
  final bool showFacingMark;

  /// 项目背景图；为空时不绘制背景面。
  final ui.Image? backgroundImage;
  final BackgroundFit backgroundFit;

  /// 是否绘制坐标轴与行列号；缩略图默认只画行列号。
  final bool showAxis;
  final bool showCellLabels;

  /// 画布底色；预览窗口使用淡灰色，缩略图沿用深色默认值。
  final Color backgroundColor;

  /// 平台几何；为空时按当前角色在 build 时计算。
  final List<PlatformPart> platformParts;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final size = Size(constraints.maxWidth, constraints.maxHeight);
        if (size.width <= 0 || size.height <= 0) {
          return const SizedBox.shrink();
        }
        final scene = PerspectiveScene(
          size: size,
          solution: solution,
          actors: state.actors,
          quality: quality,
          showFacingMark: showFacingMark,
        );
        final parts = platformParts.isEmpty
            ? layoutPlatforms(state.actors).parts
            : platformParts;

        return Stack(
          clipBehavior: Clip.hardEdge,
          children: [
            Positioned.fill(
              child: CustomPaint(
                painter: PerspectivePainter(
                  scene: scene,
                  stageWidthM: stageWidthM,
                  stageDepthM: stageDepthM,
                  lengthCells: stageLengthCells,
                  widthCells: stageWidthCells,
                  backgroundImage: backgroundImage,
                  backgroundFit: backgroundFit,
                  showAxis: showAxis,
                  showCellLabels: showCellLabels,
                  backgroundColor: backgroundColor,
                  platformParts: parts,
                ),
              ),
            ),
            for (final projected in scene.projectedActors)
              Positioned(
                left: projected.headCenter.dx,
                top: projected.bounds.top,
                child: FractionalTranslation(
                  translation: const Offset(-0.5, -1.25),
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: _labelBackgroundColor,
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 2,
                      ),
                      child: Text(
                        projected.actor.label,
                        key: ValueKey(
                          'perspective-label-${projected.actor.id}',
                        ),
                        style: const TextStyle(
                          color: _labelTextColor,
                          fontSize: 12,
                          height: 1.2,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

class PerspectivePainter extends CustomPainter {
  PerspectivePainter({
    required this.scene,
    required this.stageWidthM,
    required this.stageDepthM,
    this.lengthCells = defaultStageLengthCells,
    this.widthCells = defaultStageWidthCells,
    this.paintLabels = false,
    this.backgroundImage,
    this.backgroundFit = BackgroundFit.keepRatio,
    this.showAxis = false,
    this.showCellLabels = false,
    this.backgroundColor = _backgroundColor,
    this.platformParts = const [],
  });

  final PerspectiveScene scene;
  final double stageWidthM;
  final double stageDepthM;
  final int lengthCells;
  final int widthCells;

  /// 离屏渲染时把演员标签直接画进画布；界面由 Text 组件自行绘制。
  final bool paintLabels;

  /// 背景图与适配方式；为空时不绘制背景面。
  final ui.Image? backgroundImage;
  final BackgroundFit backgroundFit;

  /// 坐标轴与行列号开关；缩略图只打开行列号。
  final bool showAxis;
  final bool showCellLabels;

  /// 画布底色；预览窗口使用淡灰色，缩略图沿用深色默认值。
  final Color backgroundColor;

  /// 平台几何。
  final List<PlatformPart> platformParts;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = backgroundColor);
    _paintBackground(canvas, size);
    _paintStage(canvas);
    _paintPlatforms(canvas);
    if (showAxis) {
      _paintAxis(canvas);
    }
    if (showCellLabels) {
      _paintCellLabels(canvas);
    }
    for (final actor in scene.projectedActors) {
      _paintActor(canvas, actor);
    }
    if (paintLabels) {
      _paintLabels(canvas);
    }
  }

  /// 在舞台最后方绘制竖直背景面；按透视投影取图片区域。
  void _paintBackground(Canvas canvas, Size size) {
    final image = backgroundImage;
    if (image == null) {
      return;
    }
    final plane = fitBackgroundPlane(
      imageSize: Size(image.width.toDouble(), image.height.toDouble()),
      stageWidthM: stageWidthM,
      fit: backgroundFit,
    );
    final z = -stageDepthM / 2 + 0.001;
    final corners = [
      Vector3(x: -stageWidthM / 2, y: plane.heightM, z: z),
      Vector3(x: stageWidthM / 2, y: plane.heightM, z: z),
      Vector3(x: stageWidthM / 2, y: 0, z: z),
      Vector3(x: -stageWidthM / 2, y: 0, z: z),
    ];
    final visible = scene.projection.projectClippedPolygon(corners);
    if (visible.length < 3) {
      return;
    }
    // 完整四角用无界投影求矩阵，再用可见多边形裁剪；
    // 这样相机贴近后墙、背景只剩一部分时不会整块消失。
    final unbounded = corners
        .map(scene.projection.projectUnbounded)
        .toList(growable: false);
    if (unbounded.any((point) => !point.dx.isFinite || !point.dy.isFinite)) {
      return;
    }
    final matrix = projectiveTransform(
      source: plane.sourceRect,
      destination: unbounded,
    );
    if (matrix == null) {
      return;
    }
    final clipPath = Path()..moveTo(visible[0].dx, visible[0].dy);
    for (final point in visible.skip(1)) {
      clipPath.lineTo(point.dx, point.dy);
    }
    clipPath.close();
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    canvas.clipPath(clipPath);
    canvas.transform(matrix);
    canvas.drawImageRect(
      image,
      plane.sourceRect,
      plane.sourceRect,
      Paint()..filterQuality = FilterQuality.medium,
    );
    canvas.restore();
  }

  /// 在舞台平面绘制 X/Z 坐标轴与箭头。
  void _paintAxis(Canvas canvas) {
    const y = 0.01;
    final paint = Paint()
      ..color = _axisColor
      ..strokeWidth = 1
      ..style = PaintingStyle.stroke;
    _paintAxisLine(
      canvas,
      start: Vector3(x: -stageWidthM / 2, y: y, z: 0),
      end: Vector3(x: stageWidthM / 2, y: y, z: 0),
      label: 'X',
      paint: paint,
    );
    _paintAxisLine(
      canvas,
      start: Vector3(x: 0, y: y, z: -stageDepthM / 2),
      end: Vector3(x: 0, y: y, z: stageDepthM / 2),
      label: 'Z',
      paint: paint,
    );
  }

  void _paintAxisLine(
    Canvas canvas, {
    required Vector3 start,
    required Vector3 end,
    required String label,
    required Paint paint,
  }) {
    final projectedStart = scene.projection.project(start);
    final projectedEnd = scene.projection.project(end);
    if (projectedStart == null || projectedEnd == null) {
      return;
    }
    canvas.drawLine(projectedStart, projectedEnd, paint);
    final beforeEnd = scene.projection.project(
      Vector3(
        x: end.x + (start.x - end.x) * 0.4 / _axisLength(start, end),
        y: end.y + (start.y - end.y) * 0.4 / _axisLength(start, end),
        z: end.z + (start.z - end.z) * 0.4 / _axisLength(start, end),
      ),
    );
    final direction = projectedEnd - (beforeEnd ?? projectedStart);
    if (direction.distance < 1e-6) {
      return;
    }
    final unit = direction / direction.distance;
    final perpendicular = Offset(-unit.dy, unit.dx);
    final arrowLength = direction.distance.clamp(4.0, 12.0);
    final tip = projectedEnd;
    final back = tip - unit * arrowLength;
    final path = Path()
      ..moveTo(tip.dx, tip.dy)
      ..lineTo(
        back.dx + perpendicular.dx * arrowLength * 0.5,
        back.dy + perpendicular.dy * arrowLength * 0.5,
      )
      ..lineTo(
        back.dx - perpendicular.dx * arrowLength * 0.5,
        back.dy - perpendicular.dy * arrowLength * 0.5,
      )
      ..close();
    canvas.drawPath(path, paint..style = PaintingStyle.fill);
    paint.style = PaintingStyle.stroke;
    final text = TextPainter(
      text: TextSpan(
        text: label,
        style: const TextStyle(color: _axisColor, fontSize: 12),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    text.paint(canvas, tip + const Offset(4, -16));
  }

  double _axisLength(Vector3 start, Vector3 end) {
    final dx = end.x - start.x;
    final dy = end.y - start.y;
    final dz = end.z - start.z;
    return math.sqrt(dx * dx + dy * dy + dz * dz);
  }

  /// 在舞台平面按格中心绘制「列-行」。
  void _paintCellLabels(Canvas canvas) {
    final cellWidth = stageWidthM / lengthCells;
    final cellDepth = stageDepthM / widthCells;
    for (var row = 1; row <= widthCells; row++) {
      for (var column = 1; column <= lengthCells; column++) {
        final center = Vector3(
          x: -stageWidthM / 2 + (column - 0.5) * cellWidth,
          y: 0.01,
          z: stageDepthM / 2 - (row - 0.5) * cellDepth,
        );
        final cellRect = Rect.fromCenter(
          center: Offset(center.x, center.z),
          width: cellWidth,
          height: cellDepth,
        );
        if (platformParts.any((part) => part.coversCell(cellRect))) {
          continue;
        }
        final projected = scene.projection.project(center);
        if (projected == null) {
          continue;
        }
        final left = scene.projection.project(
          Vector3(x: center.x - cellWidth / 2, y: center.y, z: center.z),
        );
        final right = scene.projection.project(
          Vector3(x: center.x + cellWidth / 2, y: center.y, z: center.z),
        );
        final front = scene.projection.project(
          Vector3(x: center.x, y: center.y, z: center.z + cellDepth / 2),
        );
        final back = scene.projection.project(
          Vector3(x: center.x, y: center.y, z: center.z - cellDepth / 2),
        );
        final width = left != null && right != null
            ? (right - left).distance
            : 0.0;
        final height = front != null && back != null
            ? (back - front).distance
            : 0.0;
        final fontSize = (math.min(width, height) * 0.35).clamp(8.0, 16.0);
        final text = TextPainter(
          text: TextSpan(
            text: '$column-$row',
            style: TextStyle(color: _cellLabelColor, fontSize: fontSize),
          ),
          textDirection: TextDirection.ltr,
        )..layout();
        text.paint(
          canvas,
          projected - Offset(text.width / 2, text.height / 2),
        );
      }
    }
  }

  /// 在演员头顶绘制标签，样式与界面中的标签保持一致。
  void _paintLabels(Canvas canvas) {
    for (final projected in scene.projectedActors) {
      final text = TextPainter(
        text: TextSpan(
          text: projected.actor.label,
          style: const TextStyle(
            color: _labelTextColor,
            fontSize: 12,
            height: 1.2,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      final left = projected.headCenter.dx - text.width / 2;
      final top = projected.bounds.top - text.height * 1.25;
      final rect = Rect.fromLTWH(
        left - 6,
        top - 2,
        text.width + 12,
        text.height + 4,
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(rect, const Radius.circular(4)),
        Paint()..color = _labelBackgroundColor,
      );
      text.paint(canvas, Offset(left, top));
    }
  }

  void _paintPlatforms(Canvas canvas) {
    for (final part in platformParts) {
      if (part.heightM <= 0) {
        continue;
      }
      final points = <Vector3>[];
      if (part.shape == PlatformShape.circle) {
        const segments = 28;
        for (var i = 0; i < segments; i++) {
          final angle = i * math.pi * 2 / segments;
          points.add(
            Vector3(
              x: part.center.x + math.cos(angle) * part.radius,
              y: part.heightM,
              z: part.center.z + math.sin(angle) * part.radius,
            ),
          );
        }
      } else {
        final left = part.center.x - part.width / 2;
        final right = part.center.x + part.width / 2;
        final back = part.center.z - part.depth / 2;
        final front = part.center.z + part.depth / 2;
        points.addAll([
          Vector3(x: left, y: part.heightM, z: back),
          Vector3(x: right, y: part.heightM, z: back),
          Vector3(x: right, y: part.heightM, z: front),
          Vector3(x: left, y: part.heightM, z: front),
        ]);
      }
      final projected = points
          .map(scene.projection.project)
          .toList(growable: false);
      if (projected.any((point) => point == null)) {
        continue;
      }
      // 侧壁
      for (var i = 0; i < points.length; i++) {
        final a = points[i];
        final b = points[(i + 1) % points.length];
        final baseA = scene.projection.project(
          Vector3(x: a.x, y: 0, z: a.z),
        );
        final baseB = scene.projection.project(
          Vector3(x: b.x, y: 0, z: b.z),
        );
        final topA = projected[i];
        final topB = projected[(i + 1) % points.length];
        if (baseA == null || baseB == null || topA == null || topB == null) {
          continue;
        }
        final path = Path()
          ..moveTo(baseA.dx, baseA.dy)
          ..lineTo(baseB.dx, baseB.dy)
          ..lineTo(topB.dx, topB.dy)
          ..lineTo(topA.dx, topA.dy)
          ..close();
        canvas.drawPath(path, Paint()..color = _platformSideColor);
      }
      final topPath = Path()
        ..moveTo(projected[0]!.dx, projected[0]!.dy);
      for (final point in projected.skip(1)) {
        topPath.lineTo(point!.dx, point.dy);
      }
      topPath.close();
      canvas.drawPath(topPath, Paint()..color = _platformTopColor);
      canvas.drawPath(
        topPath,
        Paint()
          ..color = _platformBorderColor
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1,
      );
    }
  }

  void _paintStage(Canvas canvas) {
    final corners = [
      Vector3(x: -stageWidthM / 2, y: 0, z: -stageDepthM / 2),
      Vector3(x: stageWidthM / 2, y: 0, z: -stageDepthM / 2),
      Vector3(x: stageWidthM / 2, y: 0, z: stageDepthM / 2),
      Vector3(x: -stageWidthM / 2, y: 0, z: stageDepthM / 2),
    ];
    final projected = scene.projection.projectClippedPolygon(corners);
    if (projected.length < 3) {
      return;
    }

    final path = Path()..moveTo(projected[0].dx, projected[0].dy);
    for (final point in projected.skip(1)) {
      path.lineTo(point.dx, point.dy);
    }
    path.close();
    canvas.drawPath(path, Paint()..color = _stageFloorColor);

    if (scene.showGrid) {
      final gridPaint = Paint()
        ..color = _gridColor
        ..strokeWidth = 1;
      for (final fraction in stageGridFractions(lengthCells)) {
        final x = -stageWidthM / 2 + stageWidthM * fraction;
        _paintWorldLine(
          canvas,
          Vector3(x: x, y: 0, z: -stageDepthM / 2),
          Vector3(x: x, y: 0, z: stageDepthM / 2),
          gridPaint,
        );
      }
      for (final fraction in stageGridFractions(widthCells)) {
        final z = -stageDepthM / 2 + stageDepthM * fraction;
        _paintWorldLine(
          canvas,
          Vector3(x: -stageWidthM / 2, y: 0, z: z),
          Vector3(x: stageWidthM / 2, y: 0, z: z),
          gridPaint,
        );
      }
    }

    canvas.drawPath(
      path,
      Paint()
        ..color = _stageBorderColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5,
    );
  }

  void _paintWorldLine(Canvas canvas, Vector3 start, Vector3 end, Paint paint) {
    final projectedStart = scene.projection.project(start);
    final projectedEnd = scene.projection.project(end);
    if (projectedStart == null || projectedEnd == null) {
      return;
    }
    canvas.drawLine(projectedStart, projectedEnd, paint);
  }

  void _paintActor(Canvas canvas, ProjectedActor projected) {
    final color = _colorFromHex(projected.actor.color);
    if (scene.showShadows) {
      canvas.drawOval(
        Rect.fromCenter(
          center: projected.groundCenter,
          width: math.max(4, projected.bodyRect.width * 0.9),
          height: math.max(2, projected.bodyRect.width * 0.23),
        ),
        Paint()..color = _shadowColor,
      );
    }

    final fill = Paint()..color = color;
    for (final bone in projected.bones) {
      if (bone.isCylinder) {
        drawCylinder(
          canvas,
          bone.start,
          bone.end,
          bone.startWidth,
          bone.endWidth,
          color,
          drawStartCap: bone.drawStartCap,
          drawEndCap: bone.drawEndCap,
        );
      } else {
        drawTaperedLimb(
          canvas,
          bone.start,
          bone.end,
          bone.startWidth,
          bone.endWidth,
          fill,
        );
      }
    }
    drawSphericalHead(
      canvas,
      projected.headCenter,
      projected.headRadius,
      color,
    );

    // 朝向标识：地面鼻尖点，与顶视图朝向箭头同色，便于在机位视图判断朝向。
    final facingMark = projected.facingMark;
    if (scene.showFacingMark && facingMark != null) {
      final dotRadius = math.max(2.0, projected.bodyRect.width * 0.14);
      canvas.drawCircle(
        facingMark,
        dotRadius,
        Paint()..color = _stageBorderColor,
      );
    }
  }

  Color _colorFromHex(String hex) {
    return Color(0xFF000000 | int.parse(hex.substring(1), radix: 16));
  }

  @override
  bool shouldRepaint(covariant PerspectivePainter oldDelegate) {
    return true;
  }
}

Vector3 _cross(Vector3 a, Vector3 b) {
  return Vector3(
    x: a.y * b.z - a.z * b.y,
    y: a.z * b.x - a.x * b.z,
    z: a.x * b.y - a.y * b.x,
  );
}

double _dot(Vector3 a, Vector3 b) {
  return a.x * b.x + a.y * b.y + a.z * b.z;
}

Vector3 _normalize(Vector3 vector) {
  final length = math.sqrt(_dot(vector, vector));
  return Vector3(
    x: vector.x / length,
    y: vector.y / length,
    z: vector.z / length,
  );
}

/// 圆柱端面是否朝向相机；相机在两端之间时两个端面都不可见。
bool _capFacesCamera(
  Vector3 start,
  Vector3 end,
  Vector3 camera,
  bool endCap,
) {
  final axis = _normalize(
    Vector3(x: end.x - start.x, y: end.y - start.y, z: end.z - start.z),
  );
  final normal = endCap
      ? axis
      : Vector3(x: -axis.x, y: -axis.y, z: -axis.z);
  final center = endCap ? end : start;
  final toCamera = _normalize(
    Vector3(
      x: camera.x - center.x,
      y: camera.y - center.y,
      z: camera.z - center.z,
    ),
  );
  return _dot(normal, toCamera) > 0.01;
}
