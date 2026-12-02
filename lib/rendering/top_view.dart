import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../domain/actor.dart';
import '../domain/camera_state.dart';
import '../domain/platform_geometry.dart';
import '../domain/position2d.dart';
import '../domain/stage_geometry.dart';
import '../domain/stage_state.dart';

const Color _stageFloorColor = Color(0xFFF3EDE3);
const Color _stageBorderColor = Color(0xFF5C4A38);
const Color _gridColor = Color(0xFFC9B99F);
const Color _cameraColor = Color(0xFFD64545);
const Color _frustumColor = Color(0x66D64545);
const Color _labelBackgroundColor = Color(0xE61F1F1F);
const Color _labelTextColor = Color(0xFFFFFFFF);
const Color _cellLabelColor = Color(0x995C4A38);
const Color _platformTopColor = Color(0xFFD8C7AE);

/// 行列号绘制锚点：列号在格子底边居中，行号在格子左上角。
enum CellLabelAlignment { bottomCenter, topLeft }

/// 顶视图中的一个行列号标签。
class StageCellLabel {
  const StageCellLabel({
    required this.text,
    required this.position,
    required this.isColumn,
    required this.alignment,
  });

  final String text;
  final Offset position;
  final bool isColumn;
  final CellLabelAlignment alignment;
}

/// 生成顶视图行列号：列号在最前一排（画布下方），行号在最左列。
List<StageCellLabel> topViewCellLabels({
  required Rect stageRect,
  required int lengthCells,
  required int widthCells,
  double padding = 6,
  bool visible = true,
}) {
  if (!visible || lengthCells < 1 || widthCells < 1) {
    return const [];
  }
  final cellWidth = stageRect.width / lengthCells;
  final cellHeight = stageRect.height / widthCells;
  return [
    for (var column = 1; column <= lengthCells; column++)
      StageCellLabel(
        text: '$column',
        position: Offset(
          stageRect.left + (column - 0.5) * cellWidth,
          stageRect.bottom - padding,
        ),
        isColumn: true,
        alignment: CellLabelAlignment.bottomCenter,
      ),
    for (var row = 1; row <= widthCells; row++)
      StageCellLabel(
        text: '$row',
        position: Offset(
          stageRect.left + padding,
          stageRect.bottom - row * cellHeight + padding,
        ),
        isColumn: false,
        alignment: CellLabelAlignment.topLeft,
      ),
  ];
}

/// 演员朝向向量，0 度面向观众（屏幕下方）。
Offset actorFacingVector(double facingDeg) {
  final radians = facingDeg * math.pi / 180;
  return Offset(math.sin(radians), math.cos(radians));
}

/// 米制舞台坐标到画布坐标的映射，自动包含舞台外的机位。
class TopViewProjection {
  TopViewProjection._({
    required this.size,
    required this.stageRect,
    required this.pixelsPerMeter,
    required this.worldMinX,
    required this.worldMinZ,
    required this.left,
    required this.top,
  });

  factory TopViewProjection.fit({
    required Size size,
    required double stageWidthM,
    required double stageDepthM,
    double padding = 24,
    List<Position2D> extraPoints = const [],
  }) {
    var minX = -stageWidthM / 2;
    var maxX = stageWidthM / 2;
    var minZ = -stageDepthM / 2;
    var maxZ = stageDepthM / 2;
    for (final point in extraPoints) {
      minX = math.min(minX, point.x);
      maxX = math.max(maxX, point.x);
      minZ = math.min(minZ, point.z);
      maxZ = math.max(maxZ, point.z);
    }

    final worldWidth = maxX - minX;
    final worldDepth = maxZ - minZ;
    final effectivePadding = math.min(padding, size.shortestSide * 0.1);
    final usableWidth = math.max(size.width - effectivePadding * 2, 1);
    final usableHeight = math.max(size.height - effectivePadding * 2, 1);
    final scale = math.min(usableWidth / worldWidth, usableHeight / worldDepth);
    final drawnWidth = worldWidth * scale;
    final drawnHeight = worldDepth * scale;
    final left = (size.width - drawnWidth) / 2;
    final top = (size.height - drawnHeight) / 2;

    return TopViewProjection._(
      size: size,
      stageRect: Rect.fromLTWH(
        left + (-stageWidthM / 2 - minX) * scale,
        top + (-stageDepthM / 2 - minZ) * scale,
        stageWidthM * scale,
        stageDepthM * scale,
      ),
      pixelsPerMeter: scale,
      worldMinX: minX,
      worldMinZ: minZ,
      left: left,
      top: top,
    );
  }

  final Size size;
  final Rect stageRect;
  final double pixelsPerMeter;
  final double worldMinX;
  final double worldMinZ;
  final double left;
  final double top;

  Offset project(Position2D position) {
    return Offset(
      left + (position.x - worldMinX) * pixelsPerMeter,
      top + (position.z - worldMinZ) * pixelsPerMeter,
    );
  }
}

/// 顶视图中的机位位置与水平视场。
class TopViewCamera {
  const TopViewCamera({
    required this.position,
    required this.lookAt,
    required this.horizontalFovRad,
  });

  final Position2D position;
  final Position2D lookAt;
  final double horizontalFovRad;

  factory TopViewCamera.fromState({
    required CameraState camera,
    required List<Actor> actors,
    required double aspectRatio,
  }) {
    final lookAt = _lookAt(camera, actors);
    final horizontal =
        (camera.distanceM * math.cos(camera.pitchDeg * math.pi / 180)).abs();
    final yaw = camera.yawDeg * math.pi / 180;
    final position = Position2D(
      x: lookAt.x + horizontal * math.sin(yaw),
      z: lookAt.z + horizontal * math.cos(yaw),
    );
    final verticalFov = camera.fovDeg * math.pi / 180;
    return TopViewCamera(
      position: position,
      lookAt: lookAt,
      horizontalFovRad: 2 * math.atan(math.tan(verticalFov / 2) * aspectRatio),
    );
  }

  static Position2D _lookAt(CameraState camera, List<Actor> actors) {
    if (camera.target.type == CameraTargetType.stage) {
      return const Position2D(x: 0, z: 0);
    }
    final targets = <Actor>[];
    for (final actorId in camera.target.actorIds) {
      for (final actor in actors) {
        if (actor.id == actorId) {
          targets.add(actor);
          break;
        }
      }
    }
    if (targets.isEmpty) {
      return const Position2D(x: 0, z: 0);
    }
    var x = 0.0;
    var z = 0.0;
    for (final actor in targets) {
      x += actor.position.x;
      z += actor.position.z;
    }
    return Position2D(x: x / targets.length, z: z / targets.length);
  }
}

/// 过滤掉被平台覆盖整格的行列号；供画笔与测试共用。
List<StageCellLabel> topViewVisibleCellLabels({
  required Rect stageRect,
  required int lengthCells,
  required int widthCells,
  required bool visible,
  required Set<int> coveredCells,
}) {
  final labels = topViewCellLabels(
    stageRect: stageRect,
    lengthCells: lengthCells,
    widthCells: widthCells,
    visible: visible,
  );
  if (labels.isEmpty || coveredCells.isEmpty) {
    return labels;
  }
  final cellWidth = stageRect.width / lengthCells;
  final cellHeight = stageRect.height / widthCells;
  final coveredColumns = {
    for (final index in coveredCells) index % lengthCells,
  };
  final coveredRows = {
    for (final index in coveredCells) index ~/ lengthCells,
  };
  return [
    for (final label in labels)
      if (label.isColumn
          ? !coveredColumns.contains(
              (label.position.dx - stageRect.left) ~/ cellWidth,
            )
          : !coveredRows.contains(
              (label.position.dy - stageRect.top) ~/ cellHeight,
            ))
        label,
  ];
}

/// 舞台顶视图，包含按格数绘制的参考线、演员、朝向、机位与视锥线。
class TopView extends StatelessWidget {
  const TopView({
    super.key,
    required this.state,
    this.showGrid = true,
    this.stageWidthM = defaultStageWidthM,
    this.stageDepthM = defaultStageDepthM,
    this.stageLengthCells = defaultStageLengthCells,
    this.stageWidthCells = defaultStageWidthCells,
    this.showFacingMark = true,
    this.showCellLabels = true,
  });

  final StageState state;
  final bool showGrid;
  final double stageWidthM;
  final double stageDepthM;
  final int stageLengthCells;
  final int stageWidthCells;

  /// 朝向标识总开关：控制演员朝向箭头是否绘制。
  final bool showFacingMark;

  /// 是否绘制行列号；网格线由 [showGrid] 独立控制。
  final bool showCellLabels;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final size = Size(constraints.maxWidth, constraints.maxHeight);
        if (size.width <= 0 || size.height <= 0) {
          return const SizedBox.shrink();
        }
        final camera = TopViewCamera.fromState(
          camera: state.camera,
          actors: state.actors,
          aspectRatio: size.width / size.height,
        );
        final projection = TopViewProjection.fit(
          size: size,
          stageWidthM: stageWidthM,
          stageDepthM: stageDepthM,
          extraPoints: [camera.position],
        );

        return Stack(
          clipBehavior: Clip.hardEdge,
          children: [
            Positioned.fill(
              child: CustomPaint(
                painter: TopViewPainter(
                  state: state,
                  projection: projection,
                  camera: camera,
                  showGrid: showGrid,
                  lengthCells: stageLengthCells,
                  widthCells: stageWidthCells,
                  showFacingMark: showFacingMark,
                  showCellLabels: showCellLabels,
                ),
              ),
            ),
            for (final actor in state.actors)
              _label(
                actor.label,
                projection.project(actor.position),
                const Offset(-0.5, -1.8),
              ),
            _label(
              '机位',
              projection.project(camera.position),
              const Offset(-0.5, -2.0),
            ),
          ],
        );
      },
    );
  }

  Widget _label(String text, Offset position, Offset translation) {
    return Positioned(
      left: position.dx,
      top: position.dy,
      child: FractionalTranslation(
        translation: translation,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: _labelBackgroundColor,
            borderRadius: BorderRadius.circular(4),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
            child: Text(
              text,
              style: const TextStyle(
                color: _labelTextColor,
                fontSize: 12,
                height: 1.2,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 顶视图绘制器，组件与缩略图离屏渲染共用同一套绘制逻辑。
class TopViewPainter extends CustomPainter {
  TopViewPainter({
    required this.state,
    required this.projection,
    required this.camera,
    required this.showGrid,
    this.lengthCells = defaultStageLengthCells,
    this.widthCells = defaultStageWidthCells,
    this.showFacingMark = true,
    this.showCellLabels = true,
  });

  final StageState state;
  final TopViewProjection projection;
  final TopViewCamera camera;
  final bool showGrid;
  final int lengthCells;
  final int widthCells;

  /// 朝向标识总开关：控制演员朝向箭头是否绘制。
  final bool showFacingMark;

  /// 是否绘制行列号；网格线由 [showGrid] 独立控制。
  final bool showCellLabels;

  @override
  void paint(Canvas canvas, Size size) {
    final stage = projection.stageRect;
    final floorPaint = Paint()..color = _stageFloorColor;
    final borderPaint = Paint()
      ..color = _stageBorderColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5;

    canvas.drawRect(stage, floorPaint);
    if (showGrid) {
      final gridPaint = Paint()
        ..color = _gridColor
        ..strokeWidth = 1;
      for (final fraction in stageGridFractions(lengthCells)) {
        final x = stage.left + stage.width * fraction;
        canvas.drawLine(
          Offset(x, stage.top),
          Offset(x, stage.bottom),
          gridPaint,
        );
      }
      for (final fraction in stageGridFractions(widthCells)) {
        final y = stage.top + stage.height * fraction;
        canvas.drawLine(
          Offset(stage.left, y),
          Offset(stage.right, y),
          gridPaint,
        );
      }
    }
    canvas.drawRect(stage, borderPaint);
    final covered = platformCoveredCellIndexes(
      state.actors,
      stageWidthM: stage.width / projection.pixelsPerMeter,
      stageDepthM: stage.height / projection.pixelsPerMeter,
      lengthCells: lengthCells,
      widthCells: widthCells,
    );
    _paintPlatforms(canvas, covered);
    _paintCellLabels(canvas, stage, covered);

    for (final actor in state.actors) {
      _paintActor(canvas, actor);
    }
    _paintCamera(canvas, size);
  }

  void _paintPlatforms(Canvas canvas, Set<int> covered) {
    final layout = layoutPlatforms(state.actors);
    final scale = projection.pixelsPerMeter;
    for (final part in layout.parts) {
      final center = projection.project(part.center);
      if (part.shape == PlatformShape.circle) {
        canvas.drawCircle(
          center,
          part.radius * scale,
          Paint()..color = _platformTopColor,
        );
        canvas.drawCircle(
          center,
          part.radius * scale,
          Paint()
            ..color = _cellLabelColor
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1,
        );
      } else {
        final rect = Rect.fromCenter(
          center: center,
          width: part.width * scale,
          height: part.depth * scale,
        );
        canvas.drawRect(rect, Paint()..color = _platformTopColor);
        canvas.drawRect(
          rect,
          Paint()
            ..color = _cellLabelColor
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1,
        );
      }
      final label = TextPainter(
        text: TextSpan(
          text: '${part.heightM.toStringAsFixed(1)}m',
          style: TextStyle(
            color: _cellLabelColor,
            fontSize: 10,
            fontWeight: FontWeight.w500,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      if (part.showLabel) {
        label.paint(
          canvas,
          center - Offset(label.width / 2, label.height / 2),
        );
      }
    }
  }

  /// 行列号绘制在网格之上、角色之下。
  void _paintCellLabels(Canvas canvas, Rect stage, Set<int> covered) {
    final labels = topViewVisibleCellLabels(
      stageRect: stage,
      lengthCells: lengthCells,
      widthCells: widthCells,
      visible: showCellLabels,
      coveredCells: covered,
    );
    if (labels.isEmpty) {
      return;
    }
    final cellHeight = stage.height / widthCells;
    final fontSize = (cellHeight * 0.28).clamp(8.0, 16.0);
    for (final label in labels) {
      final painter = TextPainter(
        text: TextSpan(
          text: label.text,
          style: TextStyle(
            color: _cellLabelColor,
            fontSize: fontSize,
            fontWeight: FontWeight.w500,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      final offset = switch (label.alignment) {
        CellLabelAlignment.bottomCenter => Offset(
          label.position.dx - painter.width / 2,
          label.position.dy - painter.height,
        ),
        CellLabelAlignment.topLeft => label.position,
      };
      painter.paint(canvas, offset);
    }
  }

  void _paintActor(Canvas canvas, Actor actor) {
    final center = projection.project(actor.position);
    final radius = math.max(
      6.0,
      actorShoulderRadiusM * projection.pixelsPerMeter,
    );
    final fill = Paint()..color = _colorFromHex(actor.color);
    final outline = Paint()
      ..color = _stageBorderColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2;

    canvas.drawCircle(center, radius, fill);
    canvas.drawCircle(center, radius, outline);

    if (showFacingMark) {
      final direction = actorFacingVector(actor.facingDeg);
      final end =
          center + direction * (radius + 0.45 * projection.pixelsPerMeter);
      final arrowPaint = Paint()
        ..color = _stageBorderColor
        ..strokeWidth = 1.5;
      canvas.drawLine(center, end, arrowPaint);

      final perpendicular = Offset(-direction.dy, direction.dx);
      final back = end - direction * 6;
      final arrow = Path()
        ..moveTo(end.dx, end.dy)
        ..lineTo(
          back.dx + perpendicular.dx * 3,
          back.dy + perpendicular.dy * 3,
        )
        ..lineTo(
          back.dx - perpendicular.dx * 3,
          back.dy - perpendicular.dy * 3,
        )
        ..close();
      canvas.drawPath(arrow, fill);
    }
  }

  void _paintCamera(Canvas canvas, Size size) {
    final position = projection.project(camera.position);
    final lookAt = projection.project(camera.lookAt);
    final direction = lookAt - position;
    if (direction.distance == 0) {
      return;
    }

    final angle = math.atan2(direction.dy, direction.dx);
    final rayLength = math.max(size.width, size.height) * 1.5;
    final frustumPaint = Paint()
      ..color = _frustumColor
      ..strokeWidth = 1.2;
    for (final sign in const [-1.0, 1.0]) {
      final rayAngle = angle + sign * camera.horizontalFovRad / 2;
      final end =
          position + Offset(math.cos(rayAngle), math.sin(rayAngle)) * rayLength;
      canvas.drawLine(position, end, frustumPaint);
    }

    final unit = direction / direction.distance;
    final perpendicular = Offset(-unit.dy, unit.dx);
    final tip = position + unit * 10;
    final cameraPath = Path()
      ..moveTo(tip.dx, tip.dy)
      ..lineTo(
        position.dx + perpendicular.dx * 6 - unit.dx * 4,
        position.dy + perpendicular.dy * 6 - unit.dy * 4,
      )
      ..lineTo(
        position.dx - perpendicular.dx * 6 - unit.dx * 4,
        position.dy - perpendicular.dy * 6 - unit.dy * 4,
      )
      ..close();
    canvas.drawPath(cameraPath, Paint()..color = _cameraColor);
  }

  Color _colorFromHex(String hex) {
    return Color(0xFF000000 | int.parse(hex.substring(1), radix: 16));
  }

  @override
  bool shouldRepaint(covariant TopViewPainter oldDelegate) {
    return oldDelegate.state != state ||
        oldDelegate.showGrid != showGrid ||
        oldDelegate.showCellLabels != showCellLabels ||
        oldDelegate.lengthCells != lengthCells ||
        oldDelegate.widthCells != widthCells ||
        oldDelegate.projection.stageRect != projection.stageRect ||
        oldDelegate.projection.size != projection.size ||
        oldDelegate.camera.position.x != camera.position.x ||
        oldDelegate.camera.position.z != camera.position.z;
  }
}
