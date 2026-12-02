import 'character_profile.dart';
import 'json_contract.dart';
import 'preview_aspect.dart';
import 'stage_geometry.dart';

/// 项目索引中的一条摘要。
class ProjectSummary {
  const ProjectSummary({
    required this.id,
    required this.name,
    required this.updatedAt,
  });

  final String id;
  final String name;
  final DateTime updatedAt;

  factory ProjectSummary.fromJson(Map<String, dynamic> json) {
    return ProjectSummary(
      id: readString(json, 'id'),
      name: readString(json, 'name'),
      updatedAt: readDateTime(json, 'updatedAt'),
    );
  }

  Map<String, dynamic> toJson() {
    return {'id': id, 'name': name, 'updatedAt': updatedAt.toIso8601String()};
  }
}

/// projects.json 的顶层结构。
class ProjectsIndex {
  const ProjectsIndex({required this.projects});

  final List<ProjectSummary> projects;

  factory ProjectsIndex.fromJson(Map<String, dynamic> json) {
    verifySchemaVersion(json);
    final projects = readArray(json, 'projects')
        .map((value) {
          if (value is Map) {
            return ProjectSummary.fromJson(Map<String, dynamic>.from(value));
          }
          throw const FormatException('字段 projects 的元素应为对象');
        })
        .toList(growable: false);
    return ProjectsIndex(projects: projects);
  }

  Map<String, dynamic> toJson() {
    return {
      'schemaVersion': jsonSchemaVersion,
      'projects': projects.map((project) => project.toJson()).toList(),
    };
  }
}

/// 背景图适配方式。
enum BackgroundFit {
  stretch('STRETCH'),
  keepRatio('KEEP_RATIO');

  const BackgroundFit(this.wireValue);

  final String wireValue;

  static BackgroundFit fromWire(String? value) {
    for (final fit in values) {
      if (fit.wireValue == value) {
        return fit;
      }
    }
    return BackgroundFit.keepRatio;
  }
}

/// 单个项目的详情，保存舞台格数、预览画幅、背景图与会话索引。
class Project {
  const Project({
    required this.id,
    required this.name,
    required this.stageLengthCells,
    required this.stageWidthCells,
    required this.previewAspect,
    required this.sessionIds,
    required this.activeSessionId,
    this.backgroundPath,
    this.backgroundFit = BackgroundFit.keepRatio,
    this.characters = const [],
  });

  final String id;
  final String name;

  /// 舞台长（左右方向）的格数，换算为舞台宽度。
  final int stageLengthCells;

  /// 舞台宽（前后方向）的格数，换算为舞台深度。
  final int stageWidthCells;

  /// 预览画幅，决定预览、缩略图与导出的比例。
  final PreviewAspect previewAspect;

  final List<String> sessionIds;
  final String activeSessionId;

  /// 背景图相对数据目录的路径；为空表示无背景。
  final String? backgroundPath;

  /// 背景图适配方式。
  final BackgroundFit backgroundFit;

  /// 项目级角色档案；所有分镜/会话共享颜色与身高档位。
  final List<CharacterProfile> characters;

  /// 舞台宽度（米），由长格数换算。
  double get stageWidthM => stageLengthCells * stageCellWidthM;

  /// 舞台深度（米），由宽格数换算。
  double get stageDepthM => stageWidthCells * stageCellDepthM;

  factory Project.fromJson(Map<String, dynamic> json) {
    verifySchemaVersion(json);
    final project = Project(
      id: readString(json, 'id'),
      name: readString(json, 'name'),
      stageLengthCells: readInt(json, 'stageLengthCells'),
      stageWidthCells: readInt(json, 'stageWidthCells'),
      previewAspect: PreviewAspect.fromWire(readString(json, 'previewAspect')),
      sessionIds: readStringList(json, 'sessionIds'),
      activeSessionId: readString(json, 'activeSessionId'),
      backgroundPath: readOptionalString(json, 'backgroundPath'),
      backgroundFit: BackgroundFit.fromWire(
        readOptionalString(json, 'backgroundFit'),
      ),
      characters: json['characters'] is List
          ? [
              for (final value in json['characters'] as List)
                if (value is Map)
                  CharacterProfile.fromJson(Map<String, dynamic>.from(value)),
            ]
          : const [],
    );
    project._verifyInvariants();
    return project;
  }

  Map<String, dynamic> toJson() {
    return {
      'schemaVersion': jsonSchemaVersion,
      'id': id,
      'name': name,
      'stageLengthCells': stageLengthCells,
      'stageWidthCells': stageWidthCells,
      'previewAspect': previewAspect.wireValue,
      'sessionIds': sessionIds,
      'activeSessionId': activeSessionId,
      'backgroundPath': backgroundPath,
      'backgroundFit': backgroundFit.wireValue,
      'characters': characters.map((profile) => profile.toJson()).toList(),
    };
  }

  /// 只替换背景配置，其余字段保持原值。
  Project withBackground({
    required String? backgroundPath,
    required BackgroundFit backgroundFit,
  }) {
    return Project(
      id: id,
      name: name,
      stageLengthCells: stageLengthCells,
      stageWidthCells: stageWidthCells,
      previewAspect: previewAspect,
      sessionIds: sessionIds,
      activeSessionId: activeSessionId,
      backgroundPath: backgroundPath,
      backgroundFit: backgroundFit,
      characters: characters,
    );
  }

  Project withCharacters(List<CharacterProfile> characters) {
    return Project(
      id: id,
      name: name,
      stageLengthCells: stageLengthCells,
      stageWidthCells: stageWidthCells,
      previewAspect: previewAspect,
      sessionIds: sessionIds,
      activeSessionId: activeSessionId,
      backgroundPath: backgroundPath,
      backgroundFit: backgroundFit,
      characters: characters,
    );
  }

  void _verifyInvariants() {
    _verifyCells(stageLengthCells, 'stageLengthCells');
    _verifyCells(stageWidthCells, 'stageWidthCells');
    if (sessionIds.isEmpty) {
      throw const FormatException('项目至少应包含一个会话');
    }
    if (!sessionIds.contains(activeSessionId)) {
      throw FormatException('activeSessionId 不在会话列表中：$activeSessionId');
    }
  }

  static void _verifyCells(int cells, String field) {
    if (cells < minStageCells || cells > maxStageCells) {
      throw FormatException(
        '$field 应在 $minStageCells–$maxStageCells 之间：$cells',
      );
    }
  }
}
