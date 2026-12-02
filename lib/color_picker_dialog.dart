import 'package:material_ui/material_ui.dart';

import 'domain/color_utils.dart';
import 'domain/stage_geometry.dart';

/// 角色颜色选择弹窗；返回 `#RRGGBB` 或 null。
Future<String?> showCharacterColorDialog(
  BuildContext context, {
  required String initialColor,
  required List<String> favorites,
  required ValueChanged<String> onSaveFavorite,
  ValueChanged<String>? onRemoveFavorite,
}) {
  return showDialog<String>(
    context: context,
    builder: (_) => _CharacterColorDialog(
      initialColor: initialColor,
      favorites: favorites,
      onSaveFavorite: onSaveFavorite,
      onRemoveFavorite: onRemoveFavorite,
    ),
  );
}

class _CharacterColorDialog extends StatefulWidget {
  const _CharacterColorDialog({
    required this.initialColor,
    required this.favorites,
    required this.onSaveFavorite,
    this.onRemoveFavorite,
  });

  final String initialColor;
  final List<String> favorites;
  final ValueChanged<String> onSaveFavorite;
  final ValueChanged<String>? onRemoveFavorite;

  @override
  State<_CharacterColorDialog> createState() => _CharacterColorDialogState();
}

class _CharacterColorDialogState extends State<_CharacterColorDialog> {
  late final TextEditingController _controller;
  late List<String> _favorites;
  late HSVColor _hsv;
  String? _error;
  String _preview = '#E4572E';

  @override
  void initState() {
    super.initState();
    _preview = normalizeHexColor(widget.initialColor) ?? '#E4572E';
    _controller = TextEditingController(text: _preview);
    _favorites = [...widget.favorites];
    _hsv = HSVColor.fromColor(_colorFromHex(_preview));
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _select(String color) {
    setState(() {
      _preview = color;
      _controller.text = color;
      _hsv = HSVColor.fromColor(_colorFromHex(color));
      _error = null;
    });
  }

  void _commitText() {
    final normalized = normalizeHexColor(_controller.text);
    setState(() {
      _error = normalized == null ? '请输入 #RGB 或 #RRGGBB 颜色' : null;
      if (normalized != null) {
        _preview = normalized;
        _controller.text = normalized;
        _hsv = HSVColor.fromColor(_colorFromHex(normalized));
      }
    });
  }

  void _setHsv(HSVColor hsv) {
    final normalized = _hexFromColor(hsv.toColor());
    setState(() {
      _hsv = hsv;
      _preview = normalized;
      _controller.text = normalized;
      _error = null;
    });
  }

  Future<void> _showColorMenu(String color, Offset globalPosition) async {
    final isFavorite = _favorites.contains(color);
    final selected = await showMenu<String>(
      context: context,
      position: RelativeRect.fromLTRB(
        globalPosition.dx,
        globalPosition.dy,
        globalPosition.dx,
        globalPosition.dy,
      ),
      items: [
        PopupMenuItem(
          value: isFavorite ? 'remove' : 'add',
          child: Text(isFavorite ? '移除常用颜色' : '保存为常用颜色'),
        ),
        PopupMenuItem(value: 'select', child: const Text('使用此颜色')),
      ],
    );
    if (!mounted || selected == null) {
      return;
    }
    if (selected == 'remove') {
      setState(() => _favorites.remove(color));
      widget.onRemoveFavorite?.call(color);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('已移除常用颜色')),
      );
    } else if (selected == 'add') {
      setState(() => _favorites.insert(0, color));
      widget.onSaveFavorite(color);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('已保存常用颜色')),
      );
    } else if (selected == 'select') {
      _select(color);
    }
  }

  Widget _hsvSlider({
    required String label,
    required double value,
    required double max,
    required String display,
    required ValueChanged<double> onChanged,
  }) {
    return Row(
      children: [
        SizedBox(width: 18, child: Text(label)),
        Expanded(
          child: Slider(
            value: value.clamp(0, max),
            min: 0,
            max: max,
            onChanged: onChanged,
          ),
        ),
        SizedBox(
          width: 46,
          child: Text(display, textAlign: TextAlign.right),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = <String>{
      ...actorColorPalette,
      ..._favorites,
      _preview,
    }.toList(growable: false);
    return AlertDialog(
      title: const Text('角色颜色'),
      content: SizedBox(
        width: 360,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 48,
                  height: 48,
                  decoration: BoxDecoration(
                    color: _colorFromHex(_preview),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: theme.colorScheme.outlineVariant),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: TextField(
                    controller: _controller,
                    decoration: InputDecoration(
                      labelText: '十六进制颜色',
                      hintText: '#RRGGBB',
                      errorText: _error,
                      isDense: true,
                    ),
                    onChanged: (_) => _commitText(),
                    onSubmitted: (_) => _commitText(),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Text('HSV', style: theme.textTheme.bodySmall),
            _hsvSlider(
              label: 'H',
              value: _hsv.hue,
              max: 360,
              display: '${_hsv.hue.toStringAsFixed(0)}°',
              onChanged: (value) => _setHsv(_hsv.withHue(value)),
            ),
            _hsvSlider(
              label: 'S',
              value: _hsv.saturation,
              max: 1,
              display: '${(_hsv.saturation * 100).toStringAsFixed(0)}%',
              onChanged: (value) => _setHsv(_hsv.withSaturation(value)),
            ),
            _hsvSlider(
              label: 'V',
              value: _hsv.value,
              max: 1,
              display: '${(_hsv.value * 100).toStringAsFixed(0)}%',
              onChanged: (value) => _setHsv(_hsv.withValue(value)),
            ),
            const SizedBox(height: 8),
            Text('色板', style: theme.textTheme.bodySmall),
            const SizedBox(height: 6),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final color in colors)
                  Tooltip(
                    message: color,
                    child: GestureDetector(
                      onSecondaryTapDown: (details) =>
                          _showColorMenu(color, details.globalPosition),
                      child: InkWell(
                        onTap: () => _select(color),
                        borderRadius: BorderRadius.circular(6),
                        child: Container(
                          width: 30,
                          height: 30,
                          decoration: BoxDecoration(
                            color: _colorFromHex(color),
                            borderRadius: BorderRadius.circular(6),
                            border: Border.all(
                              color: color == _preview
                                  ? theme.colorScheme.primary
                                  : theme.colorScheme.outlineVariant,
                              width: color == _preview ? 2 : 1,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            Text(
              '常用颜色全局保存，可在任意项目使用。',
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
        TextButton(
          onPressed: () {
            final normalized = normalizeHexColor(_controller.text);
            if (normalized == null) {
              _commitText();
              return;
            }
            widget.onSaveFavorite(normalized);
            if (!_favorites.contains(normalized)) {
              setState(() => _favorites.insert(0, normalized));
            }
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(content: Text('已保存常用颜色')),
            );
          },
          child: const Text('保存常用色'),
        ),
        FilledButton(
          onPressed: () {
            final normalized = normalizeHexColor(_controller.text);
            if (normalized == null) {
              _commitText();
              return;
            }
            Navigator.pop(context, normalized);
          },
          child: const Text('确定'),
        ),
      ],
    );
  }
}

Color _colorFromHex(String hex) {
  return Color(int.parse('FF${hex.replaceFirst('#', '')}', radix: 16));
}

String _hexFromColor(Color color) {
  final value = color.toARGB32() & 0xFFFFFF;
  return '#${value.toRadixString(16).padLeft(6, '0').toUpperCase()}';
}
