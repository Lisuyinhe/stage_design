import 'dart:convert';

import 'package:material_ui/material_ui.dart';

import '../domain/chat_message.dart';

/// 聊天面板：消息列表、流式文字、工具记录折叠与输入框。
class ChatPanel extends StatefulWidget {
  const ChatPanel({
    super.key,
    required this.messages,
    required this.sending,
    required this.onSend,
    this.streamingText,
    this.disabledReason,
    this.currentShot,
  });

  final List<ChatMessage> messages;
  final bool sending;
  final ValueChanged<String> onSend;
  final String? streamingText;
  final String? disabledReason;

  /// 只读状态行，如「当前分镜：第 1 分镜「标题」」；不进入消息列表与模型上下文。
  final String? currentShot;

  @override
  State<ChatPanel> createState() => _ChatPanelState();
}

class _ChatPanelState extends State<ChatPanel> {
  final _controller = TextEditingController();
  final _scrollController = ScrollController();

  @override
  void didUpdateWidget(covariant ChatPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.messages.length != widget.messages.length ||
        oldWidget.streamingText != widget.streamingText) {
      _scrollToBottom();
    }
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scrollController.hasClients) {
        return;
      }
      _scrollController.jumpTo(_scrollController.position.maxScrollExtent);
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  void _submit() {
    final text = _controller.text.trim();
    if (text.isEmpty || widget.sending || widget.disabledReason != null) {
      return;
    }
    _controller.clear();
    widget.onSend(text);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final streaming = widget.streamingText;
    final showStreaming = widget.sending && streaming != null;
    final itemCount = widget.messages.length + (showStreaming ? 1 : 0);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
          child: Row(
            children: [
              Text('聊天', style: theme.textTheme.titleMedium),
              const Spacer(),
              if (widget.sending)
                const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
            ],
          ),
        ),
        if (widget.currentShot != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
            child: Text(
              widget.currentShot!,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Text(
            '聊天需联网，内容会发送给 DeepSeek',
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.outline,
            ),
          ),
        ),
        if (widget.disabledReason != null)
          Container(
            margin: const EdgeInsets.fromLTRB(12, 8, 12, 0),
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: theme.colorScheme.errorContainer,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Text(
              '${widget.disabledReason}，聊天暂不可用；本地编辑仍可使用',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onErrorContainer,
              ),
            ),
          ),
        Expanded(
          // 需支持拖选、Ctrl+C 与右键复制，因此整块消息区包在选择区域内。
          child: SelectionArea(
            child: itemCount == 0
                ? const Center(child: Text('输入指令，AI 会先执行再说明结果'))
                : ListView.builder(
                    controller: _scrollController,
                    padding: const EdgeInsets.all(12),
                    itemCount: itemCount,
                    itemBuilder: (context, index) {
                      if (index >= widget.messages.length) {
                        return _StreamingBubble(
                          text: streaming!.isEmpty ? '正在回复…' : streaming,
                        );
                      }
                      return _MessageTile(message: widget.messages[index]);
                    },
                  ),
          ),
        ),
        const Divider(height: 1),
        Padding(
          padding: const EdgeInsets.all(8),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Expanded(
                child: TextField(
                  controller: _controller,
                  enabled: !widget.sending && widget.disabledReason == null,
                  minLines: 1,
                  maxLines: 3,
                  textInputAction: TextInputAction.send,
                  decoration: InputDecoration(
                    hintText: widget.disabledReason ?? '输入舞台或分镜指令',
                    border: const OutlineInputBorder(),
                    isDense: true,
                  ),
                  onSubmitted: (_) => _submit(),
                ),
              ),
              const SizedBox(width: 8),
              IconButton(
                tooltip: '发送',
                onPressed: widget.sending || widget.disabledReason != null
                    ? null
                    : _submit,
                icon: const Icon(Icons.send),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// 单条消息：系统消息居中，用户与助手左右分列，工具记录折叠展示。
class _MessageTile extends StatelessWidget {
  const _MessageTile({required this.message});

  final ChatMessage message;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    if (message.role == ChatRole.system) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Center(
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(
              color: theme.colorScheme.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Text(
              message.content,
              textAlign: TextAlign.center,
              style: theme.textTheme.bodySmall,
            ),
          ),
        ),
      );
    }
    if (message.type == 'tool_records') {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: _ToolRecordsTile(content: message.content),
      );
    }
    final isUser = message.role == ChatRole.user;
    final content = message.type == 'interrupted'
        ? '${message.content}\n\n（回复未完成，可重新发送）'
        : message.content;
    return Align(
      alignment: isUser ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        constraints: const BoxConstraints(maxWidth: 300),
        margin: const EdgeInsets.symmetric(vertical: 4),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: isUser
              ? theme.colorScheme.primaryContainer
              : theme.colorScheme.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Text(content, style: theme.textTheme.bodyMedium),
      ),
    );
  }
}

/// 流式回复气泡，内容随增量更新。
class _StreamingBubble extends StatelessWidget {
  const _StreamingBubble({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Align(
      alignment: Alignment.centerLeft,
      child: Container(
        constraints: const BoxConstraints(maxWidth: 300),
        margin: const EdgeInsets.symmetric(vertical: 4),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: theme.colorScheme.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Text(text, style: theme.textTheme.bodyMedium),
      ),
    );
  }
}

/// 工具调用记录折叠卡片。
class _ToolRecordsTile extends StatefulWidget {
  const _ToolRecordsTile({required this.content});

  final String content;

  @override
  State<_ToolRecordsTile> createState() => _ToolRecordsTileState();
}

class _ToolRecordsTileState extends State<_ToolRecordsTile> {
  late final List<_ToolRecordView> _records = _parseToolRecords(widget.content);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      margin: EdgeInsets.zero,
      child: ExpansionTile(
        dense: true,
        title: Text('工具调用 (${_records.length})'),
        childrenPadding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
        children: [
          for (final record in _records)
            ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              leading: Icon(
                record.ok ? Icons.check_circle_outline : Icons.error_outline,
                size: 18,
                color: record.ok
                    ? theme.colorScheme.primary
                    : theme.colorScheme.error,
              ),
              title: Text(record.name),
              subtitle: record.summary.isEmpty
                  ? null
                  : Text(
                      record.summary,
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                    ),
            ),
        ],
      ),
    );
  }
}

class _ToolRecordView {
  const _ToolRecordView({
    required this.name,
    required this.arguments,
    required this.ok,
    this.message,
  });

  final String name;
  final Map<String, dynamic> arguments;
  final bool ok;
  final String? message;

  String get summary {
    final args = arguments.isEmpty ? '' : jsonEncode(arguments);
    final error = message ?? '';
    if (args.isEmpty) {
      return error;
    }
    if (error.isEmpty) {
      return args;
    }
    return '$args · $error';
  }
}

List<_ToolRecordView> _parseToolRecords(String content) {
  try {
    final decoded = jsonDecode(content);
    if (decoded is! List) {
      return const [];
    }
    return [
      for (final item in decoded)
        if (item is Map)
          _ToolRecordView(
            name: item['name'] is String ? item['name'] as String : '未知工具',
            arguments: item['arguments'] is Map
                ? Map<String, dynamic>.from(item['arguments'] as Map)
                : const {},
            ok: item['ok'] == true,
            message: item['message'] is String
                ? item['message'] as String
                : null,
          ),
    ];
  } on FormatException {
    return const [];
  }
}
