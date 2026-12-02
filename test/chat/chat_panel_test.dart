import 'dart:async';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:stage_design/ai/deepseek_client.dart';
import 'package:stage_design/ai/deepseek_config.dart';
import 'package:stage_design/chat/chat_panel.dart';
import 'package:stage_design/data/json_repair.dart';
import 'package:stage_design/data/json_storage.dart';
import 'package:stage_design/domain/chat_message.dart';
import 'package:stage_design/domain/project.dart';
import 'package:stage_design/domain/session.dart';
import 'package:stage_design/project_manager.dart';
import 'package:stage_design/session_manager.dart';
import 'package:stage_design/session_page.dart';
import 'package:stage_design/tools/stage_tools.dart';

void main() {
  late MemoryJsonStorage storage;

  setUp(() {
    storage = MemoryJsonStorage();
  });

  Future<String> createProject() async {
    final project = await ProjectManager(storage).createProject('聊天项目');
    return project.id;
  }

  Future<void> pumpSession(
    WidgetTester tester,
    String projectId, {
    AgentModelClient? client,
    DeepSeekConfig Function()? configLoader,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        home: SessionPage(
          storage: storage,
          projectId: projectId,
          client: client,
          configLoader:
              configLoader ?? () => const DeepSeekConfig(apiKey: 'test-key'),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
  }

  testWidgets('聊天面板展示用户、助手、系统消息与当前分镜状态行', (tester) async {
    final now = DateTime(2026, 11, 19, 10);
    // v0.3：离开项目即清空聊天记录，因此这里直接渲染面板验证三种消息与状态行。
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ChatPanel(
            messages: [
              ChatMessage(
                id: 'm1',
                role: ChatRole.user,
                type: 'text',
                content: '把 A 放到中间',
                createdAt: now,
              ),
              ChatMessage(
                id: 'm2',
                role: ChatRole.assistant,
                type: 'text',
                content: '已把 A 放到舞台中央',
                createdAt: now,
              ),
              ChatMessage(
                id: 'm3',
                role: ChatRole.system,
                type: 'text',
                content: '已切换到第 1 分镜「分镜 1」',
                createdAt: now,
              ),
            ],
            sending: false,
            currentShot: '当前分镜：第 1 分镜「开场」',
            onSend: (_) {},
          ),
        ),
      ),
    );

    expect(find.text('把 A 放到中间'), findsOneWidget);
    expect(find.text('已把 A 放到舞台中央'), findsOneWidget);
    expect(find.text('已切换到第 1 分镜「分镜 1」'), findsOneWidget);
    expect(find.text('当前分镜：第 1 分镜「开场」'), findsOneWidget);
    expect(find.text('聊天需联网，内容会发送给 DeepSeek'), findsOneWidget);
  });

  testWidgets('发送消息后展示工具记录折叠与最终回复并持久化', (tester) async {
    final projectId = await createProject();
    final model = _ScriptedModel([
      _Round(
        toolCalls: const [
          ToolInvocation(
            id: 'call_1',
            name: 'create_shot',
            argumentsJson: '{"title":"新镜头"}',
          ),
        ],
      ),
      _Round(deltas: ['已新建'], content: '已新建第 2 帧「新镜头」'),
    ]);
    await pumpSession(tester, projectId, client: model);

    await tester.enterText(find.byType(TextField), '新建一帧');
    await tester.tap(find.byTooltip('发送'));
    await tester.pumpAndSettle();

    expect(find.text('新建一帧'), findsOneWidget);
    expect(find.text('已新建第 2 帧「新镜头」'), findsOneWidget);
    expect(find.text('工具调用 (1)'), findsOneWidget);

    await tester.tap(find.text('工具调用 (1)'));
    await tester.pumpAndSettle();
    expect(find.text('create_shot'), findsOneWidget);

    final project = await storage.loadProject(projectId);
    final session = await storage.loadSession(project.activeSessionId);
    // v0.2：聊天消息即时落盘，但 create_shot 产生的分镜结构只入草稿，保存前磁盘仍为 1 帧。
    expect(session.shots, hasLength(1));
    expect(session.messages, hasLength(3));
    expect(session.messages[0].role, ChatRole.user);
    expect(session.messages[1].role, ChatRole.assistant);
    expect(session.messages[1].content, '已新建第 2 帧「新镜头」');
    expect(session.messages[2].role, ChatRole.tool);
    expect(session.messages[2].type, 'tool_records');
    expect(session.messages[2].content, contains('create_shot'));
  });

  testWidgets('流式文字在回复完成前逐段显示', (tester) async {
    final projectId = await createProject();
    final gate = Completer<void>();
    final model = _ScriptedModel([
      _Round(deltas: ['第一段'], pause: gate, content: '第一段第二段'),
    ]);
    await pumpSession(tester, projectId, client: model);

    await tester.enterText(find.byType(TextField), '介绍一下');
    await tester.tap(find.byTooltip('发送'));
    await tester.pump();
    await tester.pump();

    expect(find.text('第一段'), findsOneWidget);
    expect(find.text('第一段第二段'), findsNothing);

    gate.complete();
    await tester.pumpAndSettle();
    expect(find.text('第一段第二段'), findsOneWidget);
  });

  testWidgets('断网时提示且舞台状态保留', (tester) async {
    final projectId = await createProject();
    final project = await storage.loadProject(projectId);
    final session = await storage.loadSession(project.activeSessionId);
    final placed = StageToolService().placeActors(
      session.shots.single.stageState,
      actors: const ['A'],
    );
    final sm = SessionManager(storage);
    final updated = await sm.updateStageState(session, placed.state);
    // v0.2：updateStageState 只改草稿，需 save 落盘，重进后舞台状态才保留。
    await sm.save(updated);

    final model = _ScriptedModel([
      _Round(
        error: const DeepSeekException(
          code: AiErrorCodes.networkError,
          message: '暂时无法连接 AI，当前舞台已保留',
        ),
      ),
    ]);
    await pumpSession(tester, projectId, client: model);

    await tester.enterText(find.byType(TextField), '把 A 移到左侧');
    await tester.tap(find.byTooltip('发送'));
    await tester.pumpAndSettle();

    expect(find.text('暂时无法连接 AI，当前舞台已保留'), findsOneWidget);
    final saved = await storage.loadSession(project.activeSessionId);
    expect(saved.shots.single.stageState.actors.single.label, 'A');
    expect(tester.widget<TextField>(find.byType(TextField)).enabled, isTrue);
  });

  testWidgets('流式输出中断时保留已显示文字并标记未完成', (tester) async {
    final projectId = await createProject();
    final model = _ScriptedModel([
      _Round(
        deltas: ['部分回复'],
        error: const StreamInterruptedException(partialText: '部分回复'),
      ),
    ]);
    await pumpSession(tester, projectId, client: model);

    await tester.enterText(find.byType(TextField), '继续');
    await tester.tap(find.byTooltip('发送'));
    await tester.pumpAndSettle();

    expect(find.textContaining('部分回复'), findsOneWidget);
    expect(find.textContaining('回复未完成，可重新发送'), findsOneWidget);
  });

  testWidgets('缺少密钥时禁用聊天并保留本地编辑入口', (tester) async {
    final projectId = await createProject();
    await pumpSession(
      tester,
      projectId,
      configLoader: () => throw const MissingApiKeyException(),
    );

    expect(find.textContaining('请配置 API Key'), findsWidgets);
    expect(tester.widget<TextField>(find.byType(TextField)).enabled, isFalse);
    expect(find.byTooltip('编辑标题与备注'), findsOneWidget);
  });

  testWidgets('聊天消息可拖选并复制到剪贴板', (tester) async {
    final copied = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied.add((call.arguments as Map)['text'] as String);
        }
        return null;
      },
    );
    addTearDown(() {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      );
    });

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ChatPanel(
            messages: [
              ChatMessage(
                id: 'msg_1',
                role: ChatRole.assistant,
                type: 'text',
                content: '演员A已移动到舞台左侧',
                createdAt: DateTime(2026, 11, 19, 10),
              ),
            ],
            sending: false,
            onSend: (_) {},
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.byType(SelectionArea), findsOneWidget);

    final text = find.text('演员A已移动到舞台左侧');
    final gesture = await tester.startGesture(
      tester.getTopLeft(text) + const Offset(2, 4),
      kind: PointerDeviceKind.mouse,
    );
    await tester.pump();
    await gesture.moveTo(tester.getBottomRight(text) - const Offset(2, 2));
    await tester.pump();
    await gesture.up();
    await tester.pump();

    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyC);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump();

    expect(copied, isNotEmpty);
    expect(copied.last, contains('演员A'));
  });
}

/// 按脚本逐轮返回结果的模型替身，可注入增量文字、暂停与异常。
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
    for (final delta in round.deltas) {
      onTextDelta?.call(delta);
    }
    if (round.pause != null) {
      await round.pause!.future;
    }
    if (round.error != null) {
      throw round.error!;
    }
    return ChatCompletionResult(
      content: round.content,
      toolCalls: round.toolCalls,
    );
  }
}

class _Round {
  const _Round({
    this.deltas = const [],
    this.content = '',
    this.toolCalls = const [],
    this.error,
    this.pause,
  });

  final List<String> deltas;
  final String content;
  final List<ToolInvocation> toolCalls;
  final Object? error;
  final Completer<void>? pause;
}

/// 页面测试使用同步完成的内存存储。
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
