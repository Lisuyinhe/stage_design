import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:stage_design/domain/actor_pose.dart';
import 'package:stage_design/domain/height_tier.dart';

import 'package:stage_design/dev/pose_editor_page.dart';

void main() {
  testWidgets('姿态编辑器可切换体型/姿态、点选关节并显示滑块', (tester) async {
    tester.view.physicalSize = const Size(1400, 1000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(const MaterialApp(home: PoseEditorPage()));
    await tester.pumpAndSettle();

    expect(find.text('姿态预设编辑器'), findsOneWidget);
    expect(find.byType(Slider), findsWidgets);
    expect(find.byTooltip('打开 AI 姿态助理'), findsOneWidget);

    final ball = find.byTooltip('打开 AI 姿态助理');
    final ballBefore = tester.getTopLeft(ball);
    await tester.drag(ball, const Offset(-80, -60));
    await tester.pump();
    expect(tester.getTopLeft(ball), isNot(equals(ballBefore)));

    await tester.tap(find.byTooltip('打开 AI 姿态助理'));
    await tester.pumpAndSettle();
    expect(find.text('AI 姿态助理'), findsOneWidget);
    expect(find.text("我可以帮你调整当前姿态。试试“做一个放松的坐姿”或“左手向前抬 30 度”。"), findsOneWidget);
    final chatTitle = find.text('AI 姿态助理');
    final chatBefore = tester.getTopLeft(chatTitle);
    await tester.drag(chatTitle, const Offset(-40, -30));
    await tester.pump();
    expect(tester.getTopLeft(chatTitle), isNot(equals(chatBefore)));
    await tester.tap(find.byTooltip('收起 AI 助理'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('左肩').first);
    await tester.pump();
    expect(find.text('X 旋转'), findsWidgets);
    expect(find.text('Y 旋转'), findsWidgets);
    expect(find.text('Z 旋转'), findsWidgets);

    final sliders = find.byType(Slider);
    final before = tester.widget<Slider>(sliders.first).value;
    tester.widget<Slider>(sliders.first).onChanged!(before + 15);
    await tester.pump();
    expect(tester.widget<Slider>(sliders.first).value, before + 15);

    await tester.tap(find.text('重置关节'));
    await tester.pump();
    expect(tester.widget<Slider>(sliders.first).value, 0);
    final undoButton = tester.widget<IconButton>(
      find.widgetWithIcon(IconButton, Icons.undo),
    );
    expect(undoButton.onPressed, isNotNull);
    undoButton.onPressed!.call();
    await tester.pump();
    expect(tester.widget<Slider>(sliders.first).value, before + 15);
    final redoButton = tester.widget<IconButton>(
      find.widgetWithIcon(IconButton, Icons.redo),
    );
    expect(redoButton.onPressed, isNotNull);
    redoButton.onPressed!.call();
    await tester.pump();
    expect(tester.widget<Slider>(sliders.first).value, 0);

    tester.widget<Slider>(sliders.first).onChanged!(20);
    await tester.pump();
    await tester.tapAt(tester.getCenter(sliders.first));
    await tester.pump(const Duration(milliseconds: 60));
    await tester.tapAt(tester.getCenter(sliders.first));
    await tester.pump();
    expect(tester.widget<Slider>(sliders.first).value, 0);

    await tester.tap(find.byType(DropdownButtonFormField<HeightTier>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('成男 · 180 cm').last);
    await tester.pumpAndSettle();
    expect(find.text('成男 · 180 cm'), findsOneWidget);

    await tester.tap(find.byType(DropdownButtonFormField<ActorPose>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('盘腿坐').last);
    await tester.pumpAndSettle();
    expect(find.text('盘腿坐'), findsWidgets);
  });

  testWidgets('复制单个体型参数后姿态菜单可粘贴到全体型', (tester) async {
    tester.view.physicalSize = const Size(1400, 1000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(const MaterialApp(home: PoseEditorPage()));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('姿态操作').first);
    await tester.pumpAndSettle();
    expect(find.text('粘贴到全体型'), findsNothing);
    await tester.tapAt(const Offset(700, 500));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('体型参数操作').at(3));
    await tester.pumpAndSettle();
    await tester.tap(find.text('复制该体型参数'));
    await tester.pumpAndSettle();
    expect(find.text('已复制 站立 · 成男'), findsOneWidget);

    await tester.tap(find.byTooltip('姿态操作').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('粘贴到全体型'));
    await tester.pumpAndSettle();
    expect(find.text('已粘贴到 站立 · 全体型'), findsOneWidget);
  });
}
