import 'json_contract.dart';

/// 舞台平面坐标，X 向右、Z 指向观众。
class Position2D {
  const Position2D({required this.x, required this.z});

  final double x;
  final double z;

  factory Position2D.fromJson(Map<String, dynamic> json) {
    return Position2D(x: readDouble(json, 'x'), z: readDouble(json, 'z'));
  }

  Map<String, dynamic> toJson() {
    return {'x': x, 'z': z};
  }
}
