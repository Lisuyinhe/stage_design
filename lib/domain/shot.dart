import 'json_contract.dart';
import 'stage_state.dart';

/// 缩略图视角。
enum ThumbnailView {
  top('top'),
  camera('camera');

  const ThumbnailView(this.jsonValue);
  final String jsonValue;

  static ThumbnailView fromJson(String? value) {
    if (value == ThumbnailView.top.jsonValue) return ThumbnailView.top;
    if (value == ThumbnailView.camera.jsonValue) return ThumbnailView.camera;
    return ThumbnailView.camera;
  }
}

/// 一个分镜。序号从 1 开始，不记录时长。
class Shot {
  const Shot({
    required this.id,
    required this.orderIndex,
    required this.title,
    required this.note,
    required this.topThumbnailPath,
    required this.cameraThumbnailPath,
    required this.thumbnailView,
    required this.stageState,
    this.thumbnailVersion = currentThumbnailVersion,
  });

  /// 缩略图渲染版本；低于当前值的旧图在进入会话时自动重算。
  static const int currentThumbnailVersion = 2;

  final String id;
  final int orderIndex;
  final String title;
  final String note;
  final String? topThumbnailPath;
  final String? cameraThumbnailPath;

  /// 卡片默认显示的缩略图视角；每个分镜独立持久化。
  final ThumbnailView thumbnailView;

  final StageState stageState;

  /// 生成缩略图时使用的渲染规则版本；旧 JSON 缺失时视为 1。
  final int thumbnailVersion;

  /// 仅用于修改传入字段，其余字段保持原值。
  Shot copyWith({
    String? id,
    int? orderIndex,
    String? title,
    String? note,
    String? topThumbnailPath,
    String? cameraThumbnailPath,
    ThumbnailView? thumbnailView,
    StageState? stageState,
    int? thumbnailVersion,
  }) {
    return Shot(
      id: id ?? this.id,
      orderIndex: orderIndex ?? this.orderIndex,
      title: title ?? this.title,
      note: note ?? this.note,
      topThumbnailPath: topThumbnailPath ?? this.topThumbnailPath,
      cameraThumbnailPath: cameraThumbnailPath ?? this.cameraThumbnailPath,
      thumbnailView: thumbnailView ?? this.thumbnailView,
      stageState: stageState ?? this.stageState,
      thumbnailVersion: thumbnailVersion ?? this.thumbnailVersion,
    );
  }

  /// 设置或清空顶视图缩略图路径。
  Shot withTopThumbnail(String? topThumbnailPath) {
    return Shot(
      id: id,
      orderIndex: orderIndex,
      title: title,
      note: note,
      topThumbnailPath: topThumbnailPath,
      cameraThumbnailPath: cameraThumbnailPath,
      thumbnailView: thumbnailView,
      stageState: stageState,
      thumbnailVersion: currentThumbnailVersion,
    );
  }

  /// 设置或清空机位视图缩略图路径。
  Shot withCameraThumbnail(String? cameraThumbnailPath) {
    return Shot(
      id: id,
      orderIndex: orderIndex,
      title: title,
      note: note,
      topThumbnailPath: topThumbnailPath,
      cameraThumbnailPath: cameraThumbnailPath,
      thumbnailView: thumbnailView,
      stageState: stageState,
      thumbnailVersion: currentThumbnailVersion,
    );
  }

  /// 同时设置两张缩略图路径。
  Shot withBothThumbnails({
    required String? top,
    required String? camera,
  }) {
    return Shot(
      id: id,
      orderIndex: orderIndex,
      title: title,
      note: note,
      topThumbnailPath: top,
      cameraThumbnailPath: camera,
      thumbnailView: thumbnailView,
      stageState: stageState,
      thumbnailVersion: currentThumbnailVersion,
    );
  }

  /// 获取指定视角的缩略图路径。
  String? thumbnailPathFor(ThumbnailView view) {
    switch (view) {
      case ThumbnailView.top:
        return topThumbnailPath;
      case ThumbnailView.camera:
        return cameraThumbnailPath;
    }
  }

  /// 迭代当前分镜的全部缩略图路径，用于删除与清理。
  Iterable<String> get allThumbnailPaths sync* {
    if (topThumbnailPath != null) yield topThumbnailPath!;
    if (cameraThumbnailPath != null) yield cameraThumbnailPath!;
  }

  factory Shot.fromJson(Map<String, dynamic> json) {
    // 旧单图字段 thumbnailPath 不迁移（Q49）：缺失的双视角路径读为 null，卡片显示占位。
    return Shot(
      id: readString(json, 'id'),
      orderIndex: readInt(json, 'orderIndex'),
      title: readString(json, 'title'),
      note: readString(json, 'note'),
      topThumbnailPath: readOptionalString(json, 'topThumbnailPath'),
      cameraThumbnailPath: readOptionalString(json, 'cameraThumbnailPath'),
      thumbnailView:
          ThumbnailView.fromJson(readOptionalString(json, 'thumbnailView')),
      stageState: StageState.fromJson(readObject(json, 'stageState')),
      thumbnailVersion: json['thumbnailVersion'] is num
          ? (json['thumbnailVersion'] as num).toInt()
          : 1,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'orderIndex': orderIndex,
      'title': title,
      'note': note,
      'topThumbnailPath': topThumbnailPath,
      'cameraThumbnailPath': cameraThumbnailPath,
      'thumbnailView': thumbnailView.jsonValue,
      'stageState': stageState.toJson(),
      'thumbnailVersion': thumbnailVersion,
    };
  }
}
