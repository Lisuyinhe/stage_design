import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:stage_design/agent/agent_orchestrator.dart';
import 'package:stage_design/agent/rule_parser.dart';
import 'package:stage_design/agent/tool_schemas.dart';
import 'package:stage_design/ai/deepseek_client.dart';
import 'package:stage_design/data/json_storage.dart';
import 'package:stage_design/domain/app_settings.dart';
import 'package:stage_design/domain/actor_pose.dart';
import 'package:stage_design/domain/chat_message.dart';
import 'package:stage_design/domain/height_tier.dart';
import 'package:stage_design/domain/session.dart';
import 'package:stage_design/project_manager.dart';
import 'package:stage_design/session_manager.dart';
import 'package:stage_design/tools/export_tools.dart';
import 'package:stage_design/tools/shot_tools.dart';
import 'package:stage_design/tools/stage_tools.dart';
import 'package:stage_design/undo_manager.dart';

void main() {
  late Directory tempDir;
  late JsonStorage storage;
  late UndoManager undo;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('stage_design_agent_');
    storage = JsonStorage(tempDir);
    await storage.initialize();
    undo = UndoManager(storage);
  });

  tearDown(() async {
    await tempDir.delete(recursive: true);
  });

  AgentOrchestrator orchestrator(
    _FakeModel model, {
    DirectionPreference direction = DirectionPreference.defaults,
    int stageLengthCells = 3,
    int stageWidthCells = 3,
  }) {
    final stageTools = StageToolService(
      stageLengthCells: stageLengthCells,
      stageWidthCells: stageWidthCells,
      direction: direction,
    );
    return AgentOrchestrator(
      client: model,
      storage: storage,
      undo: undo,
      stageTools: stageTools,
      shotTools: ShotToolService(
        storage,
        stageLengthCells: stageLengthCells,
        stageWidthCells: stageWidthCells,
        direction: direction,
      ),
      exporter: ExportToolService(storage),
      stageLengthCells: stageLengthCells,
      stageWidthCells: stageWidthCells,
      direction: direction,
      chooseSavePath: ({
        required suggestedName,
        required extension,
        required typeLabel,
      }) async => '${tempDir.path}\\$suggestedName',
    );
  }

  test('模型参数连续非法时回退本地规则并完成操作', () async {
    final session = await _createSession(storage, withActor: true);
    final model = _FakeModel([
      _toolResult([
        _call('move_actor', {
          'actor': 'A',
          'target': {'area': 'INVALID'},
        }),
      ]),
      _toolResult([
        _call('move_actor', {
          'actor': 'A',
          'target': {'area': 'INVALID'},
        }),
      ]),
      _toolResult([
        _call('move_actor', {
          'actor': 'A',
          'target': {'area': 'INVALID'},
        }),
      ]),
      _textResult('已把 A 移到左前。'),
    ]);

    final result = await orchestrator(model)
        .run(session: session, userMessage: '把A移到左前');

    expect(result.status, AgentRunStatus.completed);
    expect(result.text, '已把 A 移到左前。');
    expect(model.requests, hasLength(4));
    final secondRequestTool = model.requests[1].last;
    expect(secondRequestTool['role'], 'tool');
    expect(secondRequestTool['content'], contains('不在允许范围'));

    final actor = result.session.shots.single.stageState.actors.single;
    expect(actor.position.x, lessThan(0));
    expect(actor.position.z, greaterThan(0));
    expect(undo.canUndo(result.session.activeShotId), isTrue);

    // v0.2：Agent 操作只进草稿；确认磁盘基线已有演员，显式保存后才反映本次移动。
    final stored = await storage.loadSession(session.id);
    expect(stored.shots.single.stageState.actors, isNotEmpty);
    await SessionManager(storage).save(result.session);
    final persisted = await storage.loadSession(session.id);
    expect(
      persisted.shots.single.stageState.actors.single.position.x,
      lessThan(0),
    );
  });

  test('规则无法覆盖时回滚整段序列并请求澄清', () async {
    final session = await _createSession(storage);
    final original = session.toJson();
    final model = _FakeModel([
      for (var index = 0; index < 3; index++)
        _toolResult([
          _call('move_actor', {
            'actor': 'A',
            'target': {'area': 'INVALID'},
          }),
        ]),
    ]);

    final result = await orchestrator(model)
        .run(session: session, userMessage: '随便弄一下');

    expect(result.status, AgentRunStatus.clarification);
    expect(result.text, contains('请说明具体要操作的对象或位置'));
    expect(result.session.toJson(), original);
    expect(undo.canUndo(session.activeShotId), isFalse);
    expect((await storage.loadSession(session.id)).toJson(), original);
  });

  test('第二步关键工具失败时整段回滚，已成功的步骤不保留', () async {
    final session = await _createSession(storage);
    final original = session.toJson();
    final missingActor = {
      'actor': 'Z',
      'target': {'area': 'DSL'},
    };
    final model = _FakeModel([
      _toolResult([
        _call('place_actors', {
          'actors': ['A'],
        }, 'call_place'),
        _call('move_actor', missingActor, 'call_move'),
      ]),
      _toolResult([_call('move_actor', missingActor)]),
      _toolResult([_call('move_actor', missingActor)]),
    ]);

    final result = await orchestrator(model)
        .run(session: session, userMessage: '把Z移到左前');

    expect(result.status, AgentRunStatus.clarification);
    expect(result.text, contains('未找到'));
    expect(result.session.toJson(), original);
    expect(result.session.shots.single.stageState.actors, isEmpty);
    expect(undo.canUndo(session.activeShotId), isFalse);
    expect((await storage.loadSession(session.id)).toJson(), original);
  });

  test('模型请求失败或流式中断时回滚本轮操作', () async {
    final session = await _createSession(storage);
    final original = session.toJson();
    final model = _FakeModel([
      _toolResult([
        _call('place_actors', {
          'actors': ['A'],
        }),
      ]),
      const DeepSeekException(
        code: AiErrorCodes.networkError,
        message: '暂时无法连接 AI，当前舞台已保留',
      ),
    ]);

    final result = await orchestrator(model)
        .run(session: session, userMessage: '放一个演员A');

    expect(result.status, AgentRunStatus.failed);
    expect(result.text, '暂时无法连接 AI，当前舞台已保留');
    expect(result.session.toJson(), original);
    expect(undo.canUndo(session.activeShotId), isFalse);
  });

  test('工具调用超过 10 轮时停止并提示分步描述', () async {
    final session = await _createSession(storage);
    final model = _FakeModel([
      for (var index = 0; index < 12; index++)
        _toolResult([_call('refresh_view', const {}, 'call_$index')]),
    ]);

    final result = await orchestrator(model)
        .run(session: session, userMessage: '反复刷新');

    expect(result.status, AgentRunStatus.roundLimit);
    expect(result.text, '指令较复杂，请分步描述');
    expect(model.requests, hasLength(10));
    expect(result.toolRecords, hasLength(10));
  });

  test('上下文只携带最近 6 轮对话、分镜摘要与工具定义，不含缩略图', () async {
    final base = await _createSession(storage, withActor: true);
    final messages = <ChatMessage>[];
    for (var round = 1; round <= 10; round++) {
      messages.add(
        ChatMessage(
          id: 'user_$round',
          role: ChatRole.user,
          type: 'text',
          content: '第$round轮提问',
          createdAt: DateTime.utc(2026, 1, 1, 0, round),
        ),
      );
      messages.add(
        ChatMessage(
          id: 'assistant_$round',
          role: ChatRole.assistant,
          type: 'text',
          content: '第$round轮回答',
          createdAt: DateTime.utc(2026, 1, 1, 0, round, 30),
        ),
      );
    }
    final session = Session(
      id: base.id,
      projectId: base.projectId,
      title: base.title,
      activeShotId: base.activeShotId,
      shots: base.shots,
      messages: messages,
    );
    final model = _FakeModel([_textResult('好的')]);

    final result = await orchestrator(model)
        .run(session: session, userMessage: '当前舞台怎么样');

    expect(result.status, AgentRunStatus.completed);
    expect(model.requests, hasLength(1));
    final request = model.requests.single;
    final system = request.first;
    expect(system['role'], 'system');
    expect(system['content'], contains('当前分镜摘要'));
    expect(system['content'], contains('分镜 1'));
    expect(system['content'], contains('演员 A'));
    expect(system['content'], isNot(contains('thumbnail')));

    final contents = request.map((message) => message['content']).toList();
    expect(contents, isNot(contains('第4轮提问')));
    expect(contents, contains('第5轮提问'));
    expect(contents, contains('第10轮回答'));
    expect(request.last['role'], 'user');
    expect(request.last['content'], '当前舞台怎么样');

    expect(model.toolSchemas, hasLength(agentToolDefinitions.length));
    expect(
      model.toolSchemas!.map((tool) => (tool['function'] as Map)['name']),
      contains('place_actors'),
    );
  });

  test('切换分镜只在成功且目标变化时追加确认消息', () async {
    final session = await _createSession(storage);
    final created = await SessionManager(storage).createShot(session);
    // 新建后激活的是第 2 分镜，请求切回第 1 分镜时追加确认消息。
    final model = _FakeModel([
      _toolResult([
        _call('goto_shot', {'shot_ref': '1'}),
      ]),
      _textResult('已经切回第 1 分镜。'),
    ]);

    final result = await orchestrator(model)
        .run(session: created, userMessage: '切到分镜 1');

    expect(result.session.activeShotId, created.shots.first.id);
    expect(result.session.messages.last.role, ChatRole.system);
    expect(result.session.messages.last.content, '已切换到第 1 分镜「分镜 1」');

    // 目标与当前相同：不追加。
    final repeated = _FakeModel([
      _toolResult([
        _call('goto_shot', {'shot_ref': '1'}),
      ]),
      _textResult('当前就是第 1 分镜。'),
    ]);
    final unchanged = await orchestrator(repeated)
        .run(session: result.session, userMessage: '切到分镜 1');
    expect(
      unchanged.session.messages.where((item) => item.role == ChatRole.system),
      hasLength(1),
    );

    // 分镜不存在导致失败：不追加。
    final failed = _FakeModel([
      _toolResult([
        _call('goto_shot', {'shot_ref': '99'}),
      ]),
      _textResult('没有第 99 分镜。'),
    ]);
    final missing = await orchestrator(failed)
        .run(session: result.session, userMessage: '切到分镜 99');
    expect(
      missing.session.messages.where((item) => item.role == ChatRole.system),
      hasLength(1),
    );
  });

  test('模型输出 cell 时按行列格中心移动', () async {
    final session = await _createSession(storage, withActor: true);
    final model = _FakeModel([
      _toolResult([
        _call('move_actor', {
          'actor': 'A',
          'target': {
            'cell': {'column': 3, 'row': 1},
          },
        }),
      ]),
      _textResult('已移动到第 3 列第 1 行。'),
    ]);

    final result = await orchestrator(model)
        .run(session: session, userMessage: '把 A 放到第 3 列第 1 行');
    final actor = result.session.shots.single.stageState.actors.single;
    expect(actor.position.x, closeTo(4, 1e-9));
    expect(actor.position.z, closeTo(3, 1e-9));
    expect(result.toolRecords.single.result.ok, isTrue);
  });

  test('模型输出 step 时按方向设置换算整格位移', () async {
    final session = await _createSession(storage, withActor: true);
    final model = _FakeModel([
      _toolResult([
        _call('move_actor', {
          'actor': 'A',
          'target': {
            'step': {'direction': 'LEFT'},
          },
        }),
      ]),
      _textResult('已向左移动一格。'),
    ]);

    final result = await orchestrator(
      model,
      direction: const DirectionPreference(leftRightReversed: true),
    ).run(session: session, userMessage: 'A 向左移动一格');
    final actor = result.session.shots.single.stageState.actors.single;
    expect(actor.position.x, closeTo(4, 1e-9));
    expect(actor.position.z, closeTo(0, 1e-9));
  });

  test('target 同时包含 cell 与 step 时返回 INVALID_ARGUMENT', () async {
    final session = await _createSession(storage, withActor: true);
    final model = _FakeModel([
      _toolResult([
        _call('move_actor', {
          'actor': 'A',
          'target': {
            'cell': {'column': 2, 'row': 2},
            'step': {'direction': 'LEFT'},
          },
        }),
      ]),
      _textResult('参数有误。'),
    ]);

    final result = await orchestrator(model)
        .run(session: session, userMessage: '把 A 移到中间');
    expect(result.toolRecords.single.result.ok, isFalse);
    expect(result.toolRecords.single.result.error!.code, 'INVALID_ARGUMENT');
  });

  test('复合方向拆成两次 step：前后反转时右前执行右移和后移', () async {
    var session = await _createSession(storage, withActor: true);
    final moved = StageToolService().moveActor(
      session.shots.single.stageState,
      actor: 'A',
      target: const MoveTarget.cell(column: 1, row: 1),
    );
    expect(moved.result.ok, isTrue);
    session = await SessionManager(storage).updateStageState(
      session,
      moved.state,
    );
    await SessionManager(storage).save(session);

    final model = _FakeModel([
      _toolResult([
        _call('move_actor', {
          'actor': 'A',
          'target': {
            'step': {'direction': 'RIGHT'},
          },
        }, 'call_right'),
        _call('move_actor', {
          'actor': 'A',
          'target': {
            'step': {'direction': 'FRONT'},
          },
        }, 'call_front'),
      ]),
      _textResult('已向右前方移动一格。'),
    ]);

    final result = await orchestrator(
      model,
      direction: const DirectionPreference(frontBackReversed: true),
    ).run(session: session, userMessage: 'A 往右前走一格');
    final actor = result.session.shots.single.stageState.actors.single;
    expect(actor.position.x, closeTo(0, 1e-9));
    expect(actor.position.z, closeTo(0, 1e-9));
  });

  test('系统提示包含舞台格数、方向映射与 step 语义', () async {
    final session = await _createSession(storage);
    final model = _FakeModel([_textResult('好的')]);
    await orchestrator(
      model,
      stageLengthCells: 8,
      stageWidthCells: 4,
      direction: const DirectionPreference(leftRightReversed: true),
    ).run(session: session, userMessage: '你好');

    final system = model.requests.first.first['content'] as String;
    expect(system, contains('8 列 × 4 行'));
    expect(system, contains('左前→DSR'));
    expect(system, contains('step.direction'));
    expect(system, contains('不要自行按设置反转'));
    expect(system, contains('复合方向'));
    expect(system, contains('两次 step'));
    expect(system, contains('不要省略任一分量'));
  });

  test('聊天中的方向设置修改请求不调用模型并提示去设置页', () async {
    final session = await _createSession(storage, withActor: true);
    final model = _FakeModel([_textResult('不应调用模型')]);

    final result = await orchestrator(model)
        .run(session: session, userMessage: '把左右反转打开');
    expect(result.status, AgentRunStatus.clarification);
    expect(result.text, contains('设置'));
    expect(model.requests, isEmpty);
    expect(result.session.shots, session.shots);
  });

  test('规则兜底按方向设置解释九宫格方位词', () {
    final calls = AgentRuleParser(
      direction: const DirectionPreference(leftRightReversed: true),
    ).parse('把A移到左前');
    expect(calls, isNotNull);
    expect(calls!.single.name, 'move_actor');
    final target = calls.single.arguments['target'] as Map;
    expect(target['area'], 'DSR');
  });

  test('聊天设置姿态与平台', () async {
    final session = await _createSession(storage, withActor: true);
    final model = _FakeModel([
      _toolResult([
        _call('set_actor_pose', {
          'actors': ['A'],
          'pose': 'KNEELING_ONE_KNEE',
        }),
        _call('set_actor_platform', {
          'actors': ['A'],
          'heightM': 0.5,
        }),
      ]),
      _textResult('已让 A 单膝跪地并站在 0.5m 平台上。'),
    ]);
    final result = await orchestrator(model).run(
      session: session,
      userMessage: '让 A 蹲下并站在 0.5m 高',
    );
    final actor = result.session.shots.single.stageState.actors.single;
    expect(actor.pose, ActorPose.kneelingOneKnee);
    expect(actor.platformHeightM, 0.5);
    expect(actor.platformGroupId, isNotNull);
  });

  test('聊天批量设置身高与颜色并同步角色档案', () async {
    final session = await _createSession(storage, withActor: true);
    final model = _FakeModel([
      _toolResult([
        _call('set_actor_height', {
          'actors': ['A'],
          'height_tier': 'MAN_180',
        }),
        _call('set_actor_color', {
          'actors': ['A'],
          'color': '红',
        }),
      ]),
      _textResult('已更新 A 的身高与颜色。'),
    ]);
    final result = await orchestrator(model).run(
      session: session,
      userMessage: '把 A 改成成男和红色',
    );
    final actor = result.session.shots.single.stageState.actors.single;
    expect(actor.heightTier, HeightTier.man180);
    expect(actor.color, '#E4572E');

    final project = await storage.loadProject(result.session.projectId);
    expect(project.characters, hasLength(1));
    expect(project.characters.single.heightTier, HeightTier.man180);
    expect(project.characters.single.color, '#E4572E');
  });

  test('聊天工具 schema 暴露姿态、平台、身高与颜色', () {
    for (final name in [
      'set_actor_pose',
      'set_actor_platform',
      'set_actor_height',
      'set_actor_color',
    ]) {
      expect(findAgentTool(name), isNotNull);
    }
    final pose = findAgentTool('set_actor_pose')!;
    expect(
      validateAgentToolArguments(pose, {
        'actors': ['A'],
        'pose': 'UNKNOWN',
      }),
      isNotEmpty,
    );
  });

  test('聊天无法识别颜色时澄清且不修改角色', () async {
    final session = await _createSession(storage, withActor: true);
    final model = _FakeModel([
      _toolResult([
        _call('set_actor_color', {
          'actors': ['A'],
          'color': '不存在色',
        }),
      ]),
    ]);
    final result = await orchestrator(model).run(
      session: session,
      userMessage: '把 A 改成不存在色',
    );
    expect(result.status, AgentRunStatus.clarification);
    expect(
      result.session.shots.single.stageState.actors.single.color,
      '#E4572E',
    );
  });

  test('move_actor schema 暴露 cell/step 并校验参数', () {
    final definition = findAgentTool('move_actor')!;
    final parameters = definition.parameters['properties'] as Map;
    final target = (parameters['target'] as Map)['properties'] as Map;
    expect(target.keys, containsAll(['area', 'point', 'delta', 'cell', 'step']));
    expect(
      validateAgentToolArguments(definition, {
        'actor': 'A',
        'target': {
          'cell': {'column': 1, 'row': 2},
        },
      }),
      isEmpty,
    );
    expect(
      validateAgentToolArguments(definition, {
        'actor': 'A',
        'target': {
          'step': {'direction': 'UP'},
        },
      }),
      isNotEmpty,
    );
  });
}

Future<Session> _createSession(
  JsonStorage storage, {
  bool withActor = false,
}) async {
  final project = await ProjectManager(storage).createProject('Agent 项目');
  var session = await storage.loadSession(project.activeSessionId);
  if (!withActor) {
    return session;
  }
  final placed = StageToolService().placeActors(
    session.shots.single.stageState,
    actors: const ['A'],
  );
  session = await SessionManager(storage)
      .updateStageState(session, placed.state);
  // v0.2：updateStageState 是纯函数，需显式保存才能把演员基线落到磁盘。
  await SessionManager(storage).save(session);
  return session;
}

ToolInvocation _call(
  String name,
  Map<String, dynamic> arguments, [
  String id = 'call_1',
]) {
  return ToolInvocation(
    id: id,
    name: name,
    argumentsJson: jsonEncode(arguments),
  );
}

ChatCompletionResult _toolResult(List<ToolInvocation> calls) {
  return ChatCompletionResult(
    content: '',
    toolCalls: calls,
    finishReason: 'tool_calls',
  );
}

ChatCompletionResult _textResult(String text) {
  return ChatCompletionResult(
    content: text,
    toolCalls: const [],
    finishReason: 'stop',
  );
}

class _FakeModel implements AgentModelClient {
  _FakeModel(this.responses);

  final List<Object> responses;
  final List<List<Map<String, dynamic>>> requests = [];
  List<Map<String, dynamic>>? toolSchemas;
  int _index = 0;

  @override
  Future<ChatCompletionResult> complete({
    required List<Map<String, dynamic>> messages,
    List<Map<String, dynamic>>? tools,
    bool stream = false,
    void Function(String delta)? onTextDelta,
  }) async {
    requests.add([
      for (final message in messages) Map<String, dynamic>.from(message),
    ]);
    toolSchemas = tools;
    final response =
        responses[_index < responses.length ? _index : responses.length - 1];
    _index++;
    if (response is Exception) {
      throw response;
    }
    return response as ChatCompletionResult;
  }
}
