import 'package:flutter_test/flutter_test.dart';
import 'package:stage_design/data/pose_preset_file.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('APK 内置姿态预设资源可读取', () async {
    final table = await loadPosePresets(path: '__missing_pose_presets__.json');
    expect(table, isNotNull);
    expect(table!.poseOrder, isNotEmpty);
  });
}
