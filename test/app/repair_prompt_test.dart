import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:stage_design/data/json_repair.dart';
import 'package:stage_design/repair_report_dialog.dart';

void main() {
  testWidgets('修复提示按文件分组展示字段与丢弃数量', (tester) async {
    final report = RepairReport();
    final file = report.file('session_1.json');
    file.field('title="恢复的会话"');
    file.drop(2);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => ElevatedButton(
              onPressed: () => showRepairReportDialog(context, report),
              child: const Text('显示修复提示'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('显示修复提示'));
    await tester.pumpAndSettle();

    expect(find.text('数据修复提示'), findsOneWidget);
    expect(find.text('session_1.json'), findsOneWidget);
    expect(find.textContaining('title="恢复的会话"'), findsOneWidget);
    expect(find.textContaining('丢弃损坏元素：2'), findsOneWidget);
  });

  testWidgets('没有修复项时不弹窗', (tester) async {
    final report = RepairReport();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => ElevatedButton(
              onPressed: () => showRepairReportDialog(context, report),
              child: const Text('显示修复提示'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('显示修复提示'));
    await tester.pumpAndSettle();
    expect(find.text('数据修复提示'), findsNothing);
  });
}
