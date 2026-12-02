import 'package:flutter_test/flutter_test.dart';
import 'package:stage_design/domain/shot.dart';
import 'package:stage_design/domain/stage_state.dart';

void main() {
  test('旧分镜缺少缩略图版本时按 1 读取，新写入为当前版本', () {
    final old = Shot.fromJson({
      'id': 'shot_1',
      'orderIndex': 1,
      'title': '旧分镜',
      'note': '',
      'topThumbnailPath': null,
      'cameraThumbnailPath': null,
      'thumbnailView': 'camera',
      'stageState': StageState.empty.toJson(),
    });
    expect(old.thumbnailVersion, 1);

    final updated = old.copyWith(
      topThumbnailPath: 'thumbnails/shot_1-top.png',
      cameraThumbnailPath: 'thumbnails/shot_1-camera.png',
      thumbnailVersion: Shot.currentThumbnailVersion,
    );
    expect(updated.thumbnailVersion, Shot.currentThumbnailVersion);
    expect(updated.toJson()['thumbnailVersion'], Shot.currentThumbnailVersion);
    expect(Shot.fromJson(updated.toJson()).thumbnailVersion, Shot.currentThumbnailVersion);
  });
}
