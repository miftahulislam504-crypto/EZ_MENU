import 'package:ez_menu/features/exports/export_datasets.dart';
import 'package:ez_menu/features/exports/export_models.dart';
import 'package:ez_menu/features/exports/export_progress.dart';
import 'package:flutter_test/flutter_test.dart';

/// A fake database of [total] numbered rows. It records every request, so a test can see which pages
/// were asked for.
class FakeLedger {
  FakeLedger(this.total, {this.phone = true, this.alwaysMore = false, this.shortPages = false});

  final int total;
  final bool phone;

  /// Says "has more" even after the last row, like a broken server would.
  final bool alwaysMore;

  /// Returns half of what was asked for, like a server that caps its page size.
  final bool shortPages;
  final List<({int offset, int limit})> calls = [];

  Future<LedgerPage<int>> fetch(int offset, int limit) async {
    calls.add((offset: offset, limit: limit));
    var count = limit;
    if (shortPages) count = (limit / 2).ceil();
    final end = (offset + count).clamp(0, total);
    final rows = [for (var i = offset; i < end; i++) i];
    return LedgerPage<int>(
      rows: rows,
      totalCount: total,
      limit: limit,
      offset: offset,
      hasMore: alwaysMore || end < total,
      phoneIncluded: phone,
    );
  }
}

void main() {
  group('collectPages', () {
    test('reads one page when everything fits', () async {
      final ledger = FakeLedger(120);
      final r = await collectPages<int>(ledger.fetch, pageSize: 500);
      expect(r.rows.length, 120);
      expect(r.total, 120);
      expect(r.truncated, isFalse);
      expect(ledger.calls.length, 1);
      expect(ledger.calls.single.offset, 0);
      expect(ledger.calls.single.limit, 500);
    });

    test('reads several pages in order, each starting where the last one ended', () async {
      final ledger = FakeLedger(1203);
      final r = await collectPages<int>(ledger.fetch, pageSize: 500);
      expect(r.rows.length, 1203);
      expect(r.rows.first, 0);
      expect(r.rows.last, 1202);
      expect(r.rows, [for (var i = 0; i < 1203; i++) i]);
      expect(ledger.calls.map((c) => c.offset), [0, 500, 1000]);
      expect(r.truncated, isFalse);
    });

    test('an exact multiple of the page size needs no extra request', () async {
      final ledger = FakeLedger(1000);
      final r = await collectPages<int>(ledger.fetch, pageSize: 500);
      expect(r.rows.length, 1000);
      expect(ledger.calls.length, 2);
    });

    test('nothing to read gives an empty result', () async {
      final ledger = FakeLedger(0);
      final r = await collectPages<int>(ledger.fetch);
      expect(r.rows, isEmpty);
      expect(r.total, 0);
      expect(r.truncated, isFalse);
      expect(ledger.calls.length, 1);
    });

    test('stops at the limit and says how many were left out', () async {
      final ledger = FakeLedger(2600);
      final r = await collectPages<int>(ledger.fetch, pageSize: 500, maxRows: 1200);
      expect(r.rows.length, 1200);
      expect(r.total, 2600);
      expect(r.truncated, isTrue);
      // The last page asks for only what is still wanted.
      expect(ledger.calls.map((c) => c.limit), [500, 500, 200]);
    });

    test('a limit that matches the total is not a truncation', () async {
      final ledger = FakeLedger(1000);
      final r = await collectPages<int>(ledger.fetch, pageSize: 500, maxRows: 1000);
      expect(r.rows.length, 1000);
      expect(r.truncated, isFalse);
    });

    test('an empty page ends the loop even when the server keeps saying there is more', () async {
      final ledger = FakeLedger(30, alwaysMore: true);
      final r = await collectPages<int>(ledger.fetch, pageSize: 10, maxRows: 1000);
      expect(r.rows.length, 30);
      expect(ledger.calls.length, 4);
    });

    test('a server that returns fewer rows than asked still gets read to the end', () async {
      final ledger = FakeLedger(100, shortPages: true);
      final r = await collectPages<int>(ledger.fetch, pageSize: 40);
      expect(r.rows.length, 100);
      expect(r.rows, [for (var i = 0; i < 100; i++) i]);
    });

    test('remembers whether phone numbers were included', () async {
      expect((await collectPages<int>(FakeLedger(5, phone: true).fetch)).phoneIncluded, isTrue);
      expect((await collectPages<int>(FakeLedger(5, phone: false).fetch)).phoneIncluded, isFalse);
    });

    test('reports progress that never goes backwards and ends at 1', () async {
      final ledger = FakeLedger(1203);
      final fractions = <double>[];
      final labels = <String>[];
      await collectPages<int>(
        ledger.fetch,
        pageSize: 500,
        what: 'orders',
        onProgress: (f, l) {
          fractions.add(f);
          labels.add(l);
        },
      );
      expect(fractions.length, 3);
      for (var i = 1; i < fractions.length; i++) {
        expect(fractions[i] >= fractions[i - 1], isTrue);
      }
      expect(fractions.last, 1.0);
      expect(labels.first, 'Downloading orders: 500 of 1203');
      expect(labels.last, 'Downloading orders: 1203 of 1203');
    });

    test('progress counts against the limit when the ledger is bigger', () async {
      final ledger = FakeLedger(5000);
      final labels = <String>[];
      await collectPages<int>(ledger.fetch, pageSize: 500, maxRows: 1000, what: 'orders', onProgress: (f, l) => labels.add(l));
      expect(labels.last, 'Downloading orders: 1000 of 1000');
    });

    test('stops before the first request when already cancelled', () async {
      final ledger = FakeLedger(100);
      final token = ExportCancelToken()..cancel();
      var cancelled = false;
      try {
        await collectPages<int>(ledger.fetch, cancel: token);
      } on ExportCancelled {
        cancelled = true;
      }
      expect(cancelled, isTrue);
      expect(ledger.calls, isEmpty);
    });

    test('stops between pages when cancelled part way', () async {
      final ledger = FakeLedger(5000);
      final token = ExportCancelToken();
      var cancelled = false;
      try {
        await collectPages<int>(
          ledger.fetch,
          pageSize: 500,
          cancel: token,
          onProgress: (f, l) {
            if (ledger.calls.length == 2) token.cancel();
          },
        );
      } on ExportCancelled {
        cancelled = true;
      }
      expect(cancelled, isTrue);
      expect(ledger.calls.length, 2);
    });

    test('a failed request passes its error on', () async {
      Future<LedgerPage<int>> broken(int offset, int limit) async => throw StateError('network down');
      var message = '';
      try {
        await collectPages<int>(broken);
      } on StateError catch (e) {
        message = e.message;
      }
      expect(message, 'network down');
    });
  });

  group('PagedRows', () {
    test('is truncated only when the total is bigger than what was read', () {
      expect(const PagedRows<int>(rows: [1, 2], total: 2, phoneIncluded: true).truncated, isFalse);
      expect(const PagedRows<int>(rows: [1, 2], total: 9, phoneIncluded: true).truncated, isTrue);
    });
  });

  group('truncationNote', () {
    test('groups the numbers and names what is left out', () {
      expect(
        truncationNote(50000, 73120, 'orders'),
        'Only the first 50,000 of 73,120 orders are included. Choose a shorter period to get all of them.',
      );
    });
  });

  group('limits', () {
    test('a page is within what the database allows and the cap is a whole number of pages', () {
      expect(exportPageSize <= 1000, isTrue);
      expect(exportPageSize >= 1, isTrue);
      expect(exportMaxRows % exportPageSize, 0);
    });
  });

  group('ExportFormat', () {
    test('each format has an extension, a label and a mime type', () {
      expect(ExportFormat.values.map((f) => f.extension), ['csv', 'xlsx', 'pdf']);
      expect(ExportFormat.csv.mimeType, 'text/csv');
      expect(ExportFormat.pdf.mimeType, 'application/pdf');
      expect(ExportFormat.xlsx.mimeType, contains('spreadsheetml'));
      for (final f in ExportFormat.values) {
        expect(f.label, isNotEmpty);
        expect(f.hint, isNotEmpty);
      }
    });
  });

  group('ExportDataset', () {
    test('has a label, a description and a unique file kind each', () {
      final kinds = ExportDataset.values.map((d) => d.fileKind).toSet();
      expect(kinds.length, ExportDataset.values.length);
      for (final d in ExportDataset.values) {
        expect(d.label, isNotEmpty);
        expect(d.description, isNotEmpty);
      }
    });

    test('only the two ledgers are read a page at a time', () {
      expect(ExportDataset.values.where((d) => d.paged), [ExportDataset.orders, ExportDataset.orderItems]);
    });

    test('covers every export the plan lists', () {
      expect(
        ExportDataset.values.map((d) => d.label),
        ['Orders', 'Order items', 'Tax and VAT', 'Sales', 'Dishes', 'Payments', 'Customers'],
      );
    });
  });

  group('ExportRequest and ExportScope', () {
    final request = ExportRequest(
      dataset: ExportDataset.orders,
      format: ExportFormat.xlsx,
      from: DateTime(2026, 12, 1),
      to: DateTime(2026, 12, 7),
      branchLabel: 'Gulshan',
      currency: 'BDT',
    );

    test('names the file after the dataset and the period', () {
      expect(request.fileBase, 'orders-2026-12-01-to-2026-12-06');
      expect(request.fileName, 'orders-2026-12-01-to-2026-12-06.xlsx');
    });

    test('order items use their own file kind', () {
      final r = ExportRequest(dataset: ExportDataset.orderItems, format: ExportFormat.csv, from: DateTime(2026, 12, 6), to: DateTime(2026, 12, 7));
      expect(r.fileName, 'order-items-2026-12-06-to-2026-12-06.csv');
    });

    test('the scope carries the period, the branch and the currency', () {
      final scope = request.scope;
      expect(scope.subtitle, '1 Dec to 6 Dec 2026, Gulshan');
      expect(scope.currencyNote, 'Amounts are in BDT.');
      expect(request.branchId, isNull);
    });

    test('one day reads as one date', () {
      final scope = ExportScope(from: DateTime(2026, 12, 6), to: DateTime(2026, 12, 7));
      expect(scope.subtitle, '6 Dec 2026, All branches');
      expect(scope.currencyNote, 'Amounts are in BDT.');
    });
  });
}
