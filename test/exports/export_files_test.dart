import 'dart:convert';
import 'dart:typed_data';

import 'package:ez_menu/core/logic/csv_codec.dart';
import 'package:ez_menu/features/exports/export_books.dart';
import 'package:ez_menu/features/exports/export_datasets.dart';
import 'package:ez_menu/features/exports/export_files.dart';
import 'package:ez_menu/features/exports/export_models.dart';
import 'package:ez_menu/features/exports/export_table.dart';
import 'package:flutter_test/flutter_test.dart';

import 'zip_reader.dart';

final scope = ExportScope(from: DateTime(2026, 12, 1), to: DateTime(2026, 12, 7));

OrderLedgerRow order(String no, {String? customer, double total = 100}) => OrderLedgerRow(
      orderId: 'id-$no',
      orderNo: no,
      localDate: '2026-12-06',
      localTime: '19:45',
      branchNameEn: 'Gulshan',
      orderType: 'dine_in',
      source: 'qr',
      status: 'completed',
      customerName: customer,
      total: total,
      amountPaid: total,
      paymentStatus: 'paid',
      paymentMethods: 'cash',
    );

String csvText(Uint8List bytes) => utf8.decode(bytes);

String part(Map<String, Uint8List> files, String name) => utf8.decode(files[name]!);

void main() {
  group('encodeCsvBook', () {
    final book = ordersBook(
      scope,
      PagedRows(rows: [order('A1', customer: 'Rahim, Karim', total: 1250.5), order('A2', customer: 'রহিম')], total: 2, phoneIncluded: false),
    );

    test('starts with a byte order mark so Excel reads Bangla names', () {
      final bytes = encodeCsvBook(book);
      expect(bytes.sublist(0, 3), [0xEF, 0xBB, 0xBF]);
    });

    test('the first row is the column titles and one row follows for each order', () {
      final rows = CsvCodec.parse(csvText(encodeCsvBook(book)));
      expect(rows.length, 3);
      expect(rows.first.first, 'Order');
      expect(rows.first, contains('Customer'));
      expect(rows[1].first, 'A1');
      expect(rows[2].first, 'A2');
    });

    test('every row is as long as the header', () {
      final rows = CsvCodec.parse(csvText(encodeCsvBook(book)));
      for (final r in rows) {
        expect(r.length, rows.first.length);
      }
    });

    test('quotes a name that holds a comma and keeps Bangla text as it is', () {
      final text = csvText(encodeCsvBook(book));
      expect(text, contains('"Rahim, Karim"'));
      expect(text, contains('রহিম'));
    });

    test('writes numbers plain, with no currency sign or grouping', () {
      final rows = CsvCodec.parse(csvText(encodeCsvBook(book)));
      final total = rows.first.indexOf('Total');
      expect(rows[1][total], '1250.5');
      expect(rows[2][total], '100');
    });

    test('makes text that starts like a formula safe', () {
      final risky = ordersBook(scope, PagedRows(rows: [order('A1', customer: '=HYPERLINK("http://x")')], total: 1, phoneIncluded: false));
      final rows = CsvCodec.parse(csvText(encodeCsvBook(risky)));
      final at = rows.first.indexOf('Customer');
      expect(rows[1][at], startsWith("'="));
    });

    test('lines end with CRLF', () {
      expect(csvText(encodeCsvBook(book)), endsWith('\r\n'));
    });

    test('a book with several tables writes a heading before each one', () {
      final multi = ExportBook(
        fileBase: 'x',
        title: 'X',
        subtitle: 's',
        tables: const [
          ExportTable(name: 'One', columns: [ExportColumn('A')], rows: [
            ['a1'],
          ]),
          ExportTable(name: 'Two', title: 'Second table', columns: [ExportColumn('B')], rows: [
            ['b1'],
          ]),
        ],
      );
      final rows = CsvCodec.parse(csvText(encodeCsvBook(multi)));
      expect(rows.map((r) => r.first), ['One', 'A', 'a1', 'Second table', 'B', 'b1']);
    });

    test('a ledger with no rows is just a header', () {
      final empty = ordersBook(scope, const PagedRows(rows: [], total: 0, phoneIncluded: false));
      final rows = CsvCodec.parse(csvText(encodeCsvBook(empty)));
      expect(rows.length, 1);
    });
  });

  group('encodeBook', () {
    final book = ordersBook(scope, PagedRows(rows: [order('A1', customer: 'Rahim')], total: 1, phoneIncluded: false));

    test('CSV is the same bytes as encodeCsvBook', () {
      expect(encodeBook(book, ExportFormat.csv), encodeCsvBook(book));
    });

    test('Excel is a zip with a workbook and a sheet for each table', () {
      final files = readZip(encodeBook(book, ExportFormat.xlsx, created: DateTime.utc(2026, 12, 6)));
      expect(files.keys, containsAll(['[Content_Types].xml', 'xl/workbook.xml', 'xl/worksheets/sheet1.xml']));
      expect(part(files, 'xl/workbook.xml'), contains('name="Orders"'));
      final sheet = part(files, 'xl/worksheets/sheet1.xml');
      expect(sheet, contains('Orders'));
      expect(sheet, contains('Rahim'));
      expect(sheet, contains('A1'));
    });

    test('Excel keeps amounts as numbers', () {
      final money = ordersBook(scope, PagedRows(rows: [order('A1', total: 1234.5)], total: 1, phoneIncluded: false));
      final files = readZip(encodeBook(money, ExportFormat.xlsx));
      expect(part(files, 'xl/worksheets/sheet1.xml'), contains('<v>1234.5</v>'));
    });

    test('a book with several tables gets several sheets', () {
      final tax = taxBook(
        scope,
        TaxSummary(
          from: scope.from,
          to: scope.to,
          byDay: const [TaxDayRow(date: '2026-12-01', amounts: TaxAmounts(orders: 1, vat: 5))],
        ),
      );
      final files = readZip(encodeBook(tax, ExportFormat.xlsx));
      expect(files.keys, containsAll(['xl/worksheets/sheet1.xml', 'xl/worksheets/sheet2.xml']));
      final workbook = part(files, 'xl/workbook.xml');
      expect(workbook, contains('name="Summary"'));
      expect(workbook, contains('name="By day"'));
    });

    test('a PDF is not made here', () {
      var threw = false;
      try {
        encodeBook(book, ExportFormat.pdf);
      } on ArgumentError {
        threw = true;
      }
      expect(threw, isTrue);
    });
  });

  group('fileSizeText', () {
    test('bytes, kilobytes and megabytes', () {
      expect(fileSizeText(0), '0 B');
      expect(fileSizeText(512), '512 B');
      expect(fileSizeText(1023), '1023 B');
      expect(fileSizeText(1024), '1 KB');
      expect(fileSizeText(15 * 1024 + 200), '15 KB');
      expect(fileSizeText(1536 * 1024), '1.5 MB');
      expect(fileSizeText(12 * 1024 * 1024), '12 MB');
    });
  });
}
