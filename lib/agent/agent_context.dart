import '../domain/app_settings.dart';
import '../domain/chat_message.dart';
import '../domain/direction_mapping.dart';
import '../domain/session.dart';
import '../domain/shot.dart';
import '../domain/stage_geometry.dart';

/// 构建发给模型的请求消息：系统提示 + 当前分镜摘要 + 最近 6 轮对话。
class AgentContextBuilder {
  const AgentContextBuilder({
    this.maxHistoryRounds = 6,
    this.stageLengthCells = defaultStageLengthCells,
    this.stageWidthCells = defaultStageWidthCells,
    this.direction = DirectionPreference.defaults,
  });

  final int maxHistoryRounds;
  final int stageLengthCells;
  final int stageWidthCells;
  final DirectionPreference direction;

  List<Map<String, dynamic>> build({
    required Session session,
    required String userMessage,
  }) {
    return [
      {'role': ChatRole.system.wireValue, 'content': _systemPrompt(session)},
      ..._recentHistory(session),
      {'role': ChatRole.user.wireValue, 'content': userMessage},
    ];
  }

  String _systemPrompt(Session session) {
    final shot = _activeShot(session);
    final state = shot.stageState;
    final labels = state.actors.map((actor) => actor.label).join('、');
    return '你是戏剧舞台设计助手。先调用工具完成操作，再用一句话说明结果；多步指令按顺序逐条说明。'
        '涉及演员标签或分镜标题时先查询确认；不要要求用户手动拖拽，也不要把失败说成已完成。\n'
        '机位角度词义：平视用 EYE_LEVEL，俯视用 HIGH（俯角 25–45°），仰视用 LOW；'
        '只有用户明确说“顶视”“正上方俯拍”时才用 TOP_DOWN；'
        '“俯视角度”是摄像机俯视机位，不是顶视图，不要调用 set_view 切到 TOP。\n'
        '当前舞台：$stageLengthCells 列 × $stageWidthCells 行；列号沿 x 轴从左到右，行号沿 z 轴从前到后；'
        '列 1 在物理左方（x-），行 1 在物理前方（z+）；行列号是物理坐标，不受方向设置影响。\n'
        '方向设置：左右反转=${direction.leftRightReversed ? '是' : '否'}，'
        '前后反转=${direction.frontBackReversed ? '是' : '否'}；'
        '用户方位词映射：${directionMappingLines(direction).join('、')}。\n'
        'move_actor/move_actors 的 target：cell 使用物理 column/row；'
        'step.direction 填用户原话方向（LEFT/RIGHT/FRONT/BACK），不要自行按设置反转，工具会换算；'
        '复合方向词（如“右前”“左后”）必须拆成两次 step 调用，先左右、再前后；'
        '即使演员已在最前/最后一行或最左/最右列，也不要省略任一分量，是否越界由工具换算并钳制。'
        '例如前后反转开启时，“右前”仍填 RIGHT 和 FRONT，不要改成 BACK；'
        '不要计算坐标或格中心。\n'
        '角色属性工具：set_actor_pose 设置姿态（蹲下=KNEELING_ONE_KNEE、盘腿坐=SITTING_CROSS_LEGGED、站起=STANDING）；'
        'set_actor_platform 设置脚下平台（heightM 0–3，0 移除；smooth 圆形/矩形；connect 多人连接）；'
        'set_actor_height 设置身高档（小少女 GIRL_155、少年 BOY_165、成女 WOMAN_175、成男 MAN_180）；'
        'set_actor_color 批量设置颜色（命名色或 #RGB/#RRGGBB）。'
        '身高/颜色写角色档案并同步所有分镜；姿态/平台只改当前分镜。多角色颜色一次调用一个颜色。\n'
        '当前分镜摘要：第 ${shot.orderIndex} 帧「${shot.title}」；'
        '视图 ${state.viewMode.wireValue}；'
        '演员 ${labels.isEmpty ? '无' : labels}；'
        '机位 ${state.camera.framing.wireValue} / ${state.camera.angle.wireValue}。';
  }

  List<Map<String, dynamic>> _recentHistory(Session session) {
    final rounds = <List<Map<String, dynamic>>>[];
    var current = <Map<String, dynamic>>[];
    for (final message in session.messages) {
      if (message.type != 'text' || message.role == ChatRole.tool) {
        continue;
      }
      if (message.role == ChatRole.user && current.isNotEmpty) {
        rounds.add(current);
        current = [];
      }
      current.add({'role': message.role.wireValue, 'content': message.content});
    }
    if (current.isNotEmpty) {
      rounds.add(current);
    }
    final recent = rounds.length <= maxHistoryRounds
        ? rounds
        : rounds.sublist(rounds.length - maxHistoryRounds);
    return [for (final round in recent) ...round];
  }

  Shot _activeShot(Session session) {
    return session.shots.firstWhere((shot) => shot.id == session.activeShotId);
  }
}
