/// 平台 AI 能力开关：v1.0 改为 Android/Windows 均启用；
/// 密钥由用户在设置页配置，或桌面端读取自定义环境变量。
abstract final class AiAvailability {
  /// 可注入平台判断，便于单元测试；默认读取当前运行平台。
  static bool enabledForPlatform({bool? isAndroid}) {
    return true;
  }

  static bool get enabled => enabledForPlatform();
}
