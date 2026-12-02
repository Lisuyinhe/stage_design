import 'package:material_ui/material_ui.dart';

/// v1.0 手机竖屏布局断点。项目列表、设置、分镜表与会话页共用。
const double compactLayoutBreakpoint = 600;

/// 当前窗口是否使用单列手机布局。
bool useCompactLayout(BuildContext context) {
  return MediaQuery.sizeOf(context).width < compactLayoutBreakpoint;
}

/// 页面内容边距：手机 16，桌面 24。
EdgeInsets pagePadding(BuildContext context, {double bottom = 24}) {
  final horizontal = useCompactLayout(context) ? 16.0 : 24.0;
  return EdgeInsets.fromLTRB(horizontal, 16, horizontal, bottom);
}
