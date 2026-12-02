import 'data/json_storage.dart';
import 'domain/actor.dart';
import 'domain/character_profile.dart';
import 'domain/height_tier.dart';
import 'domain/id_generator.dart';
import 'domain/position2d.dart';
import 'domain/preview_aspect.dart';
import 'domain/project.dart';
import 'domain/session.dart';
import 'domain/shot.dart';
import 'domain/stage_geometry.dart';
import 'domain/stage_state.dart';

/// 项目管理用例，协调领域对象与 JSON 存储。
class ProjectManager {
  ProjectManager(this.storage);

  final JsonStorage storage;

  Future<Project> createProject(
    String name, {
    int expectedPeople = defaultExpectedPeople,
  }) async {
    final projectName = _validName(name);
    final cells = stageCellsForPeople(expectedPeople);
    final index = await storage.loadIndex();
    final now = DateTime.now();
    final projectId = newId('project');
    final sessionId = newId('session');
    final shotId = newId('shot');
    final project = Project(
      id: projectId,
      name: projectName,
      stageLengthCells: cells.length,
      stageWidthCells: cells.width,
      previewAspect: PreviewAspect.free,
      sessionIds: [sessionId],
      activeSessionId: sessionId,
    );
    final session = Session(
      id: sessionId,
      projectId: projectId,
      title: projectName,
      activeShotId: shotId,
      shots: [
        Shot(
          id: shotId,
          orderIndex: 1,
          title: '分镜 1',
          note: '',
          topThumbnailPath: null,
          cameraThumbnailPath: null,
          thumbnailView: ThumbnailView.camera,
          stageState: StageState.empty,
        ),
      ],
      messages: const [],
    );

    await storage.saveProject(project);
    await storage.saveSession(session);
    await storage.saveIndex(
      ProjectsIndex(
        projects: [
          ProjectSummary(id: projectId, name: projectName, updatedAt: now),
          ...index.projects,
        ],
      ),
    );
    return project;
  }

  /// 另存为新项目（T51）：新 projectId + 复制 Project 元数据 + 复制 Session（聊天清空）+
  /// 全部分镜的双视角缩略图文件按新 shotId 重新命名；已保存背景按新项目前缀复制。
  Future<({Project project, bool backgroundMissing})> copyProject(
    String sourceProjectId,
    String newName,
  ) async {
    final projectName = _validName(newName);
    final sourceProject = await storage.loadProject(sourceProjectId);
    final sourceSession = await storage.loadSession(
      sourceProject.activeSessionId,
      projectId: sourceProject.id,
    );

    final newProjectId = newId('project');
    final newSessionId = newId('session');
    final now = DateTime.now();

    // 每个原 shot 映射到新 shotId，同时复制对应缩略图文件。
    final shotIdMap = <String, String>{};
    for (final shot in sourceSession.shots) {
      shotIdMap[shot.id] = newId('shot');
    }

    final newShots = <Shot>[];
    for (final shot in sourceSession.shots) {
      final newShotId = shotIdMap[shot.id]!;

      String? newTopPath;
      String? newCameraPath;
      if (shot.topThumbnailPath != null) {
        newTopPath = await storage.copyThumbnail(
          shot.topThumbnailPath!,
          'thumbnails/$newShotId-top.png',
        );
      }
      if (shot.cameraThumbnailPath != null) {
        newCameraPath = await storage.copyThumbnail(
          shot.cameraThumbnailPath!,
          'thumbnails/$newShotId-camera.png',
        );
      }

      newShots.add(shot.copyWith(
        id: newShotId,
        topThumbnailPath: newTopPath,
        cameraThumbnailPath: newCameraPath,
      ));
    }

    String? newBackgroundPath;
    var backgroundMissing = false;
    if (sourceProject.backgroundPath != null) {
      newBackgroundPath = await storage.copyBackground(
        sourceRelativePath: sourceProject.backgroundPath!,
        projectId: newProjectId,
      );
      backgroundMissing = newBackgroundPath == null;
    }

    final newProject = Project(
      id: newProjectId,
      name: projectName,
      stageLengthCells: sourceProject.stageLengthCells,
      stageWidthCells: sourceProject.stageWidthCells,
      previewAspect: sourceProject.previewAspect,
      sessionIds: [newSessionId],
      activeSessionId: newSessionId,
      backgroundPath: newBackgroundPath,
      backgroundFit: sourceProject.backgroundFit,
      characters: sourceProject.characters,
    );

    final newSession = Session(
      id: newSessionId,
      projectId: newProjectId,
      title: sourceSession.title,
      activeShotId: shotIdMap[sourceSession.activeShotId] ?? newShots.first.id,
      shots: newShots,
      messages: const [],
    );

    await storage.saveProject(newProject);
    await storage.saveSession(newSession);

    final index = await storage.loadIndex();
    await storage.saveIndex(
      ProjectsIndex(
        projects: [
          ProjectSummary(id: newProjectId, name: projectName, updatedAt: now),
          ...index.projects,
        ],
      ),
    );

    return (project: newProject, backgroundMissing: backgroundMissing);
  }

  Future<Project> renameProject(String projectId, String name) async {
    final projectName = _validName(name);
    final project = await storage.loadProject(projectId);
    final index = await storage.loadIndex();
    final renamed = Project(
      id: project.id,
      name: projectName,
      stageLengthCells: project.stageLengthCells,
      stageWidthCells: project.stageWidthCells,
      previewAspect: project.previewAspect,
      sessionIds: project.sessionIds,
      activeSessionId: project.activeSessionId,
      backgroundPath: project.backgroundPath,
      backgroundFit: project.backgroundFit,
      characters: project.characters,
    );
    final now = DateTime.now();
    await storage.saveProject(renamed);
    await storage.saveIndex(
      ProjectsIndex(
        projects: index.projects
            .map(
              (summary) => summary.id == projectId
                  ? ProjectSummary(
                      id: projectId,
                      name: projectName,
                      updatedAt: now,
                    )
                  : summary,
            )
            .toList(),
      ),
    );
    return renamed;
  }

  /// 修改项目预览画幅，仅返回新的项目配置（不写盘）；持久化在保存到缩略图时统一完成。
  Project updatePreviewAspect(Project project, PreviewAspect aspect) {
    return Project(
      id: project.id,
      name: project.name,
      stageLengthCells: project.stageLengthCells,
      stageWidthCells: project.stageWidthCells,
      previewAspect: aspect,
      sessionIds: project.sessionIds,
      activeSessionId: project.activeSessionId,
      backgroundPath: project.backgroundPath,
      backgroundFit: project.backgroundFit,
      characters: project.characters,
    );
  }

  /// 修改项目背景配置，仅返回新的项目配置（不写盘）。
  Project updateBackground(
    Project project, {
    required String? backgroundPath,
    required BackgroundFit backgroundFit,
  }) {
    return project.withBackground(
      backgroundPath: backgroundPath,
      backgroundFit: backgroundFit,
    );
  }

  /// 修改舞台格数：仅在内存中钳制越界演员，返回新项目配置、新会话与被调整演员说明（不写盘）。
  /// 缩小舞台导致的演员钳制同属草稿，由保存动作统一落盘。
  ({Project project, Session session, List<String> clampedActors})
  updateStageCells(
    Project project,
    Session session, {
    required int lengthCells,
    required int widthCells,
  }) {
    final geometry = StageGeometry.fromCells(
      lengthCells: lengthCells,
      widthCells: widthCells,
    );
    final clampedActors = <String>[];
    final shots = session.shots
        .map((shot) => _clampShot(shot, geometry, clampedActors))
        .toList(growable: false);
    final updatedProject = Project(
      id: project.id,
      name: project.name,
      stageLengthCells: lengthCells,
      stageWidthCells: widthCells,
      previewAspect: project.previewAspect,
      sessionIds: project.sessionIds,
      activeSessionId: project.activeSessionId,
      backgroundPath: project.backgroundPath,
      backgroundFit: project.backgroundFit,
      characters: project.characters,
    );
    final updatedSession = Session(
      id: session.id,
      projectId: session.projectId,
      title: session.title,
      activeShotId: session.activeShotId,
      shots: shots,
      messages: session.messages,
    );
    return (
      project: updatedProject,
      session: updatedSession,
      clampedActors: clampedActors,
    );
  }

  /// 显式持久化项目配置；这是草稿层唯一的项目配置落盘入口。
  Future<void> saveProject(Project project) => storage.saveProject(project);

  /// 查找角色档案；不存在返回 null。
  CharacterProfile? findCharacter(Project project, String actorId) {
    for (final profile in project.characters) {
      if (profile.id == actorId) {
        return profile;
      }
    }
    return null;
  }

  /// 补齐项目角色档案并让所有分镜中的角色与档案一致。
  ///
  /// 旧数据没有档案时，按角色现有颜色与默认身高档合成；不改写磁盘。
  ({Project project, Session session}) reconcileCharacters(
    Project project,
    Session session,
  ) {
    final profiles = <String, CharacterProfile>{
      for (final profile in project.characters) profile.id: profile,
    };
    var projectChanged = false;
    var sessionChanged = false;
    final shots = <Shot>[];
    for (final shot in session.shots) {
      final actors = <Actor>[];
      for (final actor in shot.stageState.actors) {
        var profile = profiles[actor.id];
        if (profile == null) {
          profile = CharacterProfile(
            id: actor.id,
            label: actor.label,
            color: actor.color,
            heightTier: actor.heightTier,
          );
          profiles[actor.id] = profile;
          projectChanged = true;
        }
        if (actor.color != profile.color ||
            actor.heightTier != profile.heightTier) {
          sessionChanged = true;
          actors.add(
            actor.copyWith(
              color: profile.color,
              heightTier: profile.heightTier,
            ),
          );
        } else {
          actors.add(actor);
        }
      }
      final changed = !_sameActors(actors, shot.stageState.actors);
      shots.add(
        changed
            ? shot.copyWith(
                stageState: StageState(
                  viewMode: shot.stageState.viewMode,
                  actors: actors,
                  camera: shot.stageState.camera,
                ),
              )
            : shot,
      );
    }
    final updatedSession = sessionChanged
        ? Session(
            id: session.id,
            projectId: session.projectId,
            title: session.title,
            activeShotId: session.activeShotId,
            shots: shots,
            messages: session.messages,
          )
        : session;
    final updatedProject = projectChanged || updatedSession != session
        ? project.withCharacters(profiles.values.toList(growable: false))
        : project;
    return (project: updatedProject, session: updatedSession);
  }

  /// 修改角色身高/颜色，并同步当前会话所有分镜中的同一角色。
  ({Project project, Session session}) updateCharacter(
    Project project,
    Session session, {
    required String actorId,
    String? color,
    HeightTier? heightTier,
  }) {
    final existing = findCharacter(project, actorId);
    final actor = _findActor(session, actorId);
    if (existing == null && actor == null) {
      throw ArgumentError.value(actorId, 'actorId', '角色不存在');
    }
    final profile = (existing ??
            CharacterProfile(
              id: actorId,
              label: actor!.label,
              color: actor.color,
              heightTier: actor.heightTier,
            ))
        .copyWith(color: color, heightTier: heightTier);
    final profiles = [
      for (final item in project.characters)
        if (item.id == actorId) profile else item,
      if (existing == null) profile,
    ];
    final shots = [
      for (final shot in session.shots)
        shot.copyWith(
          stageState: StageState(
            viewMode: shot.stageState.viewMode,
            actors: [
              for (final item in shot.stageState.actors)
                item.id == actorId
                    ? item.copyWith(
                        color: profile.color,
                        heightTier: profile.heightTier,
                      )
                    : item,
            ],
            camera: shot.stageState.camera,
          ),
        ),
    ];
    final updatedSession = Session(
      id: session.id,
      projectId: session.projectId,
      title: session.title,
      activeShotId: session.activeShotId,
      shots: shots,
      messages: session.messages,
    );
    return (
      project: project.withCharacters(profiles),
      session: updatedSession,
    );
  }

  /// 以当前分镜的角色身高/颜色为准，恢复项目档案与其它分镜。
  ({Project project, Session session}) syncProfileFromActive(
    Project project,
    Session session,
  ) {
    final active = session.shots.firstWhere(
      (shot) => shot.id == session.activeShotId,
      orElse: () => session.shots.first,
    );
    var updatedProject = project;
    var updatedSession = session;
    for (final actor in active.stageState.actors) {
      final profile = findCharacter(updatedProject, actor.id);
      if (profile == null ||
          (profile.color == actor.color &&
              profile.heightTier == actor.heightTier)) {
        continue;
      }
      final updated = updateCharacter(
        updatedProject,
        updatedSession,
        actorId: actor.id,
        color: actor.color,
        heightTier: actor.heightTier,
      );
      updatedProject = updated.project;
      updatedSession = updated.session;
    }
    return (project: updatedProject, session: updatedSession);
  }

  Actor? _findActor(Session session, String actorId) {
    for (final shot in session.shots) {
      for (final actor in shot.stageState.actors) {
        if (actor.id == actorId) {
          return actor;
        }
      }
    }
    return null;
  }

  bool _sameActors(List<Actor> a, List<Actor> b) {
    if (a.length != b.length) {
      return false;
    }
    for (var i = 0; i < a.length; i++) {
      if (!identical(a[i], b[i])) {
        return false;
      }
    }
    return true;
  }

  Shot _clampShot(
    Shot shot,
    StageGeometry geometry,
    List<String> clampedActors,
  ) {
    var changed = false;
    final actors = <Actor>[];
    for (final actor in shot.stageState.actors) {
      final position = _clampPosition(actor.position, geometry);
      if (position.x != actor.position.x || position.z != actor.position.z) {
        changed = true;
        clampedActors.add('第${shot.orderIndex}帧 ${actor.label}');
      }
      actors.add(actor.copyWith(position: position));
    }
    if (!changed) {
      return shot;
    }
    return shot.copyWith(
      stageState: StageState(
        viewMode: shot.stageState.viewMode,
        actors: actors,
        camera: shot.stageState.camera,
      ),
    );
  }

  Position2D _clampPosition(Position2D position, StageGeometry geometry) {
    final rect = geometry.stageRect;
    const margin = actorShoulderRadiusM;
    return Position2D(
      x: position.x.clamp(rect.minX + margin, rect.maxX - margin).toDouble(),
      z: position.z.clamp(rect.minZ + margin, rect.maxZ - margin).toDouble(),
    );
  }

  /// 清空所有项目全部会话的聊天记录，返回被清理的会话数（B-72）。
  /// 中途写盘失败直接抛出，已清空的会话保持清空，不回滚。
  Future<int> clearAllChatMessages() async {
    final index = await storage.loadIndex();
    var cleared = 0;
    for (final summary in index.projects) {
      final project = await storage.loadProject(summary.id);
      for (final sessionId in project.sessionIds) {
        final session = await storage.loadSession(
          sessionId,
          projectId: project.id,
        );
        if (session.messages.isEmpty) {
          continue;
        }
        await storage.saveSession(session.withoutMessages());
        cleared++;
      }
    }
    return cleared;
  }

  Future<void> deleteProject(String projectId) async {
    // 删除不依赖解析项目/会话 JSON，即使项目文件损坏也能成功。
    await storage.deleteProject(projectId);
    final index = await storage.loadIndex();
    await storage.saveIndex(
      ProjectsIndex(
        projects: index.projects
            .where((summary) => summary.id != projectId)
            .toList(),
      ),
    );
  }

  String _validName(String name) {
    final trimmed = name.trim();
    if (trimmed.isEmpty) {
      throw ArgumentError('项目名不能为空');
    }
    return trimmed;
  }
}
