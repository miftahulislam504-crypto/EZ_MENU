import 'dart:math' as math;

import 'package:ez_menu/features/exports/export_table.dart';
import 'package:ez_menu/features/exports/report_pdf_layout.dart';
import 'package:flutter_test/flutter_test.dart';

/// A stand-in for the text engine: half the font size per character.
int count(String text, double width, double size, bool bold) {
  if (text.isEmpty) return 1;
  return math.max(1, (text.length * size * 0.5 / width).ceil());
}

ExportTable table(int rows, {String name = 'Orders', List<Object?>? totals, String? note}) => ExportTable(
      name: name,
      note: note,
      columns: const [
        ExportColumn('Order', width: 10),
        ExportColumn('Customer', width: 24),
        ExportColumn('Total', kind: ExportKind.money, width: 12),
      ],
      rows: [
        for (var i = 0; i < rows; i++) ['EZ-$i', 'Customer $i', i * 10.5],
      ],
      totals: totals,
    );

ExportBook book(List<ExportTable> tables, {List<String> notes = const []}) => ExportBook(
      fileBase: 'x',
      title: 'Orders',
      subtitle: 'Period: 2 Mar 2026 to 8 Mar 2026',
      tables: tables,
      notes: notes,
    );

Iterable<PdfBlock> blocksOf(PdfPlan plan, PdfBlockKind kind) =>
    plan.pages.expand((p) => p.blocks).map((p) => p.block).where((b) => b.kind == kind);

void main() {
  group('pdfColumnWidths', () {
    test('shares the width in proportion', () {
      final widths = pdfColumnWidths([10, 20, 10], 400);
      expect(widths, [100, 200, 100]);
    });

    test('always adds up to the available width', () {
      final widths = pdfColumnWidths([1, 30, 2, 50, 3], 778);
      expect(widths.reduce((a, b) => a + b), closeTo(778, 0.001));
    });

    test('keeps narrow columns at the minimum', () {
      final widths = pdfColumnWidths([1, 100], 400, minWidth: 40);
      expect(widths[0], 40);
      expect(widths[1], closeTo(360, 0.001));
    });

    test('shares equally when the minimum cannot be met', () {
      expect(pdfColumnWidths([1, 1, 1, 1], 100, minWidth: 40), [25, 25, 25, 25]);
    });

    test('treats a zero weight as a normal column', () {
      final widths = pdfColumnWidths([0, 0], 200);
      expect(widths, [100, 100]);
    });

    test('is empty for no columns', () {
      expect(pdfColumnWidths([], 200), isEmpty);
    });
  });

  group('planReportPdf', () {
    test('a small table fits on one page', () {
      final plan = planReportPdf(book([table(5, totals: ['Total', null, 105])]), count);
      expect(plan.pages, hasLength(1));
      expect(plan.truncated, isFalse);
      expect(plan.rowsShown, 5);
      expect(plan.rowsTotal, 5);
      final kinds = plan.pages.first.blocks.map((p) => p.block.kind).toList();
      expect(kinds.first, PdfBlockKind.title);
      expect(kinds, contains(PdfBlockKind.heading));
      expect(kinds, contains(PdfBlockKind.header));
      expect(kinds.last, PdfBlockKind.totals);
      expect(blocksOf(plan, PdfBlockKind.row), hasLength(5));
    });

    test('blocks never run below the page bottom', () {
      const spec = PdfPageSpec();
      final plan = planReportPdf(book([table(300)]), count);
      for (final page in plan.pages) {
        for (final placed in page.blocks) {
          expect(placed.y + placed.block.height, lessThanOrEqualTo(spec.bottom + 0.01));
          expect(placed.y, greaterThanOrEqualTo(spec.margin));
        }
      }
    });

    test('a long table runs on to more pages and repeats the column titles', () {
      final plan = planReportPdf(book([table(300)]), count);
      expect(plan.pages.length, greaterThan(1));
      expect(plan.rowsShown, 300);
      for (final page in plan.pages.skip(1)) {
        expect(page.blocks[0].block.kind, PdfBlockKind.continued);
        expect(page.blocks[0].block.text, 'Orders (continued)');
        expect(page.blocks[1].block.kind, PdfBlockKind.header);
      }
    });

    test('blocks follow each other with no overlap', () {
      final plan = planReportPdf(book([table(120), table(30, name: 'More')]), count);
      for (final page in plan.pages) {
        for (var i = 1; i < page.blocks.length; i++) {
          final before = page.blocks[i - 1];
          expect(page.blocks[i].y, greaterThanOrEqualTo(before.y + before.block.height - 0.001));
        }
      }
    });

    test('every second data row is striped', () {
      final plan = planReportPdf(book([table(4)]), count);
      final rows = blocksOf(plan, PdfBlockKind.row).toList();
      expect(rows.map((r) => r.stripe), [false, true, false, true]);
    });

    test('numbers are right aligned and text is not', () {
      final plan = planReportPdf(book([table(2)]), count);
      expect(blocksOf(plan, PdfBlockKind.row).first.numeric, [false, false, true]);
    });

    test('numbers are written the way people read them', () {
      final plan = planReportPdf(book([table(3)]), count);
      expect(blocksOf(plan, PdfBlockKind.row).last.cells, ['EZ-2', 'Customer 2', '21']);
    });

    test('an empty table says so instead of showing nothing', () {
      final plan = planReportPdf(book([table(0)]), count);
      expect(blocksOf(plan, PdfBlockKind.empty), hasLength(1));
      expect(blocksOf(plan, PdfBlockKind.row), isEmpty);
    });

    test('a table that does not fit under the last one starts a new page', () {
      final plan = planReportPdf(book([table(20), table(5, name: 'Second')]), count);
      final second = plan.pages
          .indexWhere((p) => p.blocks.any((b) => b.block.kind == PdfBlockKind.heading && b.block.text == 'Second'));
      expect(second, isNonNegative);
      // Its heading is never the last thing on a page: the column titles and a row come with it.
      final page = plan.pages[second];
      final at = page.blocks.indexWhere((b) => b.block.text == 'Second');
      expect(page.blocks.length, greaterThan(at + 2));
    });

    test('stops at the page limit and says how many rows are in', () {
      final plan = planReportPdf(book([table(2000)]), count, maxPages: 3);
      expect(plan.pages, hasLength(3));
      expect(plan.truncated, isTrue);
      expect(plan.rowsTotal, 2000);
      expect(plan.rowsShown, lessThan(2000));
      expect(plan.rowsShown, blocksOf(plan, PdfBlockKind.row).length);
      expect(plan.truncatedNote, contains('of 2000 rows'));
    });

    test('has no truncated note when everything fits', () {
      expect(planReportPdf(book([table(3)]), count).truncatedNote, isNull);
    });

    test('a table with PDF-only columns says some columns are left out', () {
      final partial = ExportTable(
        name: 'Wide',
        columns: const [
          ExportColumn('A'),
          ExportColumn('B', inPdf: false),
          ExportColumn('C', kind: ExportKind.integer),
        ],
        rows: [
          ['x', 'hidden', 4],
        ],
      );
      final plan = planReportPdf(book([partial]), count);
      expect(blocksOf(plan, PdfBlockKind.note).any((b) => b.text.contains('left out')), isTrue);
      expect(blocksOf(plan, PdfBlockKind.row).first.cells, ['x', '4']);
      expect(blocksOf(plan, PdfBlockKind.header).first.cells, ['A', 'C']);
    });

    test('book notes and table notes become note blocks', () {
      final plan = planReportPdf(book([table(1, note: 'Cancelled orders are included.')], notes: ['Rows were capped.']), count);
      final notes = blocksOf(plan, PdfBlockKind.note).map((b) => b.text).toList();
      expect(notes, containsAll(['Rows were capped.', 'Cancelled orders are included.']));
    });

    test('a long cell makes its row taller', () {
      final tall = ExportTable(
        name: 'Tall',
        columns: const [ExportColumn('Note', width: 10), ExportColumn('Other', width: 100)],
        rows: [
          ['word ' * 60, 'x'],
          ['short', 'x'],
        ],
      );
      final plan = planReportPdf(book([tall]), count);
      final rows = blocksOf(plan, PdfBlockKind.row).toList();
      expect(rows[0].height, greaterThan(rows[1].height));
      // But never taller than the line limit allows.
      expect(rows[0].height, PdfMetrics.maxCellLines * PdfMetrics.lineHeight + PdfMetrics.cellPadY * 2);
    });
  });
}
