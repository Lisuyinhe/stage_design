import 'dart:convert';
import 'dart:io';

import 'package:stage_design/ai/deepseek_client.dart';
import 'package:stage_design/ai/deepseek_config.dart';
import 'package:stage_design/domain/actor_pose.dart';
import 'package:stage_design/domain/height_tier.dart';
import 'package:stage_design/domain/pose_preset.dart';

/// 姿态编辑 AI 助手的执行结果。
class PoseAiResult {
  const PoseAiResult({required this.table, required this.text});

  final PosePresetTable table;
  final String text;
}

/// 使用与主应用相同的 DeepSeek 客户端与模型，提供一个姿态调整工具。
class PoseAiAgent {
  PoseAiAgent([this._client]);

  AgentModelClient? _client;

  AgentModelClient _resolveClient() {
    return _client ??= DeepSeekClient(DeepSeekConfig.fromEnvironment());
  }

  Future<PoseAiResult> adjust({
    required String message,
    required ActorPose pose,
    required HeightTier tier,
    required PosePresetTable table,
  }) async {
    final client = _resolveClient();
    final parameters = table.forPose(pose, tier);
    final guide = await _loadGuide();
    final messages = <Map<String, dynamic>>[
      {
        'role': 'system',
        'content': _systemPrompt(pose, tier, parameters, guide),
      },
      {'role': 'user', 'content': message},
    ];
    var nextTable = table;
    var changed = false;
    var lastText = '';

    for (var round = 0; round < 4; round++) {
      final response = await client.complete(
        messages: messages,
        tools: [_toolDefinition],
      );
      if (response.content.trim().isNotEmpty) {
        lastText = response.content.trim();
      }
      if (response.toolCalls.isEmpty) {
        break;
      }
      messages.add({
        'role': 'assistant',
        'content': response.content,
        'tool_calls': [
          for (final call in response.toolCalls)
            {
              'id': call.id,
              'type': 'function',
              'function': {
                'name': call.name,
                'arguments': call.argumentsJson,
              },
            },
        ],
      });
      for (final call in response.toolCalls) {
        if (call.name != 'set_pose_joints') {
          messages.add({
            'role': 'tool',
            'tool_call_id': call.id,
            'content': jsonEncode({
              'ok': false,
              'error': '未知工具：${call.name}',
            }),
          });
          continue;
        }
        final applied = _applyJoints(
          nextTable,
          pose,
          tier,
          call.argumentsJson,
        );
        if (applied == null) {
          messages.add({
            'role': 'tool',
            'tool_call_id': call.id,
            'content': jsonEncode({
              'ok': false,
              'error': '关节参数无效；请使用关节名与 rx/ry/rz 数值。',
            }),
          });
          continue;
        }
        nextTable = applied;
        changed = true;
        messages.add({
          'role': 'tool',
          'tool_call_id': call.id,
          'content': jsonEncode({'ok': true}),
        });
      }
    }

    return PoseAiResult(
      table: nextTable,
      text: lastText.isEmpty
          ? (changed ? '已按你的描述调整姿态。' : '我没有生成可用的调整。请说得更具体一些。')
          : lastText,
    );
  }

  PosePresetTable? _applyJoints(
    PosePresetTable table,
    ActorPose pose,
    HeightTier tier,
    String rawArguments,
  ) {
    final Object? decoded;
    try {
      decoded = jsonDecode(rawArguments);
    } on FormatException {
      return null;
    }
    if (decoded is! Map) {
      return null;
    }
    final rawJoints = decoded['joints'];
    if (rawJoints is! List) {
      return null;
    }
    var parameters = table.forPose(pose, tier);
    var valid = false;
    for (final item in rawJoints) {
      if (item is! Map) {
        continue;
      }
      final name = item['joint'];
      PoseJoint? joint;
      for (final candidate in PoseJoint.values) {
        if (candidate.name == name) {
          joint = candidate;
          break;
        }
      }
      if (joint == null) {
        continue;
      }
      final current = parameters.joint(joint);
      double? read(String key) {
        final value = item[key];
        return value is num && value.isFinite ? value.toDouble() : null;
      }

      final rx = read('rx');
      final ry = read('ry');
      final rz = read('rz');
      if (rx == null && ry == null && rz == null) {
        continue;
      }
      parameters = parameters.withJoint(
        joint,
        current.copyWith(rx: rx, ry: ry, rz: rz),
      );
      valid = true;
    }
    if (!valid) {
      return null;
    }
    return table.withPose(pose, tier, parameters);
  }

  Future<String> _loadGuide() async {
    try {
      final file = File(
        'skills/pose-agent-parameter-guide/parameter-guide.md',
      );
      if (await file.exists()) {
        return await file.readAsString();
      }
    } catch (_) {
      // 开发者工具允许在没有知识库时继续工作。
    }
    return '';
  }

  String _systemPrompt(
    ActorPose pose,
    HeightTier tier,
    PoseParameters parameters,
    String guide,
  ) {
    final jointHelp = [
      for (final joint in PoseJoint.values)
        '${joint.name}（${joint.label}）: ${parameters.joint(joint).toJson()}',
    ].join('\n');
    final guideBlock = guide.trim().isEmpty
        ? ''
        : '\n以下是开发者的姿态参数经验知识，请优先遵循：\n$guide\n';
    return '''
你是舞台角色的姿态编辑助手。当前正在编辑的体型是 ${tier.label}（${tier.wireValue}），姿态是 ${pose.label}（${pose.wireValue}）。
你只能通过 set_pose_joints 工具调整当前姿态的关节旋转，单位为度；不要修改体型、姿态名称或位置。
可用关节及当前值：
$jointHelp
$guideBlock
规则：
- 先理解用户想要的姿态，再给出少量、合理的关节调整；
- 所有参数为 0 是完全直立的基准姿态；
- X 是前后弯曲，Y 是纵向扭转，Z 是左右侧摆；左右肢体可分别用 left/right 关节名；
- 只调用工具，不要输出 JSON 参数给用户；最终用一句话说明你调整了什么；
- 如果用户要求“坐/跪/站”等大幅动作，请组合胯、大腿根、膝、肩、肘等关节；
- 当前姿态高度与地面接触由骨架自动计算，不要尝试修改根节点。
''';
  }

  static const Map<String, dynamic> _toolDefinition = {
    'type': 'function',
    'function': {
      'name': 'set_pose_joints',
      'description': '调整当前姿态的关节旋转角度（度）。每项包含关节名和 rx/ry/rz，未给出的轴保持原值。',
      'parameters': {
        'type': 'object',
        'properties': {
          'joints': {
            'type': 'array',
            'items': {
              'type': 'object',
              'properties': {
                'joint': {
                  'type': 'string',
                  'enum': [
                    'neck',
                    'hip',
                    'leftShoulder',
                    'rightShoulder',
                    'leftElbow',
                    'rightElbow',
                    'leftWrist',
                    'rightWrist',
                    'leftThigh',
                    'rightThigh',
                    'leftKnee',
                    'rightKnee',
                    'leftAnkle',
                    'rightAnkle',
                  ],
                },
                'rx': {'type': 'number'},
                'ry': {'type': 'number'},
                'rz': {'type': 'number'},
              },
              'required': ['joint'],
              'additionalProperties': false,
            },
          },
        },
        'required': ['joints'],
        'additionalProperties': false,
      },
    },
  };
}
