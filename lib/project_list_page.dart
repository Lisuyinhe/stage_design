import 'dart:io';

import 'package:material_ui/material_ui.dart';

import 'ai/ai_settings.dart';
import 'ai/deepseek_config.dart';
import 'data/json_repair.dart';
import 'data/json_storage.dart';
import 'dev/pose_editor_page.dart';
import 'domain/project.dart';
import 'domain/stage_geometry.dart';
import 'project_manager.dart';
import 'repair_report_dialog.dart';
import 'session_page.dart';
import 'settings_page.dart';
import 'ui/responsive.dart';

/// 无账号应用的首页，负责项目列表与项目管理操作。
class ProjectListPage extends StatefulWidget {
  const ProjectListPage({
    super.key,
    required this.storage,
    this.configLoader,
    this.aiConfigStore,
  });

  final JsonStorage storage;
  final DeepSeekConfig Function()? configLoader;
  final AiConfigStore? aiConfigStore;

  @override
  State<ProjectListPage> createState() => _ProjectListPageState();
}

class _ProjectListPageState extends State<ProjectListPage> {
  late final ProjectManager _manager;
  List<ProjectSummary>? _projects;
  Object? _error;

  @override
  void initState() {
    super.initState();
    _manager = ProjectManager(widget.storage);
    _load();
  }

  Future<void> _load() async {
    try {
      final report = RepairReport();
      final index = await widget.storage.loadIndex(report: report);
      if (!mounted) {
        return;
      }
      setState(() {
        _projects = index.projects;
        _error = null;
      });
      if (report.isNotEmpty) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) {
            showRepairReportDialog(context, report);
          }
        });
      }
    } on StorageException catch (error) {
      if (!mounted) {
        return;
      }
      setState(() => _error = error);
    }
  }

  @override
  Widget build(BuildContext context) {
    final showPoseTool = File('tool/pose_editor.dart').existsSync();
    return Scaffold(
      appBar: AppBar(
        title: const Text('项目列表'),
        actions: [
          if (showPoseTool)
            IconButton(
              tooltip: '姿态预设工具',
              icon: const Icon(Icons.architecture_outlined),
              onPressed: _openPoseEditor,
            ),
          IconButton(
            tooltip: '清理缓存',
            icon: const Icon(Icons.cleaning_services_outlined),
            onPressed: _clearChatCache,
          ),
          IconButton(
            tooltip: '设置',
            icon: const Icon(Icons.settings_outlined),
            onPressed: _openSettings,
          ),
        ],
      ),
      body: _buildBody(),
      floatingActionButton: Padding(
        padding: EdgeInsets.only(
          bottom: useCompactLayout(context)
              ? MediaQuery.viewPaddingOf(context).bottom
              : 0,
        ),
        child: FloatingActionButton.extended(
          onPressed: _createProject,
          icon: const Icon(Icons.add),
          label: const Text('新建项目'),
        ),
      ),
    );
  }

  void _openPoseEditor() {
    Navigator.of(context)
        .push(MaterialPageRoute<void>(builder: (_) => const PoseEditorPage()));
  }

  Widget _buildBody() {
    final error = _error;
    if (error != null) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('读取项目失败：$error'),
            const SizedBox(height: 12),
            FilledButton(onPressed: _load, child: const Text('重试')),
          ],
        ),
      );
    }
    final projects = _projects;
    if (projects == null) {
      return const Center(child: CircularProgressIndicator());
    }
    if (projects.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('暂无项目'),
            const SizedBox(height: 8),
            TextButton(onPressed: _openSettings, child: const Text('从备份恢复项目')),
          ],
        ),
      );
    }
    final compact = useCompactLayout(context);
    return SafeArea(
      top: false,
      child: ListView.builder(
        padding: EdgeInsets.fromLTRB(
          compact ? 12 : 16,
          16,
          compact ? 12 : 16,
          88,
        ),
        itemCount: projects.length,
        itemBuilder: (context, index) {
          final project = projects[index];
          return Card(
            child: ListTile(
              title: Text(
                project.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              subtitle: Text(
                '更新时间：${_formatDateTime(project.updatedAt)}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              onTap: () => _openProject(project.id),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    tooltip: '重命名',
                    icon: const Icon(Icons.edit),
                    onPressed: () => _renameProject(project),
                  ),
                  IconButton(
                    tooltip: '删除项目',
                    icon: const Icon(Icons.delete_outline),
                    onPressed: () => _confirmDelete(project),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Future<void> _createProject() async {
    final draft = await _requestNewProject();
    if (draft == null || !mounted) {
      return;
    }
    try {
      final project = await _manager.createProject(
        draft.name,
        expectedPeople: draft.expectedPeople,
      );
      if (!mounted) {
        return;
      }
      await _openProject(project.id);
    } on StorageException catch (error) {
      _showError(error.message);
    }
  }

  Future<void> _renameProject(ProjectSummary project) async {
    final name = await _requestProjectName(
      title: '重命名项目',
      initialValue: project.name,
      confirmText: '保存',
    );
    if (name == null || !mounted) {
      return;
    }
    try {
      await _manager.renameProject(project.id, name);
      await _load();
    } on StorageException catch (error) {
      _showError(error.message);
    }
  }

  Future<void> _confirmDelete(ProjectSummary project) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('确认删除项目「${project.name}」吗？'),
        content: const Text('该项目的会话、分镜与缩略图将一并删除，且无法恢复。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('确认删除'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) {
      return;
    }
    try {
      await _manager.deleteProject(project.id);
      await _load();
    } on StorageException catch (error) {
      _showError(error.message);
    }
  }

  /// 清理缓存：确认后清空所有会话的聊天记录，分镜与缩略图不受影响（B-72）。
  Future<void> _clearChatCache() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('清理缓存'),
        content: const Text('将清除所有项目的聊天记录，分镜与缩略图不受影响。是否继续？'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('确认清理'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) {
      return;
    }
    try {
      final cleared = await _manager.clearAllChatMessages();
      if (!mounted) {
        return;
      }
      _showError(cleared == 0 ? '没有可清理的聊天记录' : '已清理 $cleared 个会话的聊天记录');
    } on StorageException catch (error) {
      _showError(error.message);
    }
  }

  Future<({String name, int expectedPeople})?> _requestNewProject() {
    return showDialog<({String name, int expectedPeople})>(
      context: context,
      builder: (_) => const _NewProjectDialog(),
    );
  }

  Future<String?> _requestProjectName({
    required String title,
    required String confirmText,
    String initialValue = '',
  }) {
    return showDialog<String>(
      context: context,
      builder: (_) => _ProjectNameDialog(
        title: title,
        confirmText: confirmText,
        initialValue: initialValue,
      ),
    );
  }

  Future<void> _openSettings() async {
    final restored = await Navigator.push<bool>(
      context,
      MaterialPageRoute<bool>(
        builder: (context) => SettingsPage(
          settingsLoader: widget.storage.loadSettings,
          settingsSaver: widget.storage.saveSettings,
          storage: widget.storage,
          aiConfigStore: widget.aiConfigStore,
        ),
      ),
    );
    if (restored == true && mounted) {
      await _load();
    }
  }

  Future<void> _openProject(String projectId) async {
    await Navigator.push(
      context,
      MaterialPageRoute<void>(
        builder: (context) => SessionPage(
          storage: widget.storage,
          projectId: projectId,
          configLoader: widget.configLoader,
          aiConfigStore: widget.aiConfigStore,
        ),
      ),
    );
    await _load();
  }

  void _showError(String message) {
    if (!mounted) {
      return;
    }
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  String _formatDateTime(DateTime value) {
    final local = value.toLocal();
    String twoDigits(int number) => number.toString().padLeft(2, '0');
    return '${local.year}-${twoDigits(local.month)}-${twoDigits(local.day)} '
        '${twoDigits(local.hour)}:${twoDigits(local.minute)}';
  }
}

class _NewProjectDialog extends StatefulWidget {
  const _NewProjectDialog();

  @override
  State<_NewProjectDialog> createState() => _NewProjectDialogState();
}

class _NewProjectDialogState extends State<_NewProjectDialog> {
  final _nameController = TextEditingController();
  final _peopleController = TextEditingController(
    text: '$defaultExpectedPeople',
  );
  String? _nameError;
  String? _peopleError;

  @override
  void dispose() {
    _nameController.dispose();
    _peopleController.dispose();
    super.dispose();
  }

  void _submit() {
    final name = _nameController.text.trim();
    final people = int.tryParse(_peopleController.text.trim());
    final nameInvalid = name.isEmpty;
    final peopleInvalid =
        people == null ||
        people < minExpectedPeople ||
        people > maxExpectedPeople;
    setState(() {
      _nameError = nameInvalid ? '项目名不能为空' : null;
      _peopleError = peopleInvalid
          ? '预计舞台人数应在 $minExpectedPeople–$maxExpectedPeople 之间'
          : null;
    });
    if (nameInvalid || peopleInvalid) {
      return;
    }
    Navigator.pop(context, (name: name, expectedPeople: people));
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      scrollable: true,
      title: const Text('新建项目'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            controller: _nameController,
            autofocus: true,
            decoration: InputDecoration(
              labelText: '项目名',
              errorText: _nameError,
            ),
            onSubmitted: (_) => _submit(),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _peopleController,
            keyboardType: TextInputType.number,
            decoration: InputDecoration(
              labelText: '预计舞台人数',
              helperText: '用于初始化舞台格数',
              errorText: _peopleError,
            ),
            onSubmitted: (_) => _submit(),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('取消'),
        ),
        FilledButton(onPressed: _submit, child: const Text('创建')),
      ],
    );
  }
}

class _ProjectNameDialog extends StatefulWidget {
  const _ProjectNameDialog({
    required this.title,
    required this.confirmText,
    required this.initialValue,
  });

  final String title;
  final String confirmText;
  final String initialValue;

  @override
  State<_ProjectNameDialog> createState() => _ProjectNameDialogState();
}

class _ProjectNameDialogState extends State<_ProjectNameDialog> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.initialValue,
  );
  String? _errorText;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final name = _controller.text.trim();
    if (name.isEmpty) {
      setState(() => _errorText = '项目名不能为空');
      return;
    }
    Navigator.pop(context, name);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      scrollable: true,
      title: Text(widget.title),
      content: TextField(
        controller: _controller,
        autofocus: true,
        decoration: InputDecoration(labelText: '项目名', errorText: _errorText),
        onSubmitted: (_) => _submit(),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('取消'),
        ),
        FilledButton(onPressed: _submit, child: Text(widget.confirmText)),
      ],
    );
  }
}
