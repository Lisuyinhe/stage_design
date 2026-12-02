import 'package:material_ui/material_ui.dart';

import 'data/json_repair.dart';

/// 显示一次进入操作的修复汇总；没有修复项时不弹窗。
Future<void> showRepairReportDialog(
  BuildContext context,
  RepairReport report,
) {
  final files = report.changedFiles;
  if (files.isEmpty) {
    return Future<void>.value();
  }
  return showDialog<void>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: const Text('数据修复提示'),
      content: SizedBox(
        width: 560,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 420),
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('以下文件在读取时被修复并已写回，原文件已备份为 .bak：'),
                const SizedBox(height: 12),
                for (final file in files) ...[
                  Text(
                    file.fileName,
                    style: Theme.of(dialogContext).textTheme.titleSmall,
                  ),
                  const SizedBox(height: 4),
                  Text(
                    file.rebuilt
                        ? '整体重建'
                        : '修复字段：${file.fields.join('、')}',
                    style: Theme.of(dialogContext).textTheme.bodySmall,
                  ),
                  if (file.dropped > 0)
                    Text(
                      '丢弃损坏元素：${file.dropped} 个',
                      style: Theme.of(dialogContext).textTheme.bodySmall,
                    ),
                  const SizedBox(height: 10),
                ],
              ],
            ),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(),
          child: const Text('我知道了'),
        ),
      ],
    ),
  );
}
