import 'dart:async';
import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:material_ui/material_ui.dart';

import 'ai/ai_availability.dart';
import 'ai/ai_settings.dart';
import 'ai/connection_check.dart';
import 'ai/deepseek_config.dart';
import 'data/json_storage.dart';
import 'domain/app_settings.dart';
import 'ui/responsive.dart';

/// 设置页：展示方向定义、舞台显示默认值、AI 配置状态、网络连接检查与隐私说明。
class SettingsPage extends StatefulWidget {
  const SettingsPage({
    super.key,
    this.aiConfigStore,
    this.connectionChecker,
    this.settingsLoader,
    this.settingsSaver,
    this.storage,
  });

  final AiConfigStore? aiConfigStore;
  final Future<AiConnectionCheckResult> Function(DeepSeekConfig)?
  connectionChecker;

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
  final TextEditingController _baseUrlController = TextEditingController();
  final TextEditingController _modelController = TextEditingController();
  final TextEditingController _apiKeyController = TextEditingController();
  final TextEditingController _envVarController = TextEditingController();
  AiSettings _aiSettings = const AiSettings();
  bool _loadingAi = true;
  bool _savingAi = false;
  bool _testingAi = false;
  bool _obscureKey = true;
  String? _aiError;
  AiConnectionCheckResult? _connectionResult;
  AppSettings _settings = AppSettings.defaults;
  bool _savingSettings = false;
  bool _backingUp = false;
  bool _restoringBackup = false;

  bool get _desktop =>
      Platform.isWindows || Platform.isLinux || Platform.isMacOS;

  @override
  void initState() {
    super.initState();
    unawaited(_loadAiSettings());
    unawaited(_loadSettings());
  }

  @override
  void dispose() {
    _baseUrlController.dispose();
    _modelController.dispose();
    _apiKeyController.dispose();
    _envVarController.dispose();
    super.dispose();
  }

  Future<void> _loadAiSettings() async {
    try {
      final store = widget.aiConfigStore ?? await AiConfigStore.open();
      final settings = await store.load();
      if (!mounted) {
        return;
      }
      setState(() {
        _aiSettings = settings;
        _baseUrlController.text = settings.baseUrl;
        _modelController.text = settings.model;
        _apiKeyController.text = settings.apiKey;
        _envVarController.text = settings.apiKeyEnvVar;
        _loadingAi = false;
      });
    } catch (_) {
      if (!mounted) {
        return;
      }
      setState(() {
        _baseUrlController.text = AiSettings.defaultBaseUrl;
        _modelController.text = AiSettings.defaultModel;
        _envVarController.text = AiSettings.defaultEnvVar;
        _aiError = 'AI 配置读取失败，请重新填写后保存';
        _loadingAi = false;
      });
    }
  }

  AiSettings _settingsFromForm() {
    return _aiSettings.copyWith(
      baseUrl: _baseUrlController.text,
      model: _modelController.text,
      apiKey: _aiSettings.authMode == AiAuthMode.environment
          ? ''
          : _apiKeyController.text,
      apiKeyEnvVar: _envVarController.text,
    );
  }

  Future<void> _saveAiSettings() async {
    if (_savingAi) {
      return;
    }
    final settings = _settingsFromForm();
    try {
      settings.validateForSave();
    } on MissingApiKeyException catch (error) {
      setState(() => _aiError = error.message);
      return;
    } on AiConfigException catch (error) {
      setState(() => _aiError = error.message);
      return;
    }
    setState(() {
      _aiError = null;
      _savingAi = true;
    });
    try {
      final store = widget.aiConfigStore ?? await AiConfigStore.open();
      await store.save(settings);
      if (!mounted) {
        return;
      }
      setState(() {
        _aiSettings = settings;
        _savingAi = false;
      });
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('AI 配置已保存')));
    } catch (_) {
      if (!mounted) {
        return;
      }
      setState(() {
        _savingAi = false;
        _aiError = 'AI 配置保存失败，请检查应用目录权限';
      });
    }
  }

  Future<void> _testAiConnection() async {
    if (_testingAi) {
      return;
    }
    final settings = _settingsFromForm();
    DeepSeekConfig config;
    try {
      config = settings.resolve();
    } on MissingApiKeyException catch (error) {
      setState(() {
        _aiError = error.message;
        _connectionResult = null;
      });
      return;
    } on AiConfigException catch (error) {
      setState(() {
        _aiError = error.message;
        _connectionResult = null;
      });
      return;
    }
    setState(() {
      _aiError = null;
      _testingAi = true;
      _connectionResult = null;
    });
    final checker =
        widget.connectionChecker ?? (config) => checkAiConnection(config);
    final result = await checker(config);
    if (!mounted) {
      return;
    }
    setState(() {
      _testingAi = false;
      _connectionResult = result;
    });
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
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('设置保存失败，请稍后重试')));
      return;
    }
    if (!mounted) {
      return;
    }
    setState(() => _savingSettings = false);
  }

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
        const SnackBar(
          content: Text('已备份到 下载/StageDesign/stage_design_backup.zip'),
        ),
      );
    } catch (_) {
      if (!mounted) {
        return;
      }
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('备份失败，请稍后重试')));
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
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('恢复失败，请确认选择的是项目备份 zip')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final aiEnabled = AiAvailability.enabled;
    return Scaffold(
      appBar: AppBar(title: const Text('设置')),
      body: SafeArea(
        top: false,
        child: ListView(
          padding: pagePadding(context, bottom: 32),
          children: [
            if (aiEnabled) ...[
              Text('AI 服务（OpenAI 兼容）', style: theme.textTheme.titleMedium),
              const SizedBox(height: 8),
              _buildAiSection(theme),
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
                          ? '项目与分镜保存在本机；聊天内容会发送给你配置的 OpenAI 兼容服务。'
                          : '项目与分镜只保存在本机，不发送到任何 AI 服务。',
                      style: theme.textTheme.bodyMedium,
                    ),
                    const SizedBox(height: 8),
                    Text(
                      aiEnabled
                          ? '无账号、无云端同步。除你配置的 AI 服务外不发起业务网络请求。'
                          : '无账号、无云端同步、无模型请求。',
                      style: theme.textTheme.bodyMedium,
                    ),
                    if (aiEnabled) ...[
                      const SizedBox(height: 8),
                      Text(
                        'API Key 保存在本机 AI 配置文件中，不写入项目数据、备份包或日志；PC 可选择从系统环境变量读取。',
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

  Widget _buildAiSection(ThemeData theme) {
    final showEnvMode =
        _desktop && _aiSettings.authMode == AiAuthMode.environment;
    final configured = showEnvMode
        ? _baseUrlController.text.trim().isNotEmpty &&
              _modelController.text.trim().isNotEmpty &&
              _envVarController.text.trim().isNotEmpty
        : _baseUrlController.text.trim().isNotEmpty &&
              _modelController.text.trim().isNotEmpty &&
              _apiKeyController.text.trim().isNotEmpty;
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(
                  configured
                      ? Icons.check_circle_outline
                      : Icons.settings_outlined,
                  color: configured
                      ? theme.colorScheme.primary
                      : theme.colorScheme.outline,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    _loadingAi
                        ? '正在读取 AI 配置…'
                        : (configured ? '已配置 AI 服务' : '尚未配置 AI 服务'),
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                ),
              ],
            ),
            if (_loadingAi) ...[
              const SizedBox(height: 8),
              const Text('正在读取本机 AI 配置…'),
            ],
            const SizedBox(height: 12),
            if (_desktop) ...[
              Wrap(
                spacing: 8,
                children: [
                  ChoiceChip(
                    label: const Text('填写 API Key'),
                    selected: _aiSettings.authMode == AiAuthMode.apiKey,
                    onSelected: (_) => setState(
                      () => _aiSettings = _aiSettings.copyWith(
                        authMode: AiAuthMode.apiKey,
                      ),
                    ),
                  ),
                  ChoiceChip(
                    label: const Text('系统环境变量'),
                    selected: _aiSettings.authMode == AiAuthMode.environment,
                    onSelected: (_) => setState(
                      () => _aiSettings = _aiSettings.copyWith(
                        authMode: AiAuthMode.environment,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
            ],
            TextField(
              key: const ValueKey('ai-base-url'),
              controller: _baseUrlController,
              enabled: !_loadingAi,
              keyboardType: TextInputType.url,
              autocorrect: false,
              decoration: const InputDecoration(
                labelText: 'Base URL',
                hintText: 'https://api.openai.com/v1',
                helperText: '/chat/completions 会追加到 Base URL 后面',
                border: OutlineInputBorder(),
              ),
              onChanged: (_) => setState(() {}),
            ),
            const SizedBox(height: 12),
            TextField(
              key: const ValueKey('ai-model'),
              controller: _modelController,
              enabled: !_loadingAi,
              autocorrect: false,
              decoration: const InputDecoration(
                labelText: '模型名',
                hintText: '例如 gpt-4o-mini、deepseek-chat',
                border: OutlineInputBorder(),
              ),
              onChanged: (_) => setState(() {}),
            ),
            const SizedBox(height: 12),
            if (showEnvMode)
              TextField(
                key: const ValueKey('ai-env-var'),
                controller: _envVarController,
                enabled: !_loadingAi,
                autocorrect: false,
                decoration: const InputDecoration(
                  labelText: 'API Key 环境变量名',
                  hintText: '例如 OPENAI_API_KEY',
                  helperText: '只读取系统环境变量，不把密钥写入配置文件',
                  border: OutlineInputBorder(),
                ),
                onChanged: (_) => setState(() {}),
              )
            else
              TextField(
                key: const ValueKey('ai-api-key'),
                controller: _apiKeyController,
                enabled: !_loadingAi,
                obscureText: _obscureKey,
                autocorrect: false,
                enableSuggestions: false,
                decoration: InputDecoration(
                  labelText: 'API Key',
                  hintText: '粘贴服务商提供的密钥',
                  border: const OutlineInputBorder(),
                  suffixIcon: IconButton(
                    tooltip: _obscureKey ? '显示密钥' : '隐藏密钥',
                    onPressed: () => setState(() => _obscureKey = !_obscureKey),
                    icon: Icon(
                      _obscureKey ? Icons.visibility : Icons.visibility_off,
                    ),
                  ),
                ),
                onChanged: (_) => setState(() {}),
              ),
            const SizedBox(height: 8),
            Text(
              _desktop
                  ? 'API Key 只保存在本机配置文件中；也可改用系统环境变量。'
                  : 'API Key 只保存在本机配置文件中，不进入项目备份和聊天记录。',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.outline,
              ),
            ),
            if (_aiError != null) ...[
              const SizedBox(height: 8),
              Text(_aiError!, style: TextStyle(color: theme.colorScheme.error)),
            ],
            if (_connectionResult != null) ...[
              const SizedBox(height: 8),
              Text(
                _connectionResult!.message,
                style: TextStyle(
                  color: _connectionResult!.ok
                      ? theme.colorScheme.primary
                      : theme.colorScheme.error,
                ),
              ),
            ],
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                FilledButton.icon(
                  onPressed: (_loadingAi || _savingAi)
                      ? null
                      : () => unawaited(_saveAiSettings()),
                  icon: _savingAi
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.save_outlined, size: 18),
                  label: const Text('保存配置'),
                ),
                OutlinedButton.icon(
                  onPressed: (_loadingAi || _testingAi)
                      ? null
                      : () => unawaited(_testAiConnection()),
                  icon: _testingAi
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.wifi_tethering, size: 18),
                  label: const Text('测试连接'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
