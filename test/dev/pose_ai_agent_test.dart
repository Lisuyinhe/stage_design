import 'package:flutter_test/flutter_test.dart';
import 'package:stage_design/ai/deepseek_client.dart';
import 'package:stage_design/domain/actor_pose.dart';
import 'package:stage_design/domain/height_tier.dart';
import 'package:stage_design/domain/pose_preset.dart';
import 'package:stage_design/dev/pose_ai_agent.dart';

class _FakeModel implements AgentModelClient {
  var calls = 0;
  List<Map<String, dynamic>>? lastMessages;

  @override
  Future<ChatCompletionResult> complete({
    required List<Map<String, dynamic>> messages,
    List<Map<String, dynamic>>? tools,
    bool stream = false,
    void Function(String delta)? onTextDelta,
  }) async {
    calls++;
    lastMessages = messages;
    if (calls == 1) {
      return const ChatCompletionResult(
        content: '',
        toolCalls: [
          ToolInvocation(
            id: 'call_1',
            name: 'set_pose_joints',
            argumentsJson:
                '{"joints":[{"joint":"leftShoulder","rz":30},{"joint":"leftElbow","rx":-20}]}',
          ),
        ],
      );
    }
    return const ChatCompletionResult(content: '已调整肩膀和手肘。', toolCalls: []);
  }
}

void main() {
  test('姿态 AI 使用 set_pose_joints 更新当前体型姿态', () async {
    final table = PosePresetTable({});
    final model = _FakeModel();
    final result = await PoseAiAgent(model).adjust(
      message: '左肩向外抬一点，手肘弯一点',
      pose: ActorPose.standing,
      tier: HeightTier.woman175,
      table: table,
    );
    final params = result.table.forPose(
      ActorPose.standing,
      HeightTier.woman175,
    );
    expect(params.joint(PoseJoint.leftShoulder).rz, 30);
    expect(params.joint(PoseJoint.leftElbow).rx, -20);
    expect(result.text, contains('已调整'));
    expect(
      model.lastMessages!.first['content'].toString(),
      contains('姿态参数语义指南'),
    );
  });
}
