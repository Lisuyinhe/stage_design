import 'chat_message.dart';
import 'json_contract.dart';
import 'shot.dart';

/// 一个会话，保存分镜表、当前激活分镜与聊天消息。
class Session {
  const Session({
    required this.id,
    required this.projectId,
    required this.title,
    required this.activeShotId,
    required this.shots,
    required this.messages,
  });

  final String id;
  final String projectId;
  final String title;
  final String activeShotId;
  final List<Shot> shots;
  final List<ChatMessage> messages;

  factory Session.fromJson(Map<String, dynamic> json) {
    verifySchemaVersion(json);
    final shots = readArray(json, 'shots')
        .map((value) {
          if (value is Map) {
            return Shot.fromJson(Map<String, dynamic>.from(value));
          }
          throw const FormatException('字段 shots 的元素应为对象');
        })
        .toList(growable: false);
    final messages = readArray(json, 'messages')
        .map((value) {
          if (value is Map) {
            return ChatMessage.fromJson(Map<String, dynamic>.from(value));
          }
          throw const FormatException('字段 messages 的元素应为对象');
        })
        .toList(growable: false);

    final session = Session(
      id: readString(json, 'id'),
      projectId: readString(json, 'projectId'),
      title: readString(json, 'title'),
      activeShotId: readString(json, 'activeShotId'),
      shots: shots,
      messages: messages,
    );
    session._verifyInvariants();
    return session;
  }

  /// 清空聊天记录，保留分镜与激活分镜；离开项目与清理缓存共用此转换。
  Session withoutMessages() {
    return Session(
      id: id,
      projectId: projectId,
      title: title,
      activeShotId: activeShotId,
      shots: shots,
      messages: const [],
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'schemaVersion': jsonSchemaVersion,
      'id': id,
      'projectId': projectId,
      'title': title,
      'activeShotId': activeShotId,
      'shots': shots.map((shot) => shot.toJson()).toList(),
      'messages': messages.map((message) => message.toJson()).toList(),
    };
  }

  void _verifyInvariants() {
    if (shots.isEmpty) {
      throw const FormatException('会话至少应包含一个分镜');
    }
    if (!shots.any((shot) => shot.id == activeShotId)) {
      throw FormatException('activeShotId 不在分镜列表中：$activeShotId');
    }
  }
}
