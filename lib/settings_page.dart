import 'dart:async';
import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:material_ui/material_ui.dart';

import 'ai/ai_availability.dart';
import 'ai/connection_check.dart';
import 'ai/deepseek_config.dart';
import 'data/json_storage.dart';
import 'domain/app_settings.dart';
import 'ui/responsive.dart';

/// 设置页：展示方向定义、舞台显示默认值、AI 配置状态、网络连接检查与隐私说明。
class SettingsPage extends StatefulWidget {
  const SettingsPage({
    super.key,
    this.configLoader = DeepSeekConfig.fromEnvironment,
    this.connectionChecker,
    this.settingsLoader,
    this.settingsSaver,
    this.storage,
  });

  final DeepSeekConfig Function() configLoader;
  final Future<bool> Function()? connectionChecker;

  /// 读取应用设置；为空时使用默认值（便于只测试 AI 区域）。
  final Future<AppSettings> Function()? settingsLoader;

  /// 保存应用设置；为空时只改页面内状态。
  final Future<void> Function(AppSettings)? settingsSaver;

  /// 用于备份/恢复的数据存储；为空时在操作时打开默认目录。
  final JsonStorage? storage;

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  DeepSeekConfig? _config;
  String? _configError;
  bool? _connected;
  bool _checking = false;
  AppSettings _settings = AppSettings.defaults;
  bool _savingSettings = false;
  bool _backingUp = false;
  bool _restoringBackup = false;

  @override
  void initState() {
    super.initState();
    if (AiAvailability.enabled) {
      try {
        _config = widget.configLoader();
      } on MissingApiKeyException catch (error) {
        _configError = error.message;
      }
    }
    unawaited(_loadSettings());
  }

  Future<void> _loadSettings() async {
    final loader = widget.settingsLoader;
    if (loader == null) {
      return;
    }
    try {
      final settings = await loader();
      if (!mounted) {
        return;
      }
      setState(() => _settings = settings);
    } catch (_) {
      if (!mounted) {
        return;
      }
      setState(() => _settings = AppSettings.defaults);
    }
  }

  Future<void> _updateSettings(AppSettings next) async {
    if (_savingSettings) {
      return;
    }
    final previous = _settings;
    setState(() {
      _settings = next;
      _savingSettings = true;
    });
    final saver = widget.settingsSaver;
    if (saver == null) {
      setState(() => _savingSettings = false);
      return;
    }
    try {
      await saver(next);
    } catch (_) {
      if (!mounted) {
        return;
      }
      setState(() {
        _settings = previous;
        _savingSettings = false;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('设置保存失败，请稍后重试')),
      );
      return;
    }
    if (!mounted) {
      return;
    }
    setState(() => _savingSettings = false);
  }

  String get _baseUrl => _config?.baseUrl ?? 'https://api.deepseek.com';

  Future<void> _backupNow() async {
    if (_backingUp) {
      return;
    }
    setState(() => _backingUp = true);
    try {
      final storage = widget.storage ?? await JsonStorage.open();
      await storage.backupNow();
      if (!mounted) {
        return;
      }
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('已备份到 下载/StageDesign/stage_design_backup.zip')),
      );
    } catch (_) {
      if (!mounted) {
        return;
      }
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('备份失败，请稍后重试')),
      );
    } finally {
      if (mounted) {
        setState(() => _backingUp = false);
      }
    }
  }

  Future<void> _restoreBackup() async {
    if (_restoringBackup) {
      return;
    }
    const typeGroup = XTypeGroup(label: '项目备份', extensions: ['zip']);
    final file = await openFile(acceptedTypeGroups: const [typeGroup]);
    if (file == null || !mounted) {
      return;
    }
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('从备份恢复'),
        content: const Text('恢复会覆盖当前项目数据，是否继续？'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('恢复'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) {
      return;
    }
    setState(() => _restoringBackup = true);
    try {
      final bytes = await file.readAsBytes();
      final storage = widget.storage ?? await JsonStorage.open();
      await storage.restoreFromBackupBytes(bytes);
      if (!mounted) {
        return;
      }
      Navigator.pop(context, true);
    } catch (_) {
      if (!mounted) {
        return;
      }
      setState(() => _restoringBackup = false);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('恢复失败，请确认选择的是项目备份 zip')),
      );
    }
  }

  Future<void> _checkConnection() async {
    setState(() => _checking = true);
    final checker =
        widget.connectionChecker ??
        () => checkAiConnection(Uri.parse(_baseUrl));
    final connected = await checker();
    if (!mounted) {
      return;
    }
    setState(() {
      _connected = connected;
      _checking = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final config = _config;
    final error = _configError;
    final connected = _connected;
    final compact = useCompactLayout(context);
    final aiEnabled = AiAvailability.enabled;
    return Scaffold(
      appBar: AppBar(title: const Text('设置')),
      body: SafeArea(
        top: false,
        child: ListView(
          padding: pagePadding(context, bottom: 32),
          children: [
          if (aiEnabled) ...[
          Text('AI 服务', style: theme.textTheme.titleMedium),
          const SizedBox(height: 8),
          Card(
            margin: EdgeInsets.zero,
            child: error != null
                ? ListTile(
                    leading: Icon(
                      Icons.error_outline,
                      color: theme.colorScheme.error,
                    ),
                    title: Text(error),
                    subtitle: const Text('聊天暂不可用，本地编辑、渲染与导出仍可使用'),
                  )
                : ListTile(
                    leading: Icon(
                      Icons.check_circle_outline,
                      color: theme.colorScheme.primary,
                    ),
                    title: const Text('DSH_DEEPSEEK_KEY 已配置'),
                    subtitle: Text('模型 ${config!.model} · ${config.baseUrl}'),
                  ),
          ),
          const SizedBox(height: 8),
          _connectionCard(theme, connected, compact),
          const SizedBox(height: 24),
          ],
          Text('隐私与数据', style: theme.textTheme.titleMedium),
          const SizedBox(height: 8),
          Card(
            margin: EdgeInsets.zero,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    aiEnabled
                        ? '项目与分镜保存在本机；聊天内容会发送给 DeepSeek 用于生成回复。'
                        : '项目与分镜只保存在本机，不发送到任何 AI 服务。',
                    style: theme.textTheme.bodyMedium,
                  ),
                  const SizedBox(height: 8),
                  Text(
                    aiEnabled
                        ? '无账号、无云端同步。除 DeepSeek 接口外不发起业务网络请求。'
                        : '无账号、无云端同步、无模型请求。',
                    style: theme.textTheme.bodyMedium,
                  ),
                  if (aiEnabled) ...[
                  const SizedBox(height: 8),
                  Text(
                    aiEnabled
                        ? '密钥只从构建时 --dart-define 或系统环境变量 DSH_DEEPSEEK_KEY 读取，不写入项目文件或日志。'
                        : '密钥只从系统环境变量 DSH_DEEPSEEK_KEY 读取，不写入项目文件或日志。',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.outline,
                    ),
                  ),
                  ],
                ],
              ),
            ),
          ),
          if (Platform.isAndroid) ...[
            const SizedBox(height: 12),
            Card(
              margin: EdgeInsets.zero,
              child: Column(
                children: [
                  ListTile(
                    leading: const Icon(Icons.save_outlined),
                    title: const Text('项目自动备份'),
                    subtitle: const Text(
                      '保存到 下载/StageDesign/stage_design_backup.zip；卸载重装后可从该文件恢复',
                    ),
                    trailing: TextButton(
                      onPressed: _backingUp ? null : _backupNow,
                      child: Text(_backingUp ? '备份中…' : '立即备份'),
                    ),
                  ),
                  const Divider(height: 1),
                  ListTile(
                    leading: const Icon(Icons.restore_outlined),
                    title: const Text('从备份恢复'),
                    subtitle: const Text('选择备份 zip，恢复项目、分镜与聊天记录'),
                    trailing: TextButton(
                      onPressed: _restoringBackup ? null : _restoreBackup,
                      child: Text(_restoringBackup ? '恢复中…' : '选择文件'),
                    ),
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 24),
          Text('方向定义', style: theme.textTheme.titleMedium),
          const SizedBox(height: 8),
          Card(
            margin: EdgeInsets.zero,
            child: Column(
              children: [
                SwitchListTile(
                  title: const Text('左右反转'),
                  subtitle: const Text('用户说「左 / 右」时交换物理方向'),
                  value: _settings.reverseLeftRight,
                  onChanged: _savingSettings
                      ? null
                      : (value) => unawaited(
                          _updateSettings(
                            _settings.copyWith(reverseLeftRight: value),
                          ),
                        ),
                ),
                const Divider(height: 1),
                SwitchListTile(
                  title: const Text('前后反转'),
                  subtitle: const Text('用户说「前 / 后」时交换物理方向'),
                  value: _settings.reverseFrontBack,
                  onChanged: _savingSettings
                      ? null
                      : (value) => unawaited(
                          _updateSettings(
                            _settings.copyWith(reverseFrontBack: value),
                          ),
                        ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 24),
          Text('舞台显示', style: theme.textTheme.titleMedium),
          const SizedBox(height: 8),
          Card(
            margin: EdgeInsets.zero,
            child: SwitchListTile(
              title: const Text('坐标轴 / 行列号'),
              subtitle: const Text('进入会话时默认显示坐标轴与行列号'),
              value: _settings.showAxisAndCellLabels,
              onChanged: _savingSettings
                  ? null
                  : (value) => unawaited(
                      _updateSettings(
                        _settings.copyWith(showAxisAndCellLabels: value),
                      ),
                    ),
            ),
          ),
        ],
        ),
      ),
    );
  }

  Widget _connectionCard(ThemeData theme, bool? connected, bool compact) {
    final button = OutlinedButton(
      onPressed: _checking ? null : _checkConnection,
      child: _checking
          ? const SizedBox(
              width: 16,
              height: 16,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : const Text('检查连接'),
    );
    if (!compact) {
      return Card(
        margin: EdgeInsets.zero,
        child: ListTile(
          leading: const Icon(Icons.wifi),
          title: Text('网络状态：${_connectionLabel(connected)}'),
          subtitle: const Text('聊天需要联网；离线时本地编辑、渲染与导出仍可使用'),
          trailing: button,
        ),
      );
    }
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Icon(Icons.wifi),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('网络状态：${_connectionLabel(connected)}'),
                      const SizedBox(height: 4),
                      Text(
                        '聊天需要联网；离线时本地编辑、渲染与导出仍可使用',
                        style: theme.textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Align(alignment: Alignment.centerRight, child: button),
          ],
        ),
      ),
    );
  }

  String _connectionLabel(bool? connected) {
    if (connected == null) {
      return '未检查';
    }
    return connected ? '已连接 AI 服务' : '无法连接 AI 服务';
  }
}
