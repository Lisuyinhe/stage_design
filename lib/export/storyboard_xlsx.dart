import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';

import 'storyboard_table.dart';

/// 每份 XLSX 最多容纳的分镜数，超过时拆分为多个文件。
const int storyboardXlsxPartSize = 200;

/// 单份 XLSX 导出内容。
class StoryboardXlsxPart {
  const StoryboardXlsxPart({required this.index, required this.bytes});

  /// 从 1 开始的分包序号。
  final int index;
  final Uint8List bytes;
}

/// 按分包上限拆分分镜表，并生成对应的 XLSX 字节。
List<StoryboardXlsxPart> buildStoryboardXlsxParts(
  StoryboardTable table, {
  required Uint8List? Function(String thumbnailPath) loadThumbnail,
  bool includeThumbnail = true,
}) {
  final parts = <StoryboardXlsxPart>[];
  for (
    var start = 0;
    start < table.rows.length;
    start += storyboardXlsxPartSize
  ) {
    final end = start + storyboardXlsxPartSize;
    final rows = table.rows.sublist(
      start,
      end > table.rows.length ? table.rows.length : end,
    );
    final shots = table.shots.sublist(start, start + rows.length);
    final thumbnails = <List<Uint8List?>>[];
    if (includeThumbnail) {
      for (final shot in shots) {
        final topPath = shot.topThumbnailPath;
        final cameraPath = shot.cameraThumbnailPath;
        thumbnails.add([
          topPath == null ? null : loadThumbnail(topPath),
          cameraPath == null ? null : loadThumbnail(cameraPath),
        ]);
      }
    }
    parts.add(
      StoryboardXlsxPart(
        index: parts.length + 1,
        bytes: _buildWorkbook(
          headers: table.headers,
          rows: rows,
          thumbnails: thumbnails,
        ),
      ),
    );
  }
  return parts;
}

/// 缩略图固定展示尺寸（像素），写入 Excel 时转换为 EMU。
const int _thumbnailWidthPx = 160;
const int _thumbnailHeightPx = 120;

/// 1 像素 = 9525 EMU。
const int _emuPerPixel = 9525;

/// 行高按像素换算为磅（1 磅 = 4/3 像素）。
const double _thumbnailRowHeightPt = _thumbnailHeightPx * 0.75;

Uint8List _buildWorkbook({
  required List<String> headers,
  required List<List<String>> rows,
  required List<List<Uint8List?>> thumbnails,
}) {
  final archive = Archive();

  void addText(String name, String content) {
    final bytes = Uint8List.fromList(utf8.encode(content));
    archive.addFile(ArchiveFile(name, bytes.length, bytes));
  }

  final hasThumbnailColumn = thumbnails.isNotEmpty;
  final topImageColumn = hasThumbnailColumn ? headers.length - 2 : -1;
  final cameraImageColumn = hasThumbnailColumn ? headers.length - 1 : -1;
  final media = <Uint8List>[];
  final drawingRels = StringBuffer();
  final anchors = StringBuffer();

  if (hasThumbnailColumn) {
    for (var rowIndex = 0; rowIndex < thumbnails.length; rowIndex++) {
      final pair = thumbnails[rowIndex];
      for (var colOffset = 0; colOffset < pair.length; colOffset++) {
        final image = pair[colOffset];
        if (image == null) {
          continue;
        }
        final imageIndex = media.length + 1;
        final relId = 'rId$imageIndex';
        media.add(image);
        drawingRels.write(
          '<Relationship Id="$relId" '
          'Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/image" '
          'Target="../media/image$imageIndex.png"/>',
        );
        final columnIndex =
            colOffset == 0 ? topImageColumn : cameraImageColumn;
        anchors.write(
          _pictureAnchor(
            relId: relId,
            pictureId: imageIndex,
            columnIndex: columnIndex,
            rowIndex: rowIndex + 1,
          ),
        );
      }
    }
  }

  addText(
    '[Content_Types].xml',
    _contentTypesXml(withDrawing: media.isNotEmpty),
  );
  addText('_rels/.rels', _rootRelsXml());
  addText('xl/workbook.xml', _workbookXml());
  addText('xl/_rels/workbook.xml.rels', _workbookRelsXml());
  addText('xl/styles.xml', _stylesXml());
  addText(
    'xl/worksheets/sheet1.xml',
    _sheetXml(
      headers: headers,
      rows: rows,
      imageColumn: topImageColumn,
      hasImageRows: hasThumbnailColumn,
    ),
  );
  if (media.isNotEmpty) {
    addText(
      'xl/worksheets/_rels/sheet1.xml.rels',
      '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
          '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
          '<Relationship Id="rId1" '
          'Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/drawing" '
          'Target="../drawings/drawing1.xml"/>'
          '</Relationships>',
    );
    addText(
      'xl/drawings/drawing1.xml',
      '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
          '<xdr:wsDr '
          'xmlns:xdr="http://schemas.openxmlformats.org/drawingml/2006/spreadsheetDrawing" '
          'xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" '
          'xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">'
          '$anchors'
          '</xdr:wsDr>',
    );
    addText(
      'xl/drawings/_rels/drawing1.xml.rels',
      '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
          '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
          '$drawingRels'
          '</Relationships>',
    );
    for (var i = 0; i < media.length; i++) {
      final bytes = media[i];
      archive.addFile(
        ArchiveFile('xl/media/image${i + 1}.png', bytes.length, bytes),
      );
    }
  }

  return ZipEncoder().encodeBytes(archive);
}

String _sheetXml({
  required List<String> headers,
  required List<List<String>> rows,
  required int imageColumn,
  required bool hasImageRows,
}) {
  final buffer = StringBuffer()
    ..write('<?xml version="1.0" encoding="UTF-8" standalone="yes"?>')
    ..write(
      '<worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" '
      'xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">',
    )
    ..write('<cols>');
  for (var i = 0; i < headers.length; i++) {
    // 所有缩略图列使用较宽的展示宽度，便于两列并存。
    final width = i >= imageColumn ? 24 : 20;
    buffer.write(
      '<col min="${i + 1}" max="${i + 1}" width="$width" customWidth="1"/>',
    );
  }
  buffer.write('</cols><sheetData>');
  buffer.write(_rowXml(1, headers));
  for (var i = 0; i < rows.length; i++) {
    buffer.write(
      _rowXml(
        i + 2,
        rows[i],
        height: hasImageRows ? _thumbnailRowHeightPt : null,
      ),
    );
  }
  buffer.write('</sheetData>');
  if (hasImageRows) {
    buffer.write('<drawing r:id="rId1"/>');
  }
  buffer.write('</worksheet>');
  return buffer.toString();
}

String _rowXml(int rowNumber, List<String> values, {double? height}) {
  final buffer = StringBuffer('<row r="$rowNumber"');
  if (height != null) {
    buffer.write(' ht="$height" customHeight="1"');
  }
  buffer.write('>');
  for (var i = 0; i < values.length; i++) {
    buffer.write(
      '<c r="${_columnName(i)}$rowNumber" t="inlineStr">'
      '<is><t xml:space="preserve">${_escapeXml(values[i])}</t></is></c>',
    );
  }
  buffer.write('</row>');
  return buffer.toString();
}

String _pictureAnchor({
  required String relId,
  required int pictureId,
  required int columnIndex,
  required int rowIndex,
}) {
  const cx = _thumbnailWidthPx * _emuPerPixel;
  const cy = _thumbnailHeightPx * _emuPerPixel;
  return '<xdr:oneCellAnchor>'
      '<xdr:from><xdr:col>$columnIndex</xdr:col><xdr:colOff>0</xdr:colOff>'
      '<xdr:row>$rowIndex</xdr:row><xdr:rowOff>0</xdr:rowOff></xdr:from>'
      '<xdr:ext cx="$cx" cy="$cy"/>'
      '<xdr:pic><xdr:nvPicPr>'
      '<xdr:cNvPr id="$pictureId" name="Picture $pictureId"/>'
      '<xdr:cNvPicPr><a:picLocks noChangeAspect="1"/></xdr:cNvPicPr>'
      '</xdr:nvPicPr>'
      '<xdr:blipFill><a:blip r:embed="$relId"/>'
      '<a:stretch><a:fillRect/></a:stretch></xdr:blipFill>'
      '<xdr:spPr><a:xfrm><a:off x="0" y="0"/><a:ext cx="$cx" cy="$cy"/></a:xfrm>'
      '<a:prstGeom prst="rect"><a:avLst/></a:prstGeom></xdr:spPr>'
      '</xdr:pic><xdr:clientData/></xdr:oneCellAnchor>';
}

String _contentTypesXml({required bool withDrawing}) {
  return '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">'
      '<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>'
      '<Default Extension="xml" ContentType="application/xml"/>'
      '<Default Extension="png" ContentType="image/png"/>'
      '<Override PartName="/xl/workbook.xml" '
      'ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/>'
      '<Override PartName="/xl/worksheets/sheet1.xml" '
      'ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/>'
      '<Override PartName="/xl/styles.xml" '
      'ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml"/>'
      '${withDrawing ? '<Override PartName="/xl/drawings/drawing1.xml" ContentType="application/vnd.openxmlformats-officedocument.drawing+xml"/>' : ''}'
      '</Types>';
}

String _rootRelsXml() {
  return '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
      '<Relationship Id="rId1" '
      'Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" '
      'Target="xl/workbook.xml"/>'
      '</Relationships>';
}

String _workbookXml() {
  return '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" '
      'xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">'
      '<sheets><sheet name="分镜表" sheetId="1" r:id="rId1"/></sheets>'
      '</workbook>';
}

String _workbookRelsXml() {
  return '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
      '<Relationship Id="rId1" '
      'Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" '
      'Target="worksheets/sheet1.xml"/>'
      '<Relationship Id="rId2" '
      'Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles" '
      'Target="styles.xml"/>'
      '</Relationships>';
}

String _stylesXml() {
  return '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<styleSheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">'
      '<fonts count="1"><font><sz val="11"/><name val="Calibri"/></font></fonts>'
      '<fills count="2"><fill><patternFill patternType="none"/></fill>'
      '<fill><patternFill patternType="gray125"/></fill></fills>'
      '<borders count="1"><border/></borders>'
      '<cellStyleXfs count="1"><xf numFmtId="0" fontId="0" fillId="0" borderId="0"/></cellStyleXfs>'
      '<cellXfs count="1"><xf numFmtId="0" fontId="0" fillId="0" borderId="0" xfId="0"/></cellXfs>'
      '</styleSheet>';
}

/// 0 基列序号转 Excel 列名（0 → A，26 → AA）。
String _columnName(int index) {
  var value = index + 1;
  final letters = <String>[];
  while (value > 0) {
    final remainder = (value - 1) % 26;
    letters.add(String.fromCharCode(65 + remainder));
    value = (value - remainder - 1) ~/ 26;
  }
  return letters.reversed.join();
}

String _escapeXml(String value) {
  return value
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;')
      .replaceAll('"', '&quot;')
      .replaceAll("'", '&apos;');
}
