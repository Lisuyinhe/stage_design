import 'dart:math' as math;

import 'position2d.dart';

const double defaultStageWidthM = 12;
const double defaultStageDepthM = 9;
const double actorTotalHeightM = 1.75;
const double actorHeadHeightM = 0.35;
const double actorShoulderRadiusM = 0.30;
const double defaultSpacingM = 1.2;

/// 单格物理尺寸：沿用 P0 默认舞台 12m×9m 的三等分，3×3 时与默认尺寸一致。
const double stageCellWidthM = 4;
const double stageCellDepthM = 3;

/// 角色颜色色板，按顺序循环使用；修复数据时也用它补齐颜色。
const List<String> actorColorPalette = [
  '#E4572E',
  '#17BEBB',
  '#2E86AB',
  '#F4A259',
  '#8F3985',
  '#6B8F71',
];

/// 舞台格数允许范围与默认值。长对应左右方向，宽对应前后方向。
const int minStageCells = 3;
const int maxStageCells = 12;
const int defaultStageLengthCells = 3;
const int defaultStageWidthCells = 3;

/// 预计舞台人数的默认值与允许范围。上限由长格数上限推出：长 = ⌈人数 / 2⌉。
const int defaultExpectedPeople = 6;
const int minExpectedPeople = 1;
const int maxExpectedPeople = maxStageCells * 2;

/// 按预计舞台人数推算舞台格数。
///
/// 长（左右方向）取 ⌈人数 / 2⌉，宽（前后方向）取 ⌈√人数⌉，均不小于 3 格。
({int length, int width}) stageCellsForPeople(int people) {
  if (people < minExpectedPeople || people > maxExpectedPeople) {
    throw ArgumentError.value(
      people,
      'people',
      '预计舞台人数应在 $minExpectedPeople–$maxExpectedPeople 之间',
    );
  }
  final length = math.max(minStageCells, (people / 2).ceil());
  final width = math.max(minStageCells, math.sqrt(people).ceil());
  return (length: length, width: width);
}

/// 九宫格区域。列以演员面向观众时的左右为准，X 向右；行为后、中、前。
enum StageArea {
  upstageLeft('USL', 0, 0),
  upstageCenter('USC', 1, 0),
  upstageRight('USR', 2, 0),
  centerLeft('CSL', 0, 1),
  center('CS', 1, 1),
  centerRight('CSR', 2, 1),
  downstageLeft('DSL', 0, 2),
  downstageCenter('DSC', 1, 2),
  downstageRight('DSR', 2, 2);

  const StageArea(this.wireValue, this.column, this.row);

  final String wireValue;
  final int column;
  final int row;

  static StageArea fromWire(String value) {
    for (final area in values) {
      if (area.wireValue == value) {
        return area;
      }
    }
    throw FormatException('未知的九宫格区域：$value');
  }
}

/// P0 支持的队形。
enum Formation {
  horizontalLine('LINE_HORIZONTAL'),
  verticalLine('LINE_VERTICAL'),
  diagonalLine('DIAGONAL');

  const Formation(this.wireValue);

  final String wireValue;

  static Formation fromWire(String value) {
    for (final formation in values) {
      if (formation.wireValue == value) {
        return formation;
      }
    }
    throw FormatException('未知的队形：$value');
  }
}

enum StageGeometryError {
  invalidCount,
  invalidSpacing,
  formationOutsideArea,
  positionOutsideStage,
}

class StageGeometryException implements Exception {
  StageGeometryException(this.code, this.message);

  final StageGeometryError code;
  final String message;

  @override
  String toString() => message;
}

/// 舞台平面上的矩形区域。
class StageRect {
  const StageRect({
    required this.minX,
    required this.maxX,
    required this.minZ,
    required this.maxZ,
  });

  final double minX;
  final double maxX;
  final double minZ;
  final double maxZ;

  double get widthM => maxX - minX;
  double get depthM => maxZ - minZ;

  Position2D get center =>
      Position2D(x: (minX + maxX) / 2, z: (minZ + maxZ) / 2);

  bool contains(Position2D position, {double margin = 0}) {
    return position.x >= minX + margin &&
        position.x <= maxX - margin &&
        position.z >= minZ + margin &&
        position.z <= maxZ - margin;
  }
}

/// 舞台参考线位置：按格数等分，返回 0–1 之间的内部分隔比例，不含边界。
List<double> stageGridFractions(int cells) {
  if (cells < 2) {
    return const [];
  }
  return List<double>.generate(cells - 1, (index) => (index + 1) / cells);
}

/// 舞台几何与队形求解，所有坐标单位为米。
class StageGeometry {
  const StageGeometry({
    this.widthM = defaultStageWidthM,
    this.depthM = defaultStageDepthM,
    this.lengthCells = defaultStageLengthCells,
    this.widthCells = defaultStageWidthCells,
  }) : assert(widthM > 0),
       assert(depthM > 0),
       assert(lengthCells >= minStageCells && lengthCells <= maxStageCells),
       assert(widthCells >= minStageCells && widthCells <= maxStageCells);

  /// 按格数构造舞台，米制尺寸由单格尺寸换算。
  factory StageGeometry.fromCells({
    required int lengthCells,
    required int widthCells,
  }) {
    _verifyCells(lengthCells, 'lengthCells');
    _verifyCells(widthCells, 'widthCells');
    return StageGeometry(
      widthM: lengthCells * stageCellWidthM,
      depthM: widthCells * stageCellDepthM,
      lengthCells: lengthCells,
      widthCells: widthCells,
    );
  }

  final double widthM;
  final double depthM;

  /// 长（左右方向）的格数，决定参考线的纵向分隔。
  final int lengthCells;

  /// 宽（前后方向）的格数，决定参考线的横向分隔。
  final int widthCells;

  static void _verifyCells(int cells, String field) {
    if (cells < minStageCells || cells > maxStageCells) {
      throw ArgumentError.value(
        cells,
        field,
        '舞台格数应在 $minStageCells–$maxStageCells 之间',
      );
    }
  }

  StageRect get stageRect => StageRect(
    minX: -widthM / 2,
    maxX: widthM / 2,
    minZ: -depthM / 2,
    maxZ: depthM / 2,
  );

  StageRect rectFor(StageArea area) {
    final columnWidth = widthM / 3;
    final rowDepth = depthM / 3;
    final minX = -widthM / 2 + area.column * columnWidth;
    final minZ = -depthM / 2 + area.row * rowDepth;
    return StageRect(
      minX: minX,
      maxX: minX + columnWidth,
      minZ: minZ,
      maxZ: minZ + rowDepth,
    );
  }

  /// 演员脚底中心连同肩宽都必须落在舞台内。
  bool isInsideStage(
    Position2D position, {
    double margin = actorShoulderRadiusM,
  }) {
    return stageRect.contains(position, margin: margin);
  }

  List<Position2D> formationPositions({
    required Formation formation,
    required int count,
    required StageArea anchor,
    double spacingM = defaultSpacingM,
  }) {
    if (count < 1) {
      throw StageGeometryException(
        StageGeometryError.invalidCount,
        '演员数量必须大于 0',
      );
    }
    if (!spacingM.isFinite || spacingM <= 0) {
      throw StageGeometryException(
        StageGeometryError.invalidSpacing,
        '间距必须大于 0',
      );
    }

    final area = rectFor(anchor);
    final center = area.center;
    final middle = (count - 1) / 2;
    final positions = List<Position2D>.generate(count, (index) {
      final offset = (index - middle) * spacingM;
      switch (formation) {
        case Formation.horizontalLine:
          return Position2D(x: center.x + offset, z: center.z);
        case Formation.verticalLine:
          return Position2D(x: center.x, z: center.z + offset);
        case Formation.diagonalLine:
          final step = offset / math.sqrt2;
          return Position2D(x: center.x + step, z: center.z + step);
      }
    });

    for (final position in positions) {
      if (!area.contains(position)) {
        throw StageGeometryException(
          StageGeometryError.formationOutsideArea,
          '$count 人${formation.wireValue}队形超出 ${anchor.wireValue} 区域，无法保持 ${spacingM}m 间距',
        );
      }
      if (!isInsideStage(position, margin: actorShoulderRadiusM)) {
        throw StageGeometryException(
          StageGeometryError.positionOutsideStage,
          '队形超出舞台边界',
        );
      }
    }
    return positions;
  }
}
