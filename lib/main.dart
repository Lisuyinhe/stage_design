import 'package:material_ui/material_ui.dart';

import 'data/json_storage.dart';
import 'data/pose_preset_file.dart';
import 'ai/ai_settings.dart';
import 'ai/deepseek_config.dart';
import 'domain/pose_presets.dart';
import 'project_list_page.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final presets = await loadPosePresets();
  if (presets != null) {
    PosePresets.setTable(presets);
  }
  final storage = await JsonStorage.open();
  await storage.cleanupOrphanThumbnails();
  runApp(StageDesignApp(storage: storage));
}

/// 应用入口，启动后直接进入本地项目列表。
class StageDesignApp extends StatelessWidget {
  const StageDesignApp({
    super.key,
    required this.storage,
    this.configLoader,
    this.aiConfigStore,
  });

  final JsonStorage storage;
  final DeepSeekConfig Function()? configLoader;
  final AiConfigStore? aiConfigStore;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: '舞台走位导演助理',
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF3F5C8A)),
      ),
      home: ProjectListPage(
        storage: storage,
        configLoader: configLoader,
        aiConfigStore: aiConfigStore,
      ),
    );
  }
}
