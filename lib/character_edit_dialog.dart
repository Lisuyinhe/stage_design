import 'package:material_ui/material_ui.dart';

import 'color_picker_dialog.dart';
import 'domain/actor_pose.dart';
import 'domain/height_tier.dart';
import 'height_tier_dialog.dart';

/// 编辑角色身高档、颜色与当前分镜姿态；返回新值或 null。
typedef CharacterEditValue = ({
  HeightTier heightTier,
  String color,
  ActorPose pose,
});

Future<CharacterEditValue?> showCharacterEditDialog(
  BuildContext context, {
  required String label,
  required HeightTier initialTier,
  required String initialColor,
  required ActorPose initialPose,
  required List<String> favorites,
  required ValueChanged<String> onSaveFavorite,
  ValueChanged<String>? onRemoveFavorite,
}) {
  return showDialog<CharacterEditValue>(
    context: context,
    builder: (_) => _CharacterEditDialog(
      label: label,
      initialTier: initialTier,
      initialColor: initialColor,
      initialPose: initialPose,
      favorites: favorites,
      onSaveFavorite: onSaveFavorite,
      onRemoveFavorite: onRemoveFavorite,
    ),
  );
}

class _CharacterEditDialog extends StatefulWidget {
  const _CharacterEditDialog({
    required this.label,
    required this.initialTier,
    required this.initialColor,
    required this.initialPose,
    required this.favorites,
    required this.onSaveFavorite,
    this.onRemoveFavorite,
  });

  final String label;
  final HeightTier initialTier;
  final String initialColor;
  final ActorPose initialPose;
  final List<String> favorites;
  final ValueChanged<String> onSaveFavorite;
  final ValueChanged<String>? onRemoveFavorite;

  @override
  State<_CharacterEditDialog> createState() => _CharacterEditDialogState();
}

class _CharacterEditDialogState extends State<_CharacterEditDialog> {
  late HeightTier _tier;
  late String _color;
  late ActorPose _pose;
  Offset _offset = Offset.zero;

  @override
  void initState() {
    super.initState();
    _tier = widget.initialTier;
    _color = widget.initialColor;
    _pose = widget.initialPose;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Transform.translate(
      offset: _offset,
      child: AlertDialog(
        title: MouseRegion(
          cursor: SystemMouseCursors.move,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onPanUpdate: (details) {
              setState(() => _offset += details.delta);
            },
            child: Row(
              children: [
                const Icon(Icons.drag_indicator, size: 18),
                const SizedBox(width: 6),
                Expanded(child: Text('编辑属性 · ${widget.label}')),
              ],
            ),
          ),
        ),
        content: SizedBox(
          width: 340,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('身高档位', style: theme.textTheme.bodySmall),
              const SizedBox(height: 4),
              Row(
                children: [
                  Expanded(
                    child: DropdownButtonFormField<HeightTier>(
                      initialValue: _tier,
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
                          setState(() => _tier = value);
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
              Text('姿态', style: theme.textTheme.bodySmall),
              const SizedBox(height: 4),
              DropdownButtonFormField<ActorPose>(
                initialValue: _pose,
                isExpanded: true,
                isDense: true,
                decoration: const InputDecoration(
                  isDense: true,
                  border: OutlineInputBorder(),
                ),
                items: [
                  for (final pose in ActorPose.values)
                    DropdownMenuItem(value: pose, child: Text(pose.label)),
                ],
                onChanged: (value) {
                  if (value != null) {
                    setState(() => _pose = value);
                  }
                },
              ),
              const SizedBox(height: 12),
              Text('颜色', style: theme.textTheme.bodySmall),
              const SizedBox(height: 4),
              Row(
                children: [
                  Container(
                    width: 28,
                    height: 28,
                    decoration: BoxDecoration(
                      color: Color(
                        int.parse(
                          'FF${_color.replaceFirst('#', '')}',
                          radix: 16,
                        ),
                      ),
                      borderRadius: BorderRadius.circular(6),
                    ),
                  ),
                  const SizedBox(width: 8),
                  TextButton(
                    onPressed: () async {
                      final selected = await showCharacterColorDialog(
                        context,
                        initialColor: _color,
                        favorites: widget.favorites,
                        onSaveFavorite: widget.onSaveFavorite,
                        onRemoveFavorite: widget.onRemoveFavorite,
                      );
                      if (selected != null && mounted) {
                        setState(() => _color = selected);
                      }
                    },
                    child: Text(_color),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                '身高/颜色同步项目内所有分镜；姿态只影响当前分镜。',
                style: theme.textTheme.bodySmall,
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(
              context,
              (heightTier: _tier, color: _color, pose: _pose),
            ),
            child: const Text('保存'),
          ),
        ],
      ),
    );
  }
}

/// 角色属性侧栏：手机端与控制面板相同，固定在底部区域右半。
class CharacterEditPanel extends StatefulWidget {
  const CharacterEditPanel({
    super.key,
    required this.label,
    required this.initialTier,
    required this.initialColor,
    required this.initialPose,
    required this.favorites,
    required this.onSaveFavorite,
    this.onRemoveFavorite,
    required this.onCancel,
    required this.onSubmit,
  });

  final String label;
  final HeightTier initialTier;
  final String initialColor;
  final ActorPose initialPose;
  final List<String> favorites;
  final ValueChanged<String> onSaveFavorite;
  final ValueChanged<String>? onRemoveFavorite;
  final VoidCallback onCancel;
  final ValueChanged<CharacterEditValue> onSubmit;

  @override
  State<CharacterEditPanel> createState() => _CharacterEditPanelState();
}

class _CharacterEditPanelState extends State<CharacterEditPanel> {
  late HeightTier _tier;
  late String _color;
  late ActorPose _pose;

  @override
  void initState() {
    super.initState();
    _tier = widget.initialTier;
    _color = widget.initialColor;
    _pose = widget.initialPose;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Material(
      elevation: 8,
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.person_outline, size: 18),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          '编辑属性 · ${widget.label}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                      ),
                    ],
                  ),
                  const Divider(height: 12),
                  Text('身高档位', style: theme.textTheme.bodySmall),
                  const SizedBox(height: 4),
                  DropdownButtonFormField<HeightTier>(
                    initialValue: _tier,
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
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                    ],
                    onChanged: (value) {
                      if (value != null) {
                        setState(() => _tier = value);
                      }
                    },
                  ),
                  const SizedBox(height: 8),
                  Text('姿态', style: theme.textTheme.bodySmall),
                  const SizedBox(height: 4),
                  DropdownButtonFormField<ActorPose>(
                    initialValue: _pose,
                    isExpanded: true,
                    isDense: true,
                    decoration: const InputDecoration(
                      isDense: true,
                      border: OutlineInputBorder(),
                    ),
                    items: [
                      for (final pose in ActorPose.values)
                        DropdownMenuItem(
                          value: pose,
                          child: Text(pose.label),
                        ),
                    ],
                    onChanged: (value) {
                      if (value != null) {
                        setState(() => _pose = value);
                      }
                    },
                  ),
                  const SizedBox(height: 8),
                  Text('颜色', style: theme.textTheme.bodySmall),
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      Container(
                        width: 24,
                        height: 24,
                        decoration: BoxDecoration(
                          color: Color(
                            int.parse(
                              'FF${_color.replaceFirst('#', '')}',
                              radix: 16,
                            ),
                          ),
                          borderRadius: BorderRadius.circular(6),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: TextButton(
                          style: TextButton.styleFrom(
                            padding: const EdgeInsets.symmetric(horizontal: 4),
                            minimumSize: const Size(0, 32),
                          ),
                          onPressed: () async {
                            final selected = await showCharacterColorDialog(
                              context,
                              initialColor: _color,
                              favorites: widget.favorites,
                              onSaveFavorite: widget.onSaveFavorite,
                              onRemoveFavorite: widget.onRemoveFavorite,
                            );
                            if (selected != null && mounted) {
                              setState(() => _color = selected);
                            }
                          },
                          child: Text(
                            _color,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    '身高/颜色同步所有分镜；姿态只影响当前分镜。',
                    style: theme.textTheme.bodySmall,
                  ),
                ],
              ),
            ),
          ),
          const Divider(height: 1),
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 6, 8, 8),
            child: Row(
              children: [
                Expanded(
                  child: TextButton(
                    style: TextButton.styleFrom(
                      padding: EdgeInsets.zero,
                      minimumSize: const Size(0, 36),
                    ),
                    onPressed: widget.onCancel,
                    child: const Text('取消'),
                  ),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: FilledButton(
                    style: FilledButton.styleFrom(
                      padding: EdgeInsets.zero,
                      minimumSize: const Size(0, 36),
                    ),
                    onPressed: () => widget.onSubmit((
                      heightTier: _tier,
                      color: _color,
                      pose: _pose,
                    )),
                    child: const Text('保存'),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
