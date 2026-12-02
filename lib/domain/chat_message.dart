import 'json_contract.dart';

enum ChatRole {
  user('user'),
  assistant('assistant'),
  system('system'),
  tool('tool');

  const ChatRole(this.wireValue);

  final String wireValue;

  static ChatRole fromWire(String value) {
    for (final role in values) {
      if (role.wireValue == value) {
        return role;
      }
    }
    throw FormatException('未知的消息角色：$value');
  }
}

/// 会话中的一条消息。type 保持字符串，便于后续扩展工具记录等类型。
class ChatMessage {
  const ChatMessage({
    required this.id,
    required this.role,
    required this.type,
    required this.content,
    required this.createdAt,
  });

  final String id;
  final ChatRole role;
  final String type;
  final String content;
  final DateTime createdAt;

  factory ChatMessage.fromJson(Map<String, dynamic> json) {
    return ChatMessage(
      id: readString(json, 'id'),
      role: ChatRole.fromWire(readString(json, 'role')),
      type: readString(json, 'type'),
      content: readString(json, 'content'),
      createdAt: readDateTime(json, 'createdAt'),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'role': role.wireValue,
      'type': type,
      'content': content,
      'createdAt': createdAt.toIso8601String(),
    };
  }
}
