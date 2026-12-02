import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:stage_design/color_picker_dialog.dart';

void main() {
  testWidgets('颜色弹窗提供 HSV 滑块，右键常用色可移除', (tester) async {
    String? removed;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => ElevatedButton(
              onPressed: () => showCharacterColorDialog(
                context,
                initialColor: '#E4572E',
                favorites: const ['#E4572E'],
                onSaveFavorite: (_) {},
                onRemoveFavorite: (color) => removed = color,
              ),
              child: const Text('选色'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('选色'));
    await tester.pumpAndSettle();

    expect(find.byType(Slider), findsNWidgets(3));
    final field = tester.widget<TextField>(find.byType(TextField));
    tester.widget<Slider>(find.byType(Slider).first).onChanged!(120);
    await tester.pump();
    expect(field.controller!.text, isNot('#E4572E'));

    await tester.tap(
      find.byTooltip('#E4572E'),
      buttons: kSecondaryMouseButton,
    );
    await tester.pumpAndSettle();
    expect(find.text('移除常用颜色'), findsOneWidget);
    await tester.tap(find.text('移除常用颜色'));
    await tester.pumpAndSettle();
    expect(removed, '#E4572E');
  });
}
