/// 平台 AI 能力开关：v1.0 改为 Android/Windows 均启用；
/// Android 密钥通过构建时 `--dart-define` 注入。
abstract final class AiAvailability {
  /// 可注入平台判断，便于单元测试；默认读取当前运行平台。
  static bool enabledForPlatform({bool? isAndroid}) {
    return true;
  }

  static bool get enabled => enabledForPlatform();
}
