import 'package:material_ui/material_ui.dart';

import 'package:stage_design/data/pose_preset_file.dart';
import 'package:stage_design/dev/pose_editor_page.dart';
import 'package:stage_design/domain/pose_presets.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final fromFile = await loadPosePresets();
  if (fromFile != null) {
    PosePresets.setTable(fromFile);
  }
  runApp(const PoseEditorApp());
}

/// 外置开发者工具：编辑按体型区分的姿态预设，保存到项目根目录 JSON。
class PoseEditorApp extends StatelessWidget {
  const PoseEditorApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: '姿态预设编辑器',
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF3F5C8A)),
        useMaterial3: true,
      ),
      home: const PoseEditorPage(),
    );
  }
}
