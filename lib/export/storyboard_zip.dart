import 'dart:typed_data';

import 'package:archive/archive.dart';

import '../domain/shot.dart';
import 'storyboard_table.dart';
import 'storyboard_xlsx.dart';

/// 打包分镜表 XLSX 与缩略图；缩略图按分镜序号加视角后缀命名。
Uint8List buildStoryboardZip(
  StoryboardTable table, {
  required Uint8List? Function(String thumbnailPath) loadThumbnail,
  bool includeThumbnail = true,
}) {
  final archive = Archive();
  final parts = buildStoryboardXlsxParts(
    table,
    loadThumbnail: loadThumbnail,
    includeThumbnail: includeThumbnail,
  );
  for (final part in parts) {
    final name = part.index == 1 ? '分镜表.xlsx' : '分镜表_${part.index}.xlsx';
    archive.addFile(ArchiveFile(name, part.bytes.length, part.bytes));
  }

  if (includeThumbnail) {
    for (final shot in table.shots) {
      _archiveThumbnail(
        archive,
        shot,
        ThumbnailView.top,
        loadThumbnail: loadThumbnail,
      );
      _archiveThumbnail(
        archive,
        shot,
        ThumbnailView.camera,
        loadThumbnail: loadThumbnail,
      );
    }
  }

  return ZipEncoder().encodeBytes(archive);
}

void _archiveThumbnail(
  Archive archive,
  Shot shot,
  ThumbnailView view, {
  required Uint8List? Function(String thumbnailPath) loadThumbnail,
}) {
  final path = shot.thumbnailPathFor(view);
  if (path == null) {
    return;
  }
  final bytes = loadThumbnail(path);
  if (bytes == null) {
    return;
  }
  archive.addFile(
    ArchiveFile(
      'thumbnails/${shot.orderIndex}-${view.jsonValue}.png',
      bytes.length,
      bytes,
    ),
  );
}
