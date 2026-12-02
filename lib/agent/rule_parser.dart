import '../domain/app_settings.dart';
import '../domain/direction_mapping.dart';

/// 本地规则解析出的工具调用。
class AgentRuleCall {
  const AgentRuleCall(this.name, this.arguments);

  final String name;
  final Map<String, dynamic> arguments;
}

/// 模型参数修正失败后的本地规则兜底，只覆盖高频且无歧义的表达。
class AgentRuleParser {
  const AgentRuleParser({this.direction = DirectionPreference.defaults});

  final DirectionPreference direction;

  static final RegExp _clear = RegExp(r'清空(舞台|演员)|清场');
  static final RegExp _topView = RegExp(
    r'(切|切换|切到|显示|打开|看).{0,6}(顶视|俯视)|^顶视图?$',
  );
  static final RegExp _cameraView = RegExp(
    r'(切|切换|切到|显示|打开|看).{0,6}(机位|相机|透视)视图',
  );
  static final RegExp _closeUp = RegExp(
    r'(?:给|对|为)?([A-Za-z0-9]+)(?:来个|来一个|拍个|拍)?特写',
  );
  static final RegExp _move = RegExp(
    r'(?:把|将)?([A-Za-z0-9]+)(?:移动|移|放|走|挪)(?:到|至|去)'
    r'(左前|右前|前左|前右|左后|右后|后左|后右|左中|右中|中前|中后|中央|中间|正中|舞台中央)',
  );
  static final RegExp _wide = RegExp(r'(全员|所有人|全体人员).{0,4}(入镜|全景)|全景');
  static final RegExp _refreshView = RegExp(r'(更新|刷新|重绘)(视图|画面)');

  /// 无法用规则覆盖时返回 null。
  List<AgentRuleCall>? parse(String instruction) {
    if (_clear.hasMatch(instruction)) {
      return const [AgentRuleCall('clear_stage', {})];
    }
    final move = _move.firstMatch(instruction);
    if (move != null) {
      final word = move.group(2)!;
      const aliases = {
        '前左': '左前',
        '前右': '右前',
        '后左': '左后',
        '后右': '右后',
        '舞台中央': '中央',
      };
      final normalized = aliases[word] ?? word;
      final area = resolveUserArea(normalized, direction);
      if (area != null) {
        return [
          AgentRuleCall('move_actor', {
            'actor': move.group(1)!,
            'target': {'area': area.wireValue},
          }),
        ];
      }
    }
    if (_closeUp.hasMatch(instruction)) {
      final actor = _closeUp.firstMatch(instruction)!.group(1)!;
      return [
        AgentRuleCall('set_camera', {
          'target': {
            'actor_labels': [actor],
          },
          'framing': 'CLOSE_UP',
        }),
      ];
    }
    if (_wide.hasMatch(instruction)) {
      return const [
        AgentRuleCall('set_camera', {
          'target': {'all_actors': true},
          'framing': 'WIDE',
        }),
      ];
    }
    if (_refreshView.hasMatch(instruction)) {
      return const [AgentRuleCall('refresh_view', {})];
    }
    if (_topView.hasMatch(instruction)) {
      return const [
        AgentRuleCall('set_view', {'view': 'TOP'}),
      ];
    }
    if (_cameraView.hasMatch(instruction)) {
      return const [
        AgentRuleCall('set_view', {'view': 'CAMERA'}),
      ];
    }
    return null;
  }
}
