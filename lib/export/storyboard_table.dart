import 'package:path/path.dart' as p;

import '../domain/actor.dart';
import '../domain/camera_state.dart';
import '../domain/session.dart';
import '../domain/shot.dart';
import '../domain/stage_state.dart';

/// 导出范围：全部分镜或仅激活分镜。
enum StoryboardExportRange {
  all('ALL'),
  active('ACTIVE');

  const StoryboardExportRange(this.wireValue);

  final String wireValue;

  static StoryboardExportRange fromWire(String value) {
    for (final range in values) {
      if (range.wireValue == value.toUpperCase()) {
        return range;
      }
    }
    throw FormatException('未知的导出范围：$value');
  }
}

const List<String> _baseHeaders = [
  '序号',
  '标题',
  '视图模式',
  '机位目标',
  '取景',
  '机位角度',
  '演员站位',
];

/// 分镜表内容：表头与逐行列值，XLSX 与 ZIP 共用同一份取值逻辑。
class StoryboardTable {
  const StoryboardTable({
    required this.headers,
    required this.rows,
    required this.shots,
  });

  final List<String> headers;
  final List<List<String>> rows;

  /// 与 [rows] 一一对应的分镜，供 XLSX 内嵌缩略图使用。
  final List<Shot> shots;
}

/// 生成分镜表内容（不含编码）。
StoryboardTable buildStoryboardTable(
  Session session, {
  required bool Function(String thumbnailPath) thumbnailExists,
  StoryboardExportRange range = StoryboardExportRange.all,
  bool includeThumbnail = true,
  bool includeNote = true,
}) {
  final headers = [
    ..._baseHeaders,
    if (includeNote) '备注',
    if (includeThumbnail) ...[
      '顶视图缩略图',
      '机位视图缩略图',
    ],
  ];
  final shots =
      (range == StoryboardExportRange.active
              ? session.shots.where((shot) => shot.id == session.activeShotId)
              : session.shots)
          .toList(growable: false);
  final rows = <List<String>>[];
  for (final shot in shots) {
    final state = shot.stageState;
    rows.add([
      '${shot.orderIndex}',
      shot.title,
      state.viewMode.wireValue,
      _cameraTargetLabel(state),
      state.camera.framing.wireValue,
      state.camera.angle.wireValue,
      _actorPositions(state.actors),
      if (includeNote) shot.note,
      if (includeThumbnail) ...[
        _thumbnailLabel(shot, ThumbnailView.top, thumbnailExists: thumbnailExists),
        _thumbnailLabel(
          shot,
          ThumbnailView.camera,
          thumbnailExists: thumbnailExists,
        ),
      ],
    ]);
  }
  return StoryboardTable(headers: headers, rows: rows, shots: shots);
}

String _cameraTargetLabel(StageState state) {
  final target = state.camera.target;
  if (target.type == CameraTargetType.stage) {
    return 'STAGE';
  }
  final labels = <String>[];
  for (final id in target.actorIds) {
    String? label;
    for (final actor in state.actors) {
      if (actor.id == id) {
        label = actor.label;
        break;
      }
    }
    labels.add(label ?? id);
  }
  return labels.join('、');
}

String _actorPositions(List<Actor> actors) {
  return actors
      .map(
        (actor) =>
            '${actor.label}(${actor.position.x.toStringAsFixed(2)}, '
            '${actor.position.z.toStringAsFixed(2)}, '
            '朝向${actor.facingDeg.toStringAsFixed(1)}°)',
      )
      .join('; ');
}

String _thumbnailLabel(
  Shot shot,
  ThumbnailView view, {
  required bool Function(String thumbnailPath) thumbnailExists,
}) {
  final path = shot.thumbnailPathFor(view);
  if (path == null || !thumbnailExists(path)) {
    return '缺失';
  }
  return p.basename(path);
}
