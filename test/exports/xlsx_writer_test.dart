import 'dart:convert';
import 'dart:typed_data';

import 'package:ez_menu/features/exports/export_table.dart';
import 'package:ez_menu/features/exports/xlsx_writer.dart';
import 'package:flutter_test/flutter_test.dart';

import 'zip_reader.dart';

ExportBook sample() => ExportBook(
      fileBase: 'orders',
      title: 'Orders',
      subtitle: 'Period: 2 Mar 2026 to 8 Mar 2026',
      tables: [
        ExportTable(
          name: 'Orders',
          title: 'Orders ledger',
          note: 'Cancelled orders are included.',
          columns: const [
            ExportColumn('Order'),
            ExportColumn('Customer', width: 22),
            ExportColumn('Total', kind: ExportKind.money),
            ExportColumn('Items', kind: ExportKind.integer),
            ExportColumn('Share', kind: ExportKind.percent),
          ],
          rows: [
            ['EZ-1001', 'Rahim <Uddin> & Sons', 1234.5, 3, 12.34],
            ['EZ-1002', 'ক্যাফে মোকা', 20, 1, null],
          ],
          totals: ['Total', null, 1254.5, 4, null],
        ),
        const ExportTable(
          name: 'orders',
          columns: [ExportColumn('Day')],
          rows: [],
        ),
      ],
    );

String part(Map<String, Uint8List> files, String name) => utf8.decode(files[name]!);

void main() {
  group('columnLetters', () {
    test('counts like a spreadsheet', () {
      expect(columnLetters(0), 'A');
      expect(columnLetters(25), 'Z');
      expect(columnLetters(26), 'AA');
      expect(columnLetters(51), 'AZ');
      expect(columnLetters(52), 'BA');
      expect(columnLetters(701), 'ZZ');
      expect(columnLetters(702), 'AAA');
    });

    test('cellRef joins the column and the row', () {
      expect(cellRef(2, 12), 'C12');
    });
  });

  group('xmlEscape', () {
    test('escapes the five characters', () {
      expect(xmlEscape('a & b < c > d "e"'), 'a &amp; b &lt; c &gt; d &quot;e&quot;');
    });

    test('drops characters XML cannot hold', () {
      expect(xmlEscape('a\u0007b\u0000c'), 'abc');
    });

    test('keeps tabs, new lines and Bangla', () {
      expect(xmlEscape('a\tb\nc ক্যাফে'), 'a\tb\nc ক্যাফে');
    });
  });

  group('worksheetXml', () {
    test('writes numbers as numbers and text inline', () {
      final xml = worksheetXml(
        const XlsxSheet(
          name: 'S',
          rows: [
            [XlsxCell.text('Hello'), XlsxCell.number(12.5, XlsxStyle.decimal)],
          ],
        ),
      );
      expect(xml, contains('<c r="A1" t="inlineStr"><is><t>Hello</t></is></c>'));
      expect(xml, contains('<c r="B1" s="6"><v>12.5</v></c>'));
      expect(xml, contains('<dimension ref="A1:B1"/>'));
    });

    test('keeps leading spaces and new lines', () {
      final xml = worksheetXml(
        const XlsxSheet(name: 'S', rows: [
          [XlsxCell.text(' x'), XlsxCell.text('a\nb')],
        ]),
      );
      expect(xml, contains('<t xml:space="preserve"> x</t>'));
      expect(xml, contains('<t xml:space="preserve">a\nb</t>'));
    });

    test('a formula looking text stays text', () {
      final xml = worksheetXml(const XlsxSheet(name: 'S', rows: [
        [XlsxCell.text('=SUM(A1)')],
      ]));
      expect(xml, contains('t="inlineStr"'));
      expect(xml, isNot(contains('<f>')));
    });

    test('a number that is not finite becomes an empty cell', () {
      final xml = worksheetXml(const XlsxSheet(name: 'S', rows: [
        [XlsxCell.number(double.nan, XlsxStyle.integer)],
      ]));
      expect(xml, contains('<c r="A1" s="5"/>'));
      expect(xml, isNot(contains('NaN')));
    });

    test('freezes the top rows and sets widths and the filter', () {
      final xml = worksheetXml(
        const XlsxSheet(
          name: 'S',
          columnWidths: [10, 20],
          freezeRows: 5,
          filterHeaderRow: 5,
          rows: [
            [XlsxCell.text('a')],
            [XlsxCell.text('a')],
            [XlsxCell.text('a')],
            [XlsxCell.text('a')],
            [XlsxCell.text('H'), XlsxCell.text('I')],
            [XlsxCell.text('1'), XlsxCell.text('2')],
          ],
        ),
      );
      expect(xml, contains('<pane ySplit="5" topLeftCell="A6" activePane="bottomLeft" state="frozen"/>'));
      expect(xml, contains('<col min="2" max="2" width="20" customWidth="1"/>'));
      expect(xml, contains('<autoFilter ref="A5:B6"/>'));
    });

    test('a blank row is written without cells', () {
      final xml = worksheetXml(const XlsxSheet(name: 'S', rows: [
        [XlsxCell.text('a')],
        <XlsxCell>[],
      ]));
      expect(xml, contains('<row r="2"/>'));
    });
  });

  group('buildXlsxForBook', () {
    late final Map<String, Uint8List> files;
    setUpAll(() => files = readZip(buildXlsxForBook(sample())));

    test('holds every part of a workbook', () {
      expect(files.keys, containsAll([
        '[Content_Types].xml',
        '_rels/.rels',
        'xl/workbook.xml',
        'xl/_rels/workbook.xml.rels',
        'xl/styles.xml',
        'xl/worksheets/sheet1.xml',
        'xl/worksheets/sheet2.xml',
      ]));
    });

    test('names the sheets and keeps the names unique', () {
      final workbook = part(files, 'xl/workbook.xml');
      expect(workbook, contains('<sheet name="Orders" sheetId="1" r:id="rId1"/>'));
      expect(workbook, contains('<sheet name="orders 2" sheetId="2" r:id="rId2"/>'));
    });

    test('the first sheet reads title, subtitle, note, blank, header, rows, totals', () {
      final sheet = part(files, 'xl/worksheets/sheet1.xml');
      expect(sheet, contains('Orders ledger'));
      expect(sheet, contains('Period: 2 Mar 2026 to 8 Mar 2026'));
      expect(sheet, contains('Cancelled orders are included.'));
      // Header on row 5, frozen with everything above it, filter over the data.
      expect(sheet, contains('<pane ySplit="5" topLeftCell="A6"'));
      expect(sheet, contains('<autoFilter ref="A5:E8"/>'));
      expect(sheet, contains('<c r="C6" s="6"><v>1234.5</v></c>'));
      expect(sheet, contains('<c r="D6" s="5"><v>3</v></c>'));
      expect(sheet, contains('Rahim &lt;Uddin&gt; &amp; Sons'));
      expect(sheet, contains('ক্যাফে মোকা'));
      expect(sheet, contains('<c r="C8" s="10"><v>1254.5</v></c>'));
    });

    test('a table with no rows has no filter', () {
      expect(part(files, 'xl/worksheets/sheet2.xml'), isNot(contains('autoFilter')));
    });

    test('the filter is registered in the workbook for the sheet that has one', () {
      final workbook = part(files, 'xl/workbook.xml');
      expect(workbook, contains('<definedName name="_xlnm._FilterDatabase" localSheetId="0" hidden="1">'));
      expect(workbook, contains(r"'Orders'!$A$5:$E$8"));
    });

    test('every part is well formed enough to count its tags', () {
      for (final entry in files.entries) {
        final text = utf8.decode(entry.value);
        expect(text.startsWith('<?xml'), isTrue, reason: entry.key);
        expect('<'.allMatches(text).length, '>'.allMatches(text).length, reason: entry.key);
      }
    });

    test('a book with no tables still gives one sheet', () {
      final empty = readZip(
        buildXlsxForBook(const ExportBook(fileBase: 'x', title: 'Empty', subtitle: 'Nothing', tables: [])),
      );
      expect(empty.keys, contains('xl/worksheets/sheet1.xml'));
    });
  });

  group('buildXlsx', () {
    test('refuses two sheets with the same name', () {
      expect(
        () => buildXlsx(const [
          XlsxSheet(name: 'A', rows: []),
          XlsxSheet(name: 'a', rows: []),
        ]),
        throwsArgumentError,
      );
    });

    test('refuses no sheets', () {
      expect(() => buildXlsx(const []), throwsArgumentError);
    });
  });
}
