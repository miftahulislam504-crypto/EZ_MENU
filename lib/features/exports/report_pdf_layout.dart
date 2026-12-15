/// Decides what goes on which page of a report PDF. Pure Dart: the one thing it cannot know is how many
/// lines a piece of text needs, so the caller passes a [LineCounter]. The real one measures with the
/// Flutter text engine (so Bangla is right); the tests pass a simple stand-in.
library;

import 'export_table.dart';

/// Page sizes are in points (1/72 inch). The default is A4 landscape.
class PdfPageSpec {
  const PdfPageSpec({
    this.width = 842,
    this.height = 595,
    this.margin = 30,
    this.footerHeight = 22,
  });

  final double width;
  final double height;
  final double margin;

  /// Room kept free under the content for the page footer.
  final double footerHeight;

  double get contentWidth => width - margin * 2;

  /// The lowest point a block may reach.
  double get bottom => height - margin - footerHeight;
}

/// Sizes shared by the layout and the painter, so what is measured is what is drawn.
class PdfMetrics {
  const PdfMetrics._();

  static const double titleSize = 21;
  static const double subtitleSize = 10.5;
  static const double headingSize = 12.5;
  static const double noteSize = 8.5;
  static const double headerSize = 8.5;
  static const double bodySize = 8.5;
  static const double lineHeight = 11;
  static const double noteLineHeight = 11.5;
  static const double cellPadX = 5;
  static const double cellPadY = 3.5;
  static const int maxCellLines = 3;
  static const int maxHeaderLines = 2;
  static const double minColumnWidth = 36;
  static const double headingHeight = 24;
  static const double continuedHeight = 18;
  static const double gapHeight = 16;
  static const double emptyHeight = 28;
}

/// How many lines [text] takes when drawn [width] points wide at [fontSize]. Always at least 1.
typedef LineCounter = int Function(String text, double width, double fontSize, bool bold);

enum PdfBlockKind { title, note, heading, continued, header, row, totals, empty }

class PdfBlock {
  const PdfBlock({
    required this.kind,
    required this.height,
    this.text = '',
    this.detail,
    this.cells = const [],
    this.widths = const [],
    this.numeric = const [],
    this.stripe = false,
  });

  final PdfBlockKind kind;
  final double height;

  /// The title, heading, note or empty message.
  final String text;

  /// The subtitle of the title block.
  final String? detail;

  /// Cell texts of a header, row or totals block.
  final List<String> cells;

  /// Width of each cell in points. Same length as [cells].
  final List<double> widths;

  /// True for a cell that is right aligned.
  final List<bool> numeric;

  /// Every second data row is tinted.
  final bool stripe;
}

class PdfPlaced {
  const PdfPlaced(this.block, this.y);

  final PdfBlock block;
  final double y;
}

class PdfPage {
  const PdfPage(this.blocks);

  final List<PdfPlaced> blocks;
}

class PdfPlan {
  const PdfPlan({
    required this.pages,
    required this.truncated,
    required this.rowsShown,
    required this.rowsTotal,
  });

  final List<PdfPage> pages;

  /// True when the page limit was reached and some rows are not in the PDF.
  final bool truncated;
  final int rowsShown;
  final int rowsTotal;

  String? get truncatedNote => truncated
      ? 'This PDF shows $rowsShown of $rowsTotal rows. Download Excel or CSV for every row.'
      : null;
}

/// Widths for columns that share [available] points in proportion to [weights], none narrower than
/// [minWidth]. The result adds up to [available].
List<double> pdfColumnWidths(
  List<double> weights,
  double available, {
  double minWidth = PdfMetrics.minColumnWidth,
}) {
  final n = weights.length;
  if (n == 0) return <double>[];
  if (minWidth * n >= available) return List<double>.filled(n, available / n);
  final safe = [for (final w in weights) w.isFinite && w > 0 ? w : 1.0];
  final fixed = List<bool>.filled(n, false);
  final result = List<double>.filled(n, 0);
  while (true) {
    var left = available;
    var weightSum = 0.0;
    for (var i = 0; i < n; i++) {
      if (fixed[i]) {
        left -= minWidth;
      } else {
        weightSum += safe[i];
      }
    }
    var changed = false;
    for (var i = 0; i < n; i++) {
      if (fixed[i]) continue;
      result[i] = left * safe[i] / weightSum;
      if (result[i] < minWidth) {
        fixed[i] = true;
        changed = true;
      }
    }
    if (!changed) break;
  }
  for (var i = 0; i < n; i++) {
    if (fixed[i]) result[i] = minWidth;
  }
  return result;
}

int _clampLines(int lines, int max) => lines < 1 ? 1 : (lines > max ? max : lines);

/// Lays the whole book out. At most [maxPages] pages are made; when more would be needed the plan says
/// [PdfPlan.truncated] and stops, so a huge ledger cannot produce a file nobody can open.
PdfPlan planReportPdf(
  ExportBook book,
  LineCounter lines, {
  PdfPageSpec spec = const PdfPageSpec(),
  int maxPages = 80,
}) {
  final pages = <List<PdfPlaced>>[<PdfPlaced>[]];
  var y = spec.margin;
  var shown = 0;
  var total = 0;
  var truncated = false;
  for (final table in book.tables) {
    total += table.rows.length;
  }

  bool fits(double height) => y + height <= spec.bottom + 0.001;

  /// Starts a new page. False when the page limit is reached.
  bool newPage() {
    if (pages.length >= maxPages) {
      truncated = true;
      return false;
    }
    pages.add(<PdfPlaced>[]);
    y = spec.margin;
    return true;
  }

  void put(PdfBlock block) {
    pages.last.add(PdfPlaced(block, y));
    y += block.height;
  }

  PdfBlock noteBlock(String text, PdfBlockKind kind) {
    final count = _clampLines(lines(text, spec.contentWidth, PdfMetrics.noteSize, false), 4);
    return PdfBlock(kind: kind, text: text, height: count * PdfMetrics.noteLineHeight + 4);
  }

  // Title block and the notes about the whole book.
  {
    final subtitle = book.subtitle.trim();
    final subtitleLines =
        subtitle.isEmpty ? 0 : _clampLines(lines(subtitle, spec.contentWidth, PdfMetrics.subtitleSize, false), 3);
    put(
      PdfBlock(
        kind: PdfBlockKind.title,
        text: book.title,
        detail: subtitle.isEmpty ? null : subtitle,
        height: 34 + subtitleLines * 14 + 10,
      ),
    );
    for (final note in book.notes) {
      if (note.trim().isEmpty) continue;
      put(noteBlock(note.trim(), PdfBlockKind.note));
    }
    y += 6;
  }

  for (var t = 0; t < book.tables.length && !truncated; t++) {
    final table = book.tables[t];
    var shownColumns = table.pdfColumns;
    if (shownColumns.isEmpty) shownColumns = [for (var i = 0; i < table.columns.length; i++) i];
    final columns = [for (final i in shownColumns) table.columns[i]];
    final widths = pdfColumnWidths([for (final c in columns) c.width], spec.contentWidth);
    final numeric = [for (final c in columns) c.isNumber];
    final textWidths = [for (final w in widths) w - PdfMetrics.cellPadX * 2];

    PdfBlock cellsBlock(PdfBlockKind kind, List<String> cells, {bool stripe = false}) {
      final bold = kind == PdfBlockKind.header || kind == PdfBlockKind.totals;
      final size = kind == PdfBlockKind.header ? PdfMetrics.headerSize : PdfMetrics.bodySize;
      final limit = kind == PdfBlockKind.header ? PdfMetrics.maxHeaderLines : PdfMetrics.maxCellLines;
      var most = 1;
      for (var i = 0; i < cells.length; i++) {
        if (cells[i].isEmpty) continue;
        final count = _clampLines(lines(cells[i], textWidths[i], size, bold), limit);
        if (count > most) most = count;
      }
      return PdfBlock(
        kind: kind,
        cells: cells,
        widths: widths,
        numeric: numeric,
        stripe: stripe,
        height: most * PdfMetrics.lineHeight + PdfMetrics.cellPadY * 2,
      );
    }

    List<String> textRow(List<Object?> row) => [
          for (var i = 0; i < shownColumns.length; i++)
            displayCell(columns[i], shownColumns[i] < row.length ? row[shownColumns[i]] : null),
        ];

    final headerBlock = cellsBlock(PdfBlockKind.header, [for (final c in columns) c.title]);
    final headBlocks = <PdfBlock>[
      PdfBlock(kind: PdfBlockKind.heading, text: table.heading, height: PdfMetrics.headingHeight),
      if (table.note != null && table.note!.trim().isNotEmpty) noteBlock(table.note!.trim(), PdfBlockKind.note),
      if (table.pdfIsPartial)
        noteBlock(
          'Some columns are left out of this PDF to fit the page. Excel and CSV hold every column.',
          PdfBlockKind.note,
        ),
    ];

    final PdfBlock firstBody = table.rows.isEmpty
        ? const PdfBlock(
            kind: PdfBlockKind.empty,
            text: 'No rows for this period.',
            height: PdfMetrics.emptyHeight,
          )
        : cellsBlock(PdfBlockKind.row, textRow(table.rows.first));

    // The heading, the column titles and the first row always sit together.
    var needed = headerBlock.height + firstBody.height;
    for (final b in headBlocks) {
      needed += b.height;
    }
    if (!fits(needed) && y > spec.margin + 0.5) {
      if (!newPage()) break;
    }
    for (final b in headBlocks) {
      put(b);
    }
    put(headerBlock);

    if (table.rows.isEmpty) {
      put(firstBody);
    } else {
      for (var r = 0; r < table.rows.length; r++) {
        final block = cellsBlock(PdfBlockKind.row, textRow(table.rows[r]), stripe: r.isOdd);
        if (!fits(block.height)) {
          if (!newPage()) break;
          put(
            PdfBlock(
              kind: PdfBlockKind.continued,
              text: '${table.heading} (continued)',
              height: PdfMetrics.continuedHeight,
            ),
          );
          put(headerBlock);
        }
        put(block);
        shown++;
      }
      if (truncated) break;
    }

    final totals = table.totals;
    if (totals != null) {
      final row = cellsBlock(
        PdfBlockKind.totals,
        [
          for (var i = 0; i < shownColumns.length; i++)
            displayCell(columns[i], shownColumns[i] < totals.length ? totals[shownColumns[i]] : null),
        ],
      );
      if (!fits(row.height)) {
        if (!newPage()) break;
        put(
          PdfBlock(
            kind: PdfBlockKind.continued,
            text: '${table.heading} (continued)',
            height: PdfMetrics.continuedHeight,
          ),
        );
        put(headerBlock);
      }
      put(row);
    }

    y += PdfMetrics.gapHeight;
  }

  return PdfPlan(
    pages: [for (final blocks in pages) PdfPage(blocks)],
    truncated: truncated,
    rowsShown: shown,
    rowsTotal: total,
  );
}
