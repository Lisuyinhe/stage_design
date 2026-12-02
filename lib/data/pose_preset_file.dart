import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';

import '../domain/pose_preset.dart';

/// 开发期姿态预设文件；应用启动时若存在则覆盖内置近似预设。
const String posePresetFileName = 'pose_presets.json';
const String posePresetAssetKey = 'assets/pose_presets.json';

Future<PosePresetTable?> loadPosePresets({
  String path = posePresetFileName,
}) async {
  final file = File(path);
  if (await file.exists()) {
    try {
      final table = _parse(await file.readAsString());
      if (table != null) {
        return table;
      }
    } catch (_) {
      // 开发文件损坏时继续尝试 APK 内置资源。
    }
  }
  try {
    final asset = await rootBundle.loadString(posePresetAssetKey);
    return _parse(asset);
  } catch (_) {
    return null;
  }
}

PosePresetTable? _parse(String source) {
  final decoded = jsonDecode(source);
  if (decoded is! Map) {
    return null;
  }
  return PosePresetTable.fromJson(Map<String, dynamic>.from(decoded));
}

Future<void> savePosePresets(
  PosePresetTable table, {
  String path = posePresetFileName,
}) async {
  final temp = File('$path.tmp');
  await temp.writeAsString(
    const JsonEncoder.withIndent('  ').convert(table.toJson()),
    flush: true,
  );
  await temp.rename(path);
}
