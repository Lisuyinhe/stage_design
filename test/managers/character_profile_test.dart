import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:stage_design/data/json_storage.dart';
import 'package:stage_design/domain/actor.dart';
import 'package:stage_design/domain/character_profile.dart';
import 'package:stage_design/domain/height_tier.dart';
import 'package:stage_design/domain/position2d.dart';
import 'package:stage_design/domain/project.dart';
import 'package:stage_design/domain/session.dart';
import 'package:stage_design/domain/shot.dart';
import 'package:stage_design/domain/stage_state.dart';
import 'package:stage_design/project_manager.dart';
import 'package:stage_design/tools/stage_tools.dart';

void main() {
  late Directory tempDir;
  late JsonStorage storage;
  late ProjectManager manager;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('stage_design_profile_');
    storage = JsonStorage(tempDir);
    await storage.initialize();
    manager = ProjectManager(storage);
  });

  tearDown(() async {
    await tempDir.delete(recursive: true);
  });

  Future<Session> sessionWithTwoShots(Project project) async {
    final actorA = Actor(
      id: 'actor_A',
      label: 'A',
      color: '#E4572E',
      heightTier: HeightTier.woman175,
      position: const Position2D(x: 0, z: 0),
      facingDeg: 0,
    );
    final session = Session(
      id: project.activeSessionId,
      projectId: project.id,
      title: project.name,
      activeShotId: 'shot_1',
      shots: [
        Shot(
          id: 'shot_1',
          orderIndex: 1,
          title: '分镜 1',
          note: '',
          topThumbnailPath: null,
          cameraThumbnailPath: null,
          thumbnailView: ThumbnailView.camera,
          stageState: StageState(
            viewMode: ViewMode.camera,
            actors: [actorA],
            camera: StageState.empty.camera,
          ),
        ),
        Shot(
          id: 'shot_2',
          orderIndex: 2,
          title: '分镜 2',
          note: '',
          topThumbnailPath: null,
          cameraThumbnailPath: null,
          thumbnailView: ThumbnailView.camera,
          stageState: StageState(
            viewMode: ViewMode.camera,
            actors: [actorA],
            camera: StageState.empty.camera,
          ),
        ),
      ],
      messages: const [],
    );
    await storage.saveSession(session);
    return session;
  }

  test('reconcileCharacters 为旧数据补齐档案并同步角色', () async {
    final project = await manager.createProject('档案项目');
    final session = await sessionWithTwoShots(project);

    final reconciled = manager.reconcileCharacters(project, session);
    expect(reconciled.project.characters, hasLength(1));
    expect(
      reconciled.project.characters.single.heightTier,
      HeightTier.woman175,
    );
    for (final shot in reconciled.session.shots) {
      expect(shot.stageState.actors.single.color, '#E4572E');
      expect(
        shot.stageState.actors.single.heightTier,
        HeightTier.woman175,
      );
    }
  });

  test('updateCharacter 同步所有分镜的同一角色并保留档案', () async {
    final project = await manager.createProject('同步项目');
    final session = await sessionWithTwoShots(project);
    final withProfile = project.withCharacters(const [
      CharacterProfile(
        id: 'actor_A',
        label: 'A',
        color: '#E4572E',
        heightTier: HeightTier.woman175,
      ),
    ]);
    await storage.saveProject(withProfile);

    final updated = manager.updateCharacter(
      withProfile,
      session,
      actorId: 'actor_A',
      color: '#123456',
      heightTier: HeightTier.man180,
    );
    expect(updated.project.characters.single.color, '#123456');
    expect(
      updated.project.characters.single.heightTier,
      HeightTier.man180,
    );
    for (final shot in updated.session.shots) {
      final actor = shot.stageState.actors.single;
      expect(actor.color, '#123456');
      expect(actor.heightTier, HeightTier.man180);
    }

    await storage.saveProject(updated.project);
    await storage.saveSession(updated.session);
    final reloadedProject = await storage.loadProject(withProfile.id);
    final reloadedSession = await storage.loadSession(
      withProfile.activeSessionId,
      projectId: withProfile.id,
    );
    expect(reloadedProject.characters.single.color, '#123456');
    for (final shot in reloadedSession.shots) {
      expect(shot.stageState.actors.single.heightTier, HeightTier.man180);
    }
  });

  test('删除分镜角色不清除项目角色档案', () async {
    final project = await manager.createProject('档案保留项目');
    final session = await sessionWithTwoShots(project);
    final withProfile = project.withCharacters(const [
      CharacterProfile(
        id: 'actor_A',
        label: 'A',
        color: '#E4572E',
        heightTier: HeightTier.woman175,
      ),
    ]);
    await storage.saveProject(withProfile);

    final removed = StageToolService().removeActors(
      session.shots.first.stageState,
      actors: const ['A'],
    );
    final updatedSession = Session(
      id: session.id,
      projectId: session.projectId,
      title: session.title,
      activeShotId: session.activeShotId,
      shots: [
        session.shots.first.copyWith(stageState: removed.state),
        session.shots.last,
      ],
      messages: session.messages,
    );
    await storage.saveSession(updatedSession);

    final reloaded = await storage.loadProject(withProfile.id);
    expect(reloaded.characters, hasLength(1));
    expect(reloaded.characters.single.id, 'actor_A');
    final reloadedSession = await storage.loadSession(
      updatedSession.id,
      projectId: withProfile.id,
    );
    expect(reloadedSession.shots.first.stageState.actors, isEmpty);
  });

  test('以当前分镜同步档案并恢复其它分镜身高', () async {
    final project = await manager.createProject('撤销同步项目');
    final session = await sessionWithTwoShots(project);
    final profile = const CharacterProfile(
      id: 'actor_A',
      label: 'A',
      color: '#E4572E',
      heightTier: HeightTier.woman175,
    );
    final man = session.shots.first.stageState.actors.single.copyWith(
      heightTier: HeightTier.man180,
    );
    final mismatched = Session(
      id: session.id,
      projectId: session.projectId,
      title: session.title,
      activeShotId: session.activeShotId,
      shots: [
        for (final shot in session.shots)
          shot.copyWith(
            stageState: StageState(
              viewMode: shot.stageState.viewMode,
              actors: [man],
              camera: shot.stageState.camera,
            ),
          ),
      ],
      messages: session.messages,
    );

    final synced = manager.syncProfileFromActive(
      project.withCharacters([profile]),
      mismatched,
    );
    expect(synced.project.characters.single.heightTier, HeightTier.man180);
    for (final shot in synced.session.shots) {
      expect(shot.stageState.actors.single.heightTier, HeightTier.man180);
    }
  });
}
