/// 用户数据 JSON 的当前版本。
const int jsonSchemaVersion = 1;

/// 校验顶层 schemaVersion，未知版本直接拒绝解析。
void verifySchemaVersion(Map<String, dynamic> json) {
  final version = json['schemaVersion'];
  if (version != jsonSchemaVersion) {
    throw FormatException('不支持的 schemaVersion：$version');
  }
}

String readString(Map<String, dynamic> json, String key) {
  final value = json[key];
  if (value is String) {
    return value;
  }
  throw FormatException('字段 $key 应为字符串');
}

String? readOptionalString(Map<String, dynamic> json, String key) {
  final value = json[key];
  if (value == null || value is String) {
    return value as String?;
  }
  throw FormatException('字段 $key 应为字符串或 null');
}

int readInt(Map<String, dynamic> json, String key) {
  final value = json[key];
  if (value is int) {
    return value;
  }
  throw FormatException('字段 $key 应为整数');
}

double readDouble(Map<String, dynamic> json, String key) {
  final value = json[key];
  if (value is num) {
    return value.toDouble();
  }
  throw FormatException('字段 $key 应为数字');
}

bool readBool(Map<String, dynamic> json, String key) {
  final value = json[key];
  if (value is bool) {
    return value;
  }
  throw FormatException('字段 $key 应为布尔值');
}

Map<String, dynamic> readObject(Map<String, dynamic> json, String key) {
  final value = json[key];
  if (value is Map) {
    return Map<String, dynamic>.from(value);
  }
  throw FormatException('字段 $key 应为对象');
}

List<dynamic> readArray(Map<String, dynamic> json, String key) {
  final value = json[key];
  if (value is List) {
    return value;
  }
  throw FormatException('字段 $key 应为数组');
}

List<String> readStringList(Map<String, dynamic> json, String key) {
  final values = readArray(json, key);
  return values
      .map((value) {
        if (value is String) {
          return value;
        }
        throw FormatException('字段 $key 的元素应为字符串');
      })
      .toList(growable: false);
}

DateTime readDateTime(Map<String, dynamic> json, String key) {
  final value = readString(json, key);
  final parsed = DateTime.tryParse(value);
  if (parsed == null) {
    throw FormatException('字段 $key 不是有效的时间');
  }
  return parsed;
}
