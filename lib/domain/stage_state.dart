import 'actor.dart';
import 'camera_state.dart';
import 'json_contract.dart';

enum ViewMode {
  top('TOP'),
  camera('CAMERA');

  const ViewMode(this.wireValue);

  final String wireValue;

  static ViewMode fromWire(String value) {
    for (final mode in values) {
      if (mode.wireValue == value) {
        return mode;
      }
    }
    throw FormatException('未知的视图模式：$value');
  }
}

/// 单个分镜的完整舞台状态。
class StageState {
  const StageState({
    required this.viewMode,
    required this.actors,
    required this.camera,
  });

  final ViewMode viewMode;
  final List<Actor> actors;
  final CameraState camera;

  /// 空舞台与默认机位，用于新建项目、空分镜以及删除全部分镜后的重建。
  static const StageState empty = StageState(
    viewMode: ViewMode.camera,
    actors: [],
    camera: CameraState(
      target: CameraTarget(type: CameraTargetType.stage),
      framing: CameraFraming.wide,
      angle: CameraAngle.eyeLevel,
      pitchDeg: 5,
      yawDeg: 0,
      distanceM: 12,
      fovDeg: 40,
      heightM: 1.6,
      follow: false,
    ),
  );

  factory StageState.fromJson(Map<String, dynamic> json) {
    final actors = readArray(json, 'actors')
        .map((value) {
          if (value is Map) {
            return Actor.fromJson(Map<String, dynamic>.from(value));
          }
          throw const FormatException('字段 actors 的元素应为对象');
        })
        .toList(growable: false);

    return StageState(
      viewMode: ViewMode.fromWire(readString(json, 'viewMode')),
      actors: actors,
      camera: CameraState.fromJson(readObject(json, 'camera')),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'viewMode': viewMode.wireValue,
      'actors': actors.map((actor) => actor.toJson()).toList(),
      'camera': camera.toJson(),
    };
  }
}
