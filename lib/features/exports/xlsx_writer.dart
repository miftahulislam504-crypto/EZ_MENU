import 'dart:convert';
import 'dart:typed_data';

import 'export_table.dart';
import 'zip_writer.dart';

/// Builds a real Excel workbook (.xlsx) with no package: an .xlsx is a zip of small XML files, and
/// [buildStoredZip] writes the zip. Numbers stay numbers (so people can sum them), text is written inline,
/// the header row is frozen and has a filter, and every sheet has its own column widths.
///
/// Nothing here depends on Flutter, so all of it is tested directly.

/// The look of one cell. The order is the order of the `cellXfs` in the styles part, so do not reorder.
enum XlsxStyle {
  normal,
  title,
  note,
  header,
  headerRight,
  integer,
  decimal,
  percent,
  totalText,
  totalInteger,
  totalDecimal,
  totalPercent,
}

class XlsxCell {
  const XlsxCell.text(String this.value, [this.style = XlsxStyle.normal]);
  const XlsxCell.number(num this.value, XlsxStyle this.style);
  const XlsxCell.empty([this.style = XlsxStyle.normal]) : value = null;

  /// A `String`, a `num` or null.
  final Object? value;
  final XlsxStyle style;
}

class XlsxSheet {
  const XlsxSheet({
    required this.name,
    required this.rows,
    this.columnWidths = const [],
    this.freezeRows = 0,
    this.filterHeaderRow,
  });

  /// Already cleaned up with `safeSheetName`.
  final String name;
  final List<List<XlsxCell>> rows;
  final List<double> columnWidths;

  /// How many rows at the top stay in view while scrolling.
  final int freezeRows;

  /// The 1 based row that holds the column titles, which gets the filter buttons. Null for no filter.
  final int? filterHeaderRow;
}

const int xlsxMaxRows = 1048576;
const int xlsxMaxColumns = 16384;
const int _maxCellText = 32767;

/// 0 becomes A, 25 becomes Z, 26 becomes AA.
String columnLetters(int index) {
  var n = index + 1;
  final letters = <int>[];
  while (n > 0) {
    final rest = (n - 1) % 26;
    letters.add(65 + rest);
    n = (n - 1) ~/ 26;
  }
  return String.fromCharCodes(letters.reversed);
}

/// The reference of a cell, for example `C12` for column index 2 and row number 12.
String cellRef(int column, int row) => '${columnLetters(column)}$row';

bool _validXmlChar(int c) =>
    c == 0x9 ||
    c == 0xA ||
    c == 0xD ||
    (c >= 0x20 && c <= 0xD7FF) ||
    (c >= 0xE000 && c <= 0xFFFD) ||
    (c >= 0x10000 && c <= 0x10FFFF);

/// Text safe to put inside an XML element or a double quoted attribute. Characters XML cannot hold at all
/// (most control characters) are dropped.
String xmlEscape(String text) {
  final out = StringBuffer();
  for (final c in text.runes) {
    if (!_validXmlChar(c)) continue;
    switch (c) {
      case 0x26:
        out.write('&amp;');
      case 0x3C:
        out.write('&lt;');
      case 0x3E:
        out.write('&gt;');
      case 0x22:
        out.write('&quot;');
      default:
        out.writeCharCode(c);
    }
  }
  return out.toString();
}

const String _xmlHeader = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n';
const String _mainNs = 'http://schemas.openxmlformats.org/spreadsheetml/2006/main';
const String _relNs = 'http://schemas.openxmlformats.org/officeDocument/2006/relationships';

String _numberText(num value) => value is int ? '$value' : value.toString();

String _cellXml(int column, int row, XlsxCell cell) {
  final ref = cellRef(column, row);
  final s = cell.style.index == 0 ? '' : ' s="${cell.style.index}"';
  final value = cell.value;
  if (value == null) return cell.style == XlsxStyle.normal ? '' : '<c r="$ref"$s/>';
  if (value is num) {
    if (!value.isFinite) return '<c r="$ref"$s/>';
    return '<c r="$ref"$s><v>${_numberText(value)}</v></c>';
  }
  var text = '$value';
  if (text.isEmpty) return cell.style == XlsxStyle.normal ? '' : '<c r="$ref"$s/>';
  if (text.length > _maxCellText) text = text.substring(0, _maxCellText);
  final keepSpace = text.startsWith(' ') || text.endsWith(' ') || text.contains('\n') ? ' xml:space="preserve"' : '';
  return '<c r="$ref"$s t="inlineStr"><is><t$keepSpace>${xmlEscape(text)}</t></is></c>';
}

String _lastColumnRef(XlsxSheet sheet) {
  var columns = sheet.columnWidths.length;
  for (final row in sheet.rows) {
    if (row.length > columns) columns = row.length;
  }
  if (columns == 0) columns = 1;
  final rows = sheet.rows.isEmpty ? 1 : sheet.rows.length;
  return cellRef(columns - 1, rows);
}

String worksheetXml(XlsxSheet sheet) {
  if (sheet.rows.length > xlsxMaxRows) {
    throw ArgumentError('A sheet holds at most $xlsxMaxRows rows.');
  }
  var width = sheet.columnWidths.length;
  for (final row in sheet.rows) {
    if (row.length > width) width = row.length;
  }
  if (width > xlsxMaxColumns) throw ArgumentError('A sheet holds at most $xlsxMaxColumns columns.');

  final b = StringBuffer(_xmlHeader);
  b.write('<worksheet xmlns="$_mainNs" xmlns:r="$_relNs">');
  b.write('<dimension ref="A1:${_lastColumnRef(sheet)}"/>');
  b.write('<sheetViews><sheetView workbookViewId="0" showGridLines="0">');
  if (sheet.freezeRows > 0) {
    final top = sheet.freezeRows + 1;
    b.write('<pane ySplit="${sheet.freezeRows}" topLeftCell="A$top" activePane="bottomLeft" state="frozen"/>');
    b.write('<selection pane="bottomLeft" activeCell="A$top" sqref="A$top"/>');
  }
  b.write('</sheetView></sheetViews>');
  b.write('<sheetFormatPr defaultRowHeight="15"/>');
  if (sheet.columnWidths.isNotEmpty) {
    b.write('<cols>');
    for (var i = 0; i < sheet.columnWidths.length; i++) {
      final w = sheet.columnWidths[i].clamp(6, 80);
      b.write('<col min="${i + 1}" max="${i + 1}" width="${plainNumber(w)}" customWidth="1"/>');
    }
    b.write('</cols>');
  }
  b.write('<sheetData>');
  for (var r = 0; r < sheet.rows.length; r++) {
    final rowNumber = r + 1;
    final cells = StringBuffer();
    final row = sheet.rows[r];
    for (var c = 0; c < row.length; c++) {
      cells.write(_cellXml(c, rowNumber, row[c]));
    }
    final isTitle = row.isNotEmpty && row.first.style == XlsxStyle.title;
    final height = isTitle ? ' ht="24" customHeight="1"' : '';
    if (cells.isEmpty && height.isEmpty) {
      b.write('<row r="$rowNumber"/>');
    } else {
      b.write('<row r="$rowNumber"$height>$cells</row>');
    }
  }
  b.write('</sheetData>');
  final filterRow = sheet.filterHeaderRow;
  if (filterRow != null && width > 0 && filterRow <= sheet.rows.length) {
    b.write('<autoFilter ref="A$filterRow:${_lastColumnRef(sheet)}"/>');
  }
  b.write('<pageMargins left="0.5" right="0.5" top="0.6" bottom="0.6" header="0.3" footer="0.3"/>');
  b.write('<pageSetup orientation="landscape" fitToHeight="0"/>');
  b.write('</worksheet>');
  return b.toString();
}

String _quoteSheet(String name) => "'${name.replaceAll("'", "''")}'";

String workbookXml(List<XlsxSheet> sheets) {
  final b = StringBuffer(_xmlHeader);
  b.write('<workbook xmlns="$_mainNs" xmlns:r="$_relNs">');
  b.write('<bookViews><workbookView xWindow="0" yWindow="0" windowWidth="24000" windowHeight="12000"/></bookViews>');
  b.write('<sheets>');
  for (var i = 0; i < sheets.length; i++) {
    b.write('<sheet name="${xmlEscape(sheets[i].name)}" sheetId="${i + 1}" r:id="rId${i + 1}"/>');
  }
  b.write('</sheets>');
  final filters = <String>[];
  for (var i = 0; i < sheets.length; i++) {
    final sheet = sheets[i];
    final row = sheet.filterHeaderRow;
    if (row == null || row > sheet.rows.length) continue;
    var width = sheet.columnWidths.length;
    for (final r in sheet.rows) {
      if (r.length > width) width = r.length;
    }
    if (width == 0) continue;
    final last = columnLetters(width - 1);
    final end = sheet.rows.length;
    filters.add(
      '<definedName name="_xlnm._FilterDatabase" localSheetId="$i" hidden="1">'
      '${xmlEscape(_quoteSheet(sheet.name))}!\$A\$$row:\$$last\$$end</definedName>',
    );
  }
  if (filters.isNotEmpty) b.write('<definedNames>${filters.join()}</definedNames>');
  b.write('</workbook>');
  return b.toString();
}

String workbookRelsXml(int sheetCount) {
  final b = StringBuffer(_xmlHeader);
  b.write('<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">');
  for (var i = 1; i <= sheetCount; i++) {
    b.write(
      '<Relationship Id="rId$i" Type="$_relNs/worksheet" Target="worksheets/sheet$i.xml"/>',
    );
  }
  b.write('<Relationship Id="rId${sheetCount + 1}" Type="$_relNs/styles" Target="styles.xml"/>');
  b.write('</Relationships>');
  return b.toString();
}

String contentTypesXml(int sheetCount) {
  final b = StringBuffer(_xmlHeader);
  b.write('<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">');
  b.write('<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>');
  b.write('<Default Extension="xml" ContentType="application/xml"/>');
  b.write(
    '<Override PartName="/xl/workbook.xml" '
    'ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/>',
  );
  for (var i = 1; i <= sheetCount; i++) {
    b.write(
      '<Override PartName="/xl/worksheets/sheet$i.xml" '
      'ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/>',
    );
  }
  b.write(
    '<Override PartName="/xl/styles.xml" '
    'ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml"/>',
  );
  b.write(
    '<Override PartName="/docProps/core.xml" '
    'ContentType="application/vnd.openxmlformats-package.core-properties+xml"/>',
  );
  b.write(
    '<Override PartName="/docProps/app.xml" '
    'ContentType="application/vnd.openxmlformats-officedocument.extended-properties+xml"/>',
  );
  b.write('</Types>');
  return b.toString();
}

const String _rootRels = '$_xmlHeader'
    '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
    '<Relationship Id="rId1" Type="$_relNs/officeDocument" Target="xl/workbook.xml"/>'
    '<Relationship Id="rId2" Type="http://schemas.openxmlformats.org/package/2006/relationships/metadata/core-properties" Target="docProps/core.xml"/>'
    '<Relationship Id="rId3" Type="$_relNs/extended-properties" Target="docProps/app.xml"/>'
    '</Relationships>';

String coreXml(String title, DateTime created) {
  final stamp = created.toUtc().toIso8601String().split('.').first;
  return '$_xmlHeader'
      '<cp:coreProperties xmlns:cp="http://schemas.openxmlformats.org/package/2006/metadata/core-properties" '
      'xmlns:dc="http://purl.org/dc/elements/1.1/" xmlns:dcterms="http://purl.org/dc/terms/" '
      'xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance">'
      '<dc:title>${xmlEscape(title)}</dc:title>'
      '<dc:creator>EZ Menu</dc:creator>'
      '<dcterms:created xsi:type="dcterms:W3CDTF">${stamp}Z</dcterms:created>'
      '</cp:coreProperties>';
}

const String _appXml = '$_xmlHeader'
    '<Properties xmlns="http://schemas.openxmlformats.org/officeDocument/2006/extended-properties">'
    '<Application>EZ Menu</Application>'
    '</Properties>';

/// Fonts, fills, borders and the twelve cell looks of [XlsxStyle]. Colours follow the app: leaf green for
/// headings, soft green under the column titles, soft grey under totals.
const String stylesXml = '$_xmlHeader'
    '<styleSheet xmlns="$_mainNs">'
    '<numFmts count="1"><numFmt numFmtId="164" formatCode="#,##0.0&quot;%&quot;"/></numFmts>'
    '<fonts count="5">'
    '<font><sz val="11"/><color rgb="FF0F2A21"/><name val="Calibri"/><family val="2"/></font>'
    '<font><b/><sz val="11"/><color rgb="FF0F2A21"/><name val="Calibri"/><family val="2"/></font>'
    '<font><b/><sz val="16"/><color rgb="FF0F4B36"/><name val="Calibri"/><family val="2"/></font>'
    '<font><i/><sz val="10"/><color rgb="FF5B6F65"/><name val="Calibri"/><family val="2"/></font>'
    '<font><b/><sz val="11"/><color rgb="FF0F4B36"/><name val="Calibri"/><family val="2"/></font>'
    '</fonts>'
    '<fills count="4">'
    '<fill><patternFill patternType="none"/></fill>'
    '<fill><patternFill patternType="gray125"/></fill>'
    '<fill><patternFill patternType="solid"><fgColor rgb="FFE2F0E8"/><bgColor indexed="64"/></patternFill></fill>'
    '<fill><patternFill patternType="solid"><fgColor rgb="FFF4F6F2"/><bgColor indexed="64"/></patternFill></fill>'
    '</fills>'
    '<borders count="3">'
    '<border><left/><right/><top/><bottom/><diagonal/></border>'
    '<border><left/><right/><top/><bottom style="thin"><color rgb="FFC3CEC6"/></bottom><diagonal/></border>'
    '<border><left/><right/><top style="thin"><color rgb="FFC3CEC6"/></top><bottom/><diagonal/></border>'
    '</borders>'
    '<cellStyleXfs count="1"><xf numFmtId="0" fontId="0" fillId="0" borderId="0"/></cellStyleXfs>'
    '<cellXfs count="12">'
    // 0 normal
    '<xf numFmtId="0" fontId="0" fillId="0" borderId="0" xfId="0"/>'
    // 1 title
    '<xf numFmtId="0" fontId="2" fillId="0" borderId="0" xfId="0" applyFont="1" applyAlignment="1"><alignment vertical="center"/></xf>'
    // 2 note
    '<xf numFmtId="0" fontId="3" fillId="0" borderId="0" xfId="0" applyFont="1"/>'
    // 3 header
    '<xf numFmtId="0" fontId="4" fillId="2" borderId="1" xfId="0" applyFont="1" applyFill="1" applyBorder="1" applyAlignment="1"><alignment vertical="center" wrapText="1"/></xf>'
    // 4 header, right aligned for number columns
    '<xf numFmtId="0" fontId="4" fillId="2" borderId="1" xfId="0" applyFont="1" applyFill="1" applyBorder="1" applyAlignment="1"><alignment horizontal="right" vertical="center" wrapText="1"/></xf>'
    // 5 integer
    '<xf numFmtId="3" fontId="0" fillId="0" borderId="0" xfId="0" applyNumberFormat="1"/>'
    // 6 decimal and money
    '<xf numFmtId="4" fontId="0" fillId="0" borderId="0" xfId="0" applyNumberFormat="1"/>'
    // 7 percent points with one decimal
    '<xf numFmtId="164" fontId="0" fillId="0" borderId="0" xfId="0" applyNumberFormat="1"/>'
    // 8 total, text
    '<xf numFmtId="0" fontId="1" fillId="3" borderId="2" xfId="0" applyFont="1" applyFill="1" applyBorder="1"/>'
    // 9 total, integer
    '<xf numFmtId="3" fontId="1" fillId="3" borderId="2" xfId="0" applyNumberFormat="1" applyFont="1" applyFill="1" applyBorder="1"/>'
    // 10 total, decimal
    '<xf numFmtId="4" fontId="1" fillId="3" borderId="2" xfId="0" applyNumberFormat="1" applyFont="1" applyFill="1" applyBorder="1"/>'
    // 11 total, percent
    '<xf numFmtId="164" fontId="1" fillId="3" borderId="2" xfId="0" applyNumberFormat="1" applyFont="1" applyFill="1" applyBorder="1"/>'
    '</cellXfs>'
    '<cellStyles count="1"><cellStyle name="Normal" xfId="0" builtinId="0"/></cellStyles>'
    '</styleSheet>';

/// The files of the workbook, by path inside the zip.
Map<String, String> xlsxParts(List<XlsxSheet> sheets, {String title = 'Export', DateTime? created}) {
  if (sheets.isEmpty) throw ArgumentError('A workbook needs at least one sheet.');
  final names = <String>{};
  for (final sheet in sheets) {
    if (!names.add(sheet.name.toLowerCase())) {
      throw ArgumentError('Two sheets are called "${sheet.name}".');
    }
    if (sheet.name.isEmpty || sheet.name.length > 31) {
      throw ArgumentError('A sheet name is 1 to 31 characters.');
    }
  }
  return {
    '[Content_Types].xml': contentTypesXml(sheets.length),
    '_rels/.rels': _rootRels,
    'docProps/core.xml': coreXml(title, created ?? DateTime.utc(2026, 1, 1)),
    'docProps/app.xml': _appXml,
    'xl/workbook.xml': workbookXml(sheets),
    'xl/_rels/workbook.xml.rels': workbookRelsXml(sheets.length),
    'xl/styles.xml': stylesXml,
    for (var i = 0; i < sheets.length; i++) 'xl/worksheets/sheet${i + 1}.xml': worksheetXml(sheets[i]),
  };
}

/// The finished .xlsx file.
Uint8List buildXlsx(List<XlsxSheet> sheets, {String title = 'Export', DateTime? created}) {
  final parts = xlsxParts(sheets, title: title, created: created);
  return buildStoredZip(
    {for (final e in parts.entries) e.key: utf8.encode(e.value)},
    modified: created,
  );
}

XlsxStyle _bodyStyle(ExportKind kind) {
  switch (kind) {
    case ExportKind.text:
      return XlsxStyle.normal;
    case ExportKind.integer:
      return XlsxStyle.integer;
    case ExportKind.money:
    case ExportKind.decimal:
      return XlsxStyle.decimal;
    case ExportKind.percent:
      return XlsxStyle.percent;
  }
}

XlsxStyle _totalStyle(ExportKind kind) {
  switch (kind) {
    case ExportKind.text:
      return XlsxStyle.totalText;
    case ExportKind.integer:
      return XlsxStyle.totalInteger;
    case ExportKind.money:
    case ExportKind.decimal:
      return XlsxStyle.totalDecimal;
    case ExportKind.percent:
      return XlsxStyle.totalPercent;
  }
}

XlsxCell _valueCell(ExportColumn column, Object? value, XlsxStyle numberStyle, XlsxStyle textStyle) {
  if (value == null) return XlsxCell.empty(textStyle);
  if (column.isNumber && value is num) return XlsxCell.number(value, numberStyle);
  return XlsxCell.text('$value', textStyle);
}

/// One sheet per table. Each sheet reads top to bottom: the title, a one line note when there is one,
/// a blank row, the column titles (frozen, with filter buttons), the data, and the totals row.
List<XlsxSheet> sheetsForBook(ExportBook book) {
  final used = <String>{};
  final sheets = <XlsxSheet>[];
  for (final table in book.tables) {
    final rows = <List<XlsxCell>>[];
    rows.add([XlsxCell.text(table.heading, XlsxStyle.title)]);
    final lines = <String>[
      if (book.subtitle.trim().isNotEmpty) book.subtitle.trim(),
      if (table.note != null && table.note!.trim().isNotEmpty) table.note!.trim(),
    ];
    for (final line in lines) {
      rows.add([XlsxCell.text(line, XlsxStyle.note)]);
    }
    rows.add(<XlsxCell>[]);
    final headerRow = rows.length + 1;
    rows.add([
      for (final c in table.columns)
        XlsxCell.text(c.title, c.isNumber ? XlsxStyle.headerRight : XlsxStyle.header),
    ]);
    for (final row in table.rows) {
      rows.add([
        for (var i = 0; i < table.columns.length; i++)
          _valueCell(
            table.columns[i],
            i < row.length ? row[i] : null,
            _bodyStyle(table.columns[i].kind),
            XlsxStyle.normal,
          ),
      ]);
    }
    final totals = table.totals;
    if (totals != null) {
      rows.add([
        for (var i = 0; i < table.columns.length; i++)
          _valueCell(
            table.columns[i],
            i < totals.length ? totals[i] : null,
            _totalStyle(table.columns[i].kind),
            XlsxStyle.totalText,
          ),
      ]);
    }
    sheets.add(
      XlsxSheet(
        name: safeSheetName(table.name, used),
        rows: rows,
        columnWidths: [for (final c in table.columns) c.width],
        freezeRows: headerRow,
        filterHeaderRow: table.rows.isEmpty ? null : headerRow,
      ),
    );
  }
  return sheets;
}

/// The workbook for a whole book. A book with no tables still gives one sheet, so the file always opens.
Uint8List buildXlsxForBook(ExportBook book, {DateTime? created}) {
  var sheets = sheetsForBook(book);
  if (sheets.isEmpty) {
    sheets = [
      XlsxSheet(
        name: 'Export',
        rows: [
          [XlsxCell.text(book.title, XlsxStyle.title)],
          [XlsxCell.text(book.subtitle, XlsxStyle.note)],
        ],
        columnWidths: const [40],
      ),
    ];
  }
  return buildXlsx(sheets, title: book.title, created: created);
}
