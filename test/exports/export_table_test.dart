import 'package:ez_menu/features/exports/export_table.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('plainNumber', () {
    test('keeps whole numbers whole', () {
      expect(plainNumber(1200), '1200');
      expect(plainNumber(1200.0), '1200');
    });

    test('trims useless zeros', () {
      expect(plainNumber(12.5), '12.5');
      expect(plainNumber(12.50), '12.5');
      expect(plainNumber(0.1 + 0.2), '0.3');
    });

    test('writes nothing for a number that is not finite', () {
      expect(plainNumber(double.nan), '');
      expect(plainNumber(double.infinity), '');
    });
  });

  group('groupedNumber', () {
    test('groups thousands', () {
      expect(groupedNumber(1234567, decimals: 0), '1,234,567');
      expect(groupedNumber(999, decimals: 0), '999');
      expect(groupedNumber(1000, decimals: 0), '1,000');
    });

    test('keeps the fraction only when there is one', () {
      expect(groupedNumber(1234.5), '1,234.5');
      expect(groupedNumber(1234.0), '1,234');
      expect(groupedNumber(1234.567), '1,234.57');
    });

    test('keeps the sign', () {
      expect(groupedNumber(-1234.5), '-1,234.5');
    });
  });

  group('displayCell and rawCell', () {
    const money = ExportColumn('Total', kind: ExportKind.money);
    const percent = ExportColumn('Share', kind: ExportKind.percent);
    const text = ExportColumn('Name');

    test('numbers are grouped for people', () {
      expect(displayCell(money, 1234.5), '1,234.5');
      expect(displayCell(percent, 12.34), '12.3%');
      expect(displayCell(text, 'Rahim'), 'Rahim');
      expect(displayCell(money, null), '');
    });

    test('numbers are plain for files', () {
      expect(rawCell(money, 1234.5), '1234.5');
      expect(rawCell(text, 'Rahim'), 'Rahim');
      expect(rawCell(money, null), '');
    });
  });

  group('csvRowsFor', () {
    const columns = [ExportColumn('Name'), ExportColumn('Total', kind: ExportKind.money)];

    ExportTable table(String name, List<List<Object?>> rows, {List<Object?>? totals}) =>
        ExportTable(name: name, columns: columns, rows: rows, totals: totals);

    test('one table has no heading', () {
      final book = ExportBook(
        fileBase: 'x',
        title: 'X',
        subtitle: '',
        tables: [
          table('Orders', [
            ['A', 10],
            ['B', 20.5],
          ]),
        ],
      );
      expect(csvRowsFor(book), [
        ['Name', 'Total'],
        ['A', '10'],
        ['B', '20.5'],
      ]);
    });

    test('several tables get a heading and a blank row between them', () {
      final book = ExportBook(
        fileBase: 'x',
        title: 'X',
        subtitle: '',
        tables: [
          table('One', [
            ['A', 1],
          ]),
          table('Two', [
            ['B', 2],
          ], totals: ['Total', 2]),
        ],
      );
      final rows = csvRowsFor(book);
      expect(rows[0], ['One']);
      expect(rows[1], ['Name', 'Total']);
      expect(rows[2], ['A', '1']);
      expect(rows[3], isEmpty);
      expect(rows[4], ['Two']);
      expect(rows.last, ['Total', '2']);
    });

    test('a short row is padded with empty cells', () {
      final book = ExportBook(
        fileBase: 'x',
        title: 'X',
        subtitle: '',
        tables: [
          table('One', [
            ['A'],
          ]),
        ],
      );
      expect(csvRowsFor(book).last, ['A', '']);
    });
  });

  group('safeSheetName', () {
    test('removes characters Excel refuses', () {
      expect(safeSheetName('Tax/VAT: [summary]?', <String>{}), 'Tax VAT summary');
    });

    test('cuts to 31 characters', () {
      expect(safeSheetName('A' * 40, <String>{}).length, 31);
    });

    test('never returns an empty name', () {
      expect(safeSheetName('???', <String>{}), 'Sheet');
    });

    test('makes names unique without caring about case', () {
      final used = <String>{};
      expect(safeSheetName('Orders', used), 'Orders');
      expect(safeSheetName('orders', used), 'orders 2');
      expect(safeSheetName('ORDERS', used), 'ORDERS 3');
    });

    test('keeps a long duplicate within 31 characters', () {
      final used = <String>{};
      final first = safeSheetName('B' * 31, used);
      final second = safeSheetName('B' * 31, used);
      expect(first.length, 31);
      expect(second.length, lessThanOrEqualTo(31));
      expect(second, isNot(first));
    });
  });

  group('ExportTable', () {
    test('lists the columns the PDF shows', () {
      const table = ExportTable(
        name: 'T',
        columns: [ExportColumn('A'), ExportColumn('B', inPdf: false), ExportColumn('C')],
        rows: [],
      );
      expect(table.pdfColumns, [0, 2]);
      expect(table.pdfIsPartial, isTrue);
    });

    test('falls back to the name when the title is blank', () {
      const table = ExportTable(name: 'Orders', title: ' ', columns: [], rows: []);
      expect(table.heading, 'Orders');
    });
  });
}
