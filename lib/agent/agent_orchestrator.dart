import 'dart:convert';

import '../ai/deepseek_client.dart';
import '../data/json_storage.dart';
import '../domain/app_settings.dart';
import '../domain/actor.dart';
import '../domain/actor_pose.dart';
import '../domain/camera_state.dart';
import '../domain/chat_message.dart';
import '../domain/color_utils.dart';
import '../domain/height_tier.dart';
import '../domain/id_generator.dart';
import '../domain/position2d.dart';
import '../domain/session.dart';
import '../domain/shot.dart';
import '../domain/stage_geometry.dart';
import '../domain/stage_state.dart';
import '../export/save_path_picker.dart';
import '../export/storyboard_table.dart';
import '../project_manager.dart';
import '../session_manager.dart';
import '../tools/export_tools.dart';
import '../tools/shot_tools.dart';
import '../tools/stage_tools.dart';
import '../undo_manager.dart';
import 'agent_context.dart';
import 'rule_parser.dart';
import 'tool_schemas.dart';

/// 编排器运行的最终状态。
enum AgentRunStatus {
  completed,
  rolledBack,
  clarification,
  roundLimit,
  interrupted,
  failed,
}

/// 一次工具调用的记录，供聊天界面折叠展示。
class AgentToolRecord {
  const AgentToolRecord({
    required this.name,
    required this.arguments,
    required this.result,
  });

  final String name;
  final Map<String, dynamic> arguments;
  final ToolResult result;
}

/// 一轮用户指令的执行结果。
class AgentRun {
  const AgentRun({
    required this.session,
    required this.text,
    required this.status,
    this.toolRecords = const [],
    this.error,
  });

  final Session session;
  final String text;
  final AgentRunStatus status;
  final List<AgentToolRecord> toolRecords;
  final ToolError? error;
}

/// 极简 Agent 编排器：上下文构建、工具循环、参数校验、规则兜底、回滚与轮次上限。
class AgentOrchestrator {
  AgentOrchestrator({
    required this.client,
    required this.storage,
    required this.undo,
    required this.stageTools,
    required this.shotTools,
    required this.exporter,
    required this.chooseSavePath,
    this.stageLengthCells = defaultStageLengthCells,
    this.stageWidthCells = defaultStageWidthCells,
    this.direction = DirectionPreference.defaults,
    AgentContextBuilder? contextBuilder,
    AgentRuleParser? ruleParser,
    this.maxRounds = 10,
    this.maxCorrections = 2,
  }) : contextBuilder =
           contextBuilder ??
           AgentContextBuilder(
             stageLengthCells: stageLengthCells,
             stageWidthCells: stageWidthCells,
             direction: direction,
           ),
       ruleParser = ruleParser ?? AgentRuleParser(direction: direction),
       sessionManager = SessionManager(storage);

  final AgentModelClient client;
  final JsonStorage storage;
  final UndoManager undo;
  final StageToolService stageTools;
  final ShotToolService shotTools;
  final ExportToolService exporter;

  /// 导出时用于选择保存位置的系统对话框。
  final SavePathPicker chooseSavePath;
  final int stageLengthCells;
  final int stageWidthCells;
  final DirectionPreference direction;
  final AgentContextBuilder contextBuilder;
  final AgentRuleParser ruleParser;
  final SessionManager sessionManager;
  final int maxRounds;
  final int maxCorrections;

  Future<AgentRun> run({
    required Session session,
    required String userMessage,
    void Function(String delta)? onTextDelta,
  }) async {
    if (_directionSettingRequest.hasMatch(userMessage)) {
      return AgentRun(
        session: session,
        text: '左右/前后反转请在项目列表的「设置」页调整，聊天中不能修改。',
        status: AgentRunStatus.clarification,
      );
    }
    final begin = undo.beginSequence(session);
    if (!begin.ok) {
      return AgentRun(
        session: session,
        text: begin.error!.message,
        status: AgentRunStatus.failed,
        error: begin.error,
      );
    }

    final messages = contextBuilder.build(
      session: session,
      userMessage: userMessage,
    );
    final tools = [
      for (final definition in agentToolDefinitions) definition.toOpenAiJson(),
    ];
    final records = <AgentToolRecord>[];
    var current = session;
    var rounds = 0;
    var corrections = 0;

    while (true) {
      if (rounds >= maxRounds) {
        undo.commitSequence();
        return AgentRun(
          session: current,
          text: '指令较复杂，请分步描述',
          status: AgentRunStatus.roundLimit,
          toolRecords: records,
        );
      }
      rounds++;

      final ChatCompletionResult response;
      try {
        response = await client.complete(
          messages: messages,
          tools: tools,
          stream: true,
          onTextDelta: onTextDelta,
        );
      } on StreamInterruptedException catch (error) {
        final restored = await undo.rollbackSequence(current);
        return AgentRun(
          session: restored.session,
          text: error.partialText,
          status: AgentRunStatus.interrupted,
          toolRecords: records,
          error: ToolError('STREAM_INTERRUPTED', error.message),
        );
      } on DeepSeekException catch (error) {
        final restored = await undo.rollbackSequence(current);
        return AgentRun(
          session: restored.session,
          text: error.message,
          status: AgentRunStatus.failed,
          toolRecords: records,
          error: ToolError(error.code, error.message),
        );
      }

      if (response.toolCalls.isEmpty) {
        undo.commitSequence();
        return AgentRun(
          session: current,
          text: response.content,
          status: AgentRunStatus.completed,
          toolRecords: records,
        );
      }

      messages.add({
        'role': 'assistant',
        'content': response.content,
        'tool_calls': [
          for (final call in response.toolCalls)
            {
              'id': call.id,
              'type': 'function',
              'function': {'name': call.name, 'arguments': call.argumentsJson},
            },
        ],
      });

      for (final call in response.toolCalls) {
        final prepared = _prepareArguments(call);
        ToolResult result;
        if (prepared.error != null) {
          result = ToolResult.failure(prepared.error!);
        } else {
          final execution = await _execute(
            call.name,
            prepared.arguments,
            current,
            userConfirmed: _isDeleteConfirmation(userMessage),
          );
          current = execution.session;
          result = execution.result;
        }

        records.add(
          AgentToolRecord(
            name: call.name,
            arguments: prepared.arguments,
            result: result,
          ),
        );
        messages.add({
          'role': 'tool',
          'tool_call_id': call.id,
          'content': jsonEncode(result.toJson()),
        });

        if (result.ok) {
          continue;
        }

        final error = result.error!;
        final definition = findAgentTool(call.name);
        if (error.code == ShotToolCodes.confirmationRequired) {
          undo.commitSequence();
          return AgentRun(
            session: current,
            text: error.message,
            status: AgentRunStatus.clarification,
            toolRecords: records,
            error: error,
          );
        }
        if (error.code == ShotToolCodes.ambiguousShotReference) {
          final restored = await undo.rollbackSequence(current);
          return AgentRun(
            session: restored.session,
            text: error.message,
            status: AgentRunStatus.clarification,
            toolRecords: records,
            error: error,
          );
        }
        if (definition != null && definition.optional) {
          continue;
        }

        corrections++;
        if (corrections > maxCorrections) {
          final fallback = await _ruleFallback(
            userMessage: userMessage,
            current: current,
            records: records,
            messages: messages,
            error: error,
          );
          final finished = fallback.run;
          if (finished != null) {
            return finished;
          }
          current = fallback.session!;
          corrections = 0;
        }
        break;
      }
    }
  }

  _PreparedCall _prepareArguments(ToolInvocation call) {
    final definition = findAgentTool(call.name);
    if (definition == null) {
      return _PreparedCall(
        const {},
        ToolError('UNKNOWN_TOOL', '未知工具：${call.name}'),
      );
    }
    final raw = call.argumentsJson.trim();
    if (raw.isEmpty) {
      final issues = validateAgentToolArguments(definition, const {});
      return issues.isEmpty
          ? const _PreparedCall({}, null)
          : _PreparedCall(
              const {},
              ToolError(
                'INVALID_ARGUMENT',
                issues.join('；'),
                details: {'issues': issues},
              ),
            );
    }
    final Object? decoded;
    try {
      decoded = jsonDecode(raw);
    } on FormatException {
      return _PreparedCall(
        const {},
        const ToolError('INVALID_ARGUMENT', '工具参数不是合法 JSON'),
      );
    }
    if (decoded is! Map) {
      return _PreparedCall(
        const {},
        const ToolError('INVALID_ARGUMENT', '工具参数应为对象'),
      );
    }
    final arguments = Map<String, dynamic>.from(decoded);
    final issues = validateAgentToolArguments(definition, arguments);
    if (issues.isNotEmpty) {
      return _PreparedCall(
        arguments,
        ToolError(
          'INVALID_ARGUMENT',
          issues.join('；'),
          details: {'issues': issues},
        ),
      );
    }
    return _PreparedCall(arguments, null);
  }

  /// 兜底失败时返回结束结果；兜底成功时返回继续循环所需的会话。
  Future<_FallbackOutcome> _ruleFallback({
    required String userMessage,
    required Session current,
    required List<AgentToolRecord> records,
    required List<Map<String, dynamic>> messages,
    required ToolError error,
  }) async {
    final calls = ruleParser.parse(userMessage);
    if (calls == null || calls.isEmpty) {
      final restored = await undo.rollbackSequence(current);
      return _FallbackOutcome.finished(
        AgentRun(
          session: restored.session,
          text: '${error.message}。请说明具体要操作的对象或位置。',
          status: AgentRunStatus.clarification,
          toolRecords: records,
          error: error,
        ),
      );
    }

    var working = current;
    String? ruleError;
    for (final call in calls) {
      final definition = findAgentTool(call.name);
      if (definition == null) {
        ruleError = '未知工具：${call.name}';
        break;
      }
      final issues = validateAgentToolArguments(definition, call.arguments);
      if (issues.isNotEmpty) {
        ruleError = issues.join('；');
        break;
      }
      final execution = await _execute(
        call.name,
        call.arguments,
        working,
        userConfirmed: _isDeleteConfirmation(userMessage),
      );
      working = execution.session;
      records.add(
        AgentToolRecord(
          name: call.name,
          arguments: call.arguments,
          result: execution.result,
        ),
      );
      if (!execution.result.ok) {
        ruleError = execution.result.error!.message;
        break;
      }
    }

    if (ruleError != null) {
      final restored = await undo.rollbackSequence(working);
      return _FallbackOutcome.finished(
        AgentRun(
          session: restored.session,
          text: '$ruleError。请补充具体信息。',
          status: AgentRunStatus.clarification,
          toolRecords: records,
          error: error,
        ),
      );
    }

    messages.add({
      'role': 'system',
      'content': '本地规则已执行兜底操作，请根据工具结果用一句话说明，不要重复执行。',
    });
    return _FallbackOutcome.resumed(working);
  }

  Future<_Execution> _execute(
    String name,
    Map<String, dynamic> arguments,
    Session current, {
    required bool userConfirmed,
  }) async {
    final state = _activeShot(current).stageState;
    try {
      switch (name) {
        case 'get_stage_state':
          return _Execution(current, stageTools.getStageState(state));
        case 'get_actor_list':
          return _Execution(current, stageTools.getActorList(state));
        case 'get_camera_state':
          return _Execution(current, stageTools.getCameraState(state));
        case 'get_shot_list':
          return _Execution(current, stageTools.getShotList(current));
        case 'place_actors':
          final outcome = stageTools.placeActors(
            state,
            actors: _stringList(arguments, 'actors') ?? const [],
            formation: _enumOr(
              arguments['formation'],
              Formation.fromWire,
              Formation.horizontalLine,
            ),
            anchor: _enumOr(
              arguments['anchor'],
              StageArea.fromWire,
              StageArea.center,
            ),
            spacingM: _double(arguments, 'spacing_m') ?? defaultSpacingM,
            facingDeg: _double(arguments, 'facing') ?? 0,
          );
          return _Execution(
            await _applyStage(current, outcome),
            outcome.result,
          );
        case 'move_actor':
          final outcome = stageTools.moveActor(
            state,
            actor: arguments['actor'] as String,
            target: _parseMoveTarget(arguments['target'] as Map),
            facingDeg: _double(arguments, 'facing'),
          );
          return _Execution(
            await _applyStage(current, outcome),
            outcome.result,
          );
        case 'move_actors':
          final outcome = stageTools.moveActors(
            state,
            actors: (arguments['actors'] as List)
                .map((value) => value.toString())
                .toList(growable: false),
            target: _parseMoveTarget(arguments['target'] as Map),
            facingDeg: _double(arguments, 'facing'),
          );
          return _Execution(
            await _applyStage(current, outcome),
            outcome.result,
          );
        case 'face_actor':
          final outcome = stageTools.faceActor(
            state,
            actor: arguments['actor'] as String,
            facingDeg: _double(arguments, 'facing'),
            towardActor: arguments['toward_actor'] as String?,
          );
          return _Execution(
            await _applyStage(current, outcome),
            outcome.result,
          );
        case 'set_actor_pose':
          final outcome = stageTools.setActorPose(
            state,
            actors: _stringList(arguments, 'actors') ?? const [],
            pose: ActorPose.fromWire(arguments['pose']),
          );
          return _Execution(
            await _applyStage(current, outcome),
            outcome.result,
          );
        case 'set_actor_platform':
          final height = _double(arguments, 'heightM') ?? -1;
          final outcome = stageTools.setActorPlatform(
            state,
            actors: _stringList(arguments, 'actors') ?? const [],
            heightM: height,
            smooth: arguments['smooth'] as bool? ?? false,
            connected: arguments['connect'] as bool? ?? false,
          );
          return _Execution(
            await _applyStage(current, outcome),
            outcome.result,
          );
        case 'set_actor_height':
          return await _updateCharacterProfile(
            current,
            actors: _stringList(arguments, 'actors') ?? const [],
            heightTier: HeightTier.tryParse(
              arguments['height_tier'] as String? ?? '',
            ),
          );
        case 'set_actor_color':
          return await _updateCharacterProfile(
            current,
            actors: _stringList(arguments, 'actors') ?? const [],
            color: resolveActorColor(
              arguments['color'] as String? ?? '',
            ),
          );
        case 'clear_stage':
          final outcome = stageTools.clearStage(state);
          return _Execution(
            await _applyStage(current, outcome),
            outcome.result,
          );
        case 'set_view':
          final outcome = stageTools.setView(
            state,
            view: ViewMode.fromWire(arguments['view'] as String),
          );
          return _Execution(
            await _applyStage(current, outcome),
            outcome.result,
          );
        case 'set_camera':
          final target = arguments['target'];
          final targetMap = target is Map ? target : const {};
          final outcome = stageTools.setCamera(
            state,
            actorLabels: _stringList(targetMap, 'actor_labels'),
            allActors: targetMap['all_actors'] == true,
            stageTarget: targetMap['stage'] == true,
            framing: _optionalEnum(
              arguments['framing'],
              CameraFraming.fromWire,
            ),
            angle: _optionalEnum(arguments['angle'], CameraAngle.fromWire),
            pitchDeg: _double(arguments, 'pitch_deg'),
            yawDeg: _double(arguments, 'yaw_deg'),
            distanceM: _double(arguments, 'distance_m'),
            fovDeg: _double(arguments, 'fov_deg'),
            follow: arguments['follow'] as bool?,
          );
          return _Execution(
            await _applyStage(current, outcome),
            outcome.result,
          );
        case 'refresh_view':
          return _Execution(current, stageTools.refreshView(state));
        case 'create_shot':
          final outcome = await shotTools.createShot(
            current,
            title: arguments['title'] as String?,
            note: arguments['note'] as String? ?? '',
            insertAfter: arguments['insert_after']?.toString(),
            copyState: arguments['copy_state'] as bool? ?? true,
          );
          return _Execution(outcome.session, outcome.result);
        case 'update_shot':
          final outcome = await shotTools.updateShot(
            current,
            shotRef: arguments['shot_ref']?.toString(),
            title: arguments['title'] as String?,
            note: arguments['note'] as String?,
          );
          return _Execution(outcome.session, outcome.result);
        case 'delete_shot':
          final outcome = await shotTools.deleteShot(
            current,
            shotRef: arguments['shot_ref'].toString(),
            confirmed: userConfirmed,
          );
          return _Execution(outcome.session, outcome.result);
        case 'goto_shot':
          // 切换确认消息由程序生成：仅当切换成功且激活分镜发生变化时追加（B-69）。
          final before = current.activeShotId;
          final outcome = await shotTools.gotoShot(
            current,
            shotRef: arguments['shot_ref'].toString(),
          );
          var updated = outcome.session;
          if (outcome.result.ok && updated.activeShotId != before) {
            final target = updated.shots.firstWhere(
              (shot) => shot.id == updated.activeShotId,
            );
            updated = await sessionManager.appendMessages(updated, [
              ChatMessage(
                id: newId('msg'),
                role: ChatRole.system,
                type: 'text',
                content: '已切换到第 ${target.orderIndex} 分镜「${target.title}」',
                createdAt: DateTime.now(),
              ),
            ]);
          }
          return _Execution(updated, outcome.result);
        case 'reorder_shot':
          final outcome = await shotTools.reorderShot(
            current,
            shotRef: arguments['shot_ref'].toString(),
            toPosition: (arguments['to_position'] as num).toInt(),
          );
          return _Execution(outcome.session, outcome.result);
        case 'copy_stage_state':
          final outcome = await shotTools.copyStageState(
            current,
            targetRef: arguments['target_ref'].toString(),
            sourceRef: arguments['source_ref'].toString(),
          );
          return _Execution(outcome.session, outcome.result);
        case 'export_storyboard':
          final format = (arguments['format'] as String? ?? 'XLSX')
              .toUpperCase();
          final generated = exporter.buildStoryboard(
            current,
            format: format,
            range: arguments['range'] == 'ACTIVE'
                ? StoryboardExportRange.active
                : StoryboardExportRange.all,
            includeThumbnail: arguments['include_thumbnail'] as bool? ?? true,
            includeNote: arguments['include_note'] as bool? ?? true,
          );
          if (!generated.result.ok) {
            return _Execution(current, generated.result);
          }
          final path = await chooseSavePath(
            suggestedName: generated.defaultFileName!,
            extension: format.toLowerCase(),
            typeLabel: '$format 文件',
          );
          if (path == null) {
            return _Execution(
              current,
              ToolResult.failure(
                const ToolError(ExportToolCodes.cancelled, '用户取消了导出'),
              ),
            );
          }
          final written = await exporter.writeTo(generated, path);
          return _Execution(current, written.result);
        default:
          return _Execution(
            current,
            ToolResult.failure(ToolError('UNKNOWN_TOOL', '未知工具：$name')),
          );
      }
    } on FormatException catch (error) {
      return _Execution(
        current,
        ToolResult.failure(ToolError('INVALID_ARGUMENT', error.message)),
      );
    } on StorageException catch (error) {
      return _Execution(
        current,
        ToolResult.failure(ToolError('STORAGE_FAILED', error.message)),
      );
    }
  }

  Future<Session> _applyStage(Session session, StageToolOutcome outcome) async {
    if (!outcome.result.ok) {
      return session;
    }
    return sessionManager.updateStageState(session, outcome.state);
  }

  Future<_Execution> _updateCharacterProfile(
    Session current, {
    required List<String> actors,
    HeightTier? heightTier,
    String? color,
  }) async {
    if (actors.isEmpty) {
      return _Execution(
        current,
        ToolResult.failure(
          const ToolError('INVALID_ARGUMENT', '请指定至少一个角色'),
        ),
      );
    }
    if (heightTier == null && color == null) {
      return _Execution(
        current,
        ToolResult.failure(
          const ToolError('INVALID_ARGUMENT', '身高档或颜色无效'),
        ),
      );
    }
    final state = _activeShot(current).stageState;
    final ids = <String>[];
    final missing = <String>[];
    for (final reference in actors) {
      Actor? actor;
      for (final item in state.actors) {
        if (item.label == reference || item.id == reference) {
          actor = item;
          break;
        }
      }
      if (actor == null) {
        missing.add(reference);
      } else {
        ids.add(actor.id);
      }
    }
    if (missing.isNotEmpty) {
      return _Execution(
        current,
        ToolResult.failure(
          ToolError(
            'ACTOR_NOT_FOUND',
            '未找到演员：${missing.join('、')}',
          ),
        ),
      );
    }
    try {
      final project = await storage.loadProject(current.projectId);
      final manager = ProjectManager(storage);
      var updatedProject = project;
      var updatedSession = current;
      for (final id in ids) {
        final updated = manager.updateCharacter(
          updatedProject,
          updatedSession,
          actorId: id,
          heightTier: heightTier,
          color: color,
        );
        updatedProject = updated.project;
        updatedSession = updated.session;
      }
      await storage.saveProject(updatedProject);
      final data = <String, dynamic>{'actors': actors};
      if (heightTier != null) {
        data['heightTier'] = heightTier.wireValue;
      }
      if (color != null) {
        data['color'] = color;
      }
      return _Execution(
        updatedSession,
        ToolResult.success(data: data),
      );
    } on StorageException catch (error) {
      return _Execution(
        current,
        ToolResult.failure(ToolError('STORAGE_FAILED', error.message)),
      );
    }
  }

  /// 聊天中的方向设置修改请求不执行，提示去设置页（B-91）。
  static final RegExp _directionSettingRequest = RegExp(
    r'(左右|前后).{0,6}(反转|反向|交换|设置|定义|改)|'
    r'(反转|交换).{0,6}(左右|前后)|方向(设置|定义).{0,6}(改|换)',
  );

  /// 删除确认只能由用户消息决定，避免模型自行把动作标成已确认。
  static final RegExp _deleteConfirmation = RegExp(
    r'^\s*(确认|确定|是的|好的)\s*[，,]?\s*(删除|删掉)?',
  );

  bool _isDeleteConfirmation(String message) =>
      _deleteConfirmation.hasMatch(message);

  MoveTarget _parseMoveTarget(Map target) {
    const keys = ['area', 'point', 'delta', 'cell', 'step'];
    final present = keys.where(target.containsKey).toList(growable: false);
    if (present.length != 1) {
      throw const FormatException('target 必须且只能包含 area、point、delta、cell、step 之一');
    }
    switch (present.single) {
      case 'area':
        final area = target['area'];
        if (area is! String) {
          throw const FormatException('target.area 应为字符串');
        }
        return MoveTarget.area(StageArea.fromWire(area));
      case 'point':
        final point = target['point'];
        if (point is Map && point['x'] is num && point['z'] is num) {
          return MoveTarget.point(
            Position2D(
              x: (point['x'] as num).toDouble(),
              z: (point['z'] as num).toDouble(),
            ),
          );
        }
        throw const FormatException('target.point 需要 x 与 z 数值');
      case 'delta':
        final delta = target['delta'];
        if (delta is Map && delta['dx'] is num && delta['dz'] is num) {
          return MoveTarget.delta(
            dx: (delta['dx'] as num).toDouble(),
            dz: (delta['dz'] as num).toDouble(),
          );
        }
        throw const FormatException('target.delta 需要 dx 与 dz 数值');
      case 'cell':
        final cell = target['cell'];
        if (cell is Map && cell['column'] is int && cell['row'] is int) {
          return MoveTarget.cell(
            column: cell['column'] as int,
            row: cell['row'] as int,
          );
        }
        throw const FormatException('target.cell 需要 integer 类型的 column 与 row');
      case 'step':
        final step = target['step'];
        if (step is! Map || step['direction'] is! String) {
          throw const FormatException('target.step 需要 direction');
        }
        final countValue = step['count'];
        final count = countValue ?? 1;
        if (count is! int || count < 1) {
          throw const FormatException('target.step.count 必须是大于等于 1 的整数');
        }
        return MoveTarget.step(
          direction: StepDirection.fromWire(step['direction'] as String),
          count: count,
        );
    }
    throw const FormatException('target 不能为空');
  }

  Shot _activeShot(Session session) {
    return session.shots.firstWhere((shot) => shot.id == session.activeShotId);
  }

  List<String>? _stringList(Map arguments, String key) {
    final value = arguments[key];
    if (value is! List) {
      return null;
    }
    return [for (final item in value) item as String];
  }

  double? _double(Map arguments, String key) {
    final value = arguments[key];
    return value is num ? value.toDouble() : null;
  }

  T _enumOr<T>(Object? value, T Function(String) parse, T fallback) {
    if (value is! String) {
      return fallback;
    }
    try {
      return parse(value);
    } on FormatException {
      return fallback;
    }
  }

  T? _optionalEnum<T>(Object? value, T Function(String) parse) {
    if (value is! String) {
      return null;
    }
    return parse(value);
  }
}

class _PreparedCall {
  const _PreparedCall(this.arguments, this.error);

  final Map<String, dynamic> arguments;
  final ToolError? error;
}

class _FallbackOutcome {
  const _FallbackOutcome.finished(this.run) : session = null;

  const _FallbackOutcome.resumed(this.session) : run = null;

  final AgentRun? run;
  final Session? session;
}

class _Execution {
  const _Execution(this.session, this.result);

  final Session session;
  final ToolResult result;
}
