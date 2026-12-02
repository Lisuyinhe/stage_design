import 'dart:convert';

import '../domain/camera_state.dart';
import '../domain/actor_pose.dart';
import '../domain/character_profile.dart';
import '../domain/chat_message.dart';
import '../domain/height_tier.dart';
import '../domain/id_generator.dart';
import '../domain/preview_aspect.dart';
import '../domain/project.dart';
import '../domain/shot.dart';
import '../domain/stage_geometry.dart';
import '../domain/stage_state.dart';

/// 一个文件的修复摘要。
class FileRepairReport {
  FileRepairReport(this.fileName);

  final String fileName;
  final List<String> fields = [];
  int dropped = 0;
  bool rebuilt = false;
  bool changed = false;

  void field(String description) {
    changed = true;
    if (!fields.contains(description)) {
      fields.add(description);
    }
  }

  void drop(int count) {
    if (count <= 0) {
      return;
    }
    changed = true;
    dropped += count;
  }

  void markRebuilt() {
    changed = true;
    rebuilt = true;
  }
}

/// 一次进入操作收集到的修复摘要。
class RepairReport {
  final List<FileRepairReport> files = [];

  bool get isEmpty => files.every((file) => !file.changed);
  bool get isNotEmpty => !isEmpty;
  List<FileRepairReport> get changedFiles =>
      files.where((file) => file.changed).toList(growable: false);

  FileRepairReport file(String fileName) {
    for (final file in files) {
      if (file.fileName == fileName) {
        return file;
      }
    }
    final report = FileRepairReport(fileName);
    files.add(report);
    return report;
  }
}

/// 容错解析 JSON 文本；无法构成对象时返回 null。
Map<String, dynamic>? parseJsonLenient(String raw) {
  var text = raw.replaceFirst('\uFEFF', '').trim();
  if (text.isEmpty) {
    return null;
  }
  final direct = _decodeObject(text);
  if (direct != null) {
    return direct;
  }
  text = _stripComments(text);
  text = _convertSingleQuotes(text);
  text = _quoteKeys(text);
  text = _removeTrailingCommas(text);
  text = _insertMissingCommas(text);
  text = _closeTruncated(text);
  final closed = _decodeObject(text);
  if (closed != null) {
    return closed;
  }
  text = _closeTruncated(_dropIncompleteTail(text));
  return _decodeObject(text) ??
      _decodeObject(_insertMissingCommas(text)) ??
      _decodeObject(_removeTrailingCommas(text));
}

String _dropIncompleteTail(String text) {
  return text.replaceAllMapped(
    RegExp(r',\s*"[^"]*"\s*:\s*[^,}\]]*$'),
    (match) => '',
  );
}

String _closeTruncated(String text) {
  var result = text.trimRight();
  result = result.replaceAll(RegExp(r',\s*$'), '');
  final stack = <String>[];
  var inString = false;
  var escape = false;
  for (var index = 0; index < result.length; index++) {
    final char = result[index];
    if (inString) {
      if (escape) {
        escape = false;
      } else if (char == '\\') {
        escape = true;
      } else if (char == '"') {
        inString = false;
      }
      continue;
    }
    if (char == '"') {
      inString = true;
    } else if (char == '{') {
      stack.add('}');
    } else if (char == '[') {
      stack.add(']');
    } else if (char == '}' || char == ']') {
      if (stack.isNotEmpty) {
        stack.removeLast();
      }
    }
  }
  if (inString) {
    result = '$result"';
  }
  for (var index = stack.length - 1; index >= 0; index--) {
    result = '$result${stack[index]}';
  }
  return result;
}

Map<String, dynamic>? _decodeObject(String text) {
  try {
    final decoded = jsonDecode(text);
    if (decoded is Map<String, dynamic>) {
      return decoded;
    }
    if (decoded is Map) {
      return Map<String, dynamic>.from(decoded);
    }
  } on FormatException {
    return null;
  }
  return null;
}

String _stripComments(String text) {
  final buffer = StringBuffer();
  var inString = false;
  var escape = false;
  for (var index = 0; index < text.length; index++) {
    final char = text[index];
    if (inString) {
      buffer.write(char);
      if (escape) {
        escape = false;
      } else if (char == '\\') {
        escape = true;
      } else if (char == '"') {
        inString = false;
      }
      continue;
    }
    if (char == '"') {
      inString = true;
      buffer.write(char);
      continue;
    }
    if (char == '/' && index + 1 < text.length) {
      final next = text[index + 1];
      if (next == '/') {
        while (index < text.length && text[index] != '\n') {
          index++;
        }
        if (index < text.length) {
          buffer.write('\n');
        }
        continue;
      }
      if (next == '*') {
        index += 2;
        while (index + 1 < text.length &&
            !(text[index] == '*' && text[index + 1] == '/')) {
          index++;
        }
        index++;
        continue;
      }
    }
    buffer.write(char);
  }
  return buffer.toString();
}

String _convertSingleQuotes(String text) {
  final buffer = StringBuffer();
  var inDouble = false;
  var inSingle = false;
  var escape = false;
  for (var index = 0; index < text.length; index++) {
    final char = text[index];
    if (inDouble) {
      buffer.write(char);
      if (escape) {
        escape = false;
      } else if (char == '\\') {
        escape = true;
      } else if (char == '"') {
        inDouble = false;
      }
      continue;
    }
    if (inSingle) {
      if (escape) {
        buffer.write(char);
        escape = false;
      } else if (char == '\\') {
        buffer.write(char);
        escape = true;
      } else if (char == "'") {
        buffer.write('"');
        inSingle = false;
      } else if (char == '"') {
        buffer.write('\\"');
      } else {
        buffer.write(char);
      }
      continue;
    }
    if (char == '"') {
      inDouble = true;
      buffer.write(char);
    } else if (char == "'") {
      inSingle = true;
      buffer.write('"');
    } else {
      buffer.write(char);
    }
  }
  return buffer.toString();
}

String _quoteKeys(String text) {
  return text.replaceAllMapped(
    RegExp(r'([{,]\s*)([A-Za-z_][A-Za-z0-9_]*)(\s*:)'),
    (match) => '${match[1]}"${match[2]}"${match[3]}',
  );
}

String _removeTrailingCommas(String text) {
  return text.replaceAllMapped(
    RegExp(r',(\s*[}\]])'),
    (match) => match[1]!,
  );
}

String _insertMissingCommas(String text) {
  return text.replaceAllMapped(
    RegExp(r'(\}|\]|"|\d|true|false|null)(\s*)(?="|\{|\[)'),
    (match) => '${match[1]},${match[2]}',
  );
}

/// 规范化项目 JSON；sessionIds 与 activeSessionId 已由调用方解析。
Map<String, dynamic> normalizeProjectJson(
  Map<String, dynamic> raw, {
  required String fallbackId,
  required String fileName,
  required List<String> sessionIds,
  required String activeSessionId,
  required FileRepairReport report,
}) {
  final id = fallbackId;
  if (id != raw['id']) {
    report.field('id="$id"');
  }
  final name = _nonEmptyString(raw['name']) ?? '恢复的项目';
  if (name != raw['name']) {
    report.field('name="$name"');
  }
  final length = _validCells(raw['stageLengthCells']);
  if (length != raw['stageLengthCells']) {
    report.field('stageLengthCells=$length');
  }
  final width = _validCells(raw['stageWidthCells']);
  if (width != raw['stageWidthCells']) {
    report.field('stageWidthCells=$width');
  }
  final previewAspect = _previewAspect(raw['previewAspect']);
  if (previewAspect.wireValue != raw['previewAspect']) {
    report.field('previewAspect=${previewAspect.wireValue}');
  }
  final backgroundPath = raw['backgroundPath'] is String
      ? raw['backgroundPath'] as String
      : null;
  if (raw.containsKey('backgroundPath') &&
      raw['backgroundPath'] != null &&
      backgroundPath == null) {
    report.field('backgroundPath=null');
  }
  final fit = BackgroundFit.fromWire(raw['backgroundFit'] as String?);
  if (raw['backgroundFit'] != fit.wireValue) {
    report.field('backgroundFit=${fit.wireValue}');
  }
  if (raw['schemaVersion'] != 1) {
    report.field('schemaVersion=1');
  }
  final characters = <Map<String, dynamic>>[];
  final rawCharacters = raw['characters'];
  if (rawCharacters is List) {
    for (final value in rawCharacters) {
      if (value is! Map) {
        report.drop(1);
        continue;
      }
      try {
        characters.add(
          CharacterProfile.fromJson(Map<String, dynamic>.from(value)).toJson(),
        );
      } on FormatException {
        report.drop(1);
      }
    }
  } else if (rawCharacters != null) {
    report.field('characters=[]');
  }
  return {
    'schemaVersion': 1,
    'id': id,
    'name': name,
    'stageLengthCells': length,
    'stageWidthCells': width,
    'previewAspect': previewAspect.wireValue,
    'sessionIds': sessionIds,
    'activeSessionId': activeSessionId,
    'backgroundPath': backgroundPath,
    'backgroundFit': fit.wireValue,
    'characters': characters,
  };
}

/// 规范化会话 JSON。
Map<String, dynamic> normalizeSessionJson(
  Map<String, dynamic> raw, {
  required String fallbackId,
  required String projectId,
  required FileRepairReport report,
}) {
  final id = fallbackId;
  if (id != raw['id']) {
    report.field('id="$id"');
  }
  final normalizedProjectId = _nonEmptyString(raw['projectId']) ?? projectId;
  if (normalizedProjectId != raw['projectId']) {
    report.field('projectId="$normalizedProjectId"');
  }
  final title = _nonEmptyString(raw['title']) ?? '恢复的会话';
  if (title != raw['title']) {
    report.field('title="$title"');
  }

  final shots = <Map<String, dynamic>>[];
  final rawShots = raw['shots'];
  if (rawShots is List) {
    for (var index = 0; index < rawShots.length; index++) {
      final item = rawShots[index];
      if (item is! Map) {
        report.drop(1);
        continue;
      }
      shots.add(normalizeShotJson(
        Map<String, dynamic>.from(item),
        index: index,
        report: report,
      ));
    }
  } else if (rawShots != null) {
    report.drop(1);
  }
  if (shots.isEmpty) {
    shots.add(normalizeShotJson(const {}, index: 0, report: report));
    report.field('shots=新建空分镜');
  }

  final activeCandidate = raw['activeShotId'];
  final activeShotId = shots.any((shot) => shot['id'] == activeCandidate)
      ? activeCandidate as String
      : shots.first['id'] as String;
  if (activeShotId != activeCandidate) {
    report.field('activeShotId="$activeShotId"');
  }

  final messages = <Map<String, dynamic>>[];
  final rawMessages = raw['messages'];
  if (rawMessages is List) {
    for (final item in rawMessages) {
      if (item is! Map) {
        report.drop(1);
        continue;
      }
      messages.add(normalizeMessageJson(
        Map<String, dynamic>.from(item),
        report: report,
      ));
    }
  } else if (rawMessages != null) {
    report.drop(1);
  }
  if (raw['schemaVersion'] != 1) {
    report.field('schemaVersion=1');
  }

  return {
    'schemaVersion': 1,
    'id': id,
    'projectId': normalizedProjectId,
    'title': title,
    'activeShotId': activeShotId,
    'shots': shots,
    'messages': messages,
  };
}

Map<String, dynamic> normalizeShotJson(
  Map<String, dynamic> raw, {
  required int index,
  required FileRepairReport report,
}) {
  final id = _nonEmptyString(raw['id']) ?? newId('shot');
  if (id != raw['id']) {
    report.field('shots[$index].id 重新生成');
  }
  final title = _nonEmptyString(raw['title']) ?? '分镜 ${index + 1}';
  if (title != raw['title']) {
    report.field('shots[$index].title="$title"');
  }
  final note = raw['note'] is String ? raw['note'] as String : '';
  if (note != raw['note']) {
    report.field('shots[$index].note=""');
  }
  final top = raw['topThumbnailPath'] is String
      ? raw['topThumbnailPath'] as String
      : null;
  final camera = raw['cameraThumbnailPath'] is String
      ? raw['cameraThumbnailPath'] as String
      : null;
  final view = ThumbnailView.fromJson(raw['thumbnailView'] as String?);
  if (view.jsonValue != raw['thumbnailView']) {
    report.field('shots[$index].thumbnailView=${view.jsonValue}');
  }
  if (raw['orderIndex'] != index + 1) {
    report.field('shots[$index].orderIndex=${index + 1}');
  }
  final stageRaw = raw['stageState'];
  final stage = stageRaw is Map
      ? normalizeStageJson(Map<String, dynamic>.from(stageRaw), report: report)
      : StageState.empty.toJson();
  if (stageRaw is! Map && stageRaw != null) {
    report.field('shots[$index].stageState=空舞台');
  }
  final thumbnailVersion = raw['thumbnailVersion'] is num
      ? (raw['thumbnailVersion'] as num).toInt()
      : 1;
  return {
    'id': id,
    'orderIndex': index + 1,
    'title': title,
    'note': note,
    'topThumbnailPath': top,
    'cameraThumbnailPath': camera,
    'thumbnailView': view.jsonValue,
    'stageState': stage,
    'thumbnailVersion': thumbnailVersion,
  };
}

Map<String, dynamic> normalizeStageJson(
  Map<String, dynamic> raw, {
  required FileRepairReport report,
}) {
  final actorIds = <String, String>{};
  final actors = <Map<String, dynamic>>[];
  final rawActors = raw['actors'];
  if (rawActors is List) {
    for (var index = 0; index < rawActors.length; index++) {
      final item = rawActors[index];
      if (item is! Map) {
        report.drop(1);
        continue;
      }
      final oldId = _nonEmptyString(item['id']);
      final actor = normalizeActorJson(
        Map<String, dynamic>.from(item),
        index: index,
        report: report,
      );
      if (oldId != null && oldId != actor['id']) {
        actorIds[oldId] = actor['id'] as String;
      }
      actors.add(actor);
    }
  } else if (rawActors != null) {
    report.drop(1);
  }
  final view = raw['viewMode'] == ViewMode.top.wireValue
      ? ViewMode.top
      : ViewMode.camera;
  if (view.wireValue != raw['viewMode']) {
    report.field('viewMode=${view.wireValue}');
  }
  final cameraRaw = raw['camera'];
  final camera = cameraRaw is Map
      ? normalizeCameraJson(
          Map<String, dynamic>.from(cameraRaw),
          actorIds: actorIds,
          existingActorIds: {
            for (final actor in actors) actor['id'] as String,
          },
          report: report,
        )
      : StageState.empty.camera.toJson();
  if (cameraRaw is! Map && cameraRaw != null) {
    report.field('camera=默认机位');
  }
  return {
    'viewMode': view.wireValue,
    'actors': actors,
    'camera': camera,
  };
}

Map<String, dynamic> normalizeActorJson(
  Map<String, dynamic> raw, {
  required int index,
  required FileRepairReport report,
}) {
  final id = _nonEmptyString(raw['id']) ?? newId('actor');
  if (id != raw['id']) {
    report.field('actors[$index].id 重新生成');
  }
  final label = _nonEmptyString(raw['label']) ?? '角色 ${index + 1}';
  if (label != raw['label']) {
    report.field('actors[$index].label="$label"');
  }
  final color = raw['color'] is String &&
          RegExp(r'^#[0-9A-Fa-f]{6}$').hasMatch(raw['color'] as String)
      ? raw['color'] as String
      : actorColorPalette[index % actorColorPalette.length];
  if (color != raw['color']) {
    report.field('actors[$index].color="$color"');
  }
  final positionRaw = raw['position'];
  final position = positionRaw is Map &&
          positionRaw['x'] is num &&
          positionRaw['z'] is num
      ? {
          'x': (positionRaw['x'] as num).toDouble(),
          'z': (positionRaw['z'] as num).toDouble(),
        }
      : {'x': 0.0, 'z': 0.0};
  if (positionRaw is! Map) {
    report.field('actors[$index].position=0');
  }
  final facing = raw['facingDeg'] is num
      ? (raw['facingDeg'] as num).toDouble()
      : 0.0;
  if (facing != raw['facingDeg']) {
    report.field('actors[$index].facingDeg=0');
  }
  final heightTier = HeightTier.fromWire(raw['heightTier']);
  if (heightTier.wireValue != raw['heightTier']) {
    report.field('actors[$index].heightTier=${heightTier.wireValue}');
  }
  final pose = ActorPose.fromWire(raw['pose']);
  if (pose.wireValue != raw['pose']) {
    report.field('actors[$index].pose=${pose.wireValue}');
  }
  final platformHeight = _clampPlatformHeight(raw['platformHeightM']);
  if (platformHeight != raw['platformHeightM']) {
    report.field('actors[$index].platformHeightM=$platformHeight');
  }
  final platformSmooth = raw['platformSmooth'] is bool
      ? raw['platformSmooth'] as bool
      : false;
  final platformConnected = raw['platformConnected'] is bool
      ? raw['platformConnected'] as bool
      : false;
  final platformGroupId = _nonEmptyString(raw['platformGroupId']);
  return {
    'id': id,
    'label': label,
    'color': color,
    'position': position,
    'facingDeg': facing,
    'heightTier': heightTier.wireValue,
    'pose': pose.wireValue,
    'platformHeightM': platformHeight,
    'platformSmooth': platformSmooth,
    'platformConnected': platformConnected,
    'platformGroupId': platformGroupId,
  };
}

double _clampPlatformHeight(Object? value) {
  if (value is! num || !value.isFinite) {
    return 0;
  }
  final clamped = value.toDouble().clamp(0.0, 3.0);
  return (clamped * 10).round() / 10;
}

Map<String, dynamic> normalizeCameraJson(
  Map<String, dynamic> raw, {
  required Map<String, String> actorIds,
  required Set<String> existingActorIds,
  required FileRepairReport report,
}) {
  final targetRaw = raw['target'];
  var targetType = CameraTargetType.stage;
  var targetIds = <String>[];
  if (targetRaw is Map) {
    final type = targetRaw['type'];
    if (type == CameraTargetType.actor.wireValue) {
      targetType = CameraTargetType.actor;
      final ids = targetRaw['actorIds'];
      if (ids is List) {
        targetIds = [
          for (final value in ids)
            if (value is String)
              actorIds[value] ?? value,
        ].where(existingActorIds.contains).toList(growable: false);
      }
    }
  }
  if (targetType == CameraTargetType.actor && targetIds.isEmpty) {
    targetType = CameraTargetType.stage;
    targetIds = const [];
  }
  final framing = _cameraFraming(raw['framing']);
  final angle = _cameraAngle(raw['angle']);
  if (framing.wireValue != raw['framing']) {
    report.field('camera.framing=${framing.wireValue}');
  }
  if (angle.wireValue != raw['angle']) {
    report.field('camera.angle=${angle.wireValue}');
  }
  final empty = StageState.empty.camera;
  double numberField(String key, double fallback) {
    final value = _number(raw[key], fallback);
    if (value != raw[key]) {
      report.field('camera.$key=$value');
    }
    return value;
  }

  return {
    'target': {
      'type': targetType.wireValue,
      'actorIds': targetIds,
    },
    'framing': framing.wireValue,
    'angle': angle.wireValue,
    'pitchDeg': numberField('pitchDeg', empty.pitchDeg),
    'yawDeg': numberField('yawDeg', empty.yawDeg),
    'distanceM': numberField('distanceM', empty.distanceM),
    'fovDeg': numberField('fovDeg', empty.fovDeg),
    'heightM': numberField('heightM', empty.heightM),
    'follow': raw['follow'] is bool ? raw['follow'] as bool : false,
    'panRightM': numberField('panRightM', empty.panRightM),
    'panUpM': numberField('panUpM', empty.panUpM),
  };
}

Map<String, dynamic> normalizeMessageJson(
  Map<String, dynamic> raw, {
  required FileRepairReport report,
}) {
  final role = _chatRole(raw['role']);
  if (role.wireValue != raw['role']) {
    report.field('messages.role=${role.wireValue}');
  }
  return {
    'id': _nonEmptyString(raw['id']) ?? newId('msg'),
    'role': role.wireValue,
    'type': _nonEmptyString(raw['type']) ?? 'text',
    'content': raw['content'] is String ? raw['content'] as String : '',
    'createdAt': _dateTime(raw['createdAt']).toIso8601String(),
  };
}

ChatRole _chatRole(Object? value) {
  if (value is String) {
    for (final role in ChatRole.values) {
      if (role.wireValue == value) {
        return role;
      }
    }
  }
  return ChatRole.user;
}

String? _nonEmptyString(Object? value) {
  if (value is String && value.trim().isNotEmpty) {
    return value;
  }
  return null;
}

int _validCells(Object? value) {
  if (value is int && value >= minStageCells && value <= maxStageCells) {
    return value;
  }
  return minStageCells;
}

PreviewAspect _previewAspect(Object? value) {
  if (value is String) {
    for (final aspect in PreviewAspect.values) {
      if (aspect.wireValue == value) {
        return aspect;
      }
    }
  }
  return PreviewAspect.free;
}

CameraFraming _cameraFraming(Object? value) {
  if (value is String) {
    for (final framing in CameraFraming.values) {
      if (framing.wireValue == value) {
        return framing;
      }
    }
  }
  return CameraFraming.wide;
}

CameraAngle _cameraAngle(Object? value) {
  if (value is String) {
    for (final angle in CameraAngle.values) {
      if (angle.wireValue == value) {
        return angle;
      }
    }
  }
  return CameraAngle.eyeLevel;
}

double _number(Object? value, double fallback) {
  return value is num && value.isFinite ? value.toDouble() : fallback;
}

DateTime _dateTime(Object? value) {
  if (value is String) {
    final parsed = DateTime.tryParse(value);
    if (parsed != null) {
      return parsed;
    }
  }
  return DateTime.now();
}
