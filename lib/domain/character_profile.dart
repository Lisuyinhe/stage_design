import 'height_tier.dart';
import 'json_contract.dart';

/// 项目级角色档案：所有分镜/会话中的同一角色共享颜色与身高档位。
class CharacterProfile {
  const CharacterProfile({
    required this.id,
    required this.label,
    required this.color,
    required this.heightTier,
  });

  final String id;
  final String label;
  final String color;
  final HeightTier heightTier;

  CharacterProfile copyWith({
    String? id,
    String? label,
    String? color,
    HeightTier? heightTier,
  }) {
    return CharacterProfile(
      id: id ?? this.id,
      label: label ?? this.label,
      color: color ?? this.color,
      heightTier: heightTier ?? this.heightTier,
    );
  }

  factory CharacterProfile.fromJson(Map<String, dynamic> json) {
    final color = readString(json, 'color');
    if (!RegExp(r'^#[0-9A-Fa-f]{6}$').hasMatch(color)) {
      throw FormatException('字段 color 应为 #RRGGBB：$color');
    }
    final heightTier = HeightTier.tryParse(readString(json, 'heightTier'));
    if (heightTier == null) {
      throw FormatException('未知身高档位：${json['heightTier']}');
    }
    return CharacterProfile(
      id: readString(json, 'id'),
      label: readString(json, 'label'),
      color: color,
      heightTier: heightTier,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'label': label,
      'color': color,
      'heightTier': heightTier.wireValue,
    };
  }
}
