/// The one shape every export is built from: a book holding one or more tables.
///
/// The same book becomes a CSV file, an Excel workbook (one sheet per table) or a PDF
/// (one section per table). Nothing here depends on Flutter, so all of it is tested directly.
library;

/// How a column is written. Number columns hold `num` (or null for an empty cell); text columns hold `String`.
enum ExportKind { text, integer, money, decimal, percent }

class ExportColumn {
  const ExportColumn(this.title, {this.kind = ExportKind.text, this.width = 14, this.inPdf = true});

  final String title;
  final ExportKind kind;

  /// False keeps the column out of the PDF, which has to fit a landscape page. CSV and Excel always hold it.
  final bool inPdf;

  /// Width in characters. Excel uses it as the column width and the PDF as the weight of the column.
  final double width;

  bool get isNumber => kind != ExportKind.text;
}

class ExportTable {
  const ExportTable({
    required this.name,
    required this.columns,
    required this.rows,
    this.title,
    this.note,
    this.totals,
  });

  /// Short name. Becomes the sheet name, so it is cleaned up by [safeSheetName].
  final String name;

  /// Heading above the table in a PDF, and in a CSV that holds several tables. Falls back to [name].
  final String? title;

  /// One line under the heading, for a caveat.
  final String? note;

  final List<ExportColumn> columns;
  final List<List<Object?>> rows;

  /// An optional last row, drawn bold. Same length as [columns].
  final List<Object?>? totals;

  String get heading => (title ?? name).trim().isEmpty ? name : (title ?? name);

  /// Positions of the columns the PDF shows.
  List<int> get pdfColumns => [
        for (var i = 0; i < columns.length; i++)
          if (columns[i].inPdf) i,
      ];

  /// True when the PDF leaves some columns out.
  bool get pdfIsPartial => pdfColumns.length < columns.length;
}

class ExportBook {
  const ExportBook({
    required this.fileBase,
    required this.title,
    required this.subtitle,
    required this.tables,
    this.notes = const [],
  });

  /// File name without the extension, for example `orders-2026-03-02-to-2026-03-08`.
  final String fileBase;
  final String title;

  /// The period and the branch, shown under the title.
  final String subtitle;
  final List<ExportTable> tables;

  /// Things the person should know, such as "only the first 50,000 rows are included".
  final List<String> notes;

  int get rowCount => tables.fold(0, (sum, t) => sum + t.rows.length);
}

/// A number written with no grouping and at most two decimals, the way a spreadsheet wants it.
String plainNumber(num value) {
  if (value is int) return '$value';
  if (!value.isFinite) return '';
  if (value == value.roundToDouble()) return value.round().toString();
  var text = value.toStringAsFixed(2);
  while (text.endsWith('0')) {
    text = text.substring(0, text.length - 1);
  }
  if (text.endsWith('.')) text = text.substring(0, text.length - 1);
  return text;
}

/// 1234567 becomes 1,234,567 and 1234.5 becomes 1,234.5.
String groupedNumber(num value, {int decimals = 2}) {
  if (!value.isFinite) return '';
  final negative = value < 0;
  final fixed = value.abs().toStringAsFixed(decimals);
  final parts = fixed.split('.');
  final whole = parts.first;
  final buffer = StringBuffer();
  for (var i = 0; i < whole.length; i++) {
    if (i > 0 && (whole.length - i) % 3 == 0) buffer.write(',');
    buffer.write(whole[i]);
  }
  var fraction = parts.length > 1 ? parts[1] : '';
  while (fraction.endsWith('0')) {
    fraction = fraction.substring(0, fraction.length - 1);
  }
  return '${negative ? '-' : ''}$buffer${fraction.isEmpty ? '' : '.$fraction'}';
}

/// The text of one cell as a person reads it (used by the PDF).
String displayCell(ExportColumn column, Object? value) {
  if (value == null) return '';
  if (!column.isNumber) return '$value';
  if (value is! num) return '$value';
  switch (column.kind) {
    case ExportKind.integer:
      return groupedNumber(value, decimals: 0);
    case ExportKind.money:
    case ExportKind.decimal:
      return groupedNumber(value);
    case ExportKind.percent:
      return '${groupedNumber(value, decimals: 1)}%';
    case ExportKind.text:
      return '$value';
  }
}

/// The text of one cell as a file wants it (used by the CSV): numbers plain, text as it is.
String rawCell(ExportColumn column, Object? value) {
  if (value == null) return '';
  if (value is num) return plainNumber(value);
  return '$value';
}

List<String> _rowFor(ExportTable table, List<Object?> row) => [
      for (var i = 0; i < table.columns.length; i++) rawCell(table.columns[i], i < row.length ? row[i] : null),
    ];

/// The CSV rows of a book. One table is written as it is, with no heading, so another program can read it.
/// Several tables are written one after the other, each with a heading row and a blank row between them.
List<List<String>> csvRowsFor(ExportBook book) {
  final rows = <List<String>>[];
  final many = book.tables.length > 1;
  for (var t = 0; t < book.tables.length; t++) {
    final table = book.tables[t];
    if (many) {
      if (t > 0) rows.add(<String>[]);
      rows.add([table.heading]);
    }
    rows.add([for (final c in table.columns) c.title]);
    for (final row in table.rows) {
      rows.add(_rowFor(table, row));
    }
    if (table.totals != null) rows.add(_rowFor(table, table.totals!));
  }
  return rows;
}

/// A name Excel accepts: at most 31 characters, none of `[ ] : * ? / \`, not empty, and not used before
/// (Excel ignores case when it compares sheet names).
String safeSheetName(String name, Set<String> used) {
  var clean = name.replaceAll(RegExp(r'[\[\]:*?/\\]'), ' ').replaceAll(RegExp(r'\s+'), ' ').trim();
  clean = clean.replaceAll(RegExp(r"^'+|'+$"), '').trim();
  if (clean.isEmpty) clean = 'Sheet';
  if (clean.length > 31) clean = clean.substring(0, 31).trim();
  var candidate = clean;
  var n = 2;
  while (used.contains(candidate.toLowerCase())) {
    final suffix = ' $n';
    final base = clean.length + suffix.length > 31 ? clean.substring(0, 31 - suffix.length).trim() : clean;
    candidate = '$base$suffix';
    n++;
  }
  used.add(candidate.toLowerCase());
  return candidate;
}
