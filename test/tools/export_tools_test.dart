import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:stage_design/data/json_storage.dart';
import 'package:stage_design/domain/actor.dart';
import 'package:stage_design/domain/camera_state.dart';
import 'package:stage_design/domain/position2d.dart';
import 'package:stage_design/domain/session.dart';
import 'package:stage_design/domain/shot.dart';
import 'package:stage_design/domain/stage_state.dart';
import 'package:stage_design/export/storyboard_table.dart';
import 'package:stage_design/tools/export_tools.dart';

void main() {
  late Directory tempDir;
  late JsonStorage storage;
  late ExportToolService exporter;
  late Session session;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('stage_design_export_');
    storage = JsonStorage(tempDir);
    await storage.initialize();
    session = await _createSession(storage);
    exporter = ExportToolService(storage);
  });

  tearDown(() async {
    await tempDir.delete(recursive: true);
  });

  test('仅导出激活分镜，可关闭备注与缩略图列', () async {
    final outcome = exporter.buildStoryboard(
      session,
      range: StoryboardExportRange.active,
      includeThumbnail: false,
      includeNote: false,
    );

    expect(outcome.result.ok, isTrue);
    expect(outcome.result.data['rows'], 1);
    expect(outcome.result.warnings, isEmpty);
    final archive = ZipDecoder().decodeBytes(outcome.files.single.bytes);
    final sheet = utf8.decode(
      archive.findFile('xl/worksheets/sheet1.xml')!.content,
    );
    expect(sheet, contains('>序号<'));
    expect(sheet, isNot(contains('>备注<')));
    expect(sheet, isNot(contains('>缩略图<')));
    expect(sheet, contains('>开场<'));
    expect(sheet, isNot(contains('冲突,场景')));
    expect(archive.findFile('xl/media/image1.png'), isNull);
  });

  test('没有分镜时拒绝导出且不生成文件', () async {
    final empty = Session(
      id: 'session_empty',
      projectId: session.projectId,
      title: '空会话',
      activeShotId: 'shot_none',
      shots: const [],
      messages: const [],
    );

    final outcome = exporter.buildStoryboard(empty);

    expect(outcome.result.ok, isFalse);
    expect(outcome.result.error!.code, ExportToolCodes.emptyStoryboard);
    expect(outcome.result.error!.message, '当前没有分镜可导出');
    expect(outcome.path, isNull);
    expect(outcome.files, isEmpty);
  });

  test('不支持的格式明确拒绝且不生成文件', () async {
    final outcome = exporter.buildStoryboard(session, format: 'PDF');

    expect(outcome.result.ok, isFalse);
    expect(outcome.result.error!.code, ExportToolCodes.unsupportedFormat);
    expect(outcome.path, isNull);
    expect(outcome.files, isEmpty);
  });

  test('写入失败时返回具体原因且不留下半截文件', () async {
    final blocking = File('${tempDir.path}/blocked');
    await blocking.writeAsString('占用目标路径');

    final generated = exporter.buildStoryboard(session);
    final written = await exporter.writeTo(
      generated,
      '${blocking.path}/storyboard.xlsx',
    );

    expect(written.result.ok, isFalse);
    expect(written.result.error!.code, ExportToolCodes.writeFailed);
    expect(blocking.existsSync(), isTrue);
    expect(File('${blocking.path}/storyboard.xlsx.tmp').existsSync(), isFalse);
  });

  test('XLSX 导出：列完整、内嵌存在的缩略图', () async {
    await storage.saveThumbnail('shot_1', ThumbnailView.camera, Uint8List.fromList([1, 2, 3]));

    final generated = exporter.buildStoryboard(session, format: 'XLSX');

    expect(generated.result.ok, isTrue);
    expect(generated.result.data['format'], 'XLSX');
    expect(generated.result.data['rows'], 3);
    expect(generated.result.warnings, hasLength(5));
    expect(generated.files, hasLength(1));
    expect(generated.defaultFileName, matches(RegExp(r'^分镜表_\d{8}\.xlsx$')));
    expect(generated.files.single.name, generated.defaultFileName);

    final archive = ZipDecoder().decodeBytes(generated.files.single.bytes);
    expect(archive.findFile('xl/workbook.xml'), isNotNull);
    expect(archive.findFile('xl/styles.xml'), isNotNull);
    expect(archive.findFile('xl/drawings/drawing1.xml'), isNotNull);
    expect(archive.findFile('xl/drawings/_rels/drawing1.xml.rels'), isNotNull);
    expect(archive.findFile('xl/media/image1.png'), isNotNull);
    expect(archive.findFile('xl/media/image2.png'), isNull);

    final sheet = utf8.decode(
      archive.findFile('xl/worksheets/sheet1.xml')!.content,
    );
    for (final header in const [
      '序号',
      '标题',
      '视图模式',
      '机位目标',
      '取景',
      '机位角度',
      '演员站位',
      '备注',
      '顶视图缩略图',
      '机位视图缩略图',
    ]) {
      expect(sheet, contains('<t xml:space="preserve">$header</t>'));
    }
    expect(sheet, contains('>开场<'));
    expect(sheet, contains('>缺失<'));
    expect(sheet, contains('<drawing r:id="rId1"/>'));

    final drawing = utf8.decode(
      archive.findFile('xl/drawings/drawing1.xml')!.content,
    );
    expect('<xdr:oneCellAnchor>'.allMatches(drawing), hasLength(1));
    expect(drawing, contains('r:embed="rId1"'));
  });

  test('XLSX 超过 200 帧拆成多个文件并全部写入', () async {
    final shots = [
      for (var index = 1; index <= 201; index++)
        Shot(
          id: 'shot_$index',
          orderIndex: index,
          title: '分镜 $index',
          note: '',
          topThumbnailPath: null,
          cameraThumbnailPath: null,
          thumbnailView: ThumbnailView.camera,
          stageState: StageState.empty,
        ),
    ];
    final longSession = Session(
      id: 'session_long',
      projectId: session.projectId,
      title: '长会话',
      activeShotId: 'shot_1',
      shots: shots,
      messages: const [],
    );

    final generated = exporter.buildStoryboard(longSession, format: 'XLSX');

    expect(generated.result.ok, isTrue);
    expect(generated.result.data['parts'], 2);
    expect(generated.files, hasLength(2));
    expect(generated.files.first.name, matches(RegExp(r'^分镜表_\d{8}\.xlsx$')));
    expect(generated.files.last.name, matches(RegExp(r'^分镜表_\d{8}_2\.xlsx$')));

    final target = p.join(tempDir.path, 'parts', '分镜表.xlsx');
    final written = await exporter.writeTo(generated, target);

    expect(written.result.ok, isTrue);
    expect(written.path, target);
    expect(written.paths, hasLength(2));
    expect(written.paths.first, target);
    expect(
      written.paths.last,
      p.join(tempDir.path, 'parts', generated.files.last.name),
    );
    expect(File(target).existsSync(), isTrue);
    expect(File(written.paths.last).existsSync(), isTrue);

    final first = ZipDecoder().decodeBytes(
      File(written.paths.first).readAsBytesSync(),
    );
    final second = ZipDecoder().decodeBytes(
      File(written.paths.last).readAsBytesSync(),
    );
    final firstSheet = utf8.decode(
      first.findFile('xl/worksheets/sheet1.xml')!.content,
    );
    final secondSheet = utf8.decode(
      second.findFile('xl/worksheets/sheet1.xml')!.content,
    );
    expect(firstSheet, contains('>分镜 200<'));
    expect(firstSheet, isNot(contains('>分镜 201<')));
    expect(secondSheet, contains('>分镜 201<'));
  });

  test('ZIP 导出：包含分镜表与存在的缩略图，缺失的跳过', () async {
    final thumbnail = Uint8List.fromList([9, 8, 7]);
    await storage.saveThumbnail('shot_1', ThumbnailView.camera, thumbnail);

    final generated = exporter.buildStoryboard(session, format: 'ZIP');

    expect(generated.result.ok, isTrue);
    expect(generated.result.data['format'], 'ZIP');
    expect(generated.result.data['rows'], 3);
    expect(generated.result.data['thumbnails'], 1);
    expect(generated.files, hasLength(1));
    expect(generated.defaultFileName, matches(RegExp(r'^分镜表_\d{8}\.zip$')));

    final archive = ZipDecoder().decodeBytes(generated.files.single.bytes);
    final names = archive.files.map((file) => file.name).toList();
    expect(names, contains('分镜表.xlsx'));
    expect(names, isNot(contains('分镜表.csv')));
    expect(names, isNot(contains('thumbnails/1-top.png')));
    expect(names, contains('thumbnails/1-camera.png'));
    expect(names, isNot(contains('thumbnails/2-camera.png')));
    expect(names, isNot(contains('thumbnails/3-camera.png')));
    expect(archive.findFile('thumbnails/1-camera.png')!.content, thumbnail);

    final inner = ZipDecoder().decodeBytes(
      archive.findFile('分镜表.xlsx')!.content,
    );
    expect(inner.findFile('xl/media/image1.png'), isNotNull);
    expect(inner.findFile('xl/drawings/drawing1.xml'), isNotNull);
    final sheet = utf8.decode(
      inner.findFile('xl/worksheets/sheet1.xml')!.content,
    );
    expect(sheet, contains('>序号<'));
    expect(sheet, contains('>开场<'));
    expect(sheet, contains('>缺失<'));

    final target = p.join(tempDir.path, 'zip', '分镜表.zip');
    final written = await exporter.writeTo(generated, target);
    expect(written.result.ok, isTrue);
    expect(written.paths, [target]);
    expect(File(target).existsSync(), isTrue);
  });
}

Future<Session> _createSession(JsonStorage storage) async {
  final session = Session(
    id: 'session_export',
    projectId: 'project_export',
    title: '导出会话',
    activeShotId: 'shot_1',
    shots: const [
      Shot(
        id: 'shot_1',
        orderIndex: 1,
        title: '开场',
        note: '含逗号,与"引号"',
        topThumbnailPath: null,
        cameraThumbnailPath: 'thumbnails/shot_1-camera.png',
        thumbnailView: ThumbnailView.camera,
        stageState: StageState(
          viewMode: ViewMode.camera,
          actors: [
            Actor(
              id: 'actor_a',
              label: 'A',
              color: '#E4572E',
              position: Position2D(x: 0, z: 0),
              facingDeg: 0,
            ),
            Actor(
              id: 'actor_b',
              label: 'B',
              color: '#17BEBB',
              position: Position2D(x: 1, z: 0),
              facingDeg: 0,
            ),
          ],
          camera: CameraState(
            target: CameraTarget(
              type: CameraTargetType.actor,
              actorIds: ['actor_a'],
            ),
            framing: CameraFraming.closeUp,
            angle: CameraAngle.high,
            pitchDeg: 30,
            yawDeg: 0,
            distanceM: 1.2,
            fovDeg: 40,
            heightM: 1.4,
            follow: false,
          ),
        ),
      ),
      Shot(
        id: 'shot_2',
        orderIndex: 2,
        title: '冲突,场景',
        note: '',
        topThumbnailPath: null,
        cameraThumbnailPath: null,
        thumbnailView: ThumbnailView.camera,
        stageState: StageState.empty,
      ),
      Shot(
        id: 'shot_3',
        orderIndex: 3,
        title: '结尾',
        note: '收尾',
        topThumbnailPath: null,
        cameraThumbnailPath: 'thumbnails/shot_3-camera.png',
        thumbnailView: ThumbnailView.camera,
        stageState: StageState.empty,
      ),
    ],
    messages: const [],
  );
  await storage.saveSession(session);
  return session;
}
