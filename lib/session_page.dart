import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart' hide UndoManager;
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'actor_panel.dart';
import 'agent/agent_orchestrator.dart';
import 'ai/ai_settings.dart';
import 'ai/ai_availability.dart';
import 'ai/deepseek_client.dart';
import 'ai/deepseek_config.dart';
import 'character_edit_dialog.dart';
import 'chat/chat_panel.dart';
import 'export/save_path_picker.dart';
import 'data/json_repair.dart';
import 'data/json_storage.dart';
import 'data/android_share.dart';
import 'domain/app_settings.dart';
import 'domain/camera_solver.dart';
import 'domain/camera_state.dart';
import 'domain/character_profile.dart';
import 'domain/chat_message.dart';
import 'domain/color_utils.dart';
import 'domain/height_tier.dart';
import 'domain/id_generator.dart';
import 'domain/platform_geometry.dart';
import 'domain/project.dart';
import 'domain/preview_aspect.dart';
import 'domain/session.dart';
import 'domain/shot.dart';
import 'domain/actor.dart';
import 'domain/position2d.dart';
import 'domain/stage_geometry.dart';
import 'domain/stage_state.dart';
import 'project_manager.dart';
import 'rendering/background_image.dart';
import 'rendering/perspective_view.dart';
import 'rendering/top_view.dart';
import 'repair_report_dialog.dart';
import 'session_manager.dart';
import 'storyboard/storyboard_page.dart';
import 'ui/responsive.dart';
import 'tools/export_tools.dart';
import 'tools/shot_tools.dart';
import 'tools/stage_tools.dart';
import 'undo_manager.dart';

/// 重置子菜单的两个选项（B-78）。
enum _ResetMenuAction {
  cameraOnly, // 仅重置镜头
  all, // 全部重置（角色 + 机位）
}

/// 会话页键盘快捷键意图：撤销当前分镜最近一次操作。
class _UndoIntent extends Intent {
  const _UndoIntent();
}

/// 会话页键盘快捷键意图：重做当前分镜被撤销的操作。
class _RedoIntent extends Intent {
  const _RedoIntent();
}

/// 会话页快捷键动作：通过 [enabled] 控制是否启用，
/// 焦点在文本输入框时禁用，把按键交由输入框自身处理（如文本撤销）。
class _ShortcutAction<T extends Intent> extends Action<T> {
  _ShortcutAction(this._perform, this._enabled);

  final void Function() _perform;
  final bool Function() _enabled;

  @override
  bool isEnabled(covariant T intent) => _enabled();

  @override
  Object? invoke(covariant T intent) {
    _perform();
    return null;
  }
}

/// 手势旋转灵敏度（度 / 像素）。
const double _gestureYawPerPixel = 0.4;
const double _gesturePitchPerPixel = 0.3;
const double _gestureMinPitchDeg = -85;
const double _gestureMaxPitchDeg = 85;

/// 手势缩放允许的最大机位距离。
const double _gestureMaxDistanceM = 60;

/// 预览画布底色：淡灰色，避免深色背景影响舞台文字阅读。
const Color _previewBackgroundColor = Color(0xFFEDEDED);

/// 预览画布外框：纯黑细边框。
const Color _previewBorderColor = Color(0xFF000000);

/// 固定画幅范围框：蓝色细线，与预览外框区分。
const Color _previewAspectFrameColor = Color(0xFF2F6FED);

/// 会话页，展示分镜条与聊天面板，并承担分镜的新建、切换、编辑与删除。
class SessionPage extends StatefulWidget {
  const SessionPage({
    super.key,
    required this.storage,
    required this.projectId,
    this.client,
    this.configLoader,
    this.aiConfigStore,
    this.chooseSavePath = pickSavePath,
    this.chooseBackgroundPath = pickBackgroundPath,
    this.backgroundDecoder = decodeBackgroundImage,
    this.undo,
  });

  final JsonStorage storage;
  final String projectId;

  /// 模型客户端，测试时注入替身；为空时按环境变量创建真实客户端。
  final AgentModelClient? client;

  /// 读取 AI 配置的入口，测试可注入；为空时读取用户设置。
  final DeepSeekConfig Function()? configLoader;

  /// 用户 AI 配置存储；为空时打开默认位置。
  final AiConfigStore? aiConfigStore;

  /// 系统保存对话框入口，测试时注入替身。
  final SavePathPicker chooseSavePath;

  /// 背景图选择入口，测试时注入替身。
  final BackgroundPathPicker chooseBackgroundPath;

  /// 背景图解码入口，测试时注入替身。
  final BackgroundImageDecoder backgroundDecoder;

  /// 撤销管理器，测试时注入以便核对机位手势的撤销栈；为空时自行创建。
  final UndoManager? undo;

  @override
  State<SessionPage> createState() => _SessionPageState();
}

class _SessionPageState extends State<SessionPage>
    with SingleTickerProviderStateMixin {
  late final SessionManager _manager;
  late final ProjectManager _projectManager;
  late ShotToolService _shotTools;
  late final UndoManager _undo;
  late StageToolService _stageTools;
  late final ExportToolService _exporter;
  late final AnimationController _cameraController;
  AgentOrchestrator? _orchestrator;
  DeepSeekClient? _deepSeekClient;
  String? _aiUnavailableReason = '正在读取 AI 配置…';
  Project? _project;
  Session? _session;
  Object? _error;
  bool _sending = false;
  String? _streamingText;

  /// 画面实际展示的状态。
  StageState? _displayedState;
  String? _displayedShotId;
  CameraSolution? _cameraFrom;
  CameraSolution? _cameraTo;
  CameraSolution? _cameraCurrent;

  /// 机位手势：拖动过程只改内存，手势结束一次提交。
  bool _cameraGestureActive = false;
  bool _cameraGestureSequenceOpen = false;
  bool _cameraClampHinted = false;
  double _gestureYawDeg = 0;
  double _gesturePitchDeg = 0;
  double _gestureDistanceM = 0;
  double _gesturePanRightM = 0;
  double _gesturePanUpM = 0;
  StageState? _gestureState;

  /// 按住鼠标中键拖拽旋转机位；左键拖拽仍保留。
  bool _cameraMiddleDragActive = false;
  Offset? _cameraMiddleLastPosition;
  double _cameraTouchDistanceStart = 0;

  /// 手机端触摸舞台：单指拖动角色，空白拖动平移，双指缩放。
  StageState? _touchActorState;
  String? _touchActorId;
  Position2D? _touchActorStart;
  Offset? _touchPointerStart;
  bool _touchActorSequenceOpen = false;
  bool _touchViewGesture = false;
  double _touchScaleStart = 1;
  Offset _touchOffsetStart = Offset.zero;
  Offset _touchFocalStart = Offset.zero;
  double _stageViewScale = 1;
  Offset _stageViewOffset = Offset.zero;
  Offset _stageScaleOrigin = Offset.zero;

  /// 缩略图显示版本号：手动保存后递增，强制分镜卡片的 Image 重建以重新加载同路径文件。
  /// 全屏分镜表作为独立路由直接监听它，保存完成时无需依赖会话页重建。
  final ValueNotifier<int> _thumbnailRevision = ValueNotifier<int>(0);
  bool _refreshingStaleThumbnails = false;
  int _mobileBottomTab = 1;

  /// 已保存快照：磁盘上的会话内容。草稿编辑只改 [_session]，保存成功后才同步到这里。
  /// 分镜条与分镜表全屏页的缩略图、未保存改动判定均以它为基准。
  Session? _savedSession;

  /// 已保存快照：磁盘上的项目配置（舞台尺寸、画幅、背景）。
  Project? _savedProject;

  /// 当前项目的背景图解码结果；为空表示无背景或解码失败。
  ui.Image? _backgroundImage;

  /// 从未保存过的新分镜的创建基准舞台状态；保存后该分镜以磁盘快照为基准，条目移除。
  final Map<String, StageState> _newShotBaselines = {};

  /// 退出项目时已确认放弃改动：置真后允许 PopScope 放行本次返回，避免重复拦截弹窗。
  bool _discardAndExit = false;

  /// 应用内分镜剪贴板：仅保存标题与舞台快照，同会话有效，不落盘。
  ({String title, StageState stageState})? _shotClipboard;

  /// 角色浮动面板是否展开；面板位置只在当前会话页内保持，不写盘（Q43）。
  bool _actorPanelOpen = false;
  Offset? _actorPanelOffset;
  String? _characterEditActorId;

  /// 手机端控制面板占底部区域的宽度比例；拖动左上手柄调整。
  double _controlPanelWidthFraction = 0.5;

  /// 控制面板选中的角色 ID 集合（从 ActorPanel onSelectionChanged 回传）。
  Set<String> _controlSelectedIds = {};

  /// 控制面板临时调整值（B-76）：x/z 为格内百分比（每单位=一格长度的 1%），r 为度。
  double _ctrlX = 0;
  double _ctrlZ = 0;
  double _ctrlR = 0;

  /// 控制面板整格步进：x 左负右正，z 后负前正。
  int _ctrlXSteps = 0;
  int _ctrlZSteps = 0;
  bool _ctrlFixedTowards = true;

  /// 局部升降草稿：高度、形状、连接与所属组。
  double _ctrlPlatformHeight = 0;
  bool _ctrlPlatformSmooth = false;
  bool _ctrlPlatformConnected = false;
  bool _ctrlPlatformDirty = false;
  String? _ctrlPlatformGroupId;

  /// 控制面板是否有未保存调整（整格、百分比、旋转或平台任一变化）。
  bool get _ctrlHasPendingAdjust =>
      _ctrlX != 0 ||
      _ctrlZ != 0 ||
      _ctrlR != 0 ||
      _ctrlXSteps != 0 ||
      _ctrlZSteps != 0 ||
      _ctrlPlatformDirty;

  /// 编辑模式标记（B-74）。默认 false；只存在于当前会话页内存中。
  bool _inEditMode = false;

  /// 朝向标识总开关：控制顶视图箭头与机位视图鼻尖圆点是否显示（v4.txt 反馈 6）。
  bool _showFacingMark = true;

  /// 应用级设置：方向偏好与舞台显示默认值。
  AppSettings _settings = AppSettings.defaults;

  /// 坐标轴 / 行列号开关：进入会话时按设置默认值初始化，只存在于页面内存。
  bool _showAxisAndCellLabels = AppSettings.defaults.showAxisAndCellLabels;

  /// 进入编辑模式时的机位快照（B-77）。用于退出时恢复机位。
  CameraState? _editEntryCameraSnapshot;

  @override
  void initState() {
    super.initState();
    _manager = SessionManager(widget.storage);
    _projectManager = ProjectManager(widget.storage);
    _undo = widget.undo ?? UndoManager(widget.storage);
    _exporter = ExportToolService(widget.storage);
    _cameraController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 400),
    )..addListener(_onCameraTick);
    _load();
  }

  @override
  void dispose() {
    _cameraController.dispose();
    _thumbnailRevision.dispose();
    _backgroundImage?.dispose();
    _deepSeekClient?.close();
    super.dispose();
  }

  Future<void> _initAgent() async {
    if (!AiAvailability.enabled) {
      return;
    }
    final injected = widget.client;
    if (injected != null) {
      _orchestrator = _buildOrchestrator(injected);
      if (mounted) {
        setState(() => _aiUnavailableReason = null);
      }
      return;
    }
    final existing = _deepSeekClient;
    if (existing != null) {
      _orchestrator = _buildOrchestrator(existing);
      if (mounted) {
        setState(() => _aiUnavailableReason = null);
      }
      return;
    }
    try {
      final DeepSeekConfig config;
      final loader = widget.configLoader;
      if (loader != null) {
        config = loader();
      } else {
        final store = widget.aiConfigStore ?? await AiConfigStore.open();
        final settings = await store.load();
        config = settings.resolve();
      }
      final client = DeepSeekClient(config);
      _deepSeekClient = client;
      _orchestrator = _buildOrchestrator(client);
      if (mounted) {
        setState(() => _aiUnavailableReason = null);
      }
    } on MissingApiKeyException catch (error) {
      if (mounted) {
        setState(() => _aiUnavailableReason = error.message);
      }
    } on AiConfigException catch (error) {
      if (mounted) {
        setState(() => _aiUnavailableReason = error.message);
      }
    } catch (_) {
      if (mounted) {
        setState(() => _aiUnavailableReason = 'AI 配置读取失败，请在设置中重新保存');
      }
    }
  }

  AgentOrchestrator _buildOrchestrator(AgentModelClient client) {
    return AgentOrchestrator(
      client: client,
      storage: widget.storage,
      undo: _undo,
      stageTools: _stageTools,
      shotTools: _shotTools,
      exporter: _exporter,
      chooseSavePath: widget.chooseSavePath,
      stageLengthCells: _shotTools.stageLengthCells,
      stageWidthCells: _shotTools.stageWidthCells,
      direction: _settings.direction,
    );
  }

  Future<void> _load() async {
    try {
      final report = RepairReport();
      var project = await widget.storage.loadProject(
        widget.projectId,
        report: report,
      );
      var session = await widget.storage.loadSession(
        project.activeSessionId,
        projectId: project.id,
        report: report,
      );
      final reconciled = _projectManager.reconcileCharacters(project, session);
      project = reconciled.project;
      session = reconciled.session;
      final settings = await widget.storage.loadSettings();
      final backgroundImage = await _decodeProjectBackground(project);
      // 直接关闭应用不会经过返回流程，进入时先清掉上次残留的聊天记录（B-71）。
      var cleanupFailed = false;
      if (session.messages.isNotEmpty) {
        session = session.withoutMessages();
        try {
          session = await _manager.save(session);
        } on StorageException {
          cleanupFailed = true;
        }
      }
      _applyProjectGeometry(project, settings);
      if (!mounted) {
        backgroundImage?.dispose();
        return;
      }
      setState(() {
        _settings = settings;
        _showAxisAndCellLabels = settings.showAxisAndCellLabels;
        _project = project;
        _savedProject = project;
        _session = session;
        _savedSession = session;
        _backgroundImage?.dispose();
        _backgroundImage = backgroundImage;
        _shotTools.backgroundImage = backgroundImage;
        _shotTools.backgroundFit = project.backgroundFit;
        _newShotBaselines.clear();
        _initDisplayedState(session);
      });
      if (cleanupFailed) {
        _showMessageAfterFrame('聊天记录清理失败');
      }
      if (report.isNotEmpty) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) {
            showRepairReportDialog(context, report);
          }
        });
      }
      // v1.0：旧缩略图可能按旧高度规则生成，进入会话后自动重算。
      if (session.shots.any(
        (shot) =>
            shot.thumbnailVersion < Shot.currentThumbnailVersion &&
            (shot.topThumbnailPath != null || shot.cameraThumbnailPath != null),
      )) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          _refreshStaleThumbnails();
        });
      }
    } on StorageException catch (error) {
      if (!mounted) {
        return;
      }
      setState(() => _error = error);
    }
  }

  Future<ui.Image?> _decodeProjectBackground(Project project) async {
    final path = project.backgroundPath;
    if (path == null) {
      return null;
    }
    try {
      final bytes = await widget.storage.readBackgroundBytes(path);
      return await widget.backgroundDecoder(bytes);
    } catch (_) {
      // 文件缺失或解码失败按无背景处理，不回写项目配置（B-86）。
      return null;
    }
  }

  /// 按项目舞台几何重建工具层，并让 Agent 持有新的工具实例。
  void _applyProjectGeometry(Project project, AppSettings settings) {
    _shotTools = ShotToolService(
      widget.storage,
      stageWidthM: project.stageWidthM,
      stageDepthM: project.stageDepthM,
      stageLengthCells: project.stageLengthCells,
      stageWidthCells: project.stageWidthCells,
      aspectRatio: project.previewAspect.ratio,
      direction: settings.direction,
    );
    _stageTools = _shotTools.stageTools;
    _shotTools.backgroundImage = _backgroundImage;
    _shotTools.backgroundFit = project.backgroundFit;
    unawaited(_initAgent());
  }

  @override
  Widget build(BuildContext context) {
    final project = _project;
    final session = _session;
    return PopScope(
      // 所有返回入口都走本页拦截：无改动时也要先清空聊天记录再退出（B-71）。
      canPop: _discardAndExit,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) {
          return;
        }
        _confirmExit();
      },
      // 面板挂在页面根 Stack：可移动范围为整个窗口，不再被预览/分镜区裁剪。
      child: Stack(
        children: [
          Scaffold(
            appBar: AppBar(
              leading: IconButton(
                tooltip: '返回项目列表',
                onPressed: _requestExit,
                icon: const Icon(Icons.arrow_back),
              ),
              title: Text(_project?.name ?? '会话'),
            ),
            body: Shortcuts(
              shortcuts: const {
                SingleActivator(LogicalKeyboardKey.keyZ, control: true):
                    _UndoIntent(),
                SingleActivator(LogicalKeyboardKey.keyY, control: true):
                    _RedoIntent(),
              },
              child: Actions(
                actions: {
                  _UndoIntent: _ShortcutAction<_UndoIntent>(
                    _performUndo,
                    () => !_isEditingText,
                  ),
                  _RedoIntent: _ShortcutAction<_RedoIntent>(
                    _performRedo,
                    () => !_isEditingText,
                  ),
                },
                child: _buildBody(),
              ),
            ),
          ),
          if (project != null && session != null && _actorPanelOpen)
            _buildActorPanelLayer(project, session),
          if (project != null &&
              session != null &&
              _actorPanelOpen &&
              _inEditMode &&
              _controlSelectedIds.isNotEmpty &&
              _characterEditActorId == null)
            _buildControlPanelLayer(project, session),
          if (project != null &&
              session != null &&
              _actorPanelOpen &&
              _characterEditActorId != null)
            _buildCharacterEditLayer(project, session),
        ],
      ),
    );
  }

  Widget _buildBody() {
    final project = _project;
    final session = _session;
    final error = _error;
    return switch ((project, session, error)) {
      (_, _, final error?) => Center(child: Text('读取会话失败：$error')),
      (final project?, final session?, _) =>
        useCompactLayout(context) || !AiAvailability.enabled
            ? SafeArea(
                top: false,
                child: Column(
                  children: [
                    Expanded(child: _buildPreview(project, session)),
                    _buildMobileBottomTabs(session),
                  ],
                ),
              )
            : Row(
                children: [
                  Expanded(
                    child: Column(
                      children: [
                        Expanded(child: _buildPreview(project, session)),
                        _buildShotSection(session),
                      ],
                    ),
                  ),
                  const VerticalDivider(width: 1),
                  SizedBox(
                    width: 360,
                    child: ChatPanel(
                      messages: session.messages,
                      sending: _sending,
                      streamingText: _streamingText,
                      disabledReason: _aiUnavailableReason,
                      currentShot: _currentShotLabel(session),
                      onSend: _wrapSend(),
                    ),
                  ),
                ],
              ),
      _ => const Center(child: CircularProgressIndicator()),
    };
  }

  void _initDisplayedState(Session session) {
    final shot = _activeShot(session);
    _displayedShotId = shot.id;
    _displayedState = shot.stageState;
    _cameraFrom = null;
    _cameraTo = _stageTools.solveCamera(shot.stageState);
    _cameraCurrent = _cameraTo;
  }

  void _onCameraTick() {
    final from = _cameraFrom;
    final to = _cameraTo;
    if (from == null || to == null) {
      return;
    }
    final current = _interpolateSolution(from, to, _cameraController.value);
    setState(() => _cameraCurrent = current);
  }

  /// 将画面同步到会话状态；状态未变化时不重启动画。
  void _showSessionState(Session session) {
    final shot = _activeShot(session);
    final changed =
        _displayedShotId != shot.id ||
        !identical(_displayedState, shot.stageState);
    if (!changed) {
      return;
    }
    _displayedShotId = shot.id;
    _displayedState = shot.stageState;
    final target = _stageTools.solveCamera(shot.stageState);
    if (target == null) {
      _cameraController.stop();
      _cameraFrom = null;
      _cameraTo = null;
      _cameraCurrent = null;
      return;
    }
    final start = _cameraCurrent ?? target;
    _cameraFrom = start;
    _cameraTo = target;
    _cameraCurrent = start;
    _cameraController.forward(from: 0);
  }

  /// Agent 执行结束后同步画面；画面始终实时渲染，直接展示最新状态。
  void _syncAfterRun(Session session) {
    _showSessionState(session);
  }

  /// 切换当前分镜的视图模式（顶视图 / 摄像机视图），纳入撤销栈。
  Future<void> _switchViewMode(ViewMode view) async {
    final session = _session;
    if (session == null) {
      return;
    }
    final current = _activeShot(session).stageState;
    if (current.viewMode == view) {
      return;
    }
    if (!_undo.beginSequence(session).ok) {
      return;
    }
    try {
      final outcome = _stageTools.setView(current, view: view);
      if (!outcome.result.ok) {
        await _undo.rollbackSequence(session);
        if (mounted) {
          _showError(outcome.result.error?.message ?? '切换视图失败');
        }
        return;
      }
      final updated = await _shotTools.manager.updateStageState(
        session,
        outcome.state,
      );
      _undo.commitSequence();
      if (!mounted) {
        return;
      }
      setState(() {
        _session = updated;
        _initDisplayedState(updated);
      });
    } on StorageException catch (error) {
      await _undo.rollbackSequence(session);
      if (!mounted) {
        return;
      }
      _showError(error.message);
    }
  }

  /// 撤销当前分镜最近一次操作。
  Future<void> _performUndo() async {
    final session = _session;
    if (session == null) {
      return;
    }
    final outcome = await _undo.undo(session);
    if (!mounted) {
      return;
    }
    if (!outcome.result.ok) {
      _showError(outcome.result.error?.message ?? '撤销失败');
      return;
    }
    final synced = _syncProfileFromActive(outcome.session);
    setState(() {
      _project = synced.project ?? _project;
      _session = synced.session;
      _initDisplayedState(synced.session);
    });
  }

  /// 撤销/重做后以当前分镜的角色值为准，恢复项目档案与其它分镜的身高/颜色。
  /// 姿态是分镜级字段，不在此同步。
  ({Project? project, Session session}) _syncProfileFromActive(
    Session session,
  ) {
    final project = _project;
    if (project == null) {
      return (project: null, session: session);
    }
    final synced = _projectManager.syncProfileFromActive(project, session);
    return (project: synced.project, session: synced.session);
  }

  /// 重做当前分镜被撤销的操作。
  Future<void> _performRedo() async {
    final session = _session;
    if (session == null) {
      return;
    }
    final outcome = await _undo.redo(session);
    if (!mounted) {
      return;
    }
    if (!outcome.result.ok) {
      _showError(outcome.result.error?.message ?? '重做失败');
      return;
    }
    final synced = _syncProfileFromActive(outcome.session);
    setState(() {
      _project = synced.project ?? _project;
      _session = synced.session;
      _initDisplayedState(synced.session);
    });
  }

  /// 重置当前分镜到最近保存（或创建）基准，恢复镜头与角色，预览立即刷新。
  /// 按 Q31，重置本身进入撤销栈，误点后可用 Ctrl+Z 撤回；其它分镜、尺寸、画幅不变。
  Future<void> _resetActiveShot() async {
    final session = _session;
    if (session == null) {
      return;
    }
    final baseline = _resetBaselineFor(session.activeShotId);
    if (baseline == null) {
      return;
    }
    if (_jsonEqual(_activeShot(session).stageState, baseline)) {
      return;
    }
    // 先记录重置前状态，提交后推入撤销栈，使 Ctrl+Z 可撤回本次重置。
    _undo.beginSequence(session);
    final updated = await _manager.updateStageState(session, baseline);
    _undo.commitSequence();
    if (!mounted) {
      return;
    }
    setState(() {
      _session = updated;
      _initDisplayedState(updated);
    });
  }

  /// 仅重置镜头（B-78）：角色保持当前草稿不变，机位恢复到基准。
  /// 构造一个混合 stageState——actors 取当前草稿，camera 取基准。
  Future<void> _resetCameraOnly() async {
    final session = _session;
    if (session == null) {
      return;
    }
    final baseline = _resetBaselineFor(session.activeShotId);
    if (baseline == null) {
      return;
    }
    final current = _activeShot(session).stageState;
    if (_jsonEqual(current.camera, baseline.camera)) {
      return;
    }
    final mixed = StageState(
      viewMode: current.viewMode,
      actors: current.actors,
      camera: baseline.camera,
    );
    _undo.beginSequence(session);
    final updated = await _manager.updateStageState(session, mixed);
    _undo.commitSequence();
    if (!mounted) {
      return;
    }
    setState(() {
      _session = updated;
      _initDisplayedState(updated);
    });
  }

  /// 当前分镜是否可执行「仅重置镜头」（机位已有未保存改动且基准存在）。
  bool get _canResetCameraOnly {
    final session = _session;
    if (session == null) {
      return false;
    }
    final baseline = _resetBaselineFor(session.activeShotId);
    if (baseline == null) {
      return false;
    }
    final current = _activeShot(session).stageState;
    return !_jsonEqual(current.camera, baseline.camera);
  }

  /// 编辑模式下拦截操作并提示，否则执行（B-75）。
  void _guardEditMode(VoidCallback action) {
    if (_inEditMode) {
      _showError('请先退出编辑模式');
      return;
    }
    action();
  }

  /// 返回项目列表的统一入口：编辑模式下禁止返回并提示（B-75）。
  void _requestExit() {
    if (_inEditMode) {
      _showError('请先退出编辑模式');
      return;
    }
    _confirmExit();
  }

  /// 返回项目列表前检查未保存改动：有则弹窗列出，无则直接返回。
  void _confirmExit() {
    // 系统返回同样受编辑模式拦截（B-75）。
    if (_inEditMode) {
      _showError('请先退出编辑模式');
      return;
    }
    final dirty = _dirtyShots();
    final hasConfig = _hasUnsavedConfigChanges;
    if (dirty.isEmpty && !hasConfig) {
      unawaited(_exitToProjectList());
      return;
    }
    final buffer = StringBuffer();
    if (dirty.isNotEmpty) {
      buffer.writeln('以下分镜存在未保存改动：');
      buffer.writeln();
      for (final shot in dirty) {
        buffer.writeln('第 ${shot.orderIndex} 帧「${shot.title}」');
      }
    }
    if (hasConfig) {
      if (dirty.isNotEmpty) {
        buffer.writeln();
      }
      buffer.write('舞台尺寸、画幅或背景图也存在未保存改动。');
    }
    buffer.write('\n退出后这些改动将丢失。');
    showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('存在未保存改动'),
        content: Text(buffer.toString()),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('继续编辑'),
          ),
          TextButton(
            onPressed: () {
              Navigator.of(dialogContext).pop();
              unawaited(_exitToProjectList());
            },
            child: const Text('放弃未保存改动并退出'),
          ),
        ],
      ),
    );
  }

  /// 返回项目列表：先清空当前会话聊天记录并按已保存快照写回，再放行返回（B-71）。
  /// 清空只动 messages，未保存的分镜草稿不写入项目文件；背景暂存文件同时丢弃。
  Future<void> _exitToProjectList() async {
    final backgroundPath = _project?.backgroundPath;
    if (backgroundPath != null && backgroundPath.endsWith('.tmp')) {
      try {
        await widget.storage.deleteBackground(backgroundPath);
      } on StorageException {
        // 暂存文件清理失败由启动时的 .tmp 回收兜底。
      }
    }
    final saved = _savedSession;
    if (saved != null) {
      // 草稿的激活分镜可能尚未保存（新建、粘贴），写回沿用已保存标识，避免悬空 id。
      final savedIds = {for (final shot in saved.shots) shot.id};
      final draftActive = _session?.activeShotId;
      final activeShotId = draftActive != null && savedIds.contains(draftActive)
          ? draftActive
          : saved.activeShotId;
      final cleared = Session(
        id: saved.id,
        projectId: saved.projectId,
        title: saved.title,
        activeShotId: activeShotId,
        shots: saved.shots,
        messages: const [],
      );
      try {
        await _manager.save(cleared);
        _savedSession = cleared;
      } on StorageException {
        if (mounted) {
          ScaffoldMessenger.of(context)
              .showSnackBar(const SnackBar(content: Text('聊天记录清理失败')));
        }
      }
    }
    if (!mounted) {
      return;
    }
    setState(() => _discardAndExit = true);
    Navigator.of(context).pop();
  }

  /// 开始机位拖拽：只记录基线，不写文件。
  void _beginCameraGesture() {
    final session = _session;
    final solution = _cameraCurrent;
    final state = _displayedState;
    if (session == null ||
        solution == null ||
        state == null ||
        state.viewMode != ViewMode.camera) {
      return;
    }
    _cameraController.stop();
    _cameraGestureActive = true;
    _cameraGestureSequenceOpen = false;
    _cameraClampHinted = false;
    _gestureYawDeg = solution.yawDeg;
    _gesturePitchDeg = solution.pitchDeg;
    _gestureDistanceM = solution.distanceM;
    _gesturePanRightM = state.camera.panRightM;
    _gesturePanUpM = state.camera.panUpM;
    _gestureState = null;
  }

  /// 鼠标中键按下：作为左键拖拽之外的第二套机位旋转手势。
  void _beginMiddleCameraDrag(PointerDownEvent event) {
    if (event.buttons != kMiddleMouseButton) {
      return;
    }
    _cameraMiddleDragActive = true;
    _cameraMiddleLastPosition = event.localPosition;
    _beginCameraGesture();
  }

  void _updateMiddleCameraDrag(PointerMoveEvent event) {
    if (!_cameraMiddleDragActive) {
      return;
    }
    if ((event.buttons & kMiddleMouseButton) == 0) {
      _endMiddleCameraDrag();
      return;
    }
    final last = _cameraMiddleLastPosition;
    _cameraMiddleLastPosition = event.localPosition;
    if (last == null) {
      return;
    }
    final delta = event.localPosition - last;
    if (delta == Offset.zero) {
      return;
    }
    _updateCameraPan(delta);
  }

  /// 中键拖拽平移机位：相机位置与观察目标同向移动，不改变朝向。
  void _updateCameraPan(Offset delta) {
    if (!_cameraGestureActive) {
      return;
    }
    final session = _session;
    final state = _displayedState;
    if (session == null || state == null) {
      return;
    }
    if (!_cameraGestureSequenceOpen) {
      if (!_undo.beginSequence(session).ok) {
        _cameraGestureActive = false;
        return;
      }
      _cameraGestureSequenceOpen = true;
    }
    // 以目标平面上的世界尺度换算像素位移，距离越远拖动越“重”。
    // 让画面跟随拖拽方向移动：向右拖时相机左移，向上拖时相机下移。
    final metersPerPixel = (_gestureDistanceM * 0.0025).clamp(0.002, 0.05);
    _gesturePanRightM -= delta.dx * metersPerPixel;
    _gesturePanUpM += delta.dy * metersPerPixel;
    _previewGestureCamera(state);
  }

  void _endMiddleCameraDrag() {
    if (!_cameraMiddleDragActive) {
      return;
    }
    _cameraMiddleDragActive = false;
    _cameraMiddleLastPosition = null;
    unawaited(_endCameraGesture());
  }

  /// 拖动中按位移更新环绕角与俯仰角，实时刷新画面。
  void _updateCameraGesture(Offset delta) {
    if (!_cameraGestureActive) {
      return;
    }
    final session = _session;
    final state = _displayedState;
    if (session == null || state == null) {
      return;
    }
    if (!_cameraGestureSequenceOpen) {
      if (!_undo.beginSequence(session).ok) {
        _cameraGestureActive = false;
        return;
      }
      _cameraGestureSequenceOpen = true;
    }
    _gestureYawDeg = _normalizeDegrees(
      _gestureYawDeg - delta.dx * _gestureYawPerPixel,
    );
    _gesturePitchDeg = (_gesturePitchDeg + delta.dy * _gesturePitchPerPixel)
        .clamp(_gestureMinPitchDeg, _gestureMaxPitchDeg);
    _previewGestureCamera(state);
  }

  /// 滚轮调整机位距离；每格滚轮作为一次独立操作提交。
  Future<void> _zoomCamera(double scrollDeltaY) async {
    final session = _session;
    final state = _displayedState;
    final solution = _cameraCurrent;
    if (session == null ||
        state == null ||
        solution == null ||
        state.viewMode != ViewMode.camera) {
      return;
    }
    if (!_undo.beginSequence(session).ok) {
      return;
    }
    _cameraController.stop();
    _cameraClampHinted = false;
    _gestureYawDeg = solution.yawDeg;
    _gesturePitchDeg = solution.pitchDeg;
    _gestureDistanceM = (solution.distanceM * math.exp(scrollDeltaY * 0.001))
        .clamp(minCameraDistanceM, _gestureMaxDistanceM);
    _gesturePanRightM = state.camera.panRightM;
    _gesturePanUpM = state.camera.panUpM;
    _gestureState = null;
    _previewGestureCamera(state);
    final next = _gestureState;
    if (next == null) {
      await _undo.rollbackSequence(session);
      return;
    }
    await _commitCameraState(session, next);
  }

  /// 用当前手势参数预览机位；保存钳制后的实际角度，保证撤销与画面一致。
  void _previewGestureCamera(StageState state) {
    final requested = _cameraWithGesture(
      state,
      yawDeg: _gestureYawDeg,
      pitchDeg: _gesturePitchDeg,
      distanceM: _gestureDistanceM,
      panRightM: _gesturePanRightM,
      panUpM: _gesturePanUpM,
    );
    final solved = _stageTools.solveCamera(requested);
    if (solved == null) {
      return;
    }
    _gestureState = _cameraWithGesture(
      state,
      yawDeg: solved.yawDeg,
      pitchDeg: solved.pitchDeg,
      distanceM: solved.distanceM,
      heightM: solved.heightM,
      panRightM: _gesturePanRightM,
      panUpM: _gesturePanUpM,
    );
    setState(() => _cameraCurrent = solved);
    if (!_cameraClampHinted &&
        ((solved.pitchDeg - _gesturePitchDeg).abs() > 0.5 ||
            (solved.yawDeg - _gestureYawDeg).abs() > 0.5)) {
      _cameraClampHinted = true;
      _showError('机位已贴近地面或后墙，已自动钳制');
    }
  }

  /// 以手势参数重建舞台状态；手势后取景改为自定义距离。
  StageState _cameraWithGesture(
    StageState state, {
    required double yawDeg,
    required double pitchDeg,
    required double distanceM,
    double? heightM,
    required double panRightM,
    required double panUpM,
  }) {
    final camera = state.camera;
    return StageState(
      viewMode: state.viewMode,
      actors: state.actors,
      camera: CameraState(
        target: camera.target,
        framing: CameraFraming.custom,
        angle: camera.angle,
        pitchDeg: pitchDeg,
        yawDeg: yawDeg,
        distanceM: distanceM,
        fovDeg: camera.fovDeg,
        heightM: heightM ?? camera.heightM,
        follow: camera.follow,
        panRightM: panRightM,
        panUpM: panUpM,
      ),
    );
  }

  /// 结束拖拽：一次性写入会话并提交撤销栈。
  Future<void> _endCameraGesture() async {
    if (!_cameraGestureActive) {
      return;
    }
    final sequenceOpen = _cameraGestureSequenceOpen;
    final state = _gestureState;
    _cameraGestureActive = false;
    _cameraGestureSequenceOpen = false;
    _gestureState = null;
    final session = _session;
    if (!sequenceOpen || session == null || state == null) {
      return;
    }
    await _commitCameraState(session, state);
  }

  Future<void> _commitCameraState(Session session, StageState state) async {
    // 机位手势只提交机位：演员以会话保存态为准，
    // 避免编辑模式下未保存的滑块预览调整随机位一起写入会话（B-76/B-77）。
    final saved = _activeShot(session).stageState;
    final merged = StageState(
      viewMode: saved.viewMode,
      actors: saved.actors,
      camera: state.camera,
    );
    try {
      final updated = await _shotTools.manager.updateStageState(
        session,
        merged,
      );
      _undo.commitSequence();
      if (!mounted) {
        return;
      }
      setState(() {
        _session = updated;
        _displayedShotId = _activeShot(updated).id;
        _displayedState = _activeShot(updated).stageState;
        _cameraFrom = null;
        _cameraTo = _cameraCurrent;
        _syncControlPreview();
      });
    } on StorageException catch (error) {
      await _undo.rollbackSequence(session);
      if (!mounted) {
        return;
      }
      _showError(error.message);
    }
  }

  double _normalizeDegrees(double value) {
    var result = value % 360;
    if (result > 180) {
      result -= 360;
    } else if (result < -180) {
      result += 360;
    }
    return result;
  }

  CameraSolution _interpolateSolution(
    CameraSolution from,
    CameraSolution to,
    double t,
  ) {
    final eased = Curves.easeInOut.transform(t.clamp(0.0, 1.0));
    double lerp(double a, double b) => a + (b - a) * eased;
    double lerpAngle(double a, double b) {
      var delta = (b - a) % 360;
      if (delta > 180) {
        delta -= 360;
      } else if (delta < -180) {
        delta += 360;
      }
      return a + delta * eased;
    }

    return CameraSolution(
      position: Vector3(
        x: lerp(from.position.x, to.position.x),
        y: lerp(from.position.y, to.position.y),
        z: lerp(from.position.z, to.position.z),
      ),
      lookAt: Vector3(
        x: lerp(from.lookAt.x, to.lookAt.x),
        y: lerp(from.lookAt.y, to.lookAt.y),
        z: lerp(from.lookAt.z, to.lookAt.z),
      ),
      pitchDeg: lerp(from.pitchDeg, to.pitchDeg),
      yawDeg: lerpAngle(from.yawDeg, to.yawDeg),
      distanceM: lerp(from.distanceM, to.distanceM),
      heightM: lerp(from.heightM, to.heightM),
      fovDeg: lerp(from.fovDeg, to.fovDeg),
      framing: eased < 0.5 ? from.framing : to.framing,
      angle: eased < 0.5 ? from.angle : to.angle,
    );
  }

  Widget _buildPreview(Project project, Session session) {
    final activeShot = _activeShot(session);
    final compact = useCompactLayout(context);
    return Padding(
      padding: EdgeInsets.fromLTRB(compact ? 8 : 16, 8, compact ? 8 : 16, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _buildRenderToolbar(compact: compact),
          if (compact) ...[
            const SizedBox(height: 6),
            SegmentedButton<ViewMode>(
              segments: const [
                ButtonSegment(
                  value: ViewMode.top,
                  label: Text('顶视图'),
                  icon: Icon(Icons.grid_4x4, size: 16),
                ),
                ButtonSegment(
                  value: ViewMode.camera,
                  label: Text('机位视图'),
                  icon: Icon(Icons.videocam_outlined, size: 16),
                ),
              ],
              selected: {activeShot.stageState.viewMode},
              showSelectedIcon: false,
              onSelectionChanged: (selection) {
                unawaited(_switchViewMode(selection.first));
              },
            ),
          ],
          const SizedBox(height: 8),
          Expanded(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: _previewBackgroundColor,
                  border: Border.all(color: _previewBorderColor, width: 2),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: _buildAspectConstrainedView(),
              ),
            ),
          ),
          const SizedBox(height: 8),
          Text(
            activeShot.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: compact
                ? Theme.of(context).textTheme.titleMedium
                : Theme.of(context).textTheme.titleLarge,
          ),
          if (!compact && activeShot.note.isNotEmpty)
            Text(
              activeShot.note,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.bodySmall,
            ),
          if (!compact)
            Text(
              '舞台尺寸：${project.stageLengthCells}×${project.stageWidthCells} 格'
              '（${project.stageWidthM.toStringAsFixed(0)} m × '
              '${project.stageDepthM.toStringAsFixed(0)} m）',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          SizedBox(height: compact ? 4 : 8),
        ],
      ),
    );
  }

  Widget _buildRenderToolbar({bool compact = false}) {
    final activeShotId = _session?.activeShotId;
    final canUndo = activeShotId != null && _undo.canUndo(activeShotId);
    final canRedo = activeShotId != null && _undo.canRedo(activeShotId);
    final hasSession = _session != null;
    final hasProject = _project != null;

    // 组间分隔线（B-82）。
    Widget groupDivider() => SizedBox(
      height: 24,
      child: VerticalDivider(width: compact ? 2 : 8, thickness: 1),
    );

    return Theme(
      data: Theme.of(context).copyWith(
        iconButtonTheme: compact
            ? IconButtonThemeData(
                style: IconButton.styleFrom(
                  minimumSize: const Size(36, 36),
                  maximumSize: const Size(36, 36),
                  padding: EdgeInsets.zero,
                  visualDensity: VisualDensity.compact,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
              )
            : Theme.of(context).iconButtonTheme,
      ),
      child: Wrap(
        spacing: compact ? 0 : 8,
        runSpacing: compact ? 0 : 4,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          // --- 项目组（PopupMenu 靠右展开不会超出窗口）---
          PopupMenuButton<String>(
            tooltip: '项目',
            enabled: hasProject && hasSession && !_inEditMode,
            icon: const Icon(Icons.folder),
            itemBuilder: (context) => const [
              PopupMenuItem(value: 'save', child: Text('保存项目（全部分镜）')),
              PopupMenuDivider(),
              PopupMenuItem(value: 'export_xlsx', child: Text('导出 XLSX')),
              PopupMenuItem(value: 'export_zip', child: Text('导出 ZIP')),
              PopupMenuDivider(),
              PopupMenuItem(value: 'copy', child: Text('另存为…')),
            ],
            onSelected: _onProjectMenu,
          ),
          groupDivider(),

          // --- 编辑组：撤销、重做、重置 ---
          IconButton(
            tooltip: '撤销（Ctrl+Z）',
            onPressed: canUndo ? _performUndo : null,
            icon: const Icon(Icons.undo),
          ),
          IconButton(
            tooltip: '重做（Ctrl+Y）',
            onPressed: canRedo ? _performRedo : null,
            icon: const Icon(Icons.redo),
          ),
          if (!compact)
            PopupMenuButton<_ResetMenuAction>(
              tooltip: '重置当前分镜',
              enabled: !_inEditMode && _canResetActiveShot,
              icon: const Icon(Icons.restart_alt),
              onSelected: (action) {
                if (action == _ResetMenuAction.cameraOnly) {
                  unawaited(_resetCameraOnly());
                } else if (action == _ResetMenuAction.all) {
                  unawaited(_resetActiveShot());
                }
              },
              itemBuilder: (context) => [
                PopupMenuItem(
                  value: _ResetMenuAction.cameraOnly,
                  enabled: _canResetCameraOnly,
                  child: const Text('仅重置镜头'),
                ),
                PopupMenuItem(
                  value: _ResetMenuAction.all,
                  enabled: _canResetActiveShot,
                  child: const Text('全部重置'),
                ),
              ],
            ),
          groupDivider(),

          // --- 视图组：切换视图、保存当前分镜 ---
          if (!compact)
            PopupMenuButton<ViewMode>(
              tooltip: '切换视图',
              enabled: hasSession,
              onSelected: _switchViewMode,
              icon: const Icon(Icons.swap_horiz),
              itemBuilder: (context) => const [
                PopupMenuItem(value: ViewMode.top, child: Text('顶视图')),
                PopupMenuItem(value: ViewMode.camera, child: Text('摄像机视图')),
              ],
            ),
          IconButton(
            tooltip: '保存当前分镜',
            onPressed: (hasSession && !_inEditMode)
                ? _saveActiveThumbnail
                : null,
            icon: const Icon(Icons.add_photo_alternate_outlined),
          ),
          IconButton(
            tooltip: '坐标轴 / 行列号',
            isSelected: _showAxisAndCellLabels,
            onPressed: hasSession
                ? () {
                    setState(() {
                      _showAxisAndCellLabels = !_showAxisAndCellLabels;
                    });
                  }
                : null,
            icon: const Icon(Icons.grid_4x4),
          ),
          groupDivider(),

          // --- 角色组：角色面板入口、朝向标识 ---
          IconButton(
            tooltip: '角色',
            isSelected: _actorPanelOpen,
            selectedIcon: const Icon(Icons.groups),
            onPressed: hasSession ? _toggleActorPanel : null,
            icon: const Icon(Icons.groups_outlined),
          ),
          IconButton(
            tooltip: '朝向标识',
            isSelected: _showFacingMark,
            selectedIcon: const Icon(Icons.navigation),
            icon: const Icon(Icons.navigation_outlined),
            onPressed: () {
              setState(() => _showFacingMark = !_showFacingMark);
            },
          ),
          groupDivider(),

          // --- 舞台设置组 ---
          PopupMenuButton<String>(
            tooltip: '舞台设置',
            enabled: hasProject && !_inEditMode,
            icon: const Icon(Icons.grid_on),
            itemBuilder: (context) => [
              const PopupMenuItem(value: 'size', child: Text('设置舞台大小')),
              const PopupMenuDivider(),
              for (final aspect in PreviewAspect.values)
                PopupMenuItem(
                  value: 'aspect:${aspect.wireValue}',
                  child: Text('画幅：${aspect.label}'),
                ),
              const PopupMenuDivider(),
              PopupMenuItem(
                value: 'background_import',
                child: Text(
                  _project?.backgroundPath == null ? '导入背景图…' : '替换背景图…',
                ),
              ),
              PopupMenuItem(
                value: 'background_remove',
                enabled: _project?.backgroundPath != null,
                child: const Text('移除背景图'),
              ),
            ],
            onSelected: _onStageMenu,
          ),
          if (!compact)
            Text(
              '画幅：${(_project?.previewAspect ?? PreviewAspect.free).label}',
              style: Theme.of(context).textTheme.bodySmall,
            ),
        ],
      ),
    );
  }

  /// 舞台设置菜单：设置舞台大小、切换画幅、导入/替换/移除背景图。
  Future<void> _onStageMenu(String action) async {
    if (action == 'size') {
      await _editStageSize();
      return;
    }
    if (action == 'background_import') {
      await _importBackground();
      return;
    }
    if (action == 'background_remove') {
      await _removeBackground();
      return;
    }
    const aspectPrefix = 'aspect:';
    if (action.startsWith(aspectPrefix)) {
      final wire = action.substring(aspectPrefix.length);
      final aspect = PreviewAspect.values.firstWhere(
        (item) => item.wireValue == wire,
      );
      await _changePreviewAspect(aspect);
    }
  }

  /// 项目菜单（T49/T51）：保存项目 / 导出 / 另存为。
  Future<void> _onProjectMenu(String action) async {
    switch (action) {
      case 'save':
        await _saveProject();
      case 'export_xlsx':
        final msg = await _exportStoryboard('XLSX');
        if (msg != null) _showError(msg);
      case 'export_zip':
        final msg = await _exportStoryboard('ZIP');
        if (msg != null) _showError(msg);
      case 'copy':
        await _promptCopyProject();
    }
  }

  /// 另存为（T51）：弹命名对话框，创建新项目后留在原项目。
  Future<void> _promptCopyProject() async {
    final project = _project;
    if (project == null) return;

    final controller = TextEditingController(text: '${project.name} 副本');
    final result = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('另存为新项目'),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: const InputDecoration(hintText: '新项目名称'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('取消'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, controller.text.trim()),
            child: const Text('另存为'),
          ),
        ],
      ),
    );
    if (result == null || result.isEmpty || !mounted) return;

    try {
      final pm = ProjectManager(widget.storage);
      final copy = await pm.copyProject(project.id, result);
      if (!mounted) return;
      final message = copy.backgroundMissing
          ? '已另存为：${copy.project.name}（背景文件缺失，副本未包含背景）'
          : '已另存为：${copy.project.name}（保留在当前项目）';
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('另存为失败：$e')));
    }
  }

  /// 固定画幅时收窄画布，自由模式直接铺满可用区域。
  Widget _buildAspectConstrainedView() {
    final aspect = _project?.previewAspect ?? PreviewAspect.free;
    final ratio = aspect.ratio;
    if (ratio == null) {
      return _buildStageView();
    }
    return Center(
      child: AspectRatio(
        aspectRatio: ratio,
        child: DecoratedBox(
          decoration: BoxDecoration(
            border: Border.all(color: _previewAspectFrameColor, width: 1.5),
          ),
          child: _buildStageView(),
        ),
      ),
    );
  }

  Widget _buildStageView() {
    final state = _displayedState;
    final project = _project;
    if (state == null || project == null) {
      return const SizedBox.shrink();
    }
    final stageWidthM = project.stageWidthM;
    final stageDepthM = project.stageDepthM;
    final stageLengthCells = project.stageLengthCells;
    final stageWidthCells = project.stageWidthCells;
    if (state.viewMode == ViewMode.top) {
      final view = TopView(
        state: state,
        stageWidthM: stageWidthM,
        stageDepthM: stageDepthM,
        stageLengthCells: stageLengthCells,
        stageWidthCells: stageWidthCells,
        showFacingMark: _showFacingMark,
        showCellLabels: _showAxisAndCellLabels,
      );
      if (!useCompactLayout(context)) {
        return view;
      }
      return _buildTouchableTopView(view: view, state: state, project: project);
    }
    final solution = _cameraCurrent;
    if (solution != null) {
      final perspective = PerspectiveView(
        state: state,
        solution: solution,
        stageWidthM: stageWidthM,
        stageDepthM: stageDepthM,
        stageLengthCells: stageLengthCells,
        stageWidthCells: stageWidthCells,
        showFacingMark: _showFacingMark,
        backgroundImage: _backgroundImage,
        backgroundFit: project.backgroundFit,
        showAxis: _showAxisAndCellLabels,
        showCellLabels: _showAxisAndCellLabels,
        backgroundColor: _previewBackgroundColor,
      );
      return Listener(
        onPointerSignal: (event) {
          if (event is PointerScrollEvent) {
            _zoomCamera(event.scrollDelta.dy);
          }
        },
        onPointerDown: _beginMiddleCameraDrag,
        onPointerMove: _updateMiddleCameraDrag,
        onPointerUp: (_) => _endMiddleCameraDrag(),
        onPointerCancel: (_) => _endMiddleCameraDrag(),
        child: useCompactLayout(context)
            ? _buildTouchableCameraView(view: perspective, state: state)
            : GestureDetector(
                behavior: HitTestBehavior.opaque,
                onPanStart: (_) => _beginCameraGesture(),
                onPanUpdate: (details) => _updateCameraGesture(details.delta),
                onPanEnd: (_) => _endCameraGesture(),
                onPanCancel: _endCameraGesture,
                child: perspective,
              ),
      );
    }
    return Stack(
      fit: StackFit.expand,
      children: [
        TopView(
          state: state,
          stageWidthM: stageWidthM,
          stageDepthM: stageDepthM,
          stageLengthCells: stageLengthCells,
          stageWidthCells: stageWidthCells,
          showFacingMark: _showFacingMark,
          showCellLabels: _showAxisAndCellLabels,
        ),
        Positioned(
          left: 12,
          top: 12,
          child: Card(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              child: Text(
                '当前机位无法取景，已显示顶视图',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          ),
        ),
      ],
    );
  }

  /// 手机顶视图：单指拖动角色，空白拖动平移，双指缩放。
  Widget _buildTouchableTopView({
    required Widget view,
    required StageState state,
    required Project project,
  }) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final size = Size(constraints.maxWidth, constraints.maxHeight);
        return Transform(
          alignment: Alignment.topLeft,
          origin: _stageScaleOrigin,
          transform: Matrix4.identity()
            ..translateByDouble(_stageViewOffset.dx, _stageViewOffset.dy, 0, 1)
            ..scaleByDouble(_stageViewScale, _stageViewScale, 1, 1),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onScaleStart: (details) {
              _touchScaleStart = _stageViewScale;
              _touchOffsetStart = _stageViewOffset;
              _touchFocalStart = details.localFocalPoint;
              _stageScaleOrigin = details.localFocalPoint;
              _touchViewGesture =
                  !(details.pointerCount == 1 &&
                      _beginTouchActorDrag(
                        details.localFocalPoint,
                        size,
                        state,
                        project,
                      ));
            },
            onScaleUpdate: (details) {
              if (_touchActorId != null) {
                _updateTouchActorDrag(details.localFocalPoint, size, project);
                return;
              }
              if (!_touchViewGesture) {
                return;
              }
              setState(() {
                _stageViewScale = (_touchScaleStart * details.scale).clamp(
                  1.0,
                  3.0,
                );
                _stageViewOffset =
                    _touchOffsetStart +
                    (details.localFocalPoint - _touchFocalStart);
              });
            },
            onScaleEnd: (_) {
              if (_touchActorId != null) {
                unawaited(_endTouchActorDrag());
              }
              _touchViewGesture = false;
            },
            child: view,
          ),
        );
      },
    );
  }

  TopViewProjection _touchProjection(
    Size size,
    StageState state,
    Project project,
  ) {
    final camera = TopViewCamera.fromState(
      camera: state.camera,
      actors: state.actors,
      aspectRatio: size.width / size.height,
    );
    return TopViewProjection.fit(
      size: size,
      stageWidthM: project.stageWidthM,
      stageDepthM: project.stageDepthM,
      extraPoints: [camera.position],
    );
  }

  bool _beginTouchActorDrag(
    Offset local,
    Size size,
    StageState state,
    Project project,
  ) {
    final session = _session;
    if (session == null || _inEditMode) {
      return false;
    }
    final projection = _touchProjection(size, state, project);
    Actor? hit;
    var best = 30.0;
    for (final actor in state.actors) {
      final point = projection.project(actor.position);
      final distance = (point - local).distance;
      if (distance <= best) {
        best = distance;
        hit = actor;
      }
    }
    if (hit == null) {
      return false;
    }
    if (!_undo.beginSequence(session).ok) {
      return false;
    }
    _touchActorSequenceOpen = true;
    _touchActorId = hit.id;
    _touchActorStart = hit.position;
    _touchPointerStart = local;
    _touchActorState = state;
    return true;
  }

  void _updateTouchActorDrag(Offset local, Size size, Project project) {
    final state = _touchActorState;
    final actorId = _touchActorId;
    final start = _touchActorStart;
    final pointerStart = _touchPointerStart;
    if (state == null ||
        actorId == null ||
        start == null ||
        pointerStart == null) {
      return;
    }
    final projection = _touchProjection(size, state, project);
    final dx = (local.dx - pointerStart.dx) / projection.pixelsPerMeter;
    final dz = (local.dy - pointerStart.dy) / projection.pixelsPerMeter;
    final next = Position2D(
      x: (start.x + dx).clamp(
        -project.stageWidthM / 2,
        project.stageWidthM / 2,
      ),
      z: (start.z + dz).clamp(
        -project.stageDepthM / 2,
        project.stageDepthM / 2,
      ),
    );
    final actors = [
      for (final actor in state.actors)
        actor.id == actorId ? actor.copyWith(position: next) : actor,
    ];
    final updated = StageState(
      viewMode: state.viewMode,
      actors: actors,
      camera: state.camera,
    );
    setState(() {
      _touchActorState = updated;
      _displayedState = updated;
    });
  }

  Future<void> _endTouchActorDrag() async {
    final state = _touchActorState;
    final session = _session;
    final sequenceOpen = _touchActorSequenceOpen;
    _touchActorId = null;
    _touchActorStart = null;
    _touchPointerStart = null;
    _touchActorState = null;
    _touchActorSequenceOpen = false;
    if (!sequenceOpen || state == null || session == null) {
      return;
    }
    try {
      final updated = await _shotTools.manager.updateStageState(session, state);
      _undo.commitSequence();
      if (!mounted) {
        return;
      }
      setState(() {
        _session = updated;
        _initDisplayedState(updated);
      });
    } on StorageException catch (error) {
      await _undo.rollbackSequence(session);
      if (!mounted) {
        return;
      }
      _showError(error.message);
    }
  }

  Widget _buildTouchableCameraView({
    required Widget view,
    required StageState state,
  }) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onScaleStart: (_) {
        _beginCameraGesture();
        _cameraTouchDistanceStart = _gestureDistanceM;
      },
      onScaleUpdate: (details) {
        if (!_cameraGestureActive) {
          return;
        }
        if (details.pointerCount >= 2) {
          _updateCameraPan(details.focalPointDelta);
          final current = _displayedState;
          if (current == null) {
            return;
          }
          _gestureDistanceM = (_cameraTouchDistanceStart / details.scale).clamp(
            minCameraDistanceM,
            _gestureMaxDistanceM,
          );
          _previewGestureCamera(current);
        } else {
          _updateCameraGesture(details.focalPointDelta);
        }
      },
      onScaleEnd: (_) => _endCameraGesture(),
      child: view,
    );
  }

  /// 手机底部「聊天 / 分镜」Tab；聊天与分镜共用同一块可切换区域。
  Widget _buildMobileBottomTabs(Session session) {
    final theme = Theme.of(context);
    final height = _mobileLowerAreaHeight();
    final tabs = [('聊天', Icons.chat_bubble_outline), ('分镜', Icons.grid_view)];
    return SizedBox(
      height: height,
      child: Column(
        children: [
          Material(
            color: theme.colorScheme.surfaceContainerHighest,
            child: Row(
              children: [
                for (var index = 0; index < tabs.length; index++)
                  Expanded(
                    child: InkWell(
                      onTap: () => setState(() => _mobileBottomTab = index),
                      child: Container(
                        height: 44,
                        decoration: BoxDecoration(
                          border: Border(
                            bottom: BorderSide(
                              color: _mobileBottomTab == index
                                  ? theme.colorScheme.primary
                                  : Colors.transparent,
                              width: 2,
                            ),
                          ),
                        ),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(
                              tabs[index].$2,
                              size: 18,
                              color: _mobileBottomTab == index
                                  ? theme.colorScheme.primary
                                  : theme.colorScheme.onSurfaceVariant,
                            ),
                            const SizedBox(width: 6),
                            Text(
                              tabs[index].$1,
                              style: theme.textTheme.labelLarge?.copyWith(
                                color: _mobileBottomTab == index
                                    ? theme.colorScheme.primary
                                    : theme.colorScheme.onSurfaceVariant,
                                fontWeight: _mobileBottomTab == index
                                    ? FontWeight.w600
                                    : FontWeight.normal,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          Expanded(
            child: IndexedStack(
              index: _mobileBottomTab,
              children: [
                ChatPanel(
                  messages: session.messages,
                  sending: _sending,
                  streamingText: _streamingText,
                  disabledReason: _aiUnavailableReason,
                  currentShot: _currentShotLabel(session),
                  onSend: _wrapSend(),
                ),
                _buildShotSection(session),
              ],
            ),
          ),
        ],
      ),
    );
  }

  double _mobileLowerAreaHeight() {
    return math.min(
      360.0,
      math.max(280.0, MediaQuery.sizeOf(context).height * 0.40),
    );
  }

  /// 分镜区：标题行集中四个入口，下方保留分镜条（B-73）。
  Widget _buildShotSection(Session session) {
    final activeShot = _activeShot(session);
    final theme = Theme.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
          child: Row(
            children: [
              Text('分镜', style: theme.textTheme.titleMedium),
              const Spacer(),
              IconButton(
                tooltip: '新建分镜',
                onPressed: _inEditMode ? null : _createShot,
                icon: const Icon(Icons.add),
              ),
              IconButton(
                tooltip: '分镜表全屏',
                onPressed: () => _guardEditMode(() {
                  unawaited(_openStoryboard());
                }),
                icon: const Icon(Icons.grid_view),
              ),
              IconButton(
                tooltip: '编辑标题与备注',
                onPressed: () => _guardEditMode(() {
                  unawaited(_editActiveShot());
                }),
                icon: const Icon(Icons.edit),
              ),
              IconButton(
                tooltip: '删除当前分镜',
                onPressed: _inEditMode
                    ? null
                    : () => _confirmDeleteShot(activeShot),
                icon: const Icon(Icons.delete_outline),
              ),
            ],
          ),
        ),
        _buildShotStrip(session),
      ],
    );
  }

  Widget _buildShotStrip(Session session) {
    return SizedBox(
      height: 164,
      child: ReorderableListView.builder(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        scrollDirection: Axis.horizontal,
        buildDefaultDragHandles: false,
        itemCount: session.shots.length,
        onReorderItem: (oldIndex, newIndex) {
          if (_inEditMode) {
            ScaffoldMessenger.of(context)
                .showSnackBar(const SnackBar(content: Text('请先退出编辑模式')));
            return;
          }
          // onReorderItem 已按移除后的位置修正 newIndex，直接换算为 1 起的位置。
          unawaited(_reorderShot(session.shots[oldIndex].id, newIndex + 1));
        },
        itemBuilder: (context, index) {
          final shot = session.shots[index];
          final active = shot.id == session.activeShotId;
          return ReorderableDragStartListener(
            key: ValueKey<String>('shot_card_${shot.id}'),
            index: index,
            child: Padding(
              padding: const EdgeInsets.only(right: 8),
              child: Card(
                color: active
                    ? Theme.of(context).colorScheme.primaryContainer
                    : null,
                child: InkWell(
                  onTap: () {
                    if (_inEditMode) {
                      ScaffoldMessenger.of(
                        context,
                      ).showSnackBar(const SnackBar(content: Text('请先退出编辑模式')));
                      return;
                    }
                    _activateShot(shot.id);
                  },
                  onSecondaryTapDown: (details) =>
                      _showShotMenu(details.globalPosition, shot),
                  child: SizedBox(
                    width: 112,
                    child: Padding(
                      padding: const EdgeInsets.all(8),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          ClipRRect(
                            borderRadius: BorderRadius.circular(4),
                            child: SizedBox(
                              width: 96,
                              height: 72,
                              child: _shotThumbnail(shot),
                            ),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            '第 ${shot.orderIndex} 帧',
                            style: Theme.of(context).textTheme.labelMedium,
                          ),
                          const SizedBox(height: 2),
                          Text(
                            shot.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  /// 角色面板：宽度固定 320，默认贴在预览区右上方，可拖动范围为整个窗口。
  Widget _buildActorPanelLayer(Project project, Session session) {
    const panelWidth = 320.0;
    const margin = 16.0;
    const chatColumnWidth = 360.0;
    final media = MediaQuery.sizeOf(context);
    final compact = useCompactLayout(context);
    final defaultOffset = Offset(
      math.max(media.width - chatColumnWidth - panelWidth - margin, margin),
      kToolbarHeight + 64 + margin,
    );
    final offset = _actorPanelOffset ??= defaultOffset;

    Offset clampOffset(Offset value) {
      return Offset(
        value.dx.clamp(0.0, math.max(media.width - panelWidth, 0)),
        value.dy.clamp(0.0, math.max(media.height - 64, 0)),
      );
    }

    final panel = ActorPanel(
      actors: _activeShot(session).stageState.actors,
      geometry: StageGeometry(
        widthM: project.stageWidthM,
        depthM: project.stageDepthM,
        lengthCells: project.stageLengthCells,
        widthCells: project.stageWidthCells,
      ),
      onClose: _closeActorPanel,
      onDragUpdate: (delta) {
        if (compact) {
          return;
        }
        final current = _actorPanelOffset ?? defaultOffset;
        setState(() => _actorPanelOffset = clampOffset(current + delta));
      },
      onAdd: _addActor,
      onRemove: _removeActors,
      onEditActor: _editActor,
      favoriteColors: _settings.favoriteColors,
      onSaveFavoriteColor: _saveFavoriteColor,
      onRemoveFavoriteColor: _removeFavoriteColor,
      isEditMode: _inEditMode,
      onEnterEditMode: _enterEditMode,
      onConfirmEdit: _confirmEditMode,
      onCancelEdit: _cancelEditMode,
      onSelectionChanged: _onControlSelectionChanged,
      selectionLocked: _ctrlHasPendingAdjust && _controlSelectedIds.isNotEmpty,
      direction: _settings.direction,
      compact: compact,
    );
    if (compact) {
      final split =
          (_inEditMode && _controlSelectedIds.isNotEmpty) ||
          _characterEditActorId != null;
      final controlWidth = media.width * _controlPanelWidthFraction;
      final actorWidth = media.width - controlWidth;
      if (split && actorWidth <= 0) {
        return const SizedBox.shrink();
      }
      return Positioned(
        left: 0,
        bottom: MediaQuery.viewPaddingOf(context).bottom,
        width: split ? math.max(actorWidth, 0) : media.width,
        height: _mobileLowerAreaHeight(),
        child: Material(
          elevation: 16,
          clipBehavior: Clip.antiAlias,
          child: panel,
        ),
      );
    }
    return Positioned(
      left: offset.dx,
      top: offset.dy,
      width: panelWidth,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: math.max(media.height - offset.dy - margin, 120),
        ),
        child: panel,
      ),
    );
  }

  /// 关闭角色面板：编辑模式下同步退出编辑模式；
  /// 控制面板存在未保存的滑块调整时，先提示「编辑模式尚未保存」待用户确认或取消（v4 反馈）。
  Future<void> _closeActorPanel() async {
    if (_characterEditActorId != null) {
      setState(() => _characterEditActorId = null);
    }
    if (_inEditMode && _ctrlHasPendingAdjust) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('编辑模式尚未保存'),
          content: const Text('控制面板还有未保存的调整，退出编辑模式将丢弃这些调整。'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('退出编辑模式'),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) {
        return;
      }
    }
    if (_inEditMode) {
      _exitEditMode(restoreCamera: true);
      if (!mounted) {
        return;
      }
    }
    setState(() {
      _actorPanelOpen = false;
      _controlSelectedIds = {};
      _syncControlPreview();
    });
  }

  void _toggleActorPanel() {
    if (_actorPanelOpen) {
      _closeActorPanel();
      return;
    }
    setState(() => _actorPanelOpen = true);
  }

  /// 进入编辑模式（B-74）。当前机位快照保存到 [_editEntryCameraSnapshot]。
  void _enterEditMode() {
    final session = _session;
    if (session == null) return;
    // 保存当前机位状态快照（从 _displayedState 或 saved state 取）
    final activeShot = session.shots.firstWhere(
      (s) => s.id == session.activeShotId,
    );
    _editEntryCameraSnapshot =
        _displayedState?.camera ?? activeShot.stageState.camera;
    setState(() {
      _inEditMode = true;
    });
  }

  /// 退出编辑模式（B-74），恢复进入时机位快照并清空快照字段。
  /// [restoreCamera] 控制是否恢复机位——取消路径恢复，保存变更路径也恢复（按规格：
  /// 退出后机位恢复进入前快照，不把临时机位带入后续保存）。
  void _exitEditMode({bool restoreCamera = true}) {
    final session = _session;
    final activeShotId = session?.activeShotId;
    setState(() {
      if (restoreCamera &&
          _editEntryCameraSnapshot != null &&
          session != null &&
          activeShotId != null) {
        // beginSequence 记录当前（编辑后）stageState 作为撤销目标；
        // 用户 Ctrl+Z 可以把机位拉回编辑后的临时值。
        _undo.beginSequence(session);
        final shots = [...session.shots];
        final index = shots.indexWhere((s) => s.id == activeShotId);
        if (index >= 0) {
          final shot = shots[index];
          final restoredStage = StageState(
            viewMode: shot.stageState.viewMode,
            actors: shot.stageState.actors,
            camera: _editEntryCameraSnapshot!,
          );
          shots[index] = shot.copyWith(stageState: restoredStage);
          final updated = Session(
            id: session.id,
            projectId: session.projectId,
            title: session.title,
            activeShotId: activeShotId,
            shots: shots,
            messages: session.messages,
          );
          _session = updated;
          _undo.commitSequence();
          _initDisplayedState(updated);
        }
      }
      _editEntryCameraSnapshot = null;
      _inEditMode = false;
      _ctrlX = 0;
      _ctrlZ = 0;
      _ctrlR = 0;
      _ctrlXSteps = 0;
      _ctrlZSteps = 0;
      _ctrlPlatformHeight = 0;
      _ctrlPlatformSmooth = false;
      _ctrlPlatformConnected = false;
      _ctrlPlatformDirty = false;
      _ctrlPlatformGroupId = null;
      _controlSelectedIds = {};
    });
  }

  /// 取消编辑（B-74）。恢复机位快照后退出。
  void _cancelEditMode() {
    _exitEditMode(restoreCamera: true);
  }

  /// 保存变更（B-74）：先提交控制面板未保存的调整，再退出并恢复机位快照。
  Future<void> _confirmEditMode() async {
    if (_ctrlHasPendingAdjust && _controlSelectedIds.isNotEmpty) {
      await _saveControlPanelAdjust();
    }
    if (!mounted) {
      return;
    }
    _exitEditMode(restoreCamera: true);
  }

  /// 控制面板（B-76）：编辑模式下选中角色时，在 ActorPanel 右侧展开，
  /// 提供 x/z/r 滑块 + 步进 + 固定朝向 + 保存按钮。
  Widget _buildControlPanelLayer(Project project, Session session) {
    const panelWidth = 320.0;
    const controlWidth = 280.0;
    const margin = 16.0;
    final defaultOffset = const Offset(200.0, 80.0);
    final offset = _actorPanelOffset ?? defaultOffset;
    final compact = useCompactLayout(context);

    // r 滑块禁用条件：仅选中一个角色 && 固定朝向 = true（此时旋转对画面没意义）
    final rDisabled = _ctrlFixedTowards && _controlSelectedIds.length == 1;

    Widget sliderRow({
      required String label,
      required double value,
      required double min,
      required double max,
      required double step,
      required ValueChanged<double> onChanged,
      bool disabled = false,
      String unit = '',
    }) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  label,
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
              ),
              Text(
                '${value.toStringAsFixed(step < 1 ? 1 : 0)}$unit',
                textAlign: TextAlign.right,
                style: const TextStyle(
                  fontFeatures: [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
          SliderTheme(
            data: SliderThemeData(
              trackHeight: 4,
              thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 8),
            ),
            child: Slider(
              value: value.clamp(min, max),
              min: min,
              max: max,
              divisions: ((max - min) / step).round(),
              onChanged: disabled ? null : onChanged,
            ),
          ),
        ],
      );
    }

    Widget gridStepRow({
      required String label,
      required int value,
      required int min,
      required int max,
      required String decreaseTooltip,
      required String increaseTooltip,
      required ValueChanged<int> onChanged,
      Key? valueKey,
    }) {
      return _GridStepInput(
        label: label,
        value: value,
        min: min,
        max: max,
        decreaseTooltip: decreaseTooltip,
        increaseTooltip: increaseTooltip,
        onChanged: onChanged,
        valueKey: valueKey,
        compact: compact,
      );
    }

    Widget axisTitle(String title) {
      return Text(
        title,
        style: Theme.of(context).textTheme.titleMedium
            ?.copyWith(fontWeight: FontWeight.w700),
      );
    }

    // 控制面板默认贴在角色面板右侧；窗口不够宽时贴右边界，避免整个面板被推出可视区。
    final media = MediaQuery.sizeOf(context);
    final theme = Theme.of(context);
    final maxLeft = math.max(margin, media.width - controlWidth - margin);
    final lowerHeight = compact ? _mobileLowerAreaHeight() : 0.0;
    final width = compact
        ? media.width * _controlPanelWidthFraction
        : controlWidth;
    final left = compact
        ? media.width - width
        : (offset.dx + panelWidth + margin).clamp(margin, maxLeft).toDouble();
    final top = compact
        ? media.height - lowerHeight - MediaQuery.viewPaddingOf(context).bottom
        : offset.dy;

    return Positioned(
      left: left,
      top: top,
      width: width,
      height: compact ? lowerHeight : null,
      // 控制面板内容较高，窗口不足时滚动，避免「保存调整」被挤出可视区。
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: math.max(
            200,
            (compact ? lowerHeight : media.height - offset.dy - margin),
          ),
        ),
        child: Material(
          elevation: 8,
          borderRadius: BorderRadius.circular(12),
          clipBehavior: Clip.antiAlias,
          child: Column(
            children: [
              Expanded(
                child: SingleChildScrollView(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            if (compact)
                              GestureDetector(
                                behavior: HitTestBehavior.opaque,
                                onHorizontalDragUpdate: (details) {
                                  setState(() {
                                    final next =
                                        _controlPanelWidthFraction -
                                        details.delta.dx / media.width;
                                    if (_controlPanelWidthFraction >= 0.999) {
                                      // 已铺满时向右拖动直接回到半宽，避免卡在全宽无法恢复。
                                      if (next < 0.999) {
                                        _controlPanelWidthFraction = 0.5;
                                      }
                                    } else if (next > 0.65) {
                                      _controlPanelWidthFraction = 1.0;
                                    } else {
                                      _controlPanelWidthFraction = next.clamp(
                                        0.5,
                                        0.65,
                                      );
                                    }
                                  });
                                },
                                child: MouseRegion(
                                  cursor: SystemMouseCursors.resizeLeftRight,
                                  child: const Padding(
                                    padding: EdgeInsets.only(right: 4),
                                    child: Icon(Icons.drag_indicator, size: 18),
                                  ),
                                ),
                              ),
                            if (!compact) ...[
                              const Icon(Icons.tune, size: 18),
                              const SizedBox(width: 6),
                            ],
                            Text(
                              compact ? '控制' : '控制面板',
                              style: const TextStyle(
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            const Spacer(),
                            IconButton(
                              iconSize: 16,
                              padding: EdgeInsets.zero,
                              constraints: const BoxConstraints(),
                              tooltip: '归零',
                              onPressed: _ctrlHasPendingAdjust
                                  ? () {
                                      setState(() {
                                        _ctrlX = 0;
                                        _ctrlZ = 0;
                                        _ctrlR = 0;
                                        _ctrlXSteps = 0;
                                        _ctrlZSteps = 0;
                                        _ctrlPlatformHeight = 0;
                                        _ctrlPlatformSmooth = false;
                                        _ctrlPlatformConnected = false;
                                        _ctrlPlatformDirty = true;
                                        _ctrlPlatformGroupId = null;
                                        _syncControlPreview();
                                      });
                                    }
                                  : null,
                              icon: const Icon(Icons.refresh),
                            ),
                          ],
                        ),
                        const Divider(height: 8),
                        axisTitle('X'),
                        gridStepRow(
                          label: '整格',
                          value: _ctrlXSteps,
                          min: -project.stageLengthCells,
                          max: project.stageLengthCells,
                          decreaseTooltip: '向左一格',
                          increaseTooltip: '向右一格',
                          valueKey: const ValueKey('ctrl-x-step-value'),
                          onChanged: (v) => setState(() {
                            _ctrlXSteps = v;
                            _syncControlPreview();
                          }),
                        ),
                        const Divider(height: 12),
                        sliderRow(
                          label: '格内',
                          value: _ctrlX,
                          min: -100,
                          max: 100,
                          step: 1,
                          unit: '%',
                          onChanged: (v) => setState(() {
                            _ctrlX = v;
                            _syncControlPreview();
                          }),
                        ),
                        const Divider(height: 12),
                        axisTitle('Z'),
                        gridStepRow(
                          label: '整格',
                          value: _ctrlZSteps,
                          min: -project.stageWidthCells,
                          max: project.stageWidthCells,
                          decreaseTooltip: '向后一格',
                          increaseTooltip: '向前一格',
                          valueKey: const ValueKey('ctrl-z-step-value'),
                          onChanged: (v) => setState(() {
                            _ctrlZSteps = v;
                            _syncControlPreview();
                          }),
                        ),
                        const Divider(height: 12),
                        sliderRow(
                          label: '格内',
                          value: _ctrlZ,
                          min: -100,
                          max: 100,
                          step: 1,
                          unit: '%',
                          onChanged: (v) => setState(() {
                            _ctrlZ = v;
                            _syncControlPreview();
                          }),
                        ),
                        const Divider(height: 12),
                        axisTitle('R'),
                        sliderRow(
                          label: '旋转角度',
                          value: _ctrlR,
                          min: -180,
                          max: 180,
                          step: 5,
                          unit: '°',
                          onChanged: (v) => setState(() {
                            _ctrlR = v;
                            _syncControlPreview();
                          }),
                          disabled: rDisabled,
                        ),
                        const Divider(height: 12),
                        Text(
                          '局部升降',
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Row(
                              children: [
                                const Expanded(
                                  child: Text(
                                    '高度',
                                    style: TextStyle(
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                                Text(
                                  '${_ctrlPlatformHeight.toStringAsFixed(1)}m',
                                  textAlign: TextAlign.right,
                                ),
                              ],
                            ),
                            Slider(
                              key: const ValueKey('platform-height-slider'),
                              value: _ctrlPlatformHeight.clamp(0, 3),
                              min: 0,
                              max: 3,
                              divisions: 30,
                              onChanged: (value) => setState(() {
                                _ctrlPlatformHeight = value;
                                _ctrlPlatformDirty = true;
                                if (_ctrlPlatformConnected) {
                                  _ctrlPlatformGroupId ??= newId('platform');
                                }
                                _syncControlPreview();
                              }),
                            ),
                          ],
                        ),
                        const Divider(height: 12),
                        Row(
                          children: [
                            SizedBox(
                              width: compact ? 36 : 84,
                              child: Text(
                                '形状',
                                style: TextStyle(
                                  fontWeight: FontWeight.w600,
                                  fontSize: compact ? 11 : null,
                                ),
                              ),
                            ),
                            Text(
                              '矩形',
                              style: TextStyle(fontSize: compact ? 10 : null),
                            ),
                            Switch(
                              key: const ValueKey('platform-smooth'),
                              value: _ctrlPlatformSmooth,
                              materialTapTargetSize:
                                  MaterialTapTargetSize.shrinkWrap,
                              onChanged: (value) => setState(() {
                                _ctrlPlatformSmooth = value;
                                _ctrlPlatformDirty = true;
                                _syncControlPreview();
                              }),
                            ),
                            Text(
                              '圆形',
                              style: TextStyle(fontSize: compact ? 10 : null),
                            ),
                          ],
                        ),
                        const Divider(height: 12),
                        Row(
                          children: [
                            SizedBox(
                              width: compact ? 36 : 84,
                              child: Text(
                                '连接',
                                style: TextStyle(
                                  fontWeight: FontWeight.w600,
                                  fontSize: compact ? 11 : null,
                                ),
                              ),
                            ),
                            Checkbox(
                              key: const ValueKey('platform-connect'),
                              visualDensity: VisualDensity.compact,
                              materialTapTargetSize:
                                  MaterialTapTargetSize.shrinkWrap,
                              value: _ctrlPlatformConnected,
                              onChanged:
                                  _ctrlPlatformHeight <= 0 ||
                                      _controlSelectedIds.length < 2
                                  ? null
                                  : (value) => setState(() {
                                      _ctrlPlatformConnected = value ?? false;
                                      _ctrlPlatformDirty = true;
                                      _ctrlPlatformGroupId =
                                          _ctrlPlatformConnected
                                          ? newId('platform')
                                          : null;
                                      _syncControlPreview();
                                    }),
                            ),
                            Text(
                              '连接',
                              style: TextStyle(fontSize: compact ? 10 : null),
                            ),
                          ],
                        ),
                        const Divider(height: 12),
                        CheckboxListTile(
                          dense: true,
                          title: const Text('固定朝向'),
                          subtitle: const Text('只旋转站位，不改变角色朝向'),
                          value: _ctrlFixedTowards,
                          onChanged: (v) => setState(() {
                            _ctrlFixedTowards = v!;
                            _syncControlPreview();
                          }),
                        ),
                        const Divider(height: 12),
                        if (!compact)
                          Tooltip(
                            message: '保存调整',
                            child: ElevatedButton.icon(
                              onPressed:
                                  _ctrlHasPendingAdjust &&
                                      _controlSelectedIds.isNotEmpty
                                  ? _saveControlPanelAdjust
                                  : null,
                              icon: const Icon(Icons.check, size: 18),
                              label: const Text('保存调整'),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
              if (compact) ...[
                const Divider(height: 1),
                Padding(
                  padding: const EdgeInsets.fromLTRB(8, 6, 8, 8),
                  child: Row(
                    children: [
                      Expanded(
                        child: TextButton(
                          style: TextButton.styleFrom(
                            padding: EdgeInsets.zero,
                            minimumSize: const Size(0, 36),
                          ),
                          onPressed: _cancelEditMode,
                          child: const Text(
                            '取消',
                            style: TextStyle(fontSize: 12),
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: FilledButton(
                          style: FilledButton.styleFrom(
                            padding: EdgeInsets.zero,
                            minimumSize: const Size(0, 36),
                          ),
                          onPressed: _confirmEditMode,
                          child: const Text(
                            '保存',
                            style: TextStyle(fontSize: 12),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  /// 手机端角色属性侧栏：与控制面板共用底部右半区域。
  Widget _buildCharacterEditLayer(Project project, Session session) {
    final actorId = _characterEditActorId;
    if (actorId == null) {
      return const SizedBox.shrink();
    }
    final state = _activeShot(session).stageState;
    Actor? actor;
    for (final item in state.actors) {
      if (item.id == actorId) {
        actor = item;
        break;
      }
    }
    if (actor == null) {
      return const SizedBox.shrink();
    }
    final profile = _projectManager.findCharacter(project, actor.id);
    final media = MediaQuery.sizeOf(context);
    final width = media.width * _controlPanelWidthFraction;
    final height = _mobileLowerAreaHeight();
    return Positioned(
      left: media.width - width,
      top: media.height - height - MediaQuery.viewPaddingOf(context).bottom,
      width: width,
      height: height,
      child: CharacterEditPanel(
        label: actor.label,
        initialTier: profile?.heightTier ?? actor.heightTier,
        initialColor: profile?.color ?? actor.color,
        initialPose: actor.pose,
        favorites: _settings.favoriteColors,
        onSaveFavorite: _saveFavoriteColor,
        onRemoveFavorite: _removeFavoriteColor,
        onCancel: () => setState(() => _characterEditActorId = null),
        onSubmit: (value) {
          setState(() => _characterEditActorId = null);
          unawaited(_applyCharacterEdit(actor!, value));
        },
      ),
    );
  }

  /// 角色面板勾选变化回调——控制面板需要知道选中了哪些角色（B-76）。
  void _onControlSelectionChanged(Set<String> selected) {
    if (!mounted) return;
    setState(() {
      _controlSelectedIds = selected;
      _syncPlatformControlsFromSelection();
      _syncControlPreview();
    });
  }

  void _syncPlatformControlsFromSelection() {
    final session = _session;
    if (session == null || _controlSelectedIds.isEmpty) {
      _ctrlPlatformHeight = 0;
      _ctrlPlatformSmooth = false;
      _ctrlPlatformConnected = false;
      _ctrlPlatformDirty = false;
      _ctrlPlatformGroupId = null;
      return;
    }
    final state = _activeShot(session).stageState;
    final selected = state.actors
        .where((actor) => _controlSelectedIds.contains(actor.id))
        .toList(growable: false);
    if (selected.isEmpty) {
      _ctrlPlatformHeight = 0;
      _ctrlPlatformSmooth = false;
      _ctrlPlatformConnected = false;
      _ctrlPlatformDirty = false;
      _ctrlPlatformGroupId = null;
      return;
    }
    final first = selected.first;
    _ctrlPlatformHeight = first.platformHeightM;
    _ctrlPlatformSmooth = first.platformSmooth;
    _ctrlPlatformConnected = first.platformConnected;
    _ctrlPlatformGroupId = first.platformGroupId;
    _ctrlPlatformDirty = false;
  }

  void _syncPlatformControlsFromSession(Session session) {
    final state = _activeShot(session).stageState;
    final selected = state.actors
        .where((actor) => _controlSelectedIds.contains(actor.id))
        .toList(growable: false);
    if (selected.isEmpty) {
      _ctrlPlatformHeight = 0;
      _ctrlPlatformSmooth = false;
      _ctrlPlatformConnected = false;
      _ctrlPlatformGroupId = null;
    } else {
      final first = selected.first;
      _ctrlPlatformHeight = first.platformHeightM;
      _ctrlPlatformSmooth = first.platformSmooth;
      _ctrlPlatformConnected = first.platformConnected;
      _ctrlPlatformGroupId = first.platformGroupId;
    }
    _ctrlPlatformDirty = false;
  }

  /// 控制面板「保存调整」：应用 x/z/r 到选中角色，一次提交为一步撤销（B-76）。
  Future<void> _saveControlPanelAdjust() async {
    final session = _session;
    final project = _project;
    if (session == null || project == null) return;
    if (!_ctrlHasPendingAdjust) return;
    if (_controlSelectedIds.isEmpty) return;

    final activeShot = _activeShot(session);
    final newStage = _applyControlAdjust(activeShot.stageState, project);
    if (_ctrlPlatformDirty &&
        layoutPlatforms(newStage.actors).warnings.contains('无法连接')) {
      _showError('无法连接');
      return;
    }

    _undo.beginSequence(session);
    final updatedSession = await _manager.updateStageState(session, newStage);
    _session = updatedSession;
    _undo.commitSequence();

    // 归零控制面板 + 解锁勾选，并把新站位同步到预览。
    setState(() {
      _ctrlX = 0;
      _ctrlZ = 0;
      _ctrlR = 0;
      _ctrlXSteps = 0;
      _ctrlZSteps = 0;
      _syncPlatformControlsFromSession(updatedSession);
      _initDisplayedState(updatedSession);
    });
  }

  /// 把控制面板调整（整格步进 + 格内百分比 + r 旋转）计算到选中角色，
  /// 返回新 StageState。实时预览与保存共用，保证预览画面与落盘结果一致。
  ///
  /// 算法（位移在前、旋转在后，两步都以位移后的当前位置为基准）：
  /// - x/z 位移 =（整格数 + 格内百分比 / 100）× 单格尺寸；
  ///   x 左负右正，z 后负前正；轴向固定与舞台一致，不受 r 影响；
  ///   每个选中角色逐个 clamp 到边界内（保留肩宽）。
  /// - r 绕位移后选中角色当前位置的几何中心旋转：fixedTowards=true 只转站位，
  ///   false 站位 + facingDeg 刚体旋转；旋转后越界再次 clamp。
  StageState _applyControlAdjust(StageState stage, Project project) {
    final geometry = StageGeometry(
      widthM: project.stageWidthM,
      depthM: project.stageDepthM,
      lengthCells: project.stageLengthCells,
      widthCells: project.stageWidthCells,
    );
    final rect = geometry.stageRect;
    const margin = actorShoulderRadiusM;

    // 位移增量（舞台轴向，与 r 无关）：整格 + 格内百分比。
    final dx = stageCellWidthM * (_ctrlXSteps + _ctrlX / 100);
    final dz = stageCellDepthM * (_ctrlZSteps + _ctrlZ / 100);

    // 第一遍：先应用位移并逐个 clamp，得到选中角色"当前位置"
    final moved = <String, Position2D>{};
    for (final actor in stage.actors) {
      if (!_controlSelectedIds.contains(actor.id)) {
        continue;
      }
      moved[actor.id] = Position2D(
        x: (actor.position.x + dx)
            .clamp(rect.minX + margin, rect.maxX - margin)
            .toDouble(),
        z: (actor.position.z + dz)
            .clamp(rect.minZ + margin, rect.maxZ - margin)
            .toDouble(),
      );
    }

    // 旋转中心取位移后的当前位置几何中心，而不是位移前的位置
    final movedPositions = moved.values.toList();
    final cx = movedPositions.isEmpty
        ? 0.0
        : movedPositions.fold(0.0, (s, p) => s + p.x) / movedPositions.length;
    final cz = movedPositions.isEmpty
        ? 0.0
        : movedPositions.fold(0.0, (s, p) => s + p.z) / movedPositions.length;

    // 旋转参数
    final thetaRad = _ctrlR * math.pi / 180;
    final cosT = math.cos(thetaRad);
    final sinT = math.sin(thetaRad);

    // 第二遍：绕中心旋转（如果 r != 0），旋转后再次 clamp
    final newActors = <Actor>[];
    for (final actor in stage.actors) {
      final pos = moved[actor.id];
      if (pos == null) {
        newActors.add(actor);
        continue;
      }

      double nx = pos.x;
      double nz = pos.z;
      double newFacing = actor.facingDeg;
      if (_ctrlR != 0) {
        final relX = nx - cx;
        final relZ = nz - cz;
        nx = relX * cosT - relZ * sinT + cx;
        nz = relX * sinT + relZ * cosT + cz;
        if (!_ctrlFixedTowards) {
          newFacing = actor.facingDeg + _ctrlR;
          // facingDeg 归一化到 (-180, 180]
          while (newFacing > 180) {
            newFacing -= 360;
          }
          while (newFacing <= -180) {
            newFacing += 360;
          }
        }

        // 位移 + 旋转叠加后可能再次越界
        nx = nx.clamp(rect.minX + margin, rect.maxX - margin).toDouble();
        nz = nz.clamp(rect.minZ + margin, rect.maxZ - margin).toDouble();
      }

      newActors.add(
        _applyPlatformToActor(
          actor.copyWith(
            position: Position2D(x: nx, z: nz),
            facingDeg: newFacing,
          ),
        ),
      );
    }

    return StageState(
      viewMode: stage.viewMode,
      actors: newActors,
      camera: stage.camera,
    );
  }

  Actor _applyPlatformToActor(Actor actor) {
    if (!_ctrlPlatformDirty) {
      return actor;
    }
    final height = (_ctrlPlatformHeight * 10).round() / 10;
    if (height <= 0) {
      return actor.copyWith(
        platformHeightM: 0,
        platformSmooth: false,
        platformConnected: false,
        clearPlatformGroup: true,
      );
    }
    final groupId = _ctrlPlatformConnected
        ? (_ctrlPlatformGroupId ??= newId('platform'))
        : 'platform_${actor.id}';
    return actor.copyWith(
      platformHeightM: height.clamp(0.0, 3.0).toDouble(),
      platformSmooth: _ctrlPlatformSmooth,
      platformConnected: _ctrlPlatformConnected,
      platformGroupId: groupId,
    );
  }

  /// 编辑模式实时预览：把未保存的滑块调整渲染到画面，不写会话、不进撤销栈（B-76）。
  /// 无调整或面板不适用时恢复保存态。调用方需包在 setState 中。
  void _syncControlPreview() {
    final session = _session;
    final project = _project;
    if (session == null || project == null) {
      return;
    }
    final saved = _activeShot(session).stageState;
    final previewing =
        _actorPanelOpen &&
        _inEditMode &&
        _controlSelectedIds.isNotEmpty &&
        _ctrlHasPendingAdjust;
    _displayedState = previewing ? _applyControlAdjust(saved, project) : saved;
  }

  /// 编辑模式下拦截聊天发送，提示先退出编辑。
  ValueChanged<String> _wrapSend() {
    if (_inEditMode) {
      return (_) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('请先退出编辑模式')));
      };
    }
    return _sendMessage;
  }

  /// 聊天窗口顶部的只读状态行文案（B-70）。
  String _currentShotLabel(Session session) {
    final shot = _activeShot(session);
    return '当前分镜：第 ${shot.orderIndex} 分镜「${shot.title}」';
  }

  /// 面板添加角色：复用单人放置逻辑，计入当前分镜草稿与撤销栈（B-67）。
  /// 身高/颜色写入项目角色档案；已有同 ID 档案时优先使用档案值。
  Future<String?> _addActor({
    required String name,
    required StageArea area,
    required HeightTier heightTier,
    required String color,
  }) async {
    final session = _session;
    final project = _project;
    if (session == null || project == null) {
      return '当前没有可编辑的分镜';
    }
    final trimmed = name.trim();
    if (trimmed.isEmpty) {
      return '角色名称不能为空';
    }
    final state = _activeShot(session).stageState;
    if (state.actors.any((actor) => actor.label == trimmed)) {
      return '角色名称已存在';
    }
    if (!_undo.beginSequence(session).ok) {
      return '暂不可添加角色';
    }
    final outcome = _stageTools.placeActors(
      state,
      actors: [trimmed],
      anchor: area,
    );
    if (!outcome.result.ok) {
      await _undo.rollbackSequence(session);
      return outcome.result.error!.message;
    }
    final created = outcome.state.actors.last;
    final profile = _projectManager.findCharacter(project, created.id);
    final effectiveColor = profile?.color ?? color;
    final effectiveTier = profile?.heightTier ?? heightTier;
    var nextState = StageState(
      viewMode: outcome.state.viewMode,
      actors: [
        for (final actor in outcome.state.actors)
          actor.id == created.id
              ? actor.copyWith(color: effectiveColor, heightTier: effectiveTier)
              : actor,
      ],
      camera: outcome.state.camera,
    );
    final nextProject = profile == null
        ? project.withCharacters([
            ...project.characters,
            CharacterProfile(
              id: created.id,
              label: created.label,
              color: effectiveColor,
              heightTier: effectiveTier,
            ),
          ])
        : project;
    try {
      final updated = await _manager.updateStageState(session, nextState);
      _undo.commitSequence();
      if (!mounted) {
        return null;
      }
      setState(() {
        _project = nextProject;
        _session = updated;
        _showSessionState(updated);
      });
      return null;
    } on StorageException catch (error) {
      await _undo.rollbackSequence(session);
      return error.message;
    }
  }

  Future<void> _editActor(Actor actor) async {
    final project = _project;
    final session = _session;
    if (project == null || session == null) {
      return;
    }
    if (useCompactLayout(context)) {
      setState(() {
        _actorPanelOpen = true;
        _characterEditActorId = actor.id;
      });
      return;
    }
    final profile = _projectManager.findCharacter(project, actor.id);
    final currentTier = profile?.heightTier ?? actor.heightTier;
    final currentColor = profile?.color ?? actor.color;
    final result = await showCharacterEditDialog(
      context,
      label: actor.label,
      initialTier: currentTier,
      initialColor: currentColor,
      initialPose: actor.pose,
      favorites: _settings.favoriteColors,
      onSaveFavorite: _saveFavoriteColor,
      onRemoveFavorite: _removeFavoriteColor,
    );
    if (result == null || !mounted) {
      return;
    }
    await _applyCharacterEdit(actor, result);
  }

  Future<void> _applyCharacterEdit(
    Actor actor,
    CharacterEditValue result,
  ) async {
    final project = _project;
    final session = _session;
    if (project == null || session == null) {
      return;
    }
    final profile = _projectManager.findCharacter(project, actor.id);
    final currentTier = profile?.heightTier ?? actor.heightTier;
    final currentColor = profile?.color ?? actor.color;
    final changed =
        result.color != currentColor ||
        result.heightTier != currentTier ||
        result.pose != actor.pose;
    if (!changed) {
      return;
    }
    final undoStarted = _undo.beginSequence(session).ok;
    var updated = _projectManager.updateCharacter(
      project,
      session,
      actorId: actor.id,
      color: result.color,
      heightTier: result.heightTier,
    );
    if (result.pose != actor.pose) {
      final state = _activeShot(updated.session).stageState;
      final posed = StageState(
        viewMode: state.viewMode,
        actors: [
          for (final item in state.actors)
            item.id == actor.id ? item.copyWith(pose: result.pose) : item,
        ],
        camera: state.camera,
      );
      updated = (
        project: updated.project,
        session: await _manager.updateStageState(updated.session, posed),
      );
    }
    if (!mounted) {
      return;
    }
    setState(() {
      _project = updated.project;
      _session = updated.session;
      _showSessionState(updated.session);
    });
    if (undoStarted) {
      _undo.commitSequence();
    }
  }

  Future<void> _saveFavoriteColor(String color) async {
    final normalized = normalizeHexColor(color);
    if (normalized == null) {
      return;
    }
    final favorites = [
      normalized,
      for (final item in _settings.favoriteColors)
        if (item.toUpperCase() != normalized) item,
    ];
    final next = _settings.copyWith(favoriteColors: favorites);
    setState(() => _settings = next);
    try {
      await widget.storage.saveSettings(next);
    } on StorageException {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('常用颜色保存失败')));
      }
    }
  }

  Future<void> _removeFavoriteColor(String color) async {
    final normalized = normalizeHexColor(color);
    if (normalized == null) {
      return;
    }
    final next = _settings.copyWith(
      favoriteColors: [
        for (final item in _settings.favoriteColors)
          if (item.toUpperCase() != normalized) item,
      ],
    );
    setState(() => _settings = next);
    try {
      await widget.storage.saveSettings(next);
    } on StorageException {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('常用颜色保存失败')));
      }
    }
  }

  /// 面板批量删除角色：一次确认、一次撤销，机位按整批判定（B-66）。
  Future<void> _removeActors(Set<String> actorIds) async {
    final session = _session;
    if (session == null || actorIds.isEmpty) {
      return;
    }
    final state = _activeShot(session).stageState;
    final targets = [
      for (final actor in state.actors)
        if (actorIds.contains(actor.id)) actor,
    ];
    if (targets.isEmpty) {
      return;
    }
    final names = targets.map((actor) => '· ${actor.label}').join('\n');
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text('删除所选 ${targets.length} 个角色？'),
        content: Text(names),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('确认删除'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) {
      return;
    }
    if (!_undo.beginSequence(session).ok) {
      return;
    }
    final outcome = _stageTools.removeActors(
      state,
      actors: [for (final actor in targets) actor.id],
    );
    if (!outcome.result.ok) {
      await _undo.rollbackSequence(session);
      _showError(outcome.result.error!.message);
      return;
    }
    try {
      final updated = await _manager.updateStageState(session, outcome.state);
      _undo.commitSequence();
      if (!mounted) {
        return;
      }
      setState(() {
        _session = updated;
        _showSessionState(updated);
      });
      for (final warning in outcome.result.warnings) {
        _showError(warning);
      }
    } on StorageException catch (error) {
      await _undo.rollbackSequence(session);
      _showError(error.message);
    }
  }

  /// 打开分镜表全屏页；页面操作通过回调提交到本页，共享同一份会话状态。
  Future<void> _openStoryboard() async {
    final session = _session;
    final project = _project;
    if (session == null || project == null) {
      return;
    }
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (context) => StoryboardPage(
          projectName: project.name,
          session: session,
          currentSession: () => _session ?? session,
          thumbnailBuilder: _shotThumbnail,
          thumbnailRevision: _thumbnailRevision,
          onActivate: (shot) => _activateShot(shot.id),
          onReorder: (shot, position) => _reorderShot(shot.id, position),
          onCopy: _copyShot,
          onExport: _exportStoryboard,
        ),
      ),
    );
  }

  /// 重排分镜：整体提交一次，激活分镜跟随被移动的分镜。
  Future<void> _reorderShot(String shotId, int toPosition) async {
    final session = _session;
    if (session == null) {
      return;
    }
    try {
      final updated = await _shotTools.manager.reorderShot(
        session,
        shotId: shotId,
        toPosition: toPosition,
      );
      if (!mounted) {
        return;
      }
      setState(() {
        _session = updated;
        _showSessionState(updated);
      });
    } on ArgumentError catch (error) {
      _showError(error.message.toString());
    } on StorageException catch (error) {
      _showError(error.message);
    }
  }

  Widget _shotThumbnail(Shot shot) {
    // 已保存分镜只展示已保存快照的缩略图，不随草稿刷新；
    // 从未保存过的新分镜（新建、粘贴）显示草稿补出的临时缩略图。
    final saved = _savedShotFor(shot.id);
    final source = saved ?? shot;
    final path = source.thumbnailPathFor(shot.thumbnailView);
    if (path == null) {
      return _thumbnailPlaceholder();
    }
    return Image.file(
      widget.storage.thumbnailFile(path),
      // 文件路径固定不变，仅靠 evict 清缓存不足以让 Image 重新解析；
      // 版本号变化时 key 改变，强制 element 重建并重新读取磁盘文件。
      key: ValueKey<String>(
        'thumb_${shot.id}_${path}_${_thumbnailRevision.value}',
      ),
      fit: BoxFit.contain,
      errorBuilder: (context, error, stackTrace) => _thumbnailPlaceholder(),
    );
  }

  Widget _thumbnailPlaceholder() {
    return ColoredBox(
      color: Theme.of(context).colorScheme.surfaceContainerHighest,
      child: Icon(
        Icons.image_outlined,
        size: 24,
        color: Theme.of(context).colorScheme.outline,
      ),
    );
  }

  /// 把当前草稿的消息与激活分镜同步到已保存快照并即时落盘；
  /// 舞台状态与分镜结构使用已保存值，确保"保存消息"不携带草稿。
  Future<void> _persistMessages() async {
    final saved = _savedSession;
    final draft = _session;
    if (saved == null || draft == null) {
      return;
    }
    // 草稿的激活分镜可能尚未保存（新建、粘贴），落盘沿用已保存标识，避免写出悬空 id。
    final savedIds = {for (final shot in saved.shots) shot.id};
    final activeShotId = savedIds.contains(draft.activeShotId)
        ? draft.activeShotId
        : saved.activeShotId;
    final merged = Session(
      id: saved.id,
      projectId: saved.projectId,
      title: saved.title,
      activeShotId: activeShotId,
      shots: saved.shots,
      messages: draft.messages,
    );
    _savedSession = await _manager.save(merged);
  }

  /// 记录 [after] 相对 [before] 新出现分镜的创建基准舞台状态，供重置与保存时使用。
  void _recordNewShotBaselines(Session before, Session after) {
    final known = <String>{
      ...?_savedSession?.shots.map((shot) => shot.id),
      ...before.shots.map((shot) => shot.id),
    };
    for (final shot in after.shots) {
      if (!known.contains(shot.id) && !_newShotBaselines.containsKey(shot.id)) {
        _newShotBaselines[shot.id] = shot.stageState;
      }
    }
  }

  /// 按分镜 id 取已保存快照中的分镜，分镜条缩略图只显示已保存画面。
  Shot? _savedShotFor(String shotId) {
    final saved = _savedSession;
    if (saved == null) {
      return null;
    }
    for (final shot in saved.shots) {
      if (shot.id == shotId) {
        return shot;
      }
    }
    return null;
  }

  /// 当前分镜的重置基准：已保存分镜取最近保存的舞台状态；
  /// 从未保存的新分镜取创建时快照（T26 新建分镜时记录）。
  StageState? _resetBaselineFor(String shotId) {
    final saved = _savedShotFor(shotId);
    if (saved != null) {
      return saved.stageState;
    }
    return _newShotBaselines[shotId];
  }

  /// 当前分镜是否存在可重置的未保存镜头/角色改动。
  bool get _canResetActiveShot {
    final session = _session;
    if (session == null) {
      return false;
    }
    final baseline = _resetBaselineFor(session.activeShotId);
    if (baseline == null) {
      return false;
    }
    return !_jsonEqual(_activeShot(session).stageState, baseline);
  }

  /// 当前焦点是否落在文本输入控件内：是则让快捷键失效，交由控件自身处理撤销。
  bool get _isEditingText {
    final focused = FocusManager.instance.primaryFocus?.context;
    if (focused == null) {
      return false;
    }
    return focused.findAncestorWidgetOfExactType<EditableText>() != null;
  }

  /// 以 JSON 归一化比较两个对象，避免为领域类逐一实现 ==。
  bool _jsonEqual(Object? a, Object? b) => jsonEncode(a) == jsonEncode(b);

  /// 舞台尺寸或画幅是否存在未保存的草稿改动。
  bool get _hasUnsavedConfigChanges {
    final project = _project;
    final saved = _savedProject;
    if (project == null || saved == null) {
      return false;
    }
    return !_jsonEqual(project.toJson(), saved.toJson());
  }

  /// 列出存在未保存改动的分镜：新建未保存，或内容与已保存快照不一致。
  List<Shot> _dirtyShots() {
    final session = _session;
    final saved = _savedSession;
    if (session == null || saved == null) {
      return const [];
    }
    final savedById = {for (final shot in saved.shots) shot.id: shot};
    final dirty = <Shot>[];
    for (final shot in session.shots) {
      final baseline = savedById[shot.id];
      if (baseline == null || !_jsonEqual(shot.toJson(), baseline.toJson())) {
        dirty.add(shot);
      }
    }
    return dirty;
  }

  Shot _activeShot(Session session) {
    return session.shots.firstWhere((shot) => shot.id == session.activeShotId);
  }

  /// 分镜卡片右键菜单：复制、粘贴与编辑基本信息。
  Future<void> _showShotMenu(Offset position, Shot shot) async {
    final overlay = Overlay.of(context).context.findRenderObject() as RenderBox;
    final selected = await showMenu<String>(
      context: context,
      position: RelativeRect.fromRect(
        Rect.fromLTWH(position.dx, position.dy, 0, 0),
        Offset.zero & overlay.size,
      ),
      items: [
        PopupMenuItem(
          value: 'copy',
          enabled: !_inEditMode,
          child: const Text('复制分镜'),
        ),
        PopupMenuItem(
          value: 'paste',
          enabled: !_inEditMode && _shotClipboard != null,
          child: const Text('粘贴分镜'),
        ),
        PopupMenuItem(
          value: 'edit',
          enabled: !_inEditMode,
          child: const Text('编辑基本信息'),
        ),
        const PopupMenuDivider(),
        CheckedPopupMenuItem(
          value: 'view_top',
          checked: shot.thumbnailView == ThumbnailView.top,
          child: const Text('显示顶视图缩略图'),
        ),
        CheckedPopupMenuItem(
          value: 'view_camera',
          checked: shot.thumbnailView == ThumbnailView.camera,
          child: const Text('显示机位视图缩略图'),
        ),
      ],
    );
    if (!mounted || selected == null) {
      return;
    }
    switch (selected) {
      case 'copy':
        _copyShot(shot);
      case 'paste':
        await _pasteShot(shot);
      case 'edit':
        await _editShot(shot);
      case 'view_top':
        await _setShotThumbnailView(shot.id, ThumbnailView.top);
      case 'view_camera':
        await _setShotThumbnailView(shot.id, ThumbnailView.camera);
    }
  }

  /// 切换分镜卡片的缩略图显示偏好（B-80）。
  /// 写入时使用已保存快照，不携带任何未保存舞台草稿，不计入撤销栈。
  Future<void> _setShotThumbnailView(String shotId, ThumbnailView view) async {
    // 取已保存快照为基底，避免把草稿的 stageState 意外写盘。
    final base = _savedSession ?? _session;
    if (base == null) return;
    final index = base.shots.indexWhere((s) => s.id == shotId);
    if (index < 0) return;

    final shots = [...base.shots];
    shots[index] = shots[index].copyWith(thumbnailView: view);

    final savedBase = Session(
      id: base.id,
      projectId: base.projectId,
      title: base.title,
      activeShotId: base.activeShotId,
      shots: shots,
      messages: base.messages,
    );
    await widget.storage.saveSession(savedBase);

    // 当前草稿会话也同步更新 thumbnailView（不改 stageState），避免卡片与磁盘显示不一致。
    setState(() {
      _savedSession = savedBase;
      final draft = _session;
      if (draft != null) {
        final draftIndex = draft.shots.indexWhere((s) => s.id == shotId);
        if (draftIndex >= 0) {
          final draftShots = [...draft.shots];
          draftShots[draftIndex] = draftShots[draftIndex].copyWith(
            thumbnailView: view,
          );
          _session = Session(
            id: draft.id,
            projectId: draft.projectId,
            title: draft.title,
            activeShotId: draft.activeShotId,
            shots: draftShots,
            messages: draft.messages,
          );
        }
      }
    });
  }

  /// 复制分镜到应用内剪贴板，不改变任何分镜。
  void _copyShot(Shot shot) {
    setState(() {
      _shotClipboard = (title: shot.title, stageState: shot.stageState);
    });
    _showError('已复制分镜');
  }

  /// 粘贴剪贴板快照，插入到锚点分镜之后并激活（仅草稿，不写盘）。
  Future<void> _pasteShot(Shot anchor) async {
    final session = _session;
    final clipboard = _shotClipboard;
    if (session == null || clipboard == null) {
      return;
    }
    final outcome = await _shotTools.pasteShot(
      session,
      afterShotId: anchor.id,
      title: '${clipboard.title} 副本',
      stageState: clipboard.stageState,
    );
    if (!mounted) {
      return;
    }
    if (!outcome.result.ok) {
      _showError(outcome.result.error!.message);
      return;
    }
    _recordNewShotBaselines(session, outcome.session);
    setState(() {
      _session = outcome.session;
      _showSessionState(outcome.session);
    });
    await _generateDraftThumbnail(
      outcome.session,
      outcome.session.activeShotId,
    );
  }

  Future<void> _createShot() async {
    final session = _session;
    if (session == null) {
      return;
    }
    final outcome = await _shotTools.createShot(session);
    if (!mounted) {
      return;
    }
    if (!outcome.result.ok) {
      _showError(outcome.result.error!.message);
      return;
    }
    _recordNewShotBaselines(session, outcome.session);
    setState(() {
      _session = outcome.session;
      _showSessionState(outcome.session);
    });
    await _generateDraftThumbnail(
      outcome.session,
      outcome.session.activeShotId,
    );
  }

  /// 为从未保存过的新分镜补齐显示用缩略图：只回填草稿路径，不构成保存。
  /// 仅生成机位视图缩略图，顶视图占位留给首次保存。
  Future<void> _generateDraftThumbnail(Session session, String shotId) async {
    final rendered = session.shots.firstWhere((shot) => shot.id == shotId);
    final outcome = await _shotTools.generateThumbnail(
      session,
      shotId: shotId,
      view: ThumbnailView.camera,
    );
    if (!mounted || !outcome.result.ok) {
      return;
    }
    final path = outcome.result.data['thumbnailPath'] as String?;
    final current = _session;
    if (path == null || current == null) {
      return;
    }
    final index = current.shots.indexWhere((shot) => shot.id == shotId);
    if (index < 0) {
      return;
    }
    final target = current.shots[index];
    // 补图期间分镜已被改动时丢弃结果，避免把旧画面挂到新草稿上。
    if (target.cameraThumbnailPath != null ||
        !_jsonEqual(target.stageState, rendered.stageState)) {
      return;
    }
    final updated = await _manager.setThumbnail(
      current,
      shotId,
      ThumbnailView.camera,
      path,
    );
    if (!mounted) {
      return;
    }
    setState(() {
      _session = updated;
      _showSessionState(updated);
    });
  }

  /// 切换预览画幅：只更新草稿项目配置并重建工具层，不写盘、不整页重载。
  Future<void> _changePreviewAspect(PreviewAspect aspect) async {
    final project = _project;
    final session = _session;
    if (project == null || session == null || project.previewAspect == aspect) {
      return;
    }
    final updated = _projectManager.updatePreviewAspect(project, aspect);
    _applyProjectGeometry(updated, _settings);
    if (!mounted) {
      return;
    }
    setState(() {
      _project = updated;
      _initDisplayedState(session);
    });
    _showMessageAfterFrame('画幅已切换为 ${aspect.label}（未保存）');
  }

  /// 打开舞台尺寸弹窗，按格数修改长宽并钳制越界演员。
  Future<void> _editStageSize() async {
    final project = _project;
    if (project == null) {
      return;
    }
    final cells = await showDialog<({int length, int width})>(
      context: context,
      builder: (context) => _StageSizeDialog(
        lengthCells: project.stageLengthCells,
        widthCells: project.stageWidthCells,
      ),
    );
    if (cells == null || !mounted) {
      return;
    }
    final session = _session;
    if (session == null) {
      return;
    }
    final result = _projectManager.updateStageCells(
      project,
      session,
      lengthCells: cells.length,
      widthCells: cells.width,
    );
    // 尺寸与越界钳制只更新草稿，不写盘、不整页重载（B-58）。
    _applyProjectGeometry(result.project, _settings);
    if (!mounted) {
      return;
    }
    setState(() {
      _project = result.project;
      _session = result.session;
      _initDisplayedState(result.session);
    });
    final message = result.clampedActors.isEmpty
        ? '舞台尺寸已更新为 ${cells.length}×${cells.width} 格（未保存）'
        : '舞台尺寸已更新，${result.clampedActors.join('、')} 已移动到边界内（未保存）';
    _showMessageAfterFrame(message);
  }

  /// 选择并暂存背景图；保存成功前只改内存与暂存文件（B-86）。
  Future<void> _importBackground() async {
    final project = _project;
    if (project == null) {
      return;
    }
    final path = await widget.chooseBackgroundPath();
    if (path == null || !mounted) {
      return;
    }
    final extension = backgroundExtension(path);
    if (extension == null) {
      _showError('仅支持 png 或 jpg 背景图');
      return;
    }
    final file = File(path);
    try {
      if (file.lengthSync() > maxBackgroundBytes) {
        _showError('背景图不能超过 10 MiB');
        return;
      }
      final bytes = file.readAsBytesSync();
      final image = await widget.backgroundDecoder(bytes);
      if (!mounted) {
        image.dispose();
        return;
      }
      final fit = await _chooseBackgroundFit();
      if (fit == null || !mounted) {
        image.dispose();
        return;
      }
      final oldTemp = project.backgroundPath;
      if (oldTemp != null && oldTemp.endsWith('.tmp')) {
        await widget.storage.deleteBackground(oldTemp);
      }
      final tempPath = await widget.storage.stageBackground(
        projectId: project.id,
        source: file,
        extension: extension,
      );
      if (!mounted) {
        image.dispose();
        return;
      }
      final updated = _projectManager.updateBackground(
        project,
        backgroundPath: tempPath,
        backgroundFit: fit,
      );
      setState(() {
        _project = updated;
        _backgroundImage?.dispose();
        _backgroundImage = image;
        _shotTools.backgroundImage = image;
        _shotTools.backgroundFit = fit;
      });
      _showMessageAfterFrame('背景图已导入（未保存）');
    } on BackgroundImageException catch (error) {
      _showError(error.message);
    } on FileSystemException catch (error) {
      _showError('读取背景图失败：${error.message}');
    } on StorageException catch (error) {
      _showError(error.message);
    }
  }

  Future<BackgroundFit?> _chooseBackgroundFit() {
    var selected = BackgroundFit.keepRatio;
    return showDialog<BackgroundFit>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setDialogState) => AlertDialog(
          title: const Text('背景图适配方式'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: 8,
                children: [
                  ChoiceChip(
                    label: const Text('保持比例'),
                    selected: selected == BackgroundFit.keepRatio,
                    onSelected: (_) => setDialogState(
                      () => selected = BackgroundFit.keepRatio,
                    ),
                  ),
                  ChoiceChip(
                    label: const Text('拉伸铺满'),
                    selected: selected == BackgroundFit.stretch,
                    onSelected: (_) =>
                        setDialogState(() => selected = BackgroundFit.stretch),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                selected == BackgroundFit.keepRatio
                    ? '宽度贴合舞台长，底边贴地；超过限高时裁掉顶部。'
                    : '单张图拉伸铺满整个背景面，不做重复。',
                style: Theme.of(dialogContext).textTheme.bodySmall,
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(dialogContext).pop(selected),
              child: const Text('导入'),
            ),
          ],
        ),
      ),
    );
  }

  /// 移除背景草稿；旧正式文件在保存成功后才删除。
  Future<void> _removeBackground() async {
    final project = _project;
    if (project == null || project.backgroundPath == null) {
      return;
    }
    final temp = project.backgroundPath!.endsWith('.tmp')
        ? project.backgroundPath
        : null;
    if (temp != null) {
      await widget.storage.deleteBackground(temp);
    }
    if (!mounted) {
      return;
    }
    final updated = _projectManager.updateBackground(
      project,
      backgroundPath: null,
      backgroundFit: project.backgroundFit,
    );
    setState(() {
      _project = updated;
      _backgroundImage?.dispose();
      _backgroundImage = null;
      _shotTools.backgroundImage = null;
    });
    _showMessageAfterFrame('背景图已移除（未保存）');
  }

  /// 提交背景草稿并写回项目配置；失败时回退暂存与旧正式文件。
  Future<Project> _commitBackground(Project project) async {
    final oldFinal = _savedProject?.backgroundPath;
    final temp = project.backgroundPath?.endsWith('.tmp') == true
        ? project.backgroundPath
        : null;
    var committed = project;
    String? finalPath;
    if (temp != null) {
      finalPath = await widget.storage.commitBackground(temp);
      committed = _projectManager.updateBackground(
        project,
        backgroundPath: finalPath,
        backgroundFit: project.backgroundFit,
      );
    }
    try {
      await _projectManager.saveProject(committed);
    } catch (error) {
      if (temp != null && finalPath != null) {
        try {
          await widget.storage.rollbackBackground(
            tempRelativePath: temp,
            finalRelativePath: finalPath,
          );
        } on StorageException {
          // 回退失败时保留正式文件，由下次保存修正；旧配置不变。
        }
      }
      rethrow;
    }
    if (oldFinal != null && oldFinal != committed.backgroundPath) {
      await widget.storage.deleteBackground(oldFinal);
    }
    return committed;
  }

  /// 保存当前分镜：草稿层唯一的持久化入口。
  /// 一次生成顶视图与机位视图两张缩略图后合并落盘：
  /// 当前分镜取草稿，其它分镜取已保存值；同时写入当前舞台尺寸与画幅。
  Future<void> _saveActiveThumbnail() async {
    final session = _session;
    final project = _project;
    final saved = _savedSession;
    if (session == null || project == null || saved == null) {
      return;
    }
    // 机位过渡时，预览区可能与实时状态不同，以所见画面为准。
    final displayed = _displayedShotId == session.activeShotId
        ? _displayedState
        : null;
    // 依次生成顶视图与机位视图缩略图；任一失败则整体中止。
    final topOutcome = await _shotTools.generateThumbnail(
      session,
      shotId: session.activeShotId,
      view: ThumbnailView.top,
      stateOverride: displayed,
    );
    final cameraOutcome = await _shotTools.generateThumbnail(
      topOutcome.session,
      shotId: session.activeShotId,
      view: ThumbnailView.camera,
      stateOverride: displayed,
    );
    if (!mounted) {
      return;
    }
    if (!topOutcome.result.ok || !cameraOutcome.result.ok) {
      _showError('缩略图保存失败，请稍后重试');
      return;
    }
    // 清掉全局图片缓存，递增版本号让分镜卡片的 Image 重建。
    final topPath = topOutcome.result.data['thumbnailPath'] as String?;
    final cameraPath = cameraOutcome.result.data['thumbnailPath'] as String?;
    for (final path in [topPath, cameraPath]) {
      if (path != null) {
        await FileImage(widget.storage.thumbnailFile(path)).evict();
      }
    }
    final generatedSession = cameraOutcome.session;
    // 合并落盘：分镜结构（增删与顺序）以草稿为准，内容以已保存为准，当前分镜与新分镜例外。
    final savedById = {for (final shot in saved.shots) shot.id: shot};
    final mergedShots = <Shot>[];
    for (var index = 0; index < generatedSession.shots.length; index++) {
      final draftShot = generatedSession.shots[index];
      final Shot persisted;
      if (draftShot.id == session.activeShotId) {
        // 当前分镜：草稿舞台状态 + 标题备注 + 两张新缩略图。
        persisted = draftShot;
      } else if (savedById.containsKey(draftShot.id)) {
        // 已存在的其它分镜：保持上次保存值，不被本次保存覆盖。
        persisted = savedById[draftShot.id]!;
      } else {
        // 从未保存的新分镜：按创建时状态写入；其临时缩略图也是按创建时状态补出的，
        // 二者一致，后续调整视角不会改变该文件。
        final baseline =
            _newShotBaselines[draftShot.id] ?? draftShot.stageState;
        persisted = draftShot.copyWith(stageState: baseline);
      }
      mergedShots.add(persisted.copyWith(orderIndex: index + 1));
    }
    final merged = Session(
      id: session.id,
      projectId: session.projectId,
      title: session.title,
      activeShotId: session.activeShotId,
      shots: mergedShots,
      messages: session.messages,
    );
    try {
      final persisted = await _manager.save(merged);
      final Project committedProject;
      try {
        committedProject = await _commitBackground(project);
      } on StorageException catch (error) {
        if (mounted) {
          _savedSession = persisted;
          _showError(error.message);
        }
        return;
      }
      // 清理被删除分镜的全部缩略图文件。
      final mergedIds = {for (final shot in persisted.shots) shot.id};
      for (final savedShot in saved.shots) {
        if (!mergedIds.contains(savedShot.id)) {
          for (final path in savedShot.allThumbnailPaths) {
            await widget.storage.deleteThumbnail(path);
          }
        }
      }
      if (!mounted) {
        return;
      }
      // 保存成功：同步已保存快照；草稿保留其它分镜的未保存改动，仅当前分镜对齐已保存。
      _savedSession = persisted;
      _savedProject = committedProject;
      _newShotBaselines.clear();
      _undo.clearShot(session.activeShotId);
      setState(() {
        _thumbnailRevision.value += 1;
        _project = committedProject;
        _session = generatedSession;
        _showSessionState(generatedSession);
      });
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('已保存顶视图与机位视图缩略图')));
    } on StorageException catch (error) {
      if (!mounted) {
        return;
      }
      // 保存失败：草稿保留、磁盘内容不变，并提示原因。
      _showError(error.message);
    }
  }

  /// 进入会话时重算旧版本或缺失的缩略图，避免继续使用旧高度规则生成的画面。
  Future<void> _refreshStaleThumbnails() async {
    if (_refreshingStaleThumbnails) {
      return;
    }
    final session = _session;
    if (session == null || !mounted) {
      return;
    }
    final staleShots = session.shots
        .where(
          (shot) =>
              shot.thumbnailVersion < Shot.currentThumbnailVersion &&
              (shot.topThumbnailPath != null ||
                  shot.cameraThumbnailPath != null),
        )
        .toList();
    if (staleShots.isEmpty) {
      return;
    }
    _refreshingStaleThumbnails = true;
    var working = session;
    final generatedPaths = <String>[];
    final errors = <String>[];
    try {
      for (final shot in staleShots) {
        for (final view in [ThumbnailView.top, ThumbnailView.camera]) {
          final outcome = await _shotTools.generateThumbnail(
            working,
            shotId: shot.id,
            view: view,
          );
          if (!mounted) {
            return;
          }
          if (!outcome.result.ok) {
            errors.add('${shot.id} ${view.name}');
            continue;
          }
          working = outcome.session;
          final path = outcome.result.data['thumbnailPath'] as String?;
          if (path != null) {
            generatedPaths.add(path);
          }
        }
      }
      if (errors.isEmpty) {
        await widget.storage.saveSession(working);
      }
      for (final path in generatedPaths) {
        await FileImage(widget.storage.thumbnailFile(path)).evict();
      }
      if (!mounted) {
        return;
      }
      setState(() {
        _session = working;
        _savedSession = working;
        _thumbnailRevision.value += 1;
        _showSessionState(working);
      });
      if (errors.isNotEmpty) {
        _showError('部分缩略图自动重算失败：${errors.join(', ')}');
      }
    } on StorageException catch (error) {
      if (mounted) {
        _showError(error.message);
      }
    } finally {
      _refreshingStaleThumbnails = false;
    }
  }

  /// 保存项目（B-82）：遍历全部分镜，为每个分镜生成 top + camera 两张缩略图，
  /// 全部成功后写盘；清空撤销栈和新建分镜基准；刷新分镜卡片。
  Future<void> _saveProject() async {
    final session = _session;
    final project = _project;
    if (session == null || project == null) return;
    if (_inEditMode) {
      _showError('退出编辑模式后才能保存项目');
      return;
    }

    final shots = session.shots;
    Session working = session;
    final errors = <String>[];
    // 本次生成的缩略图路径，写盘成功后逐个清缓存，保证卡片重新读取磁盘新图。
    final generatedPaths = <String>[];

    for (final shot in shots) {
      for (final view in [ThumbnailView.top, ThumbnailView.camera]) {
        final outcome = await _shotTools.generateThumbnail(
          working,
          shotId: shot.id,
          view: view,
        );
        if (!mounted) return;
        if (!outcome.result.ok) {
          errors.add('${shot.id} ${view.name}');
        } else {
          working = outcome.session;
          final path = outcome.result.data['thumbnailPath'] as String?;
          if (path != null) {
            generatedPaths.add(path);
          }
        }
      }
    }

    if (errors.isNotEmpty) {
      _showError('部分缩略图生成失败：${errors.join(', ')}');
      return;
    }

    // 全部生成成功，一次性写盘（覆盖保存）；会话写盘成功后再提交项目配置。
    final Project committedProject;
    try {
      await widget.storage.saveSession(working);
      try {
        committedProject = await _commitBackground(project);
      } on StorageException catch (error) {
        if (mounted) {
          setState(() => _savedSession = working);
          _showError(error.message);
        }
        return;
      }
    } on StorageException catch (error) {
      if (!mounted) return;
      _showError(error.message);
      return;
    }

    // 清空撤销栈、新建分镜基准；本地状态对齐磁盘。
    // 文件路径固定不变，先清掉全局图片缓存，再靠版本号递增让卡片 Image 重建读取新图。
    for (final path in generatedPaths) {
      await FileImage(widget.storage.thumbnailFile(path)).evict();
    }
    _undo.clearAll();
    _newShotBaselines.clear();
    setState(() {
      _savedSession = working;
      _savedProject = committedProject;
      _project = committedProject;
      _session = working;
      _thumbnailRevision.value += 1;
      _showSessionState(working);
    });

    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text('已保存 ${shots.length} 个分镜')));
  }

  /// 导出用会话：分镜与顺序取草稿，缩略图路径按分镜卡片口径还原（已保存优先）。
  /// 草稿有未保存改动时，分镜行仍带上次保存的缩略图，而不是标注缺失。
  Session _exportSession(Session draft) {
    final shots = [
      for (final shot in draft.shots)
        shot.withBothThumbnails(
          top:
              _savedShotFor(shot.id)?.topThumbnailPath ?? shot.topThumbnailPath,
          camera:
              _savedShotFor(shot.id)?.cameraThumbnailPath ??
              shot.cameraThumbnailPath,
        ),
    ];
    return Session(
      id: draft.id,
      projectId: draft.projectId,
      title: draft.title,
      activeShotId: draft.activeShotId,
      shots: shots,
      messages: draft.messages,
    );
  }

  /// 生成所选格式的分镜表，交给系统保存对话框选择位置后写入磁盘。
  /// 返回需要提示的文本；取消或页面已销毁时为 null，由调用方决定展示位置。
  Future<String?> _exportStoryboard(String format) async {
    final session = _session;
    if (session == null) {
      return null;
    }
    final generated = _exporter.buildStoryboard(
      _exportSession(session),
      format: format,
    );
    if (!generated.result.ok) {
      return generated.result.error!.message;
    }
    if (Platform.isAndroid) {
      return _shareAndroidExport(generated);
    }
    final path = await widget.chooseSavePath(
      suggestedName: generated.defaultFileName!,
      extension: format.toLowerCase(),
      typeLabel: '${format.toUpperCase()} 文件',
    );
    if (path == null) {
      return null;
    }
    final written = await _exporter.writeTo(generated, path);
    if (!mounted) {
      return null;
    }
    if (!written.result.ok) {
      return written.result.error!.message;
    }
    return written.paths.length > 1
        ? '已导出 ${written.paths.length} 个文件，首个文件：${written.path}'
        : '已导出到 ${written.path}';
  }

  /// Android 无系统保存对话框，生成到应用缓存后交给系统分享。
  Future<String?> _shareAndroidExport(ExportOutcome generated) async {
    try {
      final cache = await getTemporaryDirectory();
      final directory = Directory(p.join(cache.path, 'exports'));
      await directory.create(recursive: true);
      final target = p.join(directory.path, generated.defaultFileName!);
      final written = await _exporter.writeTo(generated, target);
      if (!written.result.ok) {
        return written.result.error!.message;
      }
      final shared = await AndroidShare.shareFiles(written.paths);
      if (!shared) {
        return '导出文件已生成，但系统分享不可用：${written.path}';
      }
      return written.paths.length > 1
          ? '已生成 ${written.paths.length} 个文件，已打开系统分享'
          : '已生成文件并打开系统分享';
    } on FileSystemException catch (error) {
      return '导出失败：${error.message}';
    } on StorageException catch (error) {
      return error.message;
    }
  }

  Future<void> _activateShot(String shotId) async {
    final session = _session;
    if (session == null) {
      return;
    }
    final updated = await _manager.activateShot(session, shotId);
    if (!mounted) {
      return;
    }
    setState(() {
      _session = updated;
      _showSessionState(updated);
    });
    // 界面点击只更新激活标识，不产生聊天消息，也不进入撤销栈（B-68）。
    try {
      await _persistMessages();
    } on StorageException catch (error) {
      _showError(error.message);
    }
  }

  Future<void> _editActiveShot() async {
    final session = _session;
    if (session == null) {
      return;
    }
    await _editShot(_activeShot(session));
  }

  /// 编辑指定分镜的标题与备注，只改基本信息，不动舞台状态。
  Future<void> _editShot(Shot shot) async {
    final session = _session;
    if (session == null) {
      return;
    }
    final result = await showDialog<({String title, String note})>(
      context: context,
      builder: (context) => _ShotEditDialog(title: shot.title, note: shot.note),
    );
    if (result == null || !mounted) {
      return;
    }
    try {
      final updated = await _manager.updateShot(
        session,
        shot.id,
        title: result.title,
        note: result.note,
      );
      if (!mounted) {
        return;
      }
      setState(() {
        _session = updated;
        _showSessionState(updated);
      });
    } on StorageException catch (error) {
      _showError(error.message);
    }
  }

  Future<void> _confirmDeleteShot(Shot shot) async {
    final session = _session;
    if (session == null) {
      return;
    }
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('确认删除第 ${shot.orderIndex} 帧「${shot.title}」吗？'),
        content: const Text('删除后该分镜的舞台状态将一并移除，且无法恢复。'),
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
      final updated = await _manager.deleteShot(session, shot.id);
      if (!mounted) {
        return;
      }
      setState(() {
        _session = updated;
        _showSessionState(updated);
      });
    } on StorageException catch (error) {
      _showError(error.message);
    }
  }

  /// 发送聊天内容：先保存用户消息，再执行 Agent，最后保存回复与工具记录。
  Future<void> _sendMessage(String text) async {
    final orchestrator = _orchestrator;
    final session = _session;
    final content = text.trim();
    if (orchestrator == null ||
        session == null ||
        _sending ||
        content.isEmpty) {
      return;
    }
    setState(() {
      _sending = true;
      _streamingText = '';
    });
    try {
      final withUser = await _manager.appendMessages(session, [
        _newMessage(ChatRole.user, 'text', content),
      ]);
      if (!mounted) {
        return;
      }
      setState(() => _session = withUser);
      // 用户消息即时持久化，写出时用已保存快照，不携带草稿舞台。
      await _persistMessages();
      final run = await orchestrator.run(
        session: withUser,
        userMessage: content,
        onTextDelta: (delta) {
          if (!mounted) {
            return;
          }
          setState(() => _streamingText = '${_streamingText ?? ''}$delta');
        },
      );
      if (!mounted) {
        return;
      }
      // 记录 Agent 运行中新建分镜的创建基准，供重置与保存使用。
      _recordNewShotBaselines(withUser, run.session);
      final received = _streamingText ?? '';
      final reply = run.text.isNotEmpty ? run.text : received;
      final outgoing = <ChatMessage>[];
      if (reply.isNotEmpty) {
        outgoing.add(
          _newMessage(
            ChatRole.assistant,
            run.status == AgentRunStatus.interrupted ? 'interrupted' : 'text',
            reply,
          ),
        );
      }
      if (run.toolRecords.isNotEmpty) {
        outgoing.add(
          _newMessage(
            ChatRole.tool,
            'tool_records',
            _encodeToolRecords(run.toolRecords),
          ),
        );
      }
      final updated = outgoing.isEmpty
          ? run.session
          : await _manager.appendMessages(run.session, outgoing);
      if (!mounted) {
        return;
      }
      setState(() {
        _session = updated;
        _sending = false;
        _streamingText = null;
        _syncAfterRun(updated);
      });
      // 回复与工具记录即时持久化，不携带草稿舞台；v0.2 不再自动补图。
      if (outgoing.isNotEmpty) {
        await _persistMessages();
      }
    } on StorageException catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _sending = false;
        _streamingText = null;
      });
      _showError(error.message);
    }
  }

  ChatMessage _newMessage(ChatRole role, String type, String content) {
    final now = DateTime.now();
    return ChatMessage(
      id: newId('msg'),
      role: role,
      type: type,
      content: content,
      createdAt: now,
    );
  }

  String _encodeToolRecords(List<AgentToolRecord> records) {
    return jsonEncode([
      for (final record in records)
        {
          'name': record.name,
          'arguments': record.arguments,
          'ok': record.result.ok,
          if (record.result.error != null)
            'message': record.result.error!.message,
        },
    ]);
  }

  void _showError(String message) {
    if (!mounted) {
      return;
    }
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  /// 在当前帧结束后再提示，避免与同帧的页面重建同时触发 SnackBar。
  void _showMessageAfterFrame(String message) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _showError(message);
    });
  }
}

/// 编辑分镜基本信息的弹窗；控制器随弹窗生命周期创建与释放。
class _ShotEditDialog extends StatefulWidget {
  const _ShotEditDialog({required this.title, required this.note});

  final String title;
  final String note;

  @override
  State<_ShotEditDialog> createState() => _ShotEditDialogState();
}

class _ShotEditDialogState extends State<_ShotEditDialog> {
  late final TextEditingController _titleController = TextEditingController(
    text: widget.title,
  );
  late final TextEditingController _noteController = TextEditingController(
    text: widget.note,
  );
  String? _errorText;

  @override
  void dispose() {
    _titleController.dispose();
    _noteController.dispose();
    super.dispose();
  }

  void _submit() {
    final title = _titleController.text.trim();
    if (title.isEmpty) {
      setState(() => _errorText = '标题不能为空');
      return;
    }
    Navigator.pop(context, (title: title, note: _noteController.text.trim()));
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('编辑分镜'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            controller: _titleController,
            autofocus: true,
            decoration: InputDecoration(labelText: '标题', errorText: _errorText),
            onSubmitted: (_) => _submit(),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _noteController,
            maxLines: 3,
            decoration: const InputDecoration(labelText: '备注'),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('取消'),
        ),
        FilledButton(onPressed: _submit, child: const Text('保存')),
      ],
    );
  }
}

/// 编辑舞台尺寸的弹窗；输入控制器随弹窗自身生命周期创建与释放。
class _StageSizeDialog extends StatefulWidget {
  const _StageSizeDialog({required this.lengthCells, required this.widthCells});

  final int lengthCells;
  final int widthCells;

  @override
  State<_StageSizeDialog> createState() => _StageSizeDialogState();
}

class _StageSizeDialogState extends State<_StageSizeDialog> {
  late final TextEditingController _lengthController = TextEditingController(
    text: '${widget.lengthCells}',
  );
  late final TextEditingController _widthController = TextEditingController(
    text: '${widget.widthCells}',
  );
  String? _lengthError;
  String? _widthError;

  @override
  void dispose() {
    _lengthController.dispose();
    _widthController.dispose();
    super.dispose();
  }

  void _submit() {
    final length = int.tryParse(_lengthController.text.trim());
    final width = int.tryParse(_widthController.text.trim());
    final lengthInvalid =
        length == null || length < minStageCells || length > maxStageCells;
    final widthInvalid =
        width == null || width < minStageCells || width > maxStageCells;
    setState(() {
      _lengthError = lengthInvalid
          ? '舞台长格数应在 $minStageCells–$maxStageCells 之间'
          : null;
      _widthError = widthInvalid
          ? '舞台宽格数应在 $minStageCells–$maxStageCells 之间'
          : null;
    });
    if (lengthInvalid || widthInvalid) {
      return;
    }
    Navigator.pop(context, (length: length, width: width));
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('舞台尺寸'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            controller: _lengthController,
            keyboardType: TextInputType.number,
            decoration: InputDecoration(
              labelText: '长（左右方向，格）',
              errorText: _lengthError,
            ),
            onSubmitted: (_) => _submit(),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _widthController,
            keyboardType: TextInputType.number,
            decoration: InputDecoration(
              labelText: '宽（前后方向，格）',
              errorText: _widthError,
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
        FilledButton(onPressed: _submit, child: const Text('保存')),
      ],
    );
  }
}

class _GridStepInput extends StatefulWidget {
  const _GridStepInput({
    required this.label,
    required this.value,
    required this.min,
    required this.max,
    required this.decreaseTooltip,
    required this.increaseTooltip,
    required this.onChanged,
    this.valueKey,
    this.compact = false,
  });

  final String label;
  final int value;
  final int min;
  final int max;
  final String decreaseTooltip;
  final String increaseTooltip;
  final ValueChanged<int> onChanged;
  final Key? valueKey;
  final bool compact;

  @override
  State<_GridStepInput> createState() => _GridStepInputState();
}

class _GridStepInputState extends State<_GridStepInput> {
  late final TextEditingController _controller;
  late final FocusNode _focusNode;
  bool _editing = false;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.value.toString());
    _focusNode = FocusNode()..addListener(_onFocusChanged);
  }

  @override
  void didUpdateWidget(covariant _GridStepInput oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_editing && oldWidget.value != widget.value) {
      _controller.text = widget.value.toString();
    }
  }

  @override
  void dispose() {
    _focusNode
      ..removeListener(_onFocusChanged)
      ..dispose();
    _controller.dispose();
    super.dispose();
  }

  void _onFocusChanged() {
    if (!_focusNode.hasFocus && _editing) {
      _commit();
    }
  }

  void _beginEdit() {
    if (_editing) {
      return;
    }
    setState(() => _editing = true);
    _controller
      ..text = widget.value.toString()
      ..selection = TextSelection(
        baseOffset: 0,
        extentOffset: widget.value.toString().length,
      );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _editing) {
        _focusNode.requestFocus();
      }
    });
  }

  void _commit() {
    if (!_editing) {
      return;
    }
    final parsed = int.tryParse(_controller.text.trim());
    final next = parsed == null
        ? widget.value
        : parsed.clamp(widget.min, widget.max).toInt();
    setState(() => _editing = false);
    if (next != widget.value) {
      widget.onChanged(next);
    }
  }

  String get _valueText =>
      widget.value > 0 ? '+${widget.value}' : '${widget.value}';

  Widget _stepButton({
    required IconData icon,
    required String tooltip,
    required VoidCallback? onPressed,
  }) {
    return Material(
      elevation: 2,
      color: Theme.of(context).colorScheme.surfaceContainerHighest,
      borderRadius: BorderRadius.circular(6),
      child: IconButton(
        tooltip: tooltip,
        iconSize: 18,
        padding: EdgeInsets.zero,
        visualDensity: VisualDensity.compact,
        constraints: const BoxConstraints.tightFor(width: 30, height: 26),
        onPressed: onPressed,
        icon: Icon(icon),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final textStyle = Theme.of(context).textTheme.titleMedium?.copyWith(
      fontSize: widget.compact ? 13 : null,
      fontFeatures: const [FontFeature.tabularFigures()],
      fontWeight: FontWeight.w600,
    );
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        SizedBox(
          width: widget.compact ? 44 : 68,
          child: Text(
            widget.label,
            style: TextStyle(
              fontWeight: FontWeight.w600,
              fontSize: widget.compact ? 11 : null,
            ),
          ),
        ),
        Expanded(
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onDoubleTap: _beginEdit,
            child: SizedBox(
              height: 36,
              child: Align(
                alignment: Alignment.centerLeft,
                child: _editing
                    ? TextField(
                        key: widget.valueKey,
                        controller: _controller,
                        focusNode: _focusNode,
                        keyboardType: TextInputType.number,
                        textAlignVertical: TextAlignVertical.center,
                        style: textStyle,
                        inputFormatters: [
                          TextInputFormatter.withFunction((oldValue, newValue) {
                            return RegExp(r'^-?\d{0,4}$')
                                    .hasMatch(newValue.text)
                                ? newValue
                                : oldValue;
                          }),
                        ],
                        decoration: const InputDecoration(
                          isDense: true,
                          contentPadding: EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 6,
                          ),
                          border: OutlineInputBorder(),
                        ),
                        onSubmitted: (_) => _commit(),
                        onTapOutside: (_) => _commit(),
                      )
                    : Text(_valueText, key: widget.valueKey, style: textStyle),
              ),
            ),
          ),
        ),
        const SizedBox(width: 4),
        _stepButton(
          icon: Icons.keyboard_arrow_up,
          tooltip: widget.increaseTooltip,
          onPressed: widget.value < widget.max
              ? () => widget.onChanged(widget.value + 1)
              : null,
        ),
        const SizedBox(width: 4),
        _stepButton(
          icon: Icons.keyboard_arrow_down,
          tooltip: widget.decreaseTooltip,
          onPressed: widget.value > widget.min
              ? () => widget.onChanged(widget.value - 1)
              : null,
        ),
      ],
    );
  }
}
