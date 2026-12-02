import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:stage_design/domain/actor.dart';
import 'package:stage_design/domain/camera_state.dart';
import 'package:stage_design/domain/chat_message.dart';
import 'package:stage_design/domain/position2d.dart';
import 'package:stage_design/domain/preview_aspect.dart';
import 'package:stage_design/domain/project.dart';
import 'package:stage_design/domain/session.dart';
import 'package:stage_design/domain/shot.dart';
import 'package:stage_design/domain/stage_state.dart';
import 'package:stage_design/export/storyboard_table.dart';

void main() {
  group('会话 JSON 契约', () {
    test('完整会话编码后能原样解码', () {
      final session = _buildSession();

      final json = session.toJson();

      expect(json['schemaVersion'], 1);
      expect(Session.fromJson(json).toJson(), json);
    });

    test('分镜只用序号，不包含时长字段', () {
      final session = _buildSession();
      final encoded = jsonEncode(session.toJson());

      expect(encoded.contains('duration'), isFalse);
      expect(session.shots.map((shot) => shot.orderIndex).toList(), <int>[
        1,
        2,
      ]);
    });

    test('新建三个分镜后 JSON 与分镜表均无时长字段且按 1、2、3 编号', () {
      final session = Session(
        id: 'session_03',
        projectId: 'project_01',
        title: '三镜',
        activeShotId: 'shot_03',
        shots: [
          for (var index = 1; index <= 3; index++)
            Shot(
              id: 'shot_0$index',
              orderIndex: index,
              title: '分镜 $index',
              note: '',
              topThumbnailPath: null,
              cameraThumbnailPath: null,
              thumbnailView: ThumbnailView.camera,
              stageState: StageState.empty,
            ),
        ],
        messages: const [],
      );

      final json = session.toJson();
      final encoded = jsonEncode(json);
      expect(encoded.contains('duration'), isFalse);
      expect(encoded.contains('时长'), isFalse);
      expect(
        (json['shots'] as List<dynamic>)
            .map((shot) => (shot as Map<String, dynamic>)['orderIndex'])
            .toList(),
        [1, 2, 3],
      );

      final table = buildStoryboardTable(
        session,
        thumbnailExists: (_) => false,
      );
      expect(table.rows, hasLength(3));
      expect(table.rows.map((row) => row.first).toList(), ['1', '2', '3']);
      expect(table.headers.first, '序号');
      expect(table.headers.any((header) => header.contains('时长')), isFalse);
      expect(
        table.headers.any((header) => header.contains('duration')),
        isFalse,
      );
    });

    test('不支持的 schemaVersion 拒绝解析', () {
      final json = _buildSession().toJson()..['schemaVersion'] = 2;

      expect(() => Session.fromJson(json), throwsFormatException);
    });

    test('未知视图模式拒绝解析', () {
      final json = _buildSession().toJson();
      final stageState =
          (json['shots'] as List<dynamic>).first['stageState']
              as Map<String, dynamic>;
      stageState['viewMode'] = 'SIDE';

      expect(() => Session.fromJson(json), throwsFormatException);
    });

    test('缺少必填字段拒绝解析', () {
      final json = _buildSession().toJson();
      (json['shots'] as List<dynamic>).first.remove('title');

      expect(() => Session.fromJson(json), throwsFormatException);
    });
  });

  group('项目 JSON 契约', () {
    test('项目索引与项目详情可往返', () {
      final summary = ProjectSummary(
        id: 'project_01',
        name: '第三幕',
        updatedAt: DateTime.parse('2026-11-18T10:00:00+08:00'),
      );
      final index = ProjectsIndex(projects: [summary]);
      final project = _buildProject();

      expect(ProjectsIndex.fromJson(index.toJson()).toJson(), index.toJson());
      expect(Project.fromJson(project.toJson()).toJson(), project.toJson());
      expect(index.toJson()['schemaVersion'], 1);
      expect(project.toJson()['schemaVersion'], 1);
    });

    test('项目详情保存舞台格数与画幅，并按格数换算米制尺寸', () {
      final project = Project(
        id: 'project_01',
        name: '群戏',
        stageLengthCells: 6,
        stageWidthCells: 4,
        previewAspect: PreviewAspect.ratio16x9,
        sessionIds: const ['session_01'],
        activeSessionId: 'session_01',
      );

      final json = project.toJson();

      expect(json['stageLengthCells'], 6);
      expect(json['stageWidthCells'], 4);
      expect(json['previewAspect'], 'RATIO_16_9');
      expect(project.stageWidthM, 24);
      expect(project.stageDepthM, 12);
      expect(Project.fromJson(json).toJson(), json);
    });

    test('舞台格数超出 3–12 时拒绝解析', () {
      final json = _buildProject().toJson()..['stageLengthCells'] = 13;

      expect(() => Project.fromJson(json), throwsFormatException);
    });

    test('未知画幅拒绝解析', () {
      final json = _buildProject().toJson()..['previewAspect'] = 'RATIO_21_9';

      expect(() => Project.fromJson(json), throwsFormatException);
    });
  });
}

Project _buildProject() {
  return const Project(
    id: 'project_01',
    name: '第三幕',
    stageLengthCells: 3,
    stageWidthCells: 3,
    previewAspect: PreviewAspect.free,
    sessionIds: ['session_01'],
    activeSessionId: 'session_01',
  );
}

Session _buildSession() {
  return Session(
    id: 'session_01',
    projectId: 'project_01',
    title: '第三幕',
    activeShotId: 'shot_02',
    shots: [
      Shot(
        id: 'shot_01',
        orderIndex: 1,
        title: '开场',
        note: '',
        topThumbnailPath: null,
        cameraThumbnailPath: 'thumbnails/shot_01-camera.png',
        thumbnailView: ThumbnailView.camera,
        stageState: StageState(
          viewMode: ViewMode.top,
          actors: const [],
          camera: CameraState(
            target: const CameraTarget(
              type: CameraTargetType.stage,
              actorIds: [],
            ),
            framing: CameraFraming.wide,
            angle: CameraAngle.eyeLevel,
            pitchDeg: 5,
            yawDeg: 0,
            distanceM: 12,
            fovDeg: 40,
            heightM: 1.6,
            follow: false,
          ),
        ),
      ),
      Shot(
        id: 'shot_02',
        orderIndex: 2,
        title: 'B 独白',
        note: '低声',
        topThumbnailPath: null,
        cameraThumbnailPath: null,
        thumbnailView: ThumbnailView.camera,
        stageState: StageState(
          viewMode: ViewMode.camera,
          actors: const [
            Actor(
              id: 'actor_a',
              label: 'A',
              color: '#E4572E',
              position: Position2D(x: -1.2, z: 0.8),
              facingDeg: 0,
            ),
          ],
          camera: const CameraState(
            target: CameraTarget(
              type: CameraTargetType.actor,
              actorIds: ['actor_a'],
            ),
            framing: CameraFraming.closeUp,
            angle: CameraAngle.eyeLevel,
            pitchDeg: 5,
            yawDeg: 0,
            distanceM: 1.24,
            fovDeg: 40,
            heightM: 1.6,
            follow: false,
          ),
        ),
      ),
    ],
    messages: [
      ChatMessage(
        id: 'msg_01',
        role: ChatRole.user,
        type: 'text',
        content: '以演员 A 为中心，平视，特写',
        createdAt: DateTime.parse('2026-11-18T10:00:00+08:00'),
      ),
    ],
  );
}
