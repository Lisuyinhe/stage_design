import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:stage_design/height_tier_dialog.dart';

void main() {
  testWidgets('身高档位弹窗展示四档名称与身高', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => ElevatedButton(
              onPressed: () => showHeightTierDialog(context),
              child: const Text('打开说明'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开说明'));
    await tester.pumpAndSettle();

    expect(find.text('身高档位'), findsOneWidget);
    for (final label in ['小少女', '少年', '成女', '成男']) {
      expect(find.text(label), findsOneWidget);
    }
    for (final height in ['155 cm', '165 cm', '175 cm', '180 cm']) {
      expect(find.text(height), findsOneWidget);
    }
    expect(find.byKey(const ValueKey('height-tier-GIRL_155')), findsOneWidget);
    expect(find.byKey(const ValueKey('height-tier-MAN_180')), findsOneWidget);

    await tester.tap(find.text('关闭'));
    await tester.pumpAndSettle();
    expect(find.text('身高档位'), findsNothing);
  });
}
