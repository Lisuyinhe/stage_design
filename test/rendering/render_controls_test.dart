import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:stage_design/ai/deepseek_client.dart';
import 'package:stage_design/data/json_repair.dart';
import 'package:stage_design/data/json_storage.dart';
import 'package:stage_design/domain/camera_state.dart';
import 'package:stage_design/domain/project.dart';
import 'package:stage_design/domain/session.dart';
import 'package:stage_design/domain/stage_state.dart';
import 'package:stage_design/project_manager.dart';
import 'package:stage_design/rendering/perspective_view.dart';
import 'package:stage_design/rendering/top_view.dart';
import 'package:stage_design/session_manager.dart';
import 'package:stage_design/session_page.dart';
import 'package:stage_design/tools/stage_tools.dart';

void main() {
  late MemoryJsonStorage storage;

  setUp(() {
    storage = MemoryJsonStorage();
  });

  Future<String> setupProject({
    bool topView = true,
    List<String> actors = const [],
    bool unsolvableCamera = false,
  }) async {
    final project = await ProjectManager(storage).createProject('渲染项目');
    final manager = SessionManager(storage);
    final session = await storage.loadSession(project.activeSessionId);
    var state = session.shots.single.stageState;
    if (actors.isNotEmpty) {
      state = StageToolService().placeActors(state, actors: actors).state;
    }
    if (topView) {
      state = StageState(
        viewMode: ViewMode.top,
        actors: state.actors,
        camera: state.camera,
      );
    }
    if (unsolvableCamera) {
      state = StageState(
        viewMode: ViewMode.camera,
        actors: state.actors,
        camera: const CameraState(
          target: CameraTarget(
            type: CameraTargetType.actor,
            actorIds: ['missing'],
          ),
          framing: CameraFraming.fullBody,
          angle: CameraAngle.eyeLevel,
          pitchDeg: 5,
          yawDeg: 0,
          distanceM: 4,
          fovDeg: 40,
          heightM: 1.6,
          follow: false,
        ),
      );
    }
    final updated = await manager.updateStageState(session, state);
    // v0.2：updateStageState 只改内存草稿，需显式 save 才写盘，页面加载时才能读到。
    await manager.save(updated);
    return project.id;
  }

  Future<void> pumpSession(
    WidgetTester tester,
    String projectId,
    AgentModelClient client,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: SessionPage(
          storage: storage,
          projectId: projectId,
          client: client,
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
  }

  Future<void> send(WidgetTester tester, String text) async {
    await tester.enterText(find.byType(TextField), text);
    await tester.tap(find.byTooltip('发送'));
    await tester.pumpAndSettle();
  }

  TopView topView(WidgetTester tester) =>
      tester.widget<TopView>(find.byType(TopView));

  testWidgets('摄像机视图显示透视渲染，工具栏按钮为图标 + tooltip', (tester) async {
    final projectId = await setupProject(topView: false);
    await pumpSession(tester, projectId, _ToolModel(const []));

    expect(find.byType(PerspectiveView), findsOneWidget);
    // B-59：不再出现渲染状态与暂停按钮。
    expect(find.text('渲染中'), findsNothing);
    expect(find.text('渲染已暂停'), findsNothing);
    expect(find.text('暂停渲染'), findsNothing);
    // B-60：按钮仅图标，说明文字以 tooltip 承载；“更新视图”已移除（画面实时渲染，无需手动刷新）。
    expect(find.byTooltip('更新视图'), findsNothing);
    expect(find.byTooltip('切换视图'), findsOneWidget);
    expect(find.byTooltip('撤销（Ctrl+Z）'), findsOneWidget);
    expect(find.byTooltip('重做（Ctrl+Y）'), findsOneWidget);
  });

  testWidgets('机位无法取景时回退顶视图并提示', (tester) async {
    final projectId = await setupProject(unsolvableCamera: true);
    await pumpSession(tester, projectId, _ToolModel(const []));

    expect(find.byType(TopView), findsOneWidget);
    expect(find.text('当前机位无法取景，已显示顶视图'), findsOneWidget);
  });

  testWidgets('聊天移动演员后画面立即实时刷新（B-59）', (tester) async {
    final projectId = await setupProject(actors: const ['A']);
    final model = _ToolModel([
      _Round(
        toolCalls: const [
          ToolInvocation(
            id: 'call_1',
            name: 'move_actor',
            argumentsJson: '{"actor":"A","target":{"area":"CSR"}}',
          ),
        ],
      ),
      _Round(content: '已移动到右中'),
    ]);
    await pumpSession(tester, projectId, model);

    final before = topView(tester).state.actors.single.position.x;
    await send(tester, '把 A 移到右中');
    // 画面始终实时渲染：无需点“更新视图”，状态变化立即反映，且无待渲染提示。
    expect(topView(tester).state.actors.single.position.x, greaterThan(before));
    expect(find.text('有未显示的变更'), findsNothing);
    expect(find.text('渲染已暂停'), findsNothing);
  });

  test('相机求解在空舞台与有效演员时可用，取景对象缺失时返回 null', () {
    final service = StageToolService();
    expect(service.solveCamera(StageState.empty), isNotNull);

    expect(
      service.solveCamera(
        const StageState(
          viewMode: ViewMode.camera,
          actors: [],
          camera: CameraState(
            target: CameraTarget(
              type: CameraTargetType.actor,
              actorIds: ['missing'],
            ),
            framing: CameraFraming.fullBody,
            angle: CameraAngle.eyeLevel,
            pitchDeg: 5,
            yawDeg: 0,
            distanceM: 4,
            fovDeg: 40,
            heightM: 1.6,
            follow: false,
          ),
        ),
      ),
      isNull,
    );

    final placed = service
        .placeActors(StageState.empty, actors: const ['A'])
        .state;
    final state = StageState(
      viewMode: ViewMode.camera,
      actors: placed.actors,
      camera: CameraState(
        target: CameraTarget(
          type: CameraTargetType.actor,
          actorIds: [placed.actors.single.id],
        ),
        framing: CameraFraming.fullBody,
        angle: CameraAngle.eyeLevel,
        pitchDeg: 5,
        yawDeg: 0,
        distanceM: 4,
        fovDeg: 40,
        heightM: 1.6,
        follow: false,
      ),
    );
    expect(service.solveCamera(state), isNotNull);
  });
}

class _ToolModel implements AgentModelClient {
  _ToolModel(this.rounds);

  final List<_Round> rounds;
  int _index = 0;

  @override
  Future<ChatCompletionResult> complete({
    required List<Map<String, dynamic>> messages,
    List<Map<String, dynamic>>? tools,
    bool stream = false,
    void Function(String delta)? onTextDelta,
  }) async {
    final round = rounds[_index++];
    return ChatCompletionResult(
      content: round.content,
      toolCalls: round.toolCalls,
    );
  }
}

class _Round {
  const _Round({this.content = '', this.toolCalls = const []});

  final String content;
  final List<ToolInvocation> toolCalls;
}

class MemoryJsonStorage extends JsonStorage {
  MemoryJsonStorage() : super(Directory('unused'));

  ProjectsIndex _index = const ProjectsIndex(projects: []);
  final _projects = <String, Project>{};
  final _sessions = <String, Session>{};

  @override
  Future<ProjectsIndex> loadIndex({RepairReport? report}) async => _index;

  @override
  Future<Project> loadProject(String projectId, {RepairReport? report}) async {
    final project = _projects[projectId];
    if (project == null) {
      throw StorageException('项目不存在：$projectId');
    }
    return project;
  }

  @override
  Future<Session> loadSession(String sessionId, {String? projectId, RepairReport? report}) async {
    final session = _sessions[sessionId];
    if (session == null) {
      throw StorageException('会话不存在：$sessionId');
    }
    return session;
  }

  @override
  Future<void> saveIndex(ProjectsIndex index) async {
    _index = index;
  }

  @override
  Future<void> saveProject(Project project) async {
    _projects[project.id] = project;
  }

  @override
  Future<void> saveSession(Session session) async {
    _sessions[session.id] = session;
  }

  @override
  Future<void> deleteProject(String projectId) async {
    _sessions.removeWhere((_, session) => session.projectId == projectId);
    _projects.remove(projectId);
  }
}
