import 'dart:async';

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:material_ui/material_ui.dart';

import '../domain/shot.dart';
import '../domain/session.dart';
import '../domain/stage_state.dart';
import '../ui/responsive.dart';

/// 分镜表全屏页：集中查看全部分镜，并支持切换激活、重排与复制。
///
/// 数据由会话页传入，所有修改通过回调提交，确保与主界面共享同一份状态。
class StoryboardPage extends StatefulWidget {
  const StoryboardPage({
    super.key,
    required this.projectName,
    required this.session,
    required this.currentSession,
    required this.thumbnailBuilder,
    required this.thumbnailRevision,
    required this.onActivate,
    required this.onReorder,
    required this.onCopy,
    required this.onExport,
  });

  final String projectName;
  final Session session;

  /// 读取会话页的最新会话，用于重排、复制后同步本页。
  final Session Function() currentSession;
  final Widget Function(Shot shot) thumbnailBuilder;

  /// 会话页缩略图版本；独立路由据此在保存完成后重建图片。
  final ValueListenable<int> thumbnailRevision;
  final Future<void> Function(Shot shot) onActivate;
  final Future<void> Function(Shot shot, int toPosition) onReorder;
  final void Function(Shot shot) onCopy;

  /// 导出所选格式的分镜表；返回需要提示的文本，取消时为 null。
  /// 提示交由本页展示，避免导出结果被全屏页遮挡。
  final Future<String?> Function(String format) onExport;

  @override
  State<StoryboardPage> createState() => _StoryboardPageState();
}

class _StoryboardPageState extends State<StoryboardPage> {
  late Session _session = widget.session;

  Future<void> _activate(Shot shot) async {
    await widget.onActivate(shot);
    if (!mounted) {
      return;
    }
    Navigator.pop(context);
  }

  Future<void> _reorder(Shot shot, int toPosition) async {
    await widget.onReorder(shot, toPosition);
    if (!mounted) {
      return;
    }
    setState(() => _session = widget.currentSession());
  }

  Future<void> _export(String format) async {
    final message = await widget.onExport(format);
    if (!mounted || message == null) {
      return;
    }
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    final session = _session;
    final compact = useCompactLayout(context);
    final body = session.shots.isEmpty
        ? Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text('还没有分镜'),
                const SizedBox(height: 12),
                FilledButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text('返回会话页新建'),
                ),
              ],
            ),
          )
        : GridView.builder(
            padding: EdgeInsets.all(compact ? 12 : 16),
            gridDelegate: compact
                ? const SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: 1,
                    mainAxisExtent: 244,
                  )
                : const SliverGridDelegateWithMaxCrossAxisExtent(
                    maxCrossAxisExtent: 260,
                    mainAxisExtent: 236,
                    crossAxisSpacing: 12,
                    mainAxisSpacing: 12,
                  ),
            itemCount: session.shots.length,
            itemBuilder: (context, index) =>
                _buildCard(context, session, index),
          );
    return Scaffold(
      appBar: AppBar(
        title: compact
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('分镜表'),
                  Text(
                    widget.projectName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
              )
            : Text(
                '分镜表 · ${widget.projectName}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
        actions: [
          if (session.shots.isNotEmpty)
            PopupMenuButton<String>(
              tooltip: '导出分镜表',
              icon: const Icon(Icons.file_download_outlined),
              onSelected: (format) => unawaited(_export(format)),
              itemBuilder: (context) => const [
                PopupMenuItem(value: 'XLSX', child: Text('XLSX')),
                PopupMenuItem(value: 'ZIP', child: Text('ZIP')),
              ],
            ),
          if (!compact)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Center(child: Text('共 ${session.shots.length} 帧')),
            ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: compact && session.shots.isNotEmpty
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                    child: Text(
                      '共 ${session.shots.length} 帧',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ),
                  Expanded(child: body),
                ],
              )
            : body,
      ),
    );
  }

  Widget _buildCard(BuildContext context, Session session, int index) {
    final shot = session.shots[index];
    final active = shot.id == session.activeShotId;
    return Card(
      color: active ? Theme.of(context).colorScheme.primaryContainer : null,
      child: InkWell(
        onTap: () => unawaited(_activate(shot)),
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: SizedBox(
                  width: double.infinity,
                  height: 120,
                  child: ValueListenableBuilder<int>(
                    valueListenable: widget.thumbnailRevision,
                    builder: (context, revision, child) =>
                        widget.thumbnailBuilder(shot),
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Text(
                    '第 ${shot.orderIndex} 帧',
                    style: Theme.of(context).textTheme.labelMedium,
                  ),
                  const Spacer(),
                  Text(
                    shot.stageState.viewMode == ViewMode.top ? '顶视图' : '摄像机视图',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  PopupMenuButton<String>(
                    tooltip: '更多操作',
                    icon: const Icon(Icons.more_vert, size: 18),
                    onSelected: (value) {
                      switch (value) {
                        case 'up':
                          unawaited(_reorder(shot, shot.orderIndex - 1));
                        case 'down':
                          unawaited(_reorder(shot, shot.orderIndex + 1));
                        case 'copy':
                          widget.onCopy(shot);
                      }
                    },
                    itemBuilder: (context) => [
                      PopupMenuItem(
                        value: 'up',
                        enabled: index > 0,
                        child: const Text('上移'),
                      ),
                      PopupMenuItem(
                        value: 'down',
                        enabled: index < session.shots.length - 1,
                        child: const Text('下移'),
                      ),
                      const PopupMenuItem(value: 'copy', child: Text('复制分镜')),
                    ],
                  ),
                ],
              ),
              Text(
                shot.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.titleSmall,
              ),
              if (shot.note.isNotEmpty)
                Text(
                  shot.note,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
            ],
          ),
        ),
      ),
    );
  }
}
