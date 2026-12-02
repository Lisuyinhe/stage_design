import 'package:material_ui/material_ui.dart';

import 'color_picker_dialog.dart';
import 'domain/actor.dart';
import 'domain/app_settings.dart';
import 'domain/direction_mapping.dart';
import 'domain/height_tier.dart';
import 'domain/stage_geometry.dart';
import 'height_tier_dialog.dart';

/// 表单可选初始位置（用户视角），物理区域按方向设置换算。
const List<String> _areaOptionLabels = ['左后', '右后', '左前', '右前', '中心'];

/// 按演员坐标落在九宫格的位置给出用户视角的方位文字。
String actorDirectionLabel(
  Actor actor,
  StageGeometry geometry, [
  DirectionPreference direction = DirectionPreference.defaults,
]) {
  final rect = geometry.stageRect;
  final column = ((actor.position.x - rect.minX) / rect.widthM * 3)
      .floor()
      .clamp(0, 2);
  final row = ((actor.position.z - rect.minZ) / rect.depthM * 3).floor().clamp(
    0,
    2,
  );
  final area = StageArea.values.firstWhere(
    (value) => value.column == column && value.row == row,
  );
  return userAreaWord(area, direction);
}

/// 角色浮动面板：列表勾选批量删除，或切换到表单添加角色（B-66、B-67）。
///
/// 面板只负责展示、勾选与表单校验；增删由会话页统一提交为草稿与撤销步骤，
/// 面板自身不写盘。
class ActorPanel extends StatefulWidget {
  const ActorPanel({
    super.key,
    required this.actors,
    required this.geometry,
    required this.onClose,
    required this.onDragUpdate,
    required this.onAdd,
    required this.onRemove,
    required this.isEditMode,
    required this.onEnterEditMode,
    required this.onConfirmEdit,
    required this.onCancelEdit,
    this.onSelectionChanged,
    this.onEditActor,
    this.favoriteColors = const [],
    this.onSaveFavoriteColor,
    this.onRemoveFavoriteColor,
    this.selectionLocked = false,
    this.direction = DirectionPreference.defaults,
    this.compact = false,
  });

  final List<Actor> actors;
  final StageGeometry geometry;
  final VoidCallback onClose;

  /// 标题栏拖动位移，由会话页换算为面板新位置并限制在窗口内。
  final ValueChanged<Offset> onDragUpdate;

  /// 添加角色；返回错误提示，返回 null 表示添加成功。
  final Future<String?> Function({
    required String name,
    required StageArea area,
    required HeightTier heightTier,
    required String color,
  })
  onAdd;

  /// 编辑已有角色的身高/颜色等档案属性。
  final Future<void> Function(Actor actor)? onEditActor;

  /// 全局常用颜色。
  final List<String> favoriteColors;

  /// 保存常用颜色回调。
  final ValueChanged<String>? onSaveFavoriteColor;

  /// 移除常用颜色回调。
  final ValueChanged<String>? onRemoveFavoriteColor;

  /// 批量删除已勾选角色。
  final Future<void> Function(Set<String> actorIds) onRemove;

  /// 当前会话页是否处于编辑模式（B-74）。
  final bool isEditMode;

  /// 点击"进入编辑模式"时调用，保存机位快照并切换状态。
  final VoidCallback onEnterEditMode;

  /// 编辑模式下点击"保存变更"时调用，退出编辑并恢复机位快照。
  final VoidCallback onConfirmEdit;

  /// 编辑模式下点击"取消"时调用，丢弃编辑并恢复机位快照。
  final VoidCallback onCancelEdit;

  /// 勾选集合变化时通知外部（控制面板需要知道选中了哪些角色）。
  final ValueChanged<Set<String>>? onSelectionChanged;

  /// 控制面板有未保存调整时锁定勾选，避免切换对象（B-76 选中锁定）。
  final bool selectionLocked;

  /// 方向偏好：角色方位文字与初始位置选项按用户视角显示。
  final DirectionPreference direction;

  /// 手机底部分栏：隐藏次要标题操作、压缩底部按钮并填满固定高度。
  final bool compact;

  @override
  State<ActorPanel> createState() => _ActorPanelState();
}

class _ActorPanelState extends State<ActorPanel> {
  final Set<String> _selected = {};
  final TextEditingController _nameController = TextEditingController();
  bool _editing = false;
  bool _submitting = false;
  StageArea _area = StageArea.center;
  HeightTier _heightTier = HeightTier.defaultTier;
  String _color = actorColorPalette.first;
  String? _errorText;

  @override
  void initState() {
    super.initState();
    _color = actorColorPalette[widget.actors.length % actorColorPalette.length];
  }

  @override
  void didUpdateWidget(covariant ActorPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 角色被删除或切换分镜后，移除已不存在的勾选。
    final existing = widget.actors.map((actor) => actor.id).toSet();
    final before = {..._selected};
    _selected.removeWhere((id) => !existing.contains(id));
    final after = {..._selected};
    // 只有选中集合真的变化时才通知外部，避免 SessionPage 无谓 rebuild。
    if (!_setEquals(before, after)) {
      widget.onSelectionChanged?.call(after);
    }
  }

  bool _setEquals(Set<String> a, Set<String> b) {
    if (a.length != b.length) return false;
    return a.every((e) => b.contains(e));
  }

  @override
  void dispose() {
    _nameController.dispose();
    super.dispose();
  }

  /// 标题栏紧凑按钮样式，避免 320 宽面板溢出。
  static final _compactButtonStyle = TextButton.styleFrom(
    padding: EdgeInsets.zero,
    minimumSize: const Size(0, 32),
    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    textStyle: const TextStyle(fontSize: 11),
  );

  void _toggle(String actorId) {
    if (widget.selectionLocked) return;
    setState(() {
      if (!_selected.remove(actorId)) {
        _selected.add(actorId);
      }
    });
    widget.onSelectionChanged?.call({..._selected});
  }

  /// 全选所有角色；勾选锁定（控制面板有未保存调整）时不可用。
  void _selectAll() {
    if (widget.selectionLocked) return;
    setState(() {
      _selected
        ..clear()
        ..addAll(widget.actors.map((actor) => actor.id));
    });
    widget.onSelectionChanged?.call({..._selected});
  }

  /// 清空已选角色；勾选锁定时不可用。
  void _clearSelection() {
    if (widget.selectionLocked) return;
    setState(() => _selected.clear());
    widget.onSelectionChanged?.call({..._selected});
  }

  void _switchToForm() {
    setState(() {
      _editing = true;
      _selected.clear();
      _nameController.clear();
      _area = StageArea.center;
      _heightTier = HeightTier.defaultTier;
      _color = actorColorPalette[widget.actors.length % actorColorPalette.length];
      _errorText = null;
    });
  }

  void _switchToList() {
    setState(() {
      _editing = false;
      _nameController.clear();
      _errorText = null;
    });
  }

  Future<void> _submit() async {
    if (_submitting) {
      return;
    }
    final name = _nameController.text.trim();
    if (name.isEmpty) {
      setState(() => _errorText = '角色名称不能为空');
      return;
    }
    setState(() {
      _errorText = null;
      _submitting = true;
    });
    final error = await widget.onAdd(
      name: name,
      area: _area,
      heightTier: _heightTier,
      color: _color,
    );
    if (!mounted) {
      return;
    }
    setState(() => _submitting = false);
    if (error != null) {
      setState(() => _errorText = error);
      return;
    }
    _switchToList();
  }

  Future<void> _removeSelected() async {
    if (_selected.isEmpty) {
      return;
    }
    final ids = {..._selected};
    await widget.onRemove(ids);
    if (!mounted) {
      return;
    }
    setState(() => _selected.removeAll(ids));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final inEdit = widget.isEditMode;
    // 编辑模式下强制展示列表视图，隐藏表单，同时勾选继续有效。
    final showList = inEdit || !_editing;
    return Material(
      elevation: 8,
      borderRadius: BorderRadius.circular(12),
      clipBehavior: Clip.antiAlias,
      child: Column(
        mainAxisSize: widget.compact ? MainAxisSize.max : MainAxisSize.min,
        children: [
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onPanUpdate: (details) => widget.onDragUpdate(details.delta),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
              child: Row(
                children: [
                  Text(
                    widget.compact
                        ? '角色'
                        : (inEdit
                              ? '角色（编辑中）'
                              : (_editing ? '添加角色' : '角色')),
                    style: theme.textTheme.titleMedium,
                  ),
                  const Spacer(),
                  if (showList && !widget.compact) ...[
                    TextButton(
                      style: _compactButtonStyle,
                      onPressed: widget.selectionLocked ||
                              widget.actors.isEmpty
                          ? null
                          : _selectAll,
                      child: const Text('全选'),
                    ),
                    TextButton(
                      style: _compactButtonStyle,
                      onPressed: widget.selectionLocked || _selected.isEmpty
                          ? null
                          : _clearSelection,
                      child: const Text('清空'),
                    ),
                  ],
                  IconButton(
                    tooltip: '关闭',
                    onPressed: widget.onClose,
                    icon: const Icon(Icons.close),
                  ),
                ],
              ),
            ),
          ),
          const Divider(height: 1),
          Flexible(
            child: showList ? _buildList(theme) : _buildForm(theme),
          ),
          const Divider(height: 1),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 4, 12, 4),
            child: Row(
              children: [
                if (inEdit) ...[
                  TextButton(
                    style: widget.compact ? _compactButtonStyle : null,
                    onPressed: widget.onCancelEdit,
                    child: const Text('取消'),
                  ),
                  const Spacer(),
                  FilledButton(
                    style: widget.compact
                        ? FilledButton.styleFrom(
                            padding: EdgeInsets.zero,
                            minimumSize: const Size(0, 32),
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            textStyle: const TextStyle(fontSize: 11),
                          )
                        : null,
                    onPressed: widget.onConfirmEdit,
                    child: Text(widget.compact ? '保存' : '保存变更'),
                  ),
                ] else if (_editing) ...[
                  TextButton(
                    style: widget.compact ? _compactButtonStyle : null,
                    onPressed: _switchToList,
                    child: const Text('取消'),
                  ),
                  const Spacer(),
                  FilledButton(
                    style: widget.compact
                        ? FilledButton.styleFrom(
                            padding: EdgeInsets.zero,
                            minimumSize: const Size(0, 32),
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            textStyle: const TextStyle(fontSize: 11),
                          )
                        : null,
                    onPressed: _submitting ? null : _submit,
                    child: const Text('添加'),
                  ),
                ] else if (widget.compact) ...[
                  Expanded(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.center,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          TextButton(
                            style: _compactButtonStyle,
                            onPressed: widget.onEnterEditMode,
                            child: const Text('编辑'),
                          ),
                          const SizedBox(width: 8),
                          TextButton(
                            style: _compactButtonStyle,
                            onPressed: _switchToForm,
                            child: const Text('添加'),
                          ),
                          const SizedBox(width: 8),
                          TextButton(
                            style: _compactButtonStyle,
                            onPressed: _selected.isEmpty
                                ? null
                                : _removeSelected,
                            child: Text('删(${_selected.length})'),
                          ),
                        ],
                      ),
                    ),
                  ),
                ] else ...[
                  TextButton(
                    style: TextButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      minimumSize: const Size(0, 36),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    onPressed: widget.onEnterEditMode,
                    child: const Text('编辑模式'),
                  ),
                  TextButton(
                    style: TextButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      minimumSize: const Size(0, 36),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    onPressed: _switchToForm,
                    child: const Text('添加角色'),
                  ),
                  const Spacer(),
                  FilledButton(
                    style: FilledButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      minimumSize: const Size(0, 36),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    onPressed:
                        _selected.isEmpty ? null : _removeSelected,
                    child: Text('删除所选（${_selected.length}）'),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildList(ThemeData theme) {
    if (widget.actors.isEmpty) {
      return const Padding(
        padding: EdgeInsets.all(24),
        child: Center(child: Text('当前分镜还没有角色')),
      );
    }
    return ListView.builder(
      shrinkWrap: true,
      itemCount: widget.actors.length,
      itemBuilder: (context, index) {
        final actor = widget.actors[index];
        return InkWell(
          onTap: () => _toggle(actor.id),
          child: Padding(
            padding: const EdgeInsets.only(right: 12),
            child: Row(
              children: [
                Checkbox(
                  value: _selected.contains(actor.id),
                  onChanged: widget.selectionLocked
                      ? null
                      : (_) => _toggle(actor.id),
                ),
                Container(
                  width: 12,
                  height: 12,
                  decoration: BoxDecoration(
                    color: _parseColor(actor.color),
                    shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    actor.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                if (!widget.compact)
                  Text(
                    actorDirectionLabel(
                      actor,
                      widget.geometry,
                      widget.direction,
                    ),
                    style: theme.textTheme.bodySmall,
                  ),
                if (widget.onEditActor != null)
                  IconButton(
                    tooltip: '编辑属性',
                    iconSize: widget.compact ? 16 : 18,
                    padding: EdgeInsets.zero,
                    visualDensity: VisualDensity.compact,
                    constraints: widget.compact
                        ? const BoxConstraints.tightFor(width: 28, height: 28)
                        : const BoxConstraints(),
                    onPressed: () => widget.onEditActor!(actor),
                    icon: const Icon(Icons.edit_outlined),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildForm(ThemeData theme) {
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextField(
            controller: _nameController,
            autofocus: true,
            decoration: InputDecoration(
              labelText: '角色名称',
              errorText: _errorText,
              isDense: true,
            ),
            onSubmitted: (_) {
              _submit();
            },
          ),
          const SizedBox(height: 12),
          Text('初始位置', style: theme.textTheme.bodySmall),
          const SizedBox(height: 4),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final label in _areaOptionLabels)
                ChoiceChip(
                  label: Text(label),
                  selected: _area == resolveUserArea(label, widget.direction),
                  onSelected: (_) => setState(
                    () => _area = resolveUserArea(label, widget.direction)!,
                  ),
                ),
            ],
          ),
          const SizedBox(height: 12),
          Text('身高档位', style: theme.textTheme.bodySmall),
          const SizedBox(height: 4),
          Row(
            children: [
              Expanded(
                child: DropdownButtonFormField<HeightTier>(
                  initialValue: _heightTier,
                  isExpanded: true,
                  isDense: true,
                  decoration: const InputDecoration(
                    isDense: true,
                    border: OutlineInputBorder(),
                  ),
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
                      setState(() => _heightTier = value);
                    }
                  },
                ),
              ),
              const SizedBox(width: 4),
              IconButton(
                tooltip: '身高档位说明',
                onPressed: () => showHeightTierDialog(context),
                icon: const Icon(Icons.info_outline),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Text('颜色', style: theme.textTheme.bodySmall),
              const SizedBox(width: 12),
              Container(
                width: 24,
                height: 24,
                decoration: BoxDecoration(
                  color: _parseColor(_color),
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(color: theme.colorScheme.outlineVariant),
                ),
              ),
              const SizedBox(width: 8),
              TextButton(
                onPressed: () async {
                  final selected = await showCharacterColorDialog(
                    context,
                    initialColor: _color,
                    favorites: widget.favoriteColors,
                    onSaveFavorite: (color) =>
                        widget.onSaveFavoriteColor?.call(color),
                    onRemoveFavorite: (color) =>
                        widget.onRemoveFavoriteColor?.call(color),
                  );
                  if (selected != null && mounted) {
                    setState(() => _color = selected);
                  }
                },
                child: Text(_color),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// 角色色板以 `#RRGGBB` 存储，这里转成画布用的颜色。
Color _parseColor(String value) {
  final hex = value.replaceFirst('#', '');
  return Color(int.parse('FF$hex', radix: 16));
}
