import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../domain/app_settings.dart';
import '../domain/id_generator.dart';
import '../domain/preview_aspect.dart';
import '../domain/project.dart';
import '../domain/session.dart';
import '../domain/shot.dart';
import '../domain/stage_geometry.dart';
import '../domain/stage_state.dart';
import 'android_data_backup.dart';
import 'json_repair.dart';

/// 用户数据读写失败时抛出，调用方负责提示用户。
class StorageException implements Exception {
  StorageException(this.message, {this.path, this.cause});

  final String message;
  final String? path;
  final Object? cause;

  @override
  String toString() => message;
}

/// JSON 文件存储。所有写入按调用顺序串行落盘，单文件采用临时文件加原子替换。
class JsonStorage {
  JsonStorage(this.dataDirectory);

  final Directory dataDirectory;

  static final RegExp _idPattern = RegExp(r'^[A-Za-z0-9_-]+$');
  static final RegExp _backgroundFilePattern = RegExp(
    r'^[A-Za-z0-9_-]+-[A-Za-z0-9_-]+\.(png|jpg)$',
  );
  static final RegExp _backgroundTempPattern = RegExp(
    r'^[A-Za-z0-9_-]+-[A-Za-z0-9_-]+\.(png|jpg)\.tmp$',
  );
  static const JsonEncoder _encoder = JsonEncoder.withIndent('  ');

  Future<void> _writeTail = Future<void>.value();
  Timer? _androidBackupTimer;
  bool _androidBackupRunning = false;

  /// 打开平台默认数据目录，并清理上次中断遗留的临时文件。
  static Future<JsonStorage> open() async {
    final storage = JsonStorage(await _defaultDataDirectory());
    if (Platform.isAndroid) {
      await storage._restoreAndroidBackupIfNeeded();
    }
    await storage.initialize();
    return storage;
  }

  /// 新安装或清除数据后，从公共下载目录的自动备份恢复。
  Future<void> _restoreAndroidBackupIfNeeded() async {
    if (await _indexFile.exists()) {
      return;
    }
    final bytes = await AndroidDataBackup.load();
    if (bytes == null || bytes.isEmpty) {
      return;
    }
    try {
      await restoreFromBackupBytes(bytes);
    } on Object {
      // 备份损坏或不可读时保留本地空目录，用户仍可正常新建项目。
    }
  }

  /// 把备份 zip 解压回当前数据目录。
  Future<void> restoreFromBackupBytes(Uint8List bytes) async {
    final archive = ZipDecoder().decodeBytes(bytes, verify: true);
    await dataDirectory.create(recursive: true);
    for (final entry in archive.files) {
      if (!entry.isFile) {
        continue;
      }
      final name = entry.name.replaceAll('\\', '/');
      if (name.startsWith('/') || name.split('/').contains('..')) {
        continue;
      }
      final file = File(p.join(dataDirectory.path, name));
      await file.parent.create(recursive: true);
      await file.writeAsBytes(entry.content as List<int>, flush: true);
    }
  }

  /// 生成当前数据目录的备份 zip，供用户导出到指定路径。
  Future<Uint8List> createBackupBytes() async {
    if (!await dataDirectory.exists()) {
      return Uint8List(0);
    }
    final archive = Archive();
    await for (final entity in dataDirectory.list(
      recursive: true,
      followLinks: false,
    )) {
      if (entity is! File || entity.path.endsWith('.tmp')) {
        continue;
      }
      final name = p.relative(entity.path, from: dataDirectory.path);
      final bytes = await entity.readAsBytes();
      archive.addFile(ArchiveFile(name, bytes.length, bytes));
    }
    return Uint8List.fromList(ZipEncoder().encodeBytes(archive));
  }

  static Future<Directory> _defaultDataDirectory() async {
    if (Platform.isAndroid) {
      final support = await getApplicationSupportDirectory();
      return Directory(p.join(support.path, 'StageDesign', 'data'));
    }
    final localAppData = Platform.environment['LOCALAPPDATA'];
    if (localAppData == null || localAppData.isEmpty) {
      throw StorageException('未找到 LOCALAPPDATA，无法确定数据目录');
    }
    return Directory(p.join(localAppData, 'StageDesign', 'data'));
  }

  /// 创建数据目录并清理遗留的临时文件。
  Future<void> initialize() async {
    try {
      await dataDirectory.create(recursive: true);
      await for (final entity in dataDirectory.list(
        recursive: true,
        followLinks: false,
      )) {
        if (entity is File && entity.path.endsWith('.tmp')) {
          await _deleteQuietly(entity);
        }
      }
    } on FileSystemException catch (error) {
      throw StorageException(
        '无法初始化数据目录：${dataDirectory.path}',
        path: dataDirectory.path,
        cause: error,
      );
    }
  }

  /// 读取应用设置；文件缺失时返回默认值，损坏时按默认值修复并写回。
  Future<AppSettings> loadSettings() async {
    final file = _settingsFile;
    if (!file.existsSync()) {
      return AppSettings.defaults;
    }
    try {
      final json = await _readJson(file);
      final settings = AppSettings.fromJson(json);
      if (!_isSettingsUpToDate(json)) {
        await _writeSettingsQuietly(settings);
      }
      return settings;
    } on StorageException {
      final defaults = AppSettings.defaults;
      await _writeSettingsQuietly(defaults);
      return defaults;
    }
  }

  Future<void> saveSettings(AppSettings settings) {
    return _writeJson(_settingsFile, settings.toJson());
  }

  Future<void> _writeSettingsQuietly(AppSettings settings) async {
    try {
      await saveSettings(settings);
    } on StorageException {
      // 设置写回失败不阻塞启动，下次读取时再次修复。
    }
  }

  bool _isSettingsUpToDate(Map<String, dynamic> json) {
    final colors = json['favoriteColors'];
    final colorsValid = colors == null ||
        (colors is List &&
            colors.every(
              (value) =>
                  value is String &&
                  RegExp(r'^#[0-9A-Fa-f]{6}$').hasMatch(value),
            ));
    return json['schemaVersion'] == 1 &&
        json['reverseLeftRight'] is bool &&
        json['reverseFrontBack'] is bool &&
        json['showAxisAndCellLabels'] is bool &&
        colorsValid;
  }

  Future<ProjectsIndex> loadIndex({RepairReport? report}) async {
    final file = _indexFile;
    if (!await file.exists()) {
      return const ProjectsIndex(projects: []);
    }
    final raw = await _readText(file);
    final parsed = parseJsonLenient(raw);
    if (parsed == null || parsed['projects'] is! List) {
      final rebuilt = await _rebuildIndex(report);
      await _backup(file);
      await saveIndex(rebuilt);
      report?.file(p.basename(file.path)).markRebuilt();
      return rebuilt;
    }
    final entry = report?.file(p.basename(file.path)) ?? FileRepairReport('');
    final projects = <ProjectSummary>[];
    final rawProjects = parsed['projects'] as List;
    for (final item in rawProjects) {
      if (item is! Map) {
        entry.drop(1);
        continue;
      }
      final map = Map<String, dynamic>.from(item);
      final id = _nonEmptyString(map['id']);
      if (id == null) {
        entry.drop(1);
        continue;
      }
      final name = _nonEmptyString(map['name']) ?? '恢复的项目';
      if (name != map['name']) {
        entry.field('projects[$id].name="$name"');
      }
      final updatedAt = _dateTime(map['updatedAt']);
      if (updatedAt != DateTime.tryParse('${map['updatedAt']}')) {
        entry.field('projects[$id].updatedAt=当前时间');
      }
      projects.add(
        ProjectSummary(id: id, name: name, updatedAt: updatedAt),
      );
    }
    if (parsed['schemaVersion'] != 1) {
      entry.field('schemaVersion=1');
    }
    final index = ProjectsIndex(projects: projects);
    if (entry.changed) {
      await _backup(file);
      await saveIndex(index);
    }
    return index;
  }

  Future<Project> loadProject(String projectId, {RepairReport? report}) async {
    final file = _projectFile(projectId);
    final entry = report?.file(p.basename(file.path)) ?? FileRepairReport('');
    final String raw;
    try {
      raw = await _readText(file);
    } on StorageException {
      rethrow;
    }
    final parsed = parseJsonLenient(raw);
    if (parsed == null) {
      return _rebuildProject(projectId, file, entry, report);
    }

    final rawSessionIds = parsed['sessionIds'];
    var sessionIds = _readStringList(rawSessionIds);
    if (rawSessionIds is List && rawSessionIds.length != sessionIds.length) {
      entry.drop(rawSessionIds.length - sessionIds.length);
    } else if (rawSessionIds != null && rawSessionIds is! List) {
      entry.drop(1);
    }
    var activeSessionId = parsed['activeSessionId'] is String
        ? parsed['activeSessionId'] as String
        : null;
    if (sessionIds.isEmpty) {
      sessionIds = await _scanSessionIds(projectId);
      entry.field('sessionIds=${sessionIds.isEmpty ? '新建' : '扫描恢复'}');
    }
    if (activeSessionId == null || !sessionIds.contains(activeSessionId)) {
      activeSessionId = sessionIds.isEmpty ? null : sessionIds.first;
      entry.field('activeSessionId="$activeSessionId"');
    }
    final newSession = sessionIds.isEmpty;
    if (newSession) {
      final sessionId = newId('session');
      sessionIds = [sessionId];
      activeSessionId = sessionId;
      await _writeNewSession(projectId, sessionId);
    }

    final normalized = normalizeProjectJson(
      parsed,
      fallbackId: projectId,
      fileName: p.basename(file.path),
      sessionIds: sessionIds,
      activeSessionId: activeSessionId!,
      report: entry,
    );
    final project = Project.fromJson(normalized);
    if (entry.changed) {
      await _backup(file);
      await saveProject(project);
      await _updateIndexSummary(project);
    }
    return project;
  }

  Future<Session> loadSession(
    String sessionId, {
    String? projectId,
    RepairReport? report,
  }) async {
    final file = _sessionFile(sessionId);
    final entry = report?.file(p.basename(file.path)) ?? FileRepairReport('');
    final String raw;
    try {
      raw = await _readText(file);
    } on StorageException {
      rethrow;
    }
    final parsed = parseJsonLenient(raw);
    if (parsed == null) {
      return _rebuildSession(sessionId, projectId, file, entry);
    }
    final normalizedProjectId =
        _nonEmptyString(parsed['projectId']) ?? projectId;
    if (normalizedProjectId == null || normalizedProjectId.isEmpty) {
      throw StorageException(
        '会话缺少 projectId：${file.path}',
        path: file.path,
      );
    }
    final normalized = normalizeSessionJson(
      parsed,
      fallbackId: sessionId,
      projectId: normalizedProjectId,
      report: entry,
    );
    final session = Session.fromJson(normalized);
    if (entry.changed) {
      await _backup(file);
      await saveSession(session);
    }
    return session;
  }

  Future<void> saveIndex(ProjectsIndex index) {
    return _writeJson(_indexFile, index.toJson());
  }

  Future<void> saveProject(Project project) {
    final file = _projectFile(project.id);
    return _writeJson(file, project.toJson());
  }

  Future<void> saveSession(Session session) {
    final file = _sessionFile(session.id);
    return _writeJson(file, session.toJson());
  }

  /// 把选中的图片复制为暂存背景，返回相对数据目录的 `.tmp` 路径。
  Future<String> stageBackground({
    required String projectId,
    required File source,
    required String extension,
  }) async {
    _validId(projectId);
    final ext = extension.toLowerCase();
    if (ext != 'png' && ext != 'jpg') {
      throw StorageException('不支持的背景图格式：$extension');
    }
    final name = '$projectId-${newId('bg')}.$ext.tmp';
    final relativePath = 'backgrounds/$name';
    final target = backgroundTempFile(relativePath);
    await _enqueueWrite(() async {
      try {
        await target.parent.create(recursive: true);
        await source.copy(target.path);
      } on FileSystemException catch (error) {
        throw StorageException(
          '复制背景图失败：${source.path}',
          path: source.path,
          cause: error,
        );
      }
    });
    return relativePath;
  }

  /// 把暂存背景改名为正式文件，返回正式相对路径。
  Future<String> commitBackground(String tempRelativePath) async {
    final temp = backgroundTempFile(tempRelativePath);
    final finalRelative = tempRelativePath.substring(
      0,
      tempRelativePath.length - '.tmp'.length,
    );
    final target = backgroundFile(finalRelative);
    await _enqueueWrite(() async {
      try {
        await target.parent.create(recursive: true);
        await temp.rename(target.path);
      } on FileSystemException catch (error) {
        throw StorageException(
          '提交背景图失败：${target.path}',
          path: target.path,
          cause: error,
        );
      }
    });
    return finalRelative;
  }

  /// 提交失败时把正式文件退回暂存路径，保证旧配置不被破坏。
  Future<void> rollbackBackground({
    required String tempRelativePath,
    required String finalRelativePath,
  }) async {
    final temp = backgroundTempFile(tempRelativePath);
    final finalFile = backgroundFile(finalRelativePath);
    if (!await finalFile.exists()) {
      return;
    }
    await _enqueueWrite(() async {
      await temp.parent.create(recursive: true);
      if (await temp.exists()) {
        await temp.delete();
      }
      await finalFile.rename(temp.path);
    });
  }

  /// 删除背景文件；正式文件与暂存文件都接受。
  Future<void> deleteBackground(String? relativePath) async {
    if (relativePath == null) {
      return;
    }
    final normalized = relativePath.replaceAll('\\', '/');
    final file = normalized.endsWith('.tmp')
        ? backgroundTempFile(normalized)
        : backgroundFile(normalized);
    await _deleteQuietly(file);
  }

  /// 读取背景图字节；文件缺失或路径非法时抛出 [StorageException]。
  Future<Uint8List> readBackgroundBytes(String relativePath) async {
    final file = relativePath.replaceAll('\\', '/').endsWith('.tmp')
        ? backgroundTempFile(relativePath)
        : backgroundFile(relativePath);
    try {
      return await file.readAsBytes();
    } on FileSystemException catch (error) {
      throw StorageException(
        '读取背景图失败：${file.path}',
        path: file.path,
        cause: error,
      );
    }
  }

  /// 另存为时复制已保存背景，返回新项目前缀的正式路径；源文件缺失返回 null。
  Future<String?> copyBackground({
    required String sourceRelativePath,
    required String projectId,
  }) async {
    _validId(projectId);
    final source = backgroundFile(sourceRelativePath);
    if (!await source.exists()) {
      return null;
    }
    final ext = p.extension(source.path).substring(1).toLowerCase();
    if (ext != 'png' && ext != 'jpg') {
      return null;
    }
    final name = '$projectId-${newId('bg')}.$ext';
    final relativePath = 'backgrounds/$name';
    final target = backgroundFile(relativePath);
    await target.parent.create(recursive: true);
    await source.copy(target.path);
    return relativePath;
  }

  Future<bool> backgroundExists(String relativePath) {
    return backgroundFile(relativePath).exists();
  }

  /// 解析正式背景路径 `backgrounds/{projectId}-{id}.{png|jpg}`。
  File backgroundFile(String relativePath) {
    final normalized = relativePath.replaceAll('\\', '/');
    const prefix = 'backgrounds/';
    if (!normalized.startsWith(prefix)) {
      throw StorageException('非法背景图路径：$relativePath');
    }
    final name = normalized.substring(prefix.length);
    if (!_backgroundFilePattern.hasMatch(name)) {
      throw StorageException('非法背景图路径：$relativePath');
    }
    return File(p.join(dataDirectory.path, 'backgrounds', name));
  }

  /// 解析暂存背景路径 `backgrounds/{projectId}-{id}.{png|jpg}.tmp`。
  File backgroundTempFile(String relativePath) {
    final normalized = relativePath.replaceAll('\\', '/');
    const prefix = 'backgrounds/';
    if (!normalized.startsWith(prefix)) {
      throw StorageException('非法背景图路径：$relativePath');
    }
    final name = normalized.substring(prefix.length);
    if (!_backgroundTempPattern.hasMatch(name)) {
      throw StorageException('非法背景图路径：$relativePath');
    }
    return File(p.join(dataDirectory.path, 'backgrounds', name));
  }

  Future<void> _deleteProjectBackgrounds(String projectId) async {
    final dir = Directory(p.join(dataDirectory.path, 'backgrounds'));
    if (!await dir.exists()) {
      return;
    }
    await for (final entity in dir.list(followLinks: false)) {
      if (entity is! File) {
        continue;
      }
      if (p.basename(entity.path).startsWith('$projectId-')) {
        await _deleteQuietly(entity);
      }
    }
  }

  /// 删除项目详情、其全部会话以及会话引用的缩略图。
  /// 不依赖解析项目或会话 JSON：项目文件直接删除；会话归属通过扫描
  /// sessions/ 目录、尽力解析后按 projectId 匹配，解析失败的会话保留为
  /// 孤儿，由启动时的孤儿清理回收。
  Future<void> deleteProject(String projectId) {
    _validId(projectId);
    return _enqueueWrite(() async {
      await _deleteProjectSessions(projectId);
      await _deleteProjectBackgrounds(projectId);
      await _deleteQuietly(_projectFile(projectId));
    });
  }

  /// 扫描 sessions/ 目录，删除归属 projectId 的会话及其缩略图。
  /// 解析失败或不属于该项目的会话跳过，不抛错。
  Future<void> _deleteProjectSessions(String projectId) async {
    final sessionsDir = Directory(p.join(dataDirectory.path, 'sessions'));
    if (!await sessionsDir.exists()) {
      return;
    }
    await for (final entity in sessionsDir.list(followLinks: false)) {
      if (entity is! File || !entity.path.endsWith('.json')) {
        continue;
      }
      final Session session;
      try {
        session = Session.fromJson(await _readJson(entity));
      } on FormatException {
        continue;
      } on StorageException {
        continue;
      }
      if (session.projectId != projectId) {
        continue;
      }
      for (final shot in session.shots) {
        for (final path in shot.allThumbnailPaths) {
          await _deleteQuietly(thumbnailFile(path));
        }
      }
      await _deleteQuietly(entity);
    }
  }

  /// 保存分镜缩略图，返回相对数据目录的路径 `thumbnails/{shotId}-{view}.png`。
  Future<String> saveThumbnail(
    String shotId,
    ThumbnailView view,
    Uint8List bytes,
  ) {
    final relativePath = 'thumbnails/${_validId(shotId)}-${view.jsonValue}.png';
    final target = thumbnailFile(relativePath);
    return _enqueueWrite(() async {
      final temp = File('${target.path}.tmp');
      try {
        await target.parent.create(recursive: true);
        await temp.writeAsBytes(bytes, flush: true);
        await temp.rename(target.path);
      } catch (error) {
        await _deleteQuietly(temp);
        throw StorageException(
          '写入缩略图失败：${target.path}',
          path: target.path,
          cause: error,
        );
      }
    }).then((_) => relativePath);
  }

  /// 删除缩略图文件；文件不存在时静默返回，残留文件由启动清理回收。
  Future<void> deleteThumbnail(String? relativePath) async {    if (relativePath == null) {
      return;
    }
    await _deleteQuietly(thumbnailFile(relativePath));
  }

  /// 复制缩略图文件到新路径；新项目（另存为）用它把原项目的缩略图整体搬到新目录。
  Future<String> copyThumbnail(String fromRelativePath, String toRelativePath) async {
    final source = thumbnailFile(fromRelativePath);
    if (!await source.exists()) {
      return toRelativePath;
    }
    final target = thumbnailFile(toRelativePath);
    await target.parent.create(recursive: true);
    await source.copy(target.path);
    return toRelativePath;
  }

  Future<bool> thumbnailExists(String relativePath) {
    return thumbnailFile(relativePath).exists();
  }

  /// 解析缩略图相对路径，允许 `thumbnails/{shotId}-top.png` 与 `thumbnails/{shotId}-camera.png`。
  File thumbnailFile(String relativePath) {
    const prefix = 'thumbnails/';
    final normalized = relativePath.replaceAll('\\', '/');
    if (!normalized.startsWith(prefix)) {
      throw StorageException('非法缩略图路径：$relativePath');
    }
    final name = normalized.substring(prefix.length);
    if (!name.endsWith('.png')) {
      throw StorageException('非法缩略图路径：$relativePath');
    }
    final idPart = name.substring(0, name.length - 4);
    final match = RegExp(r'^([A-Za-z0-9_-]+)-(top|camera)$').firstMatch(idPart);
    if (match == null) {
      throw StorageException('非法缩略图路径：$relativePath');
    }
    return File(p.join(dataDirectory.path, 'thumbnails', name));
  }

  /// 删除没有任何会话引用的缩略图，返回被删除的相对路径。
  /// 会话文件损坏时保留全部缩略图，避免误删仍被引用的文件。
  Future<List<String>> cleanupOrphanThumbnails() async {
    final thumbnailsDir = Directory(p.join(dataDirectory.path, 'thumbnails'));
    if (!await thumbnailsDir.exists()) {
      return const [];
    }
    final referenced = <String>{};
    final sessionsDir = Directory(p.join(dataDirectory.path, 'sessions'));
    if (await sessionsDir.exists()) {
      await for (final entity in sessionsDir.list(followLinks: false)) {
        if (entity is! File || !entity.path.endsWith('.json')) {
          continue;
        }
        final Session session;
        try {
          session = Session.fromJson(await _readJson(entity));
        } on FormatException {
          return const [];
        } on StorageException {
          return const [];
        }
        for (final shot in session.shots) {
          for (final path in shot.allThumbnailPaths) {
            referenced.add(path.replaceAll('\\', '/'));
          }
        }
      }
    }

    final deleted = <String>[];
    await for (final entity in thumbnailsDir.list(followLinks: false)) {
      if (entity is! File) {
        continue;
      }
      final relativePath = 'thumbnails/${p.basename(entity.path)}';
      if (referenced.contains(relativePath)) {
        continue;
      }
      try {
        await entity.delete();
        deleted.add(relativePath);
      } on FileSystemException {
        // 文件被占用时留给下次启动清理。
      }
    }
    return deleted;
  }

  File get _settingsFile => File(p.join(dataDirectory.path, 'settings.json'));

  File get _indexFile => File(p.join(dataDirectory.path, 'projects.json'));

  File _projectFile(String projectId) {
    return File(
      p.join(dataDirectory.path, 'projects', '${_validId(projectId)}.json'),
    );
  }

  File _sessionFile(String sessionId) {
    return File(
      p.join(dataDirectory.path, 'sessions', '${_validId(sessionId)}.json'),
    );
  }

  /// 标识只允许字母、数字、下划线与连字符，避免拼出目录跳转路径。
  String _validId(String id) {
    if (!_idPattern.hasMatch(id)) {
      throw StorageException('非法标识：$id');
    }
    return id;
  }

  Future<String> _readText(File file) async {
    if (!await file.exists()) {
      throw StorageException('文件不存在：${file.path}', path: file.path);
    }
    try {
      return await file.readAsString(encoding: utf8);
    } on FileSystemException catch (error) {
      throw StorageException(
        '读取文件失败：${file.path}',
        path: file.path,
        cause: error,
      );
    } on FormatException catch (error) {
      throw StorageException(
        '文件编码无法解析：${file.path}',
        path: file.path,
        cause: error,
      );
    }
  }

  Future<ProjectsIndex> _rebuildIndex(RepairReport? report) async {
    final dir = Directory(p.join(dataDirectory.path, 'projects'));
    final projects = <ProjectSummary>[];
    if (await dir.exists()) {
      await for (final entity in dir.list(followLinks: false)) {
        if (entity is! File || !entity.path.endsWith('.json')) {
          continue;
        }
        try {
          final raw = await _readText(entity);
          final parsed = parseJsonLenient(raw);
          if (parsed == null) {
            continue;
          }
          final fileName = p.basenameWithoutExtension(entity.path);
          final id = _nonEmptyString(parsed['id']) ?? fileName;
          if (!_idPattern.hasMatch(id)) {
            continue;
          }
          final name = _nonEmptyString(parsed['name']) ?? fileName;
          final updatedAt =
              DateTime.tryParse('${parsed['updatedAt']}') ??
              await entity.lastModified();
          projects.add(
            ProjectSummary(id: id, name: name, updatedAt: updatedAt),
          );
        } on StorageException {
          continue;
        }
      }
    }
    projects.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    report?.file('projects.json').markRebuilt();
    return ProjectsIndex(projects: projects);
  }

  Future<Project> _rebuildProject(
    String projectId,
    File file,
    FileRepairReport entry,
    RepairReport? report,
  ) async {
    final sessionId = newId('session');
    final project = Project(
      id: projectId,
      name: '恢复的项目',
      stageLengthCells: minStageCells,
      stageWidthCells: minStageCells,
      previewAspect: PreviewAspect.free,
      sessionIds: [sessionId],
      activeSessionId: sessionId,
    );
    await _writeNewSession(projectId, sessionId);
    await _backup(file);
    await saveProject(project);
    await _updateIndexSummary(project);
    entry.markRebuilt();
    report?.file(p.basename(file.path)).markRebuilt();
    return project;
  }

  Future<Session> _rebuildSession(
    String sessionId,
    String? projectId,
    File file,
    FileRepairReport entry,
  ) async {
    final normalizedProjectId = _nonEmptyString(projectId);
    if (normalizedProjectId == null) {
      throw StorageException(
        '会话缺少 projectId，无法重建：${file.path}',
        path: file.path,
      );
    }
    final shotId = newId('shot');
    final session = Session(
      id: sessionId,
      projectId: normalizedProjectId,
      title: '恢复的会话',
      activeShotId: shotId,
      shots: [
        Shot(
          id: shotId,
          orderIndex: 1,
          title: '分镜 1',
          note: '',
          topThumbnailPath: null,
          cameraThumbnailPath: null,
          thumbnailView: ThumbnailView.camera,
          stageState: StageState.empty,
        ),
      ],
      messages: const [],
    );
    await _backup(file);
    await saveSession(session);
    entry.markRebuilt();
    return session;
  }

  Future<void> _writeNewSession(String projectId, String sessionId) async {
    final shotId = newId('shot');
    final session = Session(
      id: sessionId,
      projectId: projectId,
      title: '恢复的会话',
      activeShotId: shotId,
      shots: [
        Shot(
          id: shotId,
          orderIndex: 1,
          title: '分镜 1',
          note: '',
          topThumbnailPath: null,
          cameraThumbnailPath: null,
          thumbnailView: ThumbnailView.camera,
          stageState: StageState.empty,
        ),
      ],
      messages: const [],
    );
    await saveSession(session);
  }

  Future<List<String>> _scanSessionIds(String projectId) async {
    final dir = Directory(p.join(dataDirectory.path, 'sessions'));
    final ids = <String>[];
    if (!await dir.exists()) {
      return ids;
    }
    await for (final entity in dir.list(followLinks: false)) {
      if (entity is! File || !entity.path.endsWith('.json')) {
        continue;
      }
      try {
        final parsed = parseJsonLenient(await _readText(entity));
        if (parsed == null || parsed['projectId'] != projectId) {
          continue;
        }
        final fileName = p.basenameWithoutExtension(entity.path);
        final id = _nonEmptyString(parsed['id']) ?? fileName;
        if (_idPattern.hasMatch(id)) {
          ids.add(id);
        }
      } on StorageException {
        continue;
      }
    }
    ids.sort();
    return ids;
  }

  Future<void> _updateIndexSummary(Project project) async {
    final file = _indexFile;
    if (!await file.exists()) {
      return;
    }
    try {
      final parsed = parseJsonLenient(await _readText(file));
      final rawProjects = parsed?['projects'];
      if (parsed == null || rawProjects is! List) {
        return;
      }
      final summaries = <Map<String, dynamic>>[];
      var found = false;
      for (final item in rawProjects) {
        if (item is! Map) {
          continue;
        }
        final map = Map<String, dynamic>.from(item);
        if (map['id'] == project.id) {
          map['name'] = project.name;
          map['updatedAt'] = DateTime.now().toIso8601String();
          found = true;
        }
        summaries.add(map);
      }
      if (!found) {
        summaries.insert(0, {
          'id': project.id,
          'name': project.name,
          'updatedAt': DateTime.now().toIso8601String(),
        });
      }
      parsed['projects'] = summaries;
      parsed['schemaVersion'] = 1;
      await _writeJson(file, Map<String, dynamic>.from(parsed));
    } on StorageException {
      // 索引摘要更新失败不阻塞进入项目，下次加载列表时再修复。
    }
  }

  Future<void> _backup(File file) async {
    try {
      if (await file.exists()) {
        await file.copy('${file.path}.bak');
      }
    } on FileSystemException catch (error) {
      throw StorageException(
        '备份文件失败：${file.path}',
        path: file.path,
        cause: error,
      );
    }
  }

  static String? _nonEmptyString(Object? value) {
    if (value is String && value.trim().isNotEmpty) {
      return value;
    }
    return null;
  }

  static DateTime _dateTime(Object? value) {
    if (value is String) {
      final parsed = DateTime.tryParse(value);
      if (parsed != null) {
        return parsed;
      }
    }
    return DateTime.now();
  }

  static List<String> _readStringList(Object? value) {
    if (value is! List) {
      return const [];
    }
    return [
      for (final item in value)
        if (item is String && item.isNotEmpty) item,
    ];
  }

  Future<Map<String, dynamic>> _readJson(File file) async {
    final raw = await _readText(file);

    final Object? decoded;
    try {
      decoded = jsonDecode(raw);
    } on FormatException catch (error) {
      throw _corrupted(file, error);
    }
    if (decoded is Map<String, dynamic>) {
      return decoded;
    }
    if (decoded is Map) {
      return Map<String, dynamic>.from(decoded);
    }
    throw _corrupted(file, const FormatException('JSON 顶层应为对象'));
  }

  /// 串行队列：前一次写入结束后才开始下一次，失败不影响后续写入。
  Future<void> _enqueueWrite(Future<void> Function() action) {
    final result = _writeTail.then((_) => action());
    _writeTail = result.then<void>((_) {}, onError: (Object _) {});
    return result;
  }

  Future<void> _writeJson(File target, Map<String, dynamic> json) {
    return _enqueueWrite(() async {
      final temp = File('${target.path}.tmp');
      try {
        await target.parent.create(recursive: true);
        await temp.writeAsString(
          _encoder.convert(json),
          encoding: utf8,
          flush: true,
        );
        await temp.rename(target.path);
      } catch (error) {
        await _deleteQuietly(temp);
        throw StorageException(
          '写入文件失败：${target.path}',
          path: target.path,
          cause: error,
        );
      }
      _scheduleAndroidBackup();
    });
  }

  void _scheduleAndroidBackup() {
    if (!Platform.isAndroid) {
      return;
    }
    _androidBackupTimer?.cancel();
    _androidBackupTimer = Timer(const Duration(milliseconds: 800), () {
      unawaited(_writeAndroidBackup());
    });
  }

  /// 立即把数据目录打包写入公共下载目录，供卸载重装后恢复。
  Future<void> backupNow() => _writeAndroidBackup();

  Future<void> _writeAndroidBackup() async {
    if (!Platform.isAndroid || _androidBackupRunning) {
      return;
    }
    _androidBackupRunning = true;
    try {
      final encoded = await createBackupBytes();
      if (encoded.isEmpty) {
        return;
      }
      await AndroidDataBackup.save(encoded);
    } on Object {
      // 自动备份失败不阻塞正常编辑；下次写入会重试。
    } finally {
      _androidBackupRunning = false;
    }
  }

  Future<void> _deleteQuietly(File file) async {
    try {
      if (await file.exists()) {
        await file.delete();
      }
    } on FileSystemException {
      // 清理临时文件失败不覆盖原始写入错误。
    }
  }

  StorageException _corrupted(File file, FormatException cause) {
    return StorageException(
      '文件内容无法解析：${file.path}',
      path: file.path,
      cause: cause,
    );
  }
}
