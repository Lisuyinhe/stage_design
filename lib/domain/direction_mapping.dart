import 'app_settings.dart';
import 'stage_geometry.dart';

/// 九宫格用户方位词（从用户视角）。
const List<String> userAreaWords = [
  '左前',
  '右前',
  '左后',
  '右后',
  '左中',
  '右中',
  '中前',
  '中后',
  '中心',
];

/// 用户方位词对应的物理九宫格区域。
StageArea? resolveUserArea(String word, DirectionPreference direction) {
  String? columnWord;
  String? rowWord;
  if (word == '中心' || word == '中央' || word == '中间' || word == '正中') {
    return StageArea.center;
  }
  for (final candidate in userAreaWords) {
    if (candidate == word) {
      if (candidate == '中心') {
        return StageArea.center;
      }
      columnWord = candidate.substring(0, 1);
      rowWord = candidate.substring(1);
      break;
    }
  }
  if (columnWord == null || rowWord == null) {
    return null;
  }
  final userColumn = const ['左', '中', '右'].indexOf(columnWord);
  final userRow = const ['后', '中', '前'].indexOf(rowWord);
  if (userColumn < 0 || userRow < 0) {
    return null;
  }
  final physicalColumn = direction.leftRightReversed
      ? 2 - userColumn
      : userColumn;
  final physicalRow = direction.frontBackReversed ? 2 - userRow : userRow;
  for (final area in StageArea.values) {
    if (area.column == physicalColumn && area.row == physicalRow) {
      return area;
    }
  }
  return null;
}

/// 物理区域对应用户视角的方位词，用于角色面板显示。
String userAreaWord(StageArea area, DirectionPreference direction) {
  final userColumn = direction.leftRightReversed
      ? 2 - area.column
      : area.column;
  final userRow = direction.frontBackReversed ? 2 - area.row : area.row;
  if (userColumn == 1 && userRow == 1) {
    return '中心';
  }
  return '${const ['左', '中', '右'][userColumn]}${const ['后', '中', '前'][userRow]}';
}

/// 生成系统提示里的方位映射表行，供规则兜底与模型共用同一张表。
List<String> directionMappingLines(DirectionPreference direction) {
  return [
    for (final word in userAreaWords)
      '$word→${resolveUserArea(word, direction)?.wireValue ?? 'CS'}',
  ];
}
