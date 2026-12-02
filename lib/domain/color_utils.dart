/// 把用户输入的十六进制颜色规范化为 `#RRGGBB`。
///
/// 接受 `#RGB`、`#RRGGBB`，也接受不带 `#` 的形式；大小写统一为大写。
String? normalizeHexColor(String input) {
  var value = input.trim();
  if (value.startsWith('#')) {
    value = value.substring(1);
  }
  if (value.length == 3) {
    final chars = value.split('');
    value = chars.map((char) => '$char$char').join();
  }
  if (!RegExp(r'^[0-9A-Fa-f]{6}$').hasMatch(value)) {
    return null;
  }
  return '#${value.toUpperCase()}';
}

/// 命名色到 `#RRGGBB` 的映射；聊天与颜色选择共用。
const Map<String, String> namedActorColors = {
  '红': '#E4572E',
  '橙色': '#F4A259',
  '橙': '#F4A259',
  '黄': '#F2C14E',
  '绿色': '#6B8F71',
  '绿': '#6B8F71',
  '青': '#17BEBB',
  '蓝': '#2E86AB',
  '紫': '#8F3985',
  '粉': '#E8A0BF',
  '黑': '#1F1F1F',
  '白': '#FFFFFF',
  '灰': '#8A8A8A',
  '棕': '#8B5E3C',
  '肤色': '#E8B89B',
};

/// 解析命名色或十六进制；无法识别返回 null。
String? resolveActorColor(String input) {
  final normalized = normalizeHexColor(input);
  if (normalized != null) {
    return normalized;
  }
  final key = input.trim().replaceAll('色', '');
  return namedActorColors[key] ?? namedActorColors[input.trim()];
}
