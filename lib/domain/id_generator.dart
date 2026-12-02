/// 进程内唯一 ID：时间戳加自增序号，避免同一微秒内连续创建产生重复。
int _lastTimestamp = 0;
int _sequence = 0;

/// 生成带前缀的唯一 ID，例如 `shot_1700000000000000_0`。
String newId(String prefix) {
  final now = DateTime.now().microsecondsSinceEpoch;
  if (now > _lastTimestamp) {
    _lastTimestamp = now;
    _sequence = 0;
  } else {
    _sequence += 1;
  }
  return '${prefix}_${_lastTimestamp}_$_sequence';
}
