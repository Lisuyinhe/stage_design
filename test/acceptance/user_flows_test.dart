import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:stage_design/agent/agent_orchestrator.dart';
import 'package:stage_design/ai/deepseek_client.dart';
import 'package:stage_design/data/json_repair.dart';
import 'package:stage_design/data/json_storage.dart';
import 'package:stage_design/domain/camera_solver.dart';
import 'package:stage_design/domain/camera_state.dart';
import 'package:stage_design/domain/chat_message.dart';
import 'package:stage_design/domain/project.dart';
import 'package:stage_design/domain/session.dart';
import 'package:stage_design/domain/shot.dart';
import 'package:stage_design/domain/stage_state.dart';
import 'package:stage_design/project_manager.dart';
import 'package:stage_design/rendering/perspective_view.dart';
import 'package:stage_design/session_manager.dart';
import 'package:stage_design/session_page.dart';
import 'package:stage_design/tools/export_tools.dart';
import 'package:stage_design/tools/shot_tools.dart';
import 'package:stage_design/tools/stage_tools.dart';
import 'package:stage_design/undo_manager.dart';

/// 测试用渲染桩：跳过 Picture.toImage，避免保存缩略图时的真实渲染耗时。
Future<Uint8List> _stubRenderer(
  StageState state, {
  double stageWidthM = 0,
  double stageDepthM = 0,
  int stageLengthCells = 0,
  int stageWidthCells = 0,
  int width = 0,
  double? aspectRatio,
  CameraSolution? solution,
  ui.Image? backgroundImage,
  BackgroundFit backgroundFit = BackgroundFit.keepRatio,
  bool showAxis = false,
  bool showCellLabels = true,
}) async {
  return Uint8List.fromList(const [137, 80, 78, 71, 13, 10, 26, 10]);
}

/// 触发工具栏“保存分镜缩略图”（顶视图），等待磁盘会话满足 [check]。
/// v0.2 中编辑只入草稿，只有保存才写盘；直接触发 IconButton.onPressed
/// 避免菜单动画命中问题，轮询放在 runAsync 中让异步保存完成。
Future<void> _saveAndWait(
  WidgetTester tester,
  MemoryJsonStorage storage,
  String sessionId,
  bool Function(Session) check,
) async {
  final iconButton = tester.widget<IconButton>(
    find.ancestor(
      of: find.byTooltip('保存当前分镜'),
      matching: find.byType(IconButton),
    ),
  );
  iconButton.onPressed?.call();
  final deadline = DateTime.now().add(const Duration(seconds: 20));
  await tester.runAsync(() async {
    while (DateTime.now().isBefore(deadline)) {
      final session = await storage.loadSession(sessionId);
      if (check(session)) {
        // 磁盘已写，让出事件循环让保存尾部（调度 setState）跑完。
        await Future.delayed(const Duration(milliseconds: 100));
        break;
      }
      await Future.delayed(const Duration(milliseconds: 10));
    }
  });
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 50));
}

void main() {
  late Directory root;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('t19_flow_');
    ShotToolService.debugRendererOverride = _stubRenderer;
  });

  tearDown(() async {
    ShotToolService.debugRendererOverride = null;
    if (await root.exists()) {
      await root.delete(recursive: true);
    }
  });

  test('AC-33 全新项目经聊天完成走位、机位、分镜与 XLSX 导出', () async {
    final storage = JsonStorage(Directory('${root.path}/data'));
    final project = await ProjectManager(storage).createProject('验收项目');
    final sessionManager = SessionManager(storage);
    var session = await storage.loadSession(project.activeSessionId);
    final orchestrator = AgentOrchestrator(
      client: _ScriptedModel([
        _Round(
          toolCalls: const [
            ToolInvocation(
              id: 'call_1',
              name: 'place_actors',
              argumentsJson: '{"actors":["A","B","C"],"formation":"LINE_HORIZONTAL","anchor":"CS"}',
            ),
          ],
        ),
        _Round(
          toolCalls: const [
            ToolInvocation(
              id: 'call_2',
              name: 'set_camera',
              argumentsJson: '{"target":{"all_actors":true},"framing":"GROUP","angle":"HIGH"}',
            ),
          ],
        ),
        _Round(
          toolCalls: const [
            ToolInvocation(
              id: 'call_3',
              name: 'create_shot',
              argumentsJson: '{"title":"第二帧"}',
            ),
          ],
        ),
        _Round(
          toolCalls: const [
            ToolInvocation(
              id: 'call_4',
              name: 'export_storyboard',
              argumentsJson: '{"format":"XLSX","range":"ALL"}',
            ),
          ],
        ),
        _Round(content: '已放置演员、设置机位、新建分镜并导出分镜表'),
      ]),
      storage: storage,
      undo: UndoManager(storage),
      stageTools: StageToolService(),
      shotTools: ShotToolService(storage),
      exporter: ExportToolService(storage),
      chooseSavePath: ({
        required suggestedName,
        required extension,
        required typeLabel,
      }) async => '${root.path}\\$suggestedName',
    );

    final run = await orchestrator.run(
      session: session,
      userMessage: '三名演员横排在舞台中间，俯视拍全体，新建一帧并导出分镜表',
    );
    expect(run.status, AgentRunStatus.completed);
    session = await sessionManager.appendMessages(run.session, [
      ChatMessage(
        id: 'assistant',
        role: ChatRole.assistant,
        type: 'text',
        content: run.text,
        createdAt: DateTime.now(),
      ),
    ]);

    final active = session.shots
        .firstWhere((shot) => shot.id == session.activeShotId)
        .stageState;
    expect(active.actors, hasLength(3));
    expect(active.camera.framing, CameraFraming.group);
    expect(active.camera.angle, CameraAngle.high);
    expect(session.shots, hasLength(2));
    expect(
      session.shots.map((shot) => shot.title),
      containsAll(['分镜 1', '第二帧']),
    );

    final exportRecord = run.toolRecords.firstWhere(
      (record) => record.name == 'export_storyboard',
    );
    expect(exportRecord.result.ok, isTrue);
    final path = exportRecord.result.data['path'] as String;
    final file = File(path);
    expect(await file.exists(), isTrue);
    final bytes = await file.readAsBytes();
    final archive = ZipDecoder().decodeBytes(bytes);
    final sheet = utf8.decode(
      archive.findFile('xl/worksheets/sheet1.xml')!.content,
    );
    expect(sheet, contains('序号'));
    expect(sheet, contains('第二帧'));
  });

  test('AC-35 断网时本地走位、机位、分镜与导出可用，聊天给出提示', () async {
    final storage = JsonStorage(Directory('${root.path}/data'));
    final project = await ProjectManager(storage).createProject('离线项目');
    final sessionManager = SessionManager(storage);
    var session = await storage.loadSession(project.activeSessionId);

    final stageTools = StageToolService();
    final placed = stageTools.placeActors(
      session.shots.single.stageState,
      actors: const ['A'],
    );
    expect(placed.result.ok, isTrue);
    final camera = stageTools.setCamera(
      placed.state,
      actorLabels: const ['A'],
      framing: CameraFraming.closeUp,
      angle: CameraAngle.eyeLevel,
    );
    expect(camera.result.ok, isTrue);
    session = await sessionManager.updateStageState(session, camera.state);

    final shotTools = ShotToolService(storage);
    final created = await shotTools.createShot(session, title: '离线分镜');
    expect(created.result.ok, isTrue);
    session = created.session;

    final exporter = ExportToolService(storage);
    final generated = exporter.buildStoryboard(session);
    final exported = await exporter.writeTo(
      generated,
      '${root.path}\\storyboard.xlsx',
    );
    expect(exported.result.ok, isTrue);
    expect(await File(exported.path!).exists(), isTrue);

    final beforeShots = session.shots.length;
    final beforeActors = session.shots
        .firstWhere((shot) => shot.id == session.activeShotId)
        .stageState
        .actors
        .length;
    final orchestrator = AgentOrchestrator(
      client: _OfflineModel(),
      storage: storage,
      undo: UndoManager(storage),
      stageTools: StageToolService(),
      shotTools: ShotToolService(storage),
      exporter: ExportToolService(storage),
      chooseSavePath: ({
        required suggestedName,
        required extension,
        required typeLabel,
      }) async => '${root.path}\\$suggestedName',
    );
    final run = await orchestrator.run(
      session: session,
      userMessage: '把 A 移到右侧',
    );

    expect(run.status, AgentRunStatus.failed);
    expect(run.text, contains('暂时无法连接 AI，当前舞台已保留'));
    expect(run.session.shots, hasLength(beforeShots));
    expect(
      run.session.shots
          .firstWhere((shot) => shot.id == run.session.activeShotId)
          .stageState
          .actors,
      hasLength(beforeActors),
    );
  });

  testWidgets('AC-34 连续新建三个分镜并改名切换', (tester) async {
    final storage = MemoryJsonStorage();
    final project = await ProjectManager(storage).createProject('三镜项目');
    final sessionId = project.activeSessionId;
    await tester.pumpWidget(
      MaterialApp(
        home: SessionPage(
          storage: storage,
          projectId: project.id,
          client: _OfflineModel(),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();

    await tester.tap(find.byTooltip('新建分镜'));
    await tester.pump();
    await tester.pump();
    await tester.tap(find.byTooltip('新建分镜'));
    await tester.pump();
    await tester.pump();
    expect(find.text('第 3 帧'), findsOneWidget);

    await tester.tap(find.byTooltip('编辑标题与备注'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();
    final dialogFields = find.descendant(
      of: find.byType(AlertDialog),
      matching: find.byType(TextField),
    );
    await tester.enterText(dialogFields.at(0), '结尾');
    await tester.tap(find.text('保存'));
    await tester.pump();
    await tester.pump();
    expect(find.text('结尾'), findsWidgets);

    await tester.tap(find.text('第 2 帧'));
    await tester.pump();
    await tester.pump();
    expect(find.text('分镜 2'), findsWidgets);
    // v0.3：点击切换不写聊天消息，顶部状态行同步（B-68、B-70）。
    expect(find.text('当前分镜：第 2 分镜「分镜 2」'), findsOneWidget);

    await tester.tap(find.text('第 3 帧'));
    await tester.pump();
    await tester.pump();
    expect(find.text('结尾'), findsWidgets);

    // v0.2：新建/改名只入草稿，显式保存后磁盘才反映全部三帧。
    await _saveAndWait(tester, storage, sessionId, (s) {
      if (s.shots.length != 3) {
        return false;
      }
      final titles = s.shots.map((shot) => shot.title).toList();
      return titles[0] == '分镜 1' && titles[1] == '分镜 2' && titles[2] == '结尾';
    });

    final session = await storage.loadSession(sessionId);
    expect(session.shots, hasLength(3));
    expect(session.shots.map((shot) => shot.title).toList(), [
      '分镜 1',
      '分镜 2',
      '结尾',
    ]);
    expect(session.shots.map((shot) => shot.orderIndex).toList(), [1, 2, 3]);
  });

  testWidgets('AC-51 工具栏导出分镜表列出两种格式并调用系统保存对话框', (tester) async {
    final storage = MemoryJsonStorage();
    final project = await ProjectManager(storage).createProject('导出项目');
    String? capturedName;
    String? capturedExtension;
    String? capturedTypeLabel;
    var pickerCalled = false;

    await tester.pumpWidget(
      MaterialApp(
        home: SessionPage(
          storage: storage,
          projectId: project.id,
          client: _OfflineModel(),
          chooseSavePath:
              ({
                required suggestedName,
                required extension,
                required typeLabel,
              }) async {
                pickerCalled = true;
                capturedName = suggestedName;
                capturedExtension = extension;
                capturedTypeLabel = typeLabel;
                return null;
              },
        ),
      ),
    );
    await tester.pump();
    await tester.pump();

    await tester.tap(find.byTooltip('项目'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('导出 XLSX'), findsOneWidget);
    expect(find.text('导出 ZIP'), findsOneWidget);

    await tester.tap(find.text('导出 XLSX'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(pickerCalled, isTrue);
    expect(capturedName, matches(RegExp(r'^分镜表_\d{8}\.xlsx$')));
    expect(capturedExtension, 'xlsx');
    expect(capturedTypeLabel, 'XLSX 文件');
  });

  testWidgets('AC-51 取消保存对话框时不生成文件', (tester) async {
    final storage = MemoryJsonStorage();
    final project = await ProjectManager(storage).createProject('取消导出项目');
    var pickerCalled = false;

    await tester.pumpWidget(
      MaterialApp(
        home: SessionPage(
          storage: storage,
          projectId: project.id,
          client: _OfflineModel(),
          chooseSavePath:
              ({
                required suggestedName,
                required extension,
                required typeLabel,
              }) async {
                pickerCalled = true;
                return null;
              },
        ),
      ),
    );
    await tester.pump();
    await tester.pump();

    await tester.tap(find.byTooltip('项目'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.text('导出 XLSX'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(pickerCalled, isTrue);
    expect(find.textContaining('已导出到'), findsNothing);
    expect(Directory('${root.path}\\exports').existsSync(), isFalse);
  });

  testWidgets('AC-41 拖动透视视图调整机位，结束时一次写回并可撤销', (tester) async {
    final storage = MemoryJsonStorage();
    final project = await ProjectManager(storage).createProject('手势项目');
    final undo = UndoManager(storage);
    final before = await storage.loadSession(project.activeSessionId);
    final beforeYaw = before.shots.single.stageState.camera.yawDeg;

    await tester.pumpWidget(
      MaterialApp(
        home: SessionPage(
          storage: storage,
          projectId: project.id,
          client: _OfflineModel(),
          undo: undo,
        ),
      ),
    );
    await tester.pump();
    await tester.pump();

    final activeShotId = before.activeShotId;
    await tester.drag(find.byType(PerspectiveView), const Offset(120, 0));
    await tester.pump();
    await tester.pump();

    // v0.2：拖动结束时一次性提交到草稿并记入撤销栈，尚未落盘。
    expect(undo.canUndo(activeShotId), isTrue);

    // 显式保存后，磁盘才反映本次机位调整。
    await _saveAndWait(
      tester,
      storage,
      project.activeSessionId,
      (s) => (s.shots.single.stageState.camera.yawDeg - beforeYaw).abs() > 0.01,
    );
    final after = await storage.loadSession(project.activeSessionId);
    final afterCamera = after.shots.single.stageState.camera;
    expect(afterCamera.yawDeg, isNot(closeTo(beforeYaw, 0.01)));
    expect(afterCamera.framing, CameraFraming.custom);
  });

  testWidgets('AC-93 返回项目列表时清空当前会话聊天记录', (tester) async {
    final storage = MemoryJsonStorage();
    final project = await ProjectManager(storage).createProject('清理项目');
    final sessionId = project.activeSessionId;

    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: TextButton(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => SessionPage(
                      storage: storage,
                      projectId: project.id,
                      client: _ScriptedModel(const [_Round(content: '已记录')]),
                    ),
                  ),
                ),
                child: const Text('进入会话'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('进入会话'));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField), '把 A 放到中间');
    await tester.tap(find.byTooltip('发送'));
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    // 发送后聊天记录即时落盘，确认清理前确实存在内容。
    expect((await storage.loadSession(sessionId)).messages, isNotEmpty);

    await tester.tap(find.byIcon(Icons.arrow_back));
    await tester.pumpAndSettle();

    expect(find.text('进入会话'), findsOneWidget);
    final cleared = await storage.loadSession(sessionId);
    expect(cleared.messages, isEmpty);
    expect(cleared.shots, hasLength(1));
  });
}

class _ScriptedModel implements AgentModelClient {
  _ScriptedModel(this.rounds);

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

class _OfflineModel implements AgentModelClient {
  @override
  Future<ChatCompletionResult> complete({
    required List<Map<String, dynamic>> messages,
    List<Map<String, dynamic>>? tools,
    bool stream = false,
    void Function(String delta)? onTextDelta,
  }) async {
    throw const DeepSeekException(
      code: AiErrorCodes.networkError,
      message: '暂时无法连接 AI，当前舞台已保留',
    );
  }
}

/// 界面验收使用同步内存存储，缩略图不落盘。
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

  @override
  Future<String> saveThumbnail(
    String shotId,
    ThumbnailView view,
    Uint8List bytes,
  ) async {
    final suffix = view == ThumbnailView.top ? 'top' : 'camera';
    return 'thumbnails/$shotId-$suffix.png';
  }

  @override
  Future<bool> thumbnailExists(String relativePath) async => false;

  @override
  Future<void> deleteThumbnail(String? relativePath) async {}
}
