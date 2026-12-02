import 'package:file_selector/file_selector.dart';

/// 系统保存对话框：返回用户选择的完整路径；取消时返回 null。
typedef SavePathPicker = Future<String?> Function({
  required String suggestedName,
  required String extension,
  required String typeLabel,
});

/// 系统打开对话框：选择背景图，返回完整路径；取消时返回 null。
typedef BackgroundPathPicker = Future<String?> Function();

/// 使用系统保存对话框让用户选择导出位置。
Future<String?> pickSavePath({
  required String suggestedName,
  required String extension,
  required String typeLabel,
}) async {
  final location = await getSaveLocation(
    suggestedName: suggestedName,
    acceptedTypeGroups: [
      XTypeGroup(label: typeLabel, extensions: [extension]),
    ],
  );
  return location?.path;
}

/// 使用系统打开对话框选择 png/jpg 背景图。
Future<String?> pickBackgroundPath() async {
  final file = await openFile(
    acceptedTypeGroups: [
      XTypeGroup(label: '舞台背景图', extensions: ['png', 'jpg', 'jpeg']),
    ],
  );
  return file?.path;
}
