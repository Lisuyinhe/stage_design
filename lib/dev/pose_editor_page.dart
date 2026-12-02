import 'dart:convert';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'package:stage_design/data/pose_preset_file.dart';
import 'package:stage_design/chat/chat_panel.dart';
import 'package:stage_design/domain/actor.dart';
import 'package:stage_design/domain/actor_pose.dart';
import 'package:stage_design/domain/camera_solver.dart';
import 'package:stage_design/domain/chat_message.dart';
import 'package:stage_design/domain/height_tier.dart';
import 'package:stage_design/domain/id_generator.dart';
import 'package:stage_design/domain/pose_preset.dart';
import 'package:stage_design/domain/pose_presets.dart';
import 'package:stage_design/domain/position2d.dart';
import 'package:stage_design/dev/pose_ai_agent.dart';
import 'package:stage_design/rendering/figure_paint.dart';
import 'package:stage_design/domain/pose_rig.dart';
import 'package:stage_design/rendering/tier_palette.dart';

class PoseEditorPage extends StatefulWidget {
  const PoseEditorPage({super.key});

  @override
  State<PoseEditorPage> createState() => _PoseEditorPageState();
}

class _PoseEditorPageState extends State<PoseEditorPage> {
  late PosePresetTable _table;
  late PosePresetTable _savedTable;
  HeightTier _tier = HeightTier.woman175;
  ActorPose _pose = ActorPose.standing;
  PoseJoint _selected = PoseJoint.hip;
  String _status = '';
  static const int _maxUndo = 20;
  final List<PosePresetTable> _undoStack = [];
  final List<PosePresetTable> _redoStack = [];
  PosePresetTable? _editSnapshot;
  final TextEditingController _searchController = TextEditingController();
  final ScrollController _libraryScroll = ScrollController();
  final Map<ActorPose, GlobalKey> _poseKeys = {};
  String _query = '';
  int _searchIndex = 0;
  PoseParameters? _copiedTier;
  Map<HeightTier, PoseParameters>? _copiedPose;
  final List<ChatMessage> _aiMessages = [];
  bool _aiOpen = false;
  bool _aiSending = false;
  PoseAiAgent? _aiAgent;
  Offset? _aiBallPosition;
  Offset? _aiChatPosition;
  int _aiContextVersion = 0;

  @override
  void initState() {
    super.initState();
    _table = PosePresets.table;
    _savedTable = _table;
    _aiMessages.add(
      ChatMessage(
        id: newId('pose_chat'),
        role: ChatRole.assistant,
        type: 'text',
        content: '我可以帮你调整当前姿态。试试“做一个放松的坐姿”或“左手向前抬 30 度”。',
        createdAt: DateTime.now(),
      ),
    );
  }

  @override
  void dispose() {
    _searchController.dispose();
    _libraryScroll.dispose();
    super.dispose();
  }

  bool get _dirty =>
      jsonEncode(_table.toJson()) != jsonEncode(_savedTable.toJson());

  List<ActorPose> get _searchMatches {
    final query = _query.trim().toLowerCase();
    if (query.isEmpty) {
      return const [];
    }
    return [
      for (final pose in _table.poseOrder)
        if (pose.label.toLowerCase().contains(query) ||
            pose.wireValue.toLowerCase().contains(query))
          pose,
    ];
  }

  bool get _canUndo => _undoStack.isNotEmpty;
  bool get _canRedo => _redoStack.isNotEmpty;

  void _pushUndo(PosePresetTable table) {
    _undoStack.add(table);
    if (_undoStack.length > _maxUndo) {
      _undoStack.removeAt(0);
    }
    _redoStack.clear();
  }

  void _pushRedo(PosePresetTable table) {
    _redoStack.add(table);
    if (_redoStack.length > _maxUndo) {
      _redoStack.removeAt(0);
    }
  }

  void _beginSliderEdit() {
    _editSnapshot ??= _table;
  }

  void _endSliderEdit() {
    final snapshot = _editSnapshot;
    _editSnapshot = null;
    if (snapshot != null) {
      _pushUndo(snapshot);
    }
  }

  void _undo() {
    if (_undoStack.isEmpty) {
      return;
    }
    setState(() {
      _pushRedo(_table);
      _table = _undoStack.removeLast();
      ActorPose.setCatalog(_table.poseOrder);
      _editSnapshot = null;
    });
  }

  void _redo() {
    if (_redoStack.isEmpty) {
      return;
    }
    setState(() {
      _undoStack.add(_table);
      if (_undoStack.length > _maxUndo) {
        _undoStack.removeAt(0);
      }
      _table = _redoStack.removeLast();
      ActorPose.setCatalog(_table.poseOrder);
      _editSnapshot = null;
    });
  }

  PoseParameters get _parameters => _table.forPose(_pose, _tier);

  void _setJoint(PoseJoint joint, JointPose value, {bool record = false}) {
    if (record) {
      _pushUndo(_table);
    }
    setState(() {
      _table = _table.withPose(_pose, _tier, _parameters.withJoint(joint, value));
    });
  }

  void _setField(String key, double value) {
    final current = _parameters.joint(_selected);
    final next = switch (key) {
      'rx' => current.copyWith(rx: value),
      'ry' => current.copyWith(ry: value),
      'rz' => current.copyWith(rz: value),
      'x' => current.copyWith(x: value),
      'y' => current.copyWith(y: value),
      'z' => current.copyWith(z: value),
      _ => current,
    };
    _setJoint(_selected, next);
  }

  void _resetFieldToSaved(String key) {
    final saved = _savedTable.forPose(_pose, _tier).joint(_selected);
    final target = _jointValue(saved, key);
    final current = _parameters.joint(_selected);
    if (_jointValue(current, key) == target) {
      return;
    }
    _pushUndo(_table);
    final next = switch (key) {
      'rx' => current.copyWith(rx: target),
      'ry' => current.copyWith(ry: target),
      'rz' => current.copyWith(rz: target),
      'x' => current.copyWith(x: target),
      'y' => current.copyWith(y: target),
      'z' => current.copyWith(z: target),
      _ => current,
    };
    _setJoint(_selected, next);
    setState(() => _status = '已重置 ${_selected.label} 参数');
  }

  Future<bool> _save() async {
    try {
      await savePosePresets(_table);
      PosePresets.setTable(_table);
      if (!mounted) {
        return true;
      }
      setState(() {
        _savedTable = _table;
        _undoStack.clear();
        _redoStack.clear();
        _editSnapshot = null;
        _status = '已保存到 $posePresetFileName';
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('已保存到 $posePresetFileName；应用重新进入分镜后生效')),
      );
      return true;
    } catch (error) {
      if (!mounted) {
        return false;
      }
      setState(() => _status = '保存失败：$error');
      return false;
    }
  }

  Future<void> _reload() async {
    final loaded = await loadPosePresets();
    if (!mounted) {
      return;
    }
    if (loaded == null) {
      setState(() => _status = '未找到 $posePresetFileName');
      return;
    }
    setState(() {
      _table = loaded;
      _savedTable = loaded;
      _undoStack.clear();
      _redoStack.clear();
      _editSnapshot = null;
      if (!loaded.poseOrder.contains(_pose)) {
        _pose = loaded.poseOrder.first;
        _resetAiContext();
      }
      _status = '已重新载入 $posePresetFileName';
    });
  }

  Future<void> _selectEntry(ActorPose pose, HeightTier tier) async {
    if (pose == _pose && tier == _tier) {
      return;
    }
    if (_dirty) {
      final action = await showDialog<String>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('当前姿态未保存'),
          content: const Text('切换前是否保存当前修改？'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, 'cancel'),
              child: const Text('取消'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context, 'discard'),
              child: const Text('放弃修改'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, 'save'),
              child: const Text('保存后切换'),
            ),
          ],
        ),
      );
      if (action == null || action == 'cancel') {
        return;
      }
      if (action == 'save' && !await _save()) {
        return;
      }
      if (action == 'discard') {
        setState(() {
          _table = _savedTable;
          _undoStack.clear();
          _redoStack.clear();
          _editSnapshot = null;
        });
      }
    }
    if (!mounted) {
      return;
    }
    setState(() {
      _pose = pose;
      _tier = tier;
      _resetAiContext();
    });
  }

  void _resetAiContext() {
    _aiContextVersion++;
    _aiMessages
      ..clear()
      ..add(
        ChatMessage(
          id: newId('pose_chat'),
          role: ChatRole.assistant,
          type: 'text',
          content: '已切换到「${_pose.label} · ${_tier.label}」，之前的对话上下文已清空。',
          createdAt: DateTime.now(),
        ),
      );
    _aiSending = false;
  }

  void _copyTier(ActorPose pose, HeightTier tier) {
    setState(() {
      _copiedTier = _table.forPose(pose, tier);
      _status = '已复制 ${pose.label} · ${tier.label}';
    });
  }

  void _pasteTier(ActorPose pose, HeightTier tier) {
    final copied = _copiedTier;
    if (copied == null) {
      return;
    }
    _pushUndo(_table);
    setState(() {
      _table = _table.withPose(pose, tier, copied);
      _status = '已粘贴到 ${pose.label} · ${tier.label}';
    });
  }

  void _pasteTierToAllTiers(ActorPose pose) {
    final copied = _copiedTier;
    if (copied == null) {
      return;
    }
    _pushUndo(_table);
    setState(() {
      _table = _table.withAllTiers(pose, copied);
      _status = '已粘贴到 ${pose.label} · 全体型';
    });
  }

  void _copyPose(ActorPose pose) {
    setState(() {
      _copiedPose = {
        for (final tier in HeightTier.values) tier: _table.forPose(pose, tier),
      };
      _status = '已复制整套姿态：${pose.label}';
    });
  }

  void _pastePose(ActorPose pose) {
    final copied = _copiedPose;
    if (copied == null) {
      return;
    }
    _pushUndo(_table);
    var next = _table;
    for (final tier in HeightTier.values) {
      next = next.withPose(pose, tier, copied[tier]!);
    }
    setState(() {
      _table = next;
      _status = '已粘贴整套姿态：${pose.label}';
    });
  }

  Future<void> _addPose() async {
    final controller = TextEditingController();
    final name = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('新增姿态'),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: const InputDecoration(labelText: '姿态名称'),
          onSubmitted: (value) => Navigator.pop(context, value),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, controller.text),
            child: const Text('创建'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (name == null || name.trim().isEmpty || !mounted) {
      return;
    }
    final label = name.trim();
    final id = 'CUSTOM_${DateTime.now().microsecondsSinceEpoch}';
    final pose = ActorPose.registerCustom(id: id, label: label);
    _pushUndo(_table);
    final next = _table.addPose(pose);
    ActorPose.setCatalog(next.poseOrder);
    setState(() {
      _table = next;
      _pose = pose;
      _resetAiContext();
      _status = '已新增姿态：$label';
    });
  }

  Future<void> _managePoses() async {
    final selected = <ActorPose>{};
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('管理姿态'),
          content: SizedBox(
            width: 380,
            height: 360,
            child: ListView(
              children: [
                for (final pose in _table.poseOrder)
                  CheckboxListTile(
                    dense: true,
                    enabled: !pose.builtIn,
                    title: Text(
                      pose.builtIn ? '${pose.label}（内置）' : pose.label,
                    ),
                    value: selected.contains(pose),
                    onChanged: (value) {
                      setDialogState(() {
                        if (value ?? false) {
                          selected.add(pose);
                        } else {
                          selected.remove(pose);
                        }
                      });
                    },
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: selected.isEmpty
                  ? null
                  : () => Navigator.pop(context, true),
              child: const Text('删除所选'),
            ),
          ],
        ),
      ),
    );
    if (confirmed != true || selected.isEmpty || !mounted) {
      return;
    }
    final sure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('确认删除'),
        content: Text('确定删除 ${selected.length} 个姿态？此操作可撤销。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (sure != true || !mounted) {
      return;
    }
    if (selected.length >= _table.poseOrder.length) {
      setState(() => _status = '至少保留一个姿态');
      return;
    }
    _pushUndo(_table);
    final next = _table.removePoses(selected);
    ActorPose.setCatalog(next.poseOrder);
    setState(() {
      _table = next;
      if (selected.contains(_pose)) {
        _pose = next.poseOrder.first;
        _tier = HeightTier.woman175;
        _resetAiContext();
      }
      _status = '已删除 ${selected.length} 个姿态';
    });
  }

  void _focusSearchResult(int index) {
    final matches = _searchMatches;
    if (matches.isEmpty) {
      return;
    }
    final normalized = index % matches.length;
    setState(() => _searchIndex = normalized);
    final key = _poseKeys[matches[normalized]];
    final context = key?.currentContext;
    if (context != null) {
      Scrollable.ensureVisible(
        context,
        duration: const Duration(milliseconds: 220),
        alignment: 0.15,
      );
    }
  }

  Widget _buildLibrary(ThemeData theme) {
    final matches = _searchMatches;
    final highlighting = _query.trim().isNotEmpty;
    final poses = highlighting
        ? matches
        : _table.poseOrder;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 6),
          child: TextField(
            controller: _searchController,
            decoration: const InputDecoration(
              isDense: true,
              prefixIcon: Icon(Icons.search, size: 18),
              hintText: '搜索姿态',
              border: OutlineInputBorder(),
            ),
            onChanged: (value) {
              setState(() {
                _query = value;
                _searchIndex = 0;
              });
              if (_searchMatches.isNotEmpty) {
                WidgetsBinding.instance.addPostFrameCallback(
                  (_) => _focusSearchResult(0),
                );
              }
            },
          ),
        ),
        if (highlighting)
          Row(
            children: [
              IconButton(
                tooltip: '上一个匹配',
                iconSize: 18,
                onPressed: matches.isEmpty
                    ? null
                    : () => _focusSearchResult(_searchIndex - 1),
                icon: const Icon(Icons.keyboard_arrow_up),
              ),
              Expanded(
                child: Text(
                  matches.isEmpty
                      ? '无匹配姿态'
                      : '匹配 ${_searchIndex + 1}/${matches.length}',
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodySmall,
                ),
              ),
              IconButton(
                tooltip: '下一个匹配',
                iconSize: 18,
                onPressed: matches.isEmpty
                    ? null
                    : () => _focusSearchResult(_searchIndex + 1),
                icon: const Icon(Icons.keyboard_arrow_down),
              ),
            ],
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 2, 8, 2),
          child: Row(
            children: [
              Text(
                '姿态目录',
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              const Spacer(),
              PopupMenuButton<String>(
                tooltip: '姿态目录设置',
                icon: const Icon(Icons.settings_outlined, size: 19),
                onSelected: (value) {
                  if (value == 'add') {
                    _addPose();
                  } else if (value == 'manage') {
                    _managePoses();
                  }
                },
                itemBuilder: (context) => const [
                  PopupMenuItem(value: 'add', child: Text('新增姿态')),
                  PopupMenuItem(value: 'manage', child: Text('管理/删除姿态')),
                ],
              ),
            ],
          ),
        ),
        const Divider(height: 1),
        Expanded(
          child: poses.isEmpty
              ? Center(
                  child: Text(
                    '没有匹配的姿态',
                    style: theme.textTheme.bodySmall,
                  ),
                )
              : (highlighting
                  ? ListView.builder(
                      controller: _libraryScroll,
                      padding: const EdgeInsets.only(bottom: 12),
                      itemCount: poses.length,
                      itemBuilder: (context, index) => _buildPoseItem(
                        theme,
                        poses[index],
                        index,
                        highlighted: true,
                        dragEnabled: false,
                      ),
                    )
                  : ReorderableListView.builder(
                      scrollController: _libraryScroll,
                      buildDefaultDragHandles: false,
                      padding: const EdgeInsets.only(bottom: 12),
                      itemCount: poses.length,
                      onReorderItem: (oldIndex, newIndex) {
                        final order = [..._table.poseOrder];
                        final moved = order.removeAt(oldIndex);
                        order.insert(newIndex, moved);
                        _pushUndo(_table);
                        setState(() {
                          _table = _table.reorder(order);
                          ActorPose.setCatalog(order);
                        });
                      },
                      itemBuilder: (context, index) => _buildPoseItem(
                        theme,
                        poses[index],
                        index,
                        highlighted: false,
                        dragEnabled: true,
                      ),
                    )),
        ),
      ],
    );
  }

  Widget _buildPoseItem(
    ThemeData theme,
    ActorPose pose,
    int index, {
    required bool highlighted,
    required bool dragEnabled,
  }) {
    final key = _poseKeys.putIfAbsent(pose, GlobalKey.new);
    final selectedPose = pose == _pose;
    return Container(
      key: key,
      color: highlighted
          ? theme.colorScheme.primaryContainer.withAlpha(90)
          : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              if (dragEnabled)
                ReorderableDragStartListener(
                  index: index,
                  child: const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 4),
                    child: Icon(Icons.drag_handle, size: 18),
                  ),
                )
              else
                const SizedBox(width: 26),
              Expanded(
                child: InkWell(
                  onTap: () => _selectEntry(pose, _tier),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Text(
                      pose.label,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        fontWeight:
                            selectedPose ? FontWeight.w700 : FontWeight.w600,
                        color: selectedPose
                            ? theme.colorScheme.primary
                            : null,
                      ),
                    ),
                  ),
                ),
              ),
              PopupMenuButton<String>(
                tooltip: '姿态操作',
                iconSize: 17,
                padding: EdgeInsets.zero,
                onSelected: (value) {
                  if (value == 'copy') {
                    _copyPose(pose);
                  } else if (value == 'paste') {
                    _pastePose(pose);
                  } else if (value == 'pasteAllTiers') {
                    _pasteTierToAllTiers(pose);
                  }
                },
                itemBuilder: (context) => [
                  const PopupMenuItem(
                    value: 'copy',
                    child: Text('复制整套姿态'),
                  ),
                  if (_copiedPose != null)
                    const PopupMenuItem(
                      value: 'paste',
                      child: Text('粘贴整套姿态'),
                    ),
                  if (_copiedTier != null)
                    const PopupMenuItem(
                      value: 'pasteAllTiers',
                      child: Text('粘贴到全体型'),
                    ),
                ],
              ),
            ],
          ),
          for (final tier in HeightTier.values)
            _buildTierItem(theme, pose, tier),
        ],
      ),
    );
  }

  Widget _buildTierItem(ThemeData theme, ActorPose pose, HeightTier tier) {
    final selected = pose == _pose && tier == _tier;
    return InkWell(
      onTap: () => _selectEntry(pose, tier),
      child: Container(
        color: selected ? theme.colorScheme.primaryContainer : null,
        padding: const EdgeInsets.only(left: 32, right: 4),
        child: Row(
          children: [
            Icon(
              Icons.circle,
              size: 8,
              color: tierPreviewColor(tier),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                tier.label,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: selected ? theme.colorScheme.onPrimaryContainer : null,
                ),
              ),
            ),
            PopupMenuButton<String>(
              tooltip: '体型参数操作',
              iconSize: 15,
              padding: EdgeInsets.zero,
              onSelected: (value) {
                if (value == 'copy') {
                  _copyTier(pose, tier);
                } else if (value == 'paste') {
                  _pasteTier(pose, tier);
                }
              },
              itemBuilder: (context) => [
                const PopupMenuItem(
                  value: 'copy',
                  child: Text('复制该体型参数'),
                ),
                if (_copiedTier != null)
                  const PopupMenuItem(
                    value: 'paste',
                    child: Text('粘贴该体型参数'),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }


  Actor get _previewActor => Actor(
        id: 'preview',
        label: '预览',
        color: tierColorHex(_tier),
        heightTier: _tier,
        pose: _pose,
        position: const Position2D(x: 0, z: 0),
        facingDeg: 0,
      );

  Future<void> _sendAi(String message) async {
    if (_aiSending || message.trim().isEmpty) {
      return;
    }
    final text = message.trim();
    final contextVersion = _aiContextVersion;
    setState(() {
      _aiSending = true;
      _aiMessages.add(
        ChatMessage(
          id: newId('pose_chat'),
          role: ChatRole.user,
          type: 'text',
          content: text,
          createdAt: DateTime.now(),
        ),
      );
    });
    try {
      final agent = _aiAgent ??= PoseAiAgent();
      final result = await agent.adjust(
        message: text,
        pose: _pose,
        tier: _tier,
        table: _table,
      );
      if (!mounted) {
        return;
      }
      if (contextVersion != _aiContextVersion) {
        return;
      }
      final changed = jsonEncode(result.table.toJson()) !=
          jsonEncode(_table.toJson());
      if (changed) {
        _pushUndo(_table);
      }
      setState(() {
        if (changed) {
          _table = result.table;
        }
        _aiMessages.add(
          ChatMessage(
            id: newId('pose_chat'),
            role: ChatRole.assistant,
            type: 'text',
            content: result.text,
            createdAt: DateTime.now(),
          ),
        );
        _aiSending = false;
        _status = changed ? 'AI 已调整当前姿态，可撤销' : result.text;
      });
    } catch (error) {
      if (!mounted || contextVersion != _aiContextVersion) {
        return;
      }
      setState(() {
        _aiSending = false;
        _aiMessages.add(
          ChatMessage(
            id: newId('pose_chat'),
            role: ChatRole.assistant,
            type: 'text',
            content: 'AI 调用失败：$error',
            createdAt: DateTime.now(),
          ),
        );
      });
    }
  }

  Widget _buildAiChat(Offset position) {
    return Positioned(
      left: position.dx,
      top: position.dy,
      width: 380,
      height: 520,
      child: Material(
        elevation: 14,
        borderRadius: BorderRadius.circular(14),
        clipBehavior: Clip.antiAlias,
        child: Column(
          children: [
            MouseRegion(
              cursor: SystemMouseCursors.move,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onPanUpdate: (details) {
                  setState(() {
                    _aiChatPosition =
                        (_aiChatPosition ?? position) + details.delta;
                  });
                },
                child: Material(
                  color: Theme.of(context).colorScheme.surfaceContainerHighest,
                  child: Row(
                    children: [
                      const SizedBox(width: 12),
                      const Icon(Icons.auto_awesome, size: 18),
                      const SizedBox(width: 6),
                      Text(
                        'AI 姿态助理',
                        style: Theme.of(context).textTheme.titleSmall,
                      ),
                      const Spacer(),
                      IconButton(
                        tooltip: '收起 AI 助理',
                        icon: const Icon(Icons.close, size: 18),
                        onPressed: () => setState(() => _aiOpen = false),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            Expanded(
              child: ChatPanel(
                messages: _aiMessages,
                sending: _aiSending,
                onSend: _sendAi,
                currentShot: '当前：${_pose.label} · ${_tier.label}',
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final rig = buildPoseRig(_previewActor, _parameters);
    return LayoutBuilder(
      builder: (context, constraints) {
        Offset clamp(Offset value, Size size) {
          final maxX = math.max(8.0, constraints.maxWidth - size.width - 8);
          final maxY = math.max(8.0, constraints.maxHeight - size.height - 8);
          return Offset(
            value.dx.clamp(8.0, maxX),
            value.dy.clamp(8.0, maxY),
          );
        }

        const ballSize = Size(56, 56);
        const chatSize = Size(380, 520);
        final ballPosition = clamp(
          _aiBallPosition ??
              Offset(
                constraints.maxWidth - ballSize.width - 20,
                constraints.maxHeight - ballSize.height - 20,
              ),
          ballSize,
        );
        final chatPosition = clamp(
          _aiChatPosition ??
              Offset(
                constraints.maxWidth - chatSize.width - 20,
                constraints.maxHeight - chatSize.height - 20,
              ),
          chatSize,
        );
        return Stack(
          children: [
            Scaffold(
      appBar: AppBar(
        title: const Text('姿态预设编辑器'),
        actions: [
          IconButton(
            tooltip: '撤销 (${_undoStack.length}/$_maxUndo)',
            onPressed: _canUndo ? _undo : null,
            icon: const Icon(Icons.undo),
          ),
          IconButton(
            tooltip: '重做 (${_redoStack.length}/$_maxUndo)',
            onPressed: _canRedo ? _redo : null,
            icon: const Icon(Icons.redo),
          ),
          TextButton.icon(
            onPressed: _reload,
            icon: const Icon(Icons.refresh),
            label: const Text('重新载入'),
          ),
          const SizedBox(width: 8),
          FilledButton.icon(
            onPressed: _save,
            icon: const Icon(Icons.save_outlined),
            label: const Text('保存 JSON'),
          ),
          const SizedBox(width: 16),
        ],
      ),
      body: Row(
        children: [
          SizedBox(
            width: 250,
            child: _buildLibrary(theme),
          ),
          const VerticalDivider(width: 1),
          Expanded(
            child: Column(
              children: [
                Expanded(
                  child: Row(
                    children: [
                      Expanded(
                        child: _PoseCanvas(
                          rig: rig,
                          selected: _selected,
                          side: false,
                          color: tierPreviewColor(_tier),
                          onSelect: (joint) => setState(() => _selected = joint),
                        ),
                      ),
                      Expanded(
                        child: _PoseCanvas(
                          rig: rig,
                          selected: _selected,
                          side: true,
                          color: tierPreviewColor(_tier),
                          onSelect: (joint) => setState(() => _selected = joint),
                        ),
                      ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
                  child: Row(
                    children: [
                      Text(
                        '正面（左） / 侧面（右） · 点击关节编辑',
                        style: theme.textTheme.bodySmall,
                      ),
                      const Spacer(),
                      Text(
                        '实际高度 ${rig.actualHeightM.toStringAsFixed(2)}m'
                        ' · 最低踝关节已落地',
                        style: theme.textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const VerticalDivider(width: 1),
          SizedBox(
            width: 360,
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
              children: [
                Text('体型', style: theme.textTheme.labelLarge),
                DropdownButtonFormField<HeightTier>(
                  initialValue: _tier,
                  isExpanded: true,
                  items: [
                    for (final tier in HeightTier.values)
                      DropdownMenuItem(
                        value: tier,
                        child: Text(
                          '${tier.label} · ${tier.totalHeightCm.toStringAsFixed(0)} cm',
                        ),
                      ),
                  ],
                  onChanged: (value) {
                    if (value != null) {
                      _selectEntry(_pose, value);
                    }
                  },
                ),
                const SizedBox(height: 12),
                Text('姿态', style: theme.textTheme.labelLarge),
                DropdownButtonFormField<ActorPose>(
                  initialValue: _pose,
                  isExpanded: true,
                  items: [
                    for (final pose in _table.poseOrder)
                      DropdownMenuItem(value: pose, child: Text(pose.label)),
                  ],
                  onChanged: (value) {
                    if (value != null) {
                      _selectEntry(value, _tier);
                    }
                  },
                ),
                const SizedBox(height: 16),
                Text('关节', style: theme.textTheme.labelLarge),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final joint in PoseJoint.values)
                      ChoiceChip(
                        label: Text(joint.label),
                        selected: joint == _selected,
                        onSelected: (_) => setState(() => _selected = joint),
                      ),
                  ],
                ),
                const SizedBox(height: 16),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        _selected.label,
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    TextButton(
                      onPressed: () => _setJoint(
                        _selected,
                        JointPose.zero,
                        record: true,
                      ),
                      child: const Text('重置关节'),
                    ),
                  ],
                ),
                for (final field in _fieldsFor(_selected))
                  _fieldSlider(theme, field),
                if (_selected == PoseJoint.hip) ...[
                  const SizedBox(height: 4),
                  Text(
                    '胯旋转只影响上半身；根高度由姿态目标高度自动计算。',
                    style: theme.textTheme.bodySmall,
                  ),
                ],
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        onPressed: () {
                          final mirror = _selected.mirror;
                          if (mirror != null) {
                            _setJoint(
                              mirror,
                              _parameters
                                  .joint(_selected)
                                  .mirroredFor(_selected),
                              record: true,
                            );
                          }
                        },
                        child: const Text('镜像到另一侧'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: OutlinedButton(
                        onPressed: () {
                          _pushUndo(_table);
                          for (final joint in PoseJoint.values) {
                            _setJoint(joint, JointPose.zero);
                          }
                        },
                        child: const Text('全部归零'),
                      ),
                    ),
                  ],
                ),
                if (_status.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  Text(_status, style: theme.textTheme.bodySmall),
                ],
              ],
            ),
          ),
        ],
      ),
        ),
        if (_aiOpen)
          _buildAiChat(chatPosition)
        else
          Positioned(
            left: ballPosition.dx,
            top: ballPosition.dy,
            child: GestureDetector(
              onPanUpdate: (details) {
                setState(() {
                  _aiBallPosition =
                      (_aiBallPosition ?? ballPosition) + details.delta;
                });
              },
              child: Tooltip(
                message: '打开 AI 姿态助理',
                child: Material(
                  elevation: 8,
                  shape: const CircleBorder(),
                  color: theme.colorScheme.primary,
                  child: InkWell(
                    customBorder: const CircleBorder(),
                    onTap: () => setState(() => _aiOpen = true),
                    child: SizedBox(
                      width: ballSize.width,
                      height: ballSize.height,
                      child: Icon(
                        Icons.auto_awesome,
                        color: theme.colorScheme.onPrimary,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
      },
    );
  }

  Widget _fieldSlider(ThemeData theme, _PoseField field) {
    final value = _jointValue(_parameters.joint(_selected), field.key);
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              SizedBox(width: 92, child: Text(field.label)),
              Expanded(
                child: GestureDetector(
                  behavior: HitTestBehavior.translucent,
                  onDoubleTap: () => _resetFieldToSaved(field.key),
                  child: Slider(
                    value: value.clamp(field.min, field.max),
                    min: field.min,
                    max: field.max,
                    divisions: ((field.max - field.min) / field.step).round(),
                    onChangeStart: (_) => _beginSliderEdit(),
                    onChanged: (next) => _setField(field.key, next),
                    onChangeEnd: (_) => _endSliderEdit(),
                  ),
                ),
              ),
              SizedBox(
                width: 68,
                child: Text(
                  '${value.toStringAsFixed(0)}${field.unit}',
                  textAlign: TextAlign.right,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _PoseField {
  const _PoseField(
    this.key,
    this.label, {
    required this.min,
    required this.max,
    required this.step,
    required this.unit,
  });

  final String key;
  final String label;
  final double min;
  final double max;
  final double step;
  final String unit;
}

List<_PoseField> _fieldsFor(PoseJoint joint) {
  return switch (joint) {
    PoseJoint.neck => const [
        _PoseField('rx', 'X 旋转', min: -90, max: 90, step: 1, unit: '°'),
        _PoseField('rz', 'Z 旋转', min: -90, max: 90, step: 1, unit: '°'),
      ],
    PoseJoint.hip => const [
        _PoseField('rx', 'X 旋转', min: -90, max: 90, step: 1, unit: '°'),
        _PoseField('ry', 'Y 旋转', min: -90, max: 90, step: 1, unit: '°'),
        _PoseField('rz', 'Z 旋转', min: -90, max: 90, step: 1, unit: '°'),
      ],
    PoseJoint.leftShoulder || PoseJoint.rightShoulder => const [
        _PoseField('rx', 'X 旋转', min: -180, max: 180, step: 1, unit: '°'),
        _PoseField('ry', 'Y 旋转', min: -180, max: 180, step: 1, unit: '°'),
        _PoseField('rz', 'Z 旋转', min: -180, max: 180, step: 1, unit: '°'),
      ],
    PoseJoint.leftElbow || PoseJoint.rightElbow => const [
        _PoseField('rx', '弯曲 X', min: -180, max: 180, step: 1, unit: '°'),
        _PoseField('ry', '扭转 Y', min: -180, max: 180, step: 1, unit: '°'),
      ],
    PoseJoint.leftWrist || PoseJoint.rightWrist => const [
        _PoseField('rx', 'X 旋转', min: -180, max: 180, step: 1, unit: '°'),
        _PoseField('ry', 'Y 旋转', min: -180, max: 180, step: 1, unit: '°'),
        _PoseField('rz', 'Z 旋转', min: -180, max: 180, step: 1, unit: '°'),
      ],
    PoseJoint.leftThigh || PoseJoint.rightThigh => const [
        _PoseField('rx', 'X 旋转', min: -180, max: 180, step: 1, unit: '°'),
        _PoseField('ry', 'Y 旋转', min: -180, max: 180, step: 1, unit: '°'),
        _PoseField('rz', 'Z 旋转', min: -180, max: 180, step: 1, unit: '°'),
      ],
    PoseJoint.leftKnee || PoseJoint.rightKnee => const [
        _PoseField('rx', '弯曲 X', min: -180, max: 180, step: 1, unit: '°'),
        _PoseField('ry', '扭转 Y', min: -180, max: 180, step: 1, unit: '°'),
      ],
    PoseJoint.leftAnkle || PoseJoint.rightAnkle => const [
        _PoseField('rx', 'X 旋转', min: -180, max: 180, step: 1, unit: '°'),
        _PoseField('ry', 'Y 旋转', min: -180, max: 180, step: 1, unit: '°'),
        _PoseField('rz', 'Z 旋转', min: -180, max: 180, step: 1, unit: '°'),
      ],
  };
}

double _jointValue(JointPose pose, String key) {
  return switch (key) {
    'rx' => pose.rx,
    'ry' => pose.ry,
    'rz' => pose.rz,
    'x' => pose.x,
    'y' => pose.y,
    'z' => pose.z,
    _ => 0,
  };
}

class _PoseCanvas extends StatelessWidget {
  const _PoseCanvas({
    required this.rig,
    required this.selected,
    required this.side,
    required this.color,
    required this.onSelect,
  });

  final PoseRig rig;
  final PoseJoint selected;
  final bool side;
  final Color color;
  final ValueChanged<PoseJoint> onSelect;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final size = Size(constraints.maxWidth, constraints.maxHeight);
        final projection = _PreviewProjection.fit(rig, size, side: side);
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: (details) {
            final hit = projection.hitTest(details.localPosition);
            if (hit != null) {
              onSelect(hit);
            }
          },
          child: CustomPaint(
            size: size,
            painter: _PosePainter(
              rig: rig,
              projection: projection,
              selected: selected,
              side: side,
              color: color,
            ),
          ),
        );
      },
    );
  }
}

class _PreviewProjection {
  _PreviewProjection({
    required this.rig,
    required this.size,
    required this.side,
    required this.minX,
    required this.maxY,
    required this.scale,
    required this.offsetX,
    required this.offsetY,
  });

  final PoseRig rig;
  final Size size;
  final bool side;
  final double minX;
  final double maxY;
  final double scale;
  final double offsetX;
  final double offsetY;

  factory _PreviewProjection.fit(PoseRig rig, Size size, {required bool side}) {
    var minX = 0.0;
    var maxX = 0.0;
    var minY = 0.0;
    var maxY = 0.0;
    void include(Vector3 point) {
      final x = side ? point.z : point.x;
      minX = math.min(minX, x);
      maxX = math.max(maxX, x);
      minY = math.min(minY, point.y);
      maxY = math.max(maxY, point.y);
    }

    for (final bone in rig.bones) {
      include(bone.start);
      include(bone.end);
    }
    include(rig.headCenter);
    minY = math.min(minY, rig.headCenter.y - rig.headRadiusM);
    maxY = math.max(maxY, rig.headCenter.y + rig.headRadiusM);
    for (final joint in rig.joints.values) {
      include(joint);
    }
    final widthM = math.max(0.7, maxX - minX);
    final heightM = math.max(0.7, maxY - minY);
    final padding = 28.0;
    final scale = math.min(
      (size.width - padding * 2) / widthM,
      (size.height - padding * 2) / heightM,
    );
    final offsetX = (size.width - widthM * scale) / 2 - minX * scale;
    final offsetY = (size.height - heightM * scale) / 2 + maxY * scale;
    return _PreviewProjection(
      rig: rig,
      size: size,
      side: side,
      minX: minX,
      maxY: maxY,
      scale: scale,
      offsetX: offsetX,
      offsetY: offsetY,
    );
  }

  Offset project(Vector3 point) {
    final x = side ? point.z : point.x;
    return Offset(
      offsetX + x * scale,
      offsetY - point.y * scale,
    );
  }

  PoseJoint? hitTest(Offset position) {
    PoseJoint? nearest;
    var best = 14.0;
    for (final entry in rig.joints.entries) {
      final distance = (project(entry.value) - position).distance;
      if (distance < best) {
        best = distance;
        nearest = entry.key;
      }
    }
    return nearest;
  }
}

class _PosePainter extends CustomPainter {
  _PosePainter({
    required this.rig,
    required this.projection,
    required this.selected,
    required this.side,
    required this.color,
  });

  final PoseRig rig;
  final _PreviewProjection projection;
  final PoseJoint selected;
  final bool side;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final background = Paint()..color = const Color(0xFFF6F4F0);
    canvas.drawRect(Offset.zero & size, background);

    final fill = Paint()..color = color;
    for (final bone in rig.bones) {
      final start = projection.project(bone.start);
      final end = projection.project(bone.end);
      if (bone.isCylinder) {
        drawCylinder(
          canvas,
          start,
          end,
          bone.startWidthM * projection.scale,
          bone.endWidthM * projection.scale,
          color,
        );
      } else {
        drawTaperedLimb(
          canvas,
          start,
          end,
          bone.startWidthM * projection.scale,
          bone.endWidthM * projection.scale,
          fill,
        );
      }
    }
    drawSphericalHead(
      canvas,
      projection.project(rig.headCenter),
      rig.headRadiusM * projection.scale,
      color,
    );
    for (final entry in rig.joints.entries) {
      final point = projection.project(entry.value);
      final active = entry.key == selected;
      canvas.drawCircle(
        point,
        active ? 7 : 4,
        Paint()..color = active ? const Color(0xFFE4572E) : const Color(0xFF2E86AB),
      );
      canvas.drawCircle(
        point,
        active ? 7 : 4,
        Paint()
          ..color = Colors.white
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.4,
      );
      if (active) {
        final text = TextPainter(
          text: TextSpan(
            text: entry.key.label,
            style: const TextStyle(
              color: Color(0xFF2C2C2C),
              fontSize: 11,
              fontWeight: FontWeight.w600,
            ),
          ),
          textDirection: TextDirection.ltr,
        )..layout();
        text.paint(canvas, point + const Offset(9, -18));
      }
    }
  }

  @override
  bool shouldRepaint(covariant _PosePainter oldDelegate) => true;
}
