import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import '../data/json_storage.dart';
import '../domain/session.dart';
import '../export/storyboard_table.dart';
import '../export/storyboard_xlsx.dart';
import '../export/storyboard_zip.dart';
import 'stage_tools.dart';

/// 导出工具错误码。
abstract final class ExportToolCodes {
  static const String emptyStoryboard = 'EMPTY_STORYBOARD';
  static const String unsupportedFormat = 'UNSUPPORTED_FORMAT';
  static const String writeFailed = 'EXPORT_WRITE_FAILED';
  static const String cancelled = 'EXPORT_CANCELLED';
}

/// 一个待写入的导出文件；XLSX 超过分包上限时会有多个。
class ExportFile {
  const ExportFile({required this.name, required this.bytes});

  final String name;
  final Uint8List bytes;
}

/// 导出结果：生成的文件、建议文件名、写入路径与工具返回值。
class ExportOutcome {
  const ExportOutcome({
    required this.result,
    this.path,
    this.paths = const [],
    this.files = const [],
    this.defaultFileName,
  });

  final ToolResult result;

  /// 第一个写入路径，便于只导出单份时直接使用。
  final String? path;

  /// 全部写入路径；单份导出时只有一项。
  final List<String> paths;
  final List<ExportFile> files;
  final String? defaultFileName;
}

/// 导出工具层：只生成导出字节；写入路径由用户在系统保存对话框中选择。
class ExportToolService {
  ExportToolService(this.storage);

  final JsonStorage storage;

  /// 生成导出的字节，不写磁盘。
  ExportOutcome buildStoryboard(
    Session session, {
    String format = 'XLSX',
    StoryboardExportRange range = StoryboardExportRange.all,
    bool includeThumbnail = true,
    bool includeNote = true,
  }) {
    final normalized = format.toUpperCase();
    if (normalized != 'XLSX' && normalized != 'ZIP') {
      return ExportOutcome(
        result: ToolResult.failure(
          ToolError(ExportToolCodes.unsupportedFormat, '当前版本不支持该导出格式：$format'),
        ),
      );
    }
    if (session.shots.isEmpty) {
      return ExportOutcome(
        result: ToolResult.failure(
          const ToolError(ExportToolCodes.emptyStoryboard, '当前没有分镜可导出'),
        ),
      );
    }

    final table = buildStoryboardTable(
      session,
      thumbnailExists: _thumbnailExists,
      range: range,
      includeThumbnail: includeThumbnail,
      includeNote: includeNote,
    );
    final warnings = <String>[];
    if (includeThumbnail) {
      for (final shot in table.shots) {
        if (!_thumbnailExistsOpt(shot.topThumbnailPath)) {
          warnings.add('第 ${shot.orderIndex} 帧顶视图缩略图缺失，已标注为「缺失」');
        }
        if (!_thumbnailExistsOpt(shot.cameraThumbnailPath)) {
          warnings.add('第 ${shot.orderIndex} 帧机位视图缩略图缺失，已标注为「缺失」');
        }
      }
    }

    final stamp = _dateStamp(DateTime.now());
    final files = <ExportFile>[];
    var archivedThumbnails = 0;
    if (normalized == 'ZIP') {
      files.add(
        ExportFile(
          name: '分镜表_$stamp.zip',
          bytes: buildStoryboardZip(
            table,
            loadThumbnail: _thumbnailBytes,
            includeThumbnail: includeThumbnail,
          ),
        ),
      );
      if (includeThumbnail) {
        for (final shot in table.shots) {
          if (_thumbnailExistsOpt(shot.topThumbnailPath)) {
            archivedThumbnails += 1;
          }
          if (_thumbnailExistsOpt(shot.cameraThumbnailPath)) {
            archivedThumbnails += 1;
          }
        }
      }
    } else {
      final parts = buildStoryboardXlsxParts(
        table,
        loadThumbnail: _thumbnailBytes,
        includeThumbnail: includeThumbnail,
      );
      for (final part in parts) {
        files.add(
          ExportFile(
            name: part.index == 1
                ? '分镜表_$stamp.xlsx'
                : '分镜表_${stamp}_${part.index}.xlsx',
            bytes: part.bytes,
          ),
        );
      }
    }

    return ExportOutcome(
      files: files,
      defaultFileName: files.first.name,
      result: ToolResult.success(
        data: {
          'format': normalized,
          'range': range.wireValue,
          'rows': table.rows.length,
          if (normalized == 'ZIP') 'thumbnails': archivedThumbnails,
          if (files.length > 1) 'parts': files.length,
        },
        warnings: warnings,
      ),
    );
  }

  /// 把已生成的文件写入用户选择的路径；先写临时文件再改名，失败不留半截文件。
  ///
  /// 多份分包时，第一份使用用户选择的路径，其余写到同一目录并使用各自建议文件名。
  Future<ExportOutcome> writeTo(ExportOutcome generated, String path) async {
    final files = generated.files;
    if (files.isEmpty) {
      throw StateError('没有可写入的导出内容');
    }
    final directory = p.dirname(path);
    final targets = <String>[
      for (var i = 0; i < files.length; i++)
        i == 0 ? path : p.join(directory, files[i].name),
    ];
    final temps = <File>[];
    try {
      await Directory(directory).create(recursive: true);
      for (var i = 0; i < files.length; i++) {
        final temp = File('${targets[i]}.tmp');
        temps.add(temp);
        await temp.writeAsBytes(files[i].bytes, flush: true);
      }
      for (var i = 0; i < files.length; i++) {
        await temps[i].rename(targets[i]);
      }
    } on FileSystemException catch (error) {
      for (final temp in temps) {
        if (temp.existsSync()) {
          try {
            await temp.delete();
          } on FileSystemException {
            // 清理临时文件失败不影响错误返回。
          }
        }
      }
      return ExportOutcome(
        result: ToolResult.failure(
          ToolError(
            ExportToolCodes.writeFailed,
            '导出失败：${error.message}',
            details: {'path': path},
          ),
        ),
      );
    }
    return ExportOutcome(
      path: targets.first,
      paths: targets,
      files: files,
      defaultFileName: generated.defaultFileName,
      result: ToolResult.success(
        data: {
          ...generated.result.data,
          'path': targets.first,
          'paths': targets,
        },
        warnings: generated.result.warnings,
      ),
    );
  }

  bool _thumbnailExists(String thumbnailPath) {
    try {
      return storage.thumbnailFile(thumbnailPath).existsSync();
    } on StorageException {
      return false;
    }
  }

  bool _thumbnailExistsOpt(String? thumbnailPath) {
    if (thumbnailPath == null) return false;
    return _thumbnailExists(thumbnailPath);
  }

  /// 读取缩略图字节；文件缺失或不可读时返回 null，XLSX 中该行不嵌图。
  Uint8List? _thumbnailBytes(String thumbnailPath) {
    try {
      return storage.thumbnailFile(thumbnailPath).readAsBytesSync();
    } on StorageException {
      return null;
    } on FileSystemException {
      return null;
    }
  }

  /// 默认文件名里的日期段，格式 yyyyMMdd。
  String _dateStamp(DateTime time) {
    final month = time.month.toString().padLeft(2, '0');
    final day = time.day.toString().padLeft(2, '0');
    return '${time.year}$month$day';
  }
}
