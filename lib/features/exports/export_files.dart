/// Turns a book into the bytes of a CSV file or an Excel workbook. The PDF needs the Flutter engine to
/// draw Bangla correctly, so it is made in `export_service.dart`. Pure Dart, tested directly.
library;

import 'dart:convert';
import 'dart:typed_data';

import '../../core/logic/csv_codec.dart';
import 'export_datasets.dart';
import 'export_table.dart';
import 'xlsx_writer.dart';

/// CSV with a byte order mark, so Excel reads Bangla names correctly, and text that starts like a formula
/// is made safe.
Uint8List encodeCsvBook(ExportBook book) {
  final text = CsvCodec.encode(csvRowsFor(book), bom: true);
  return Uint8List.fromList(utf8.encode(text));
}

/// The bytes of a CSV or Excel file. Throws for [ExportFormat.pdf].
Uint8List encodeBook(ExportBook book, ExportFormat format, {DateTime? created}) {
  switch (format) {
    case ExportFormat.csv:
      return encodeCsvBook(book);
    case ExportFormat.xlsx:
      return buildXlsxForBook(book, created: created);
    case ExportFormat.pdf:
      throw ArgumentError('A PDF is drawn by the export service, not encoded here.');
  }
}

/// "12 KB" or "1.4 MB", for showing how big a file is.
String fileSizeText(int bytes) {
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).round()} KB';
  final mb = bytes / (1024 * 1024);
  return '${mb.toStringAsFixed(mb >= 10 ? 0 : 1)} MB';
}
