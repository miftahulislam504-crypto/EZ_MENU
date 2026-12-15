import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../growth/growth_format.dart' show shortDateTime;
import '../insights/insight_repository.dart';
import '../reports/reports_repository.dart';
import 'export_books.dart';
import 'export_datasets.dart';
import 'export_files.dart';
import 'export_progress.dart';
import 'export_repository.dart';
import 'export_table.dart';
import 'report_pdf.dart';
import 'report_pdf_render.dart';

/// A finished export, ready to save, share or print.
class ExportResult {
  const ExportResult({
    required this.fileName,
    required this.format,
    required this.bytes,
    required this.rows,
    this.notes = const [],
    this.rendered,
  });

  /// With the extension, for example `orders-2026-12-01-to-2026-12-06.xlsx`.
  final String fileName;
  final ExportFormat format;
  final Uint8List bytes;

  /// Data rows in the file, all tables together.
  final int rows;

  /// Things the person should know, such as a limit that was reached.
  final List<String> notes;

  /// The drawn pages of a PDF, which the print dialog needs for the page size.
  final RenderedReport? rendered;

  /// The name without the extension.
  String get baseName => fileName.substring(0, fileName.length - format.extension.length - 1);
}

/// Reads the data of an export, lays it out as a book and writes the file.
///
/// A ledger is read a page at a time, so a long period is not one huge request, and the person can cancel
/// between pages. CSV and Excel hold every row up to the limit; a PDF stops at 80 pages and says so.
class ExportService {
  ExportService(this._exports, this._reports, this._insights);

  final ExportRepository _exports;
  final ReportsRepository _reports;
  final InsightRepository _insights;

  Future<ExportBook> buildBook(
    String businessId,
    ExportRequest r, {
    ExportProgress? onProgress,
    ExportCancelToken? cancel,
    double downloadEnd = 0.9,
  }) async {
    final scope = r.scope;
    final progress = sliceProgress(onProgress, 0, downloadEnd);
    final branch = r.branchId;

    Future<T> single<T>(Future<T> Function() read) async {
      progress(0, 'Reading the numbers');
      cancel?.check();
      final value = await read();
      cancel?.check();
      progress(1, 'Reading the numbers');
      return value;
    }

    switch (r.dataset) {
      case ExportDataset.orders:
        final data = await collectPages(
          (offset, limit) => _exports.ordersPage(businessId, branch, r.from, r.to, offset, limit),
          what: 'orders',
          onProgress: progress,
          cancel: cancel,
        );
        return ordersBook(scope, data);
      case ExportDataset.orderItems:
        final data = await collectPages(
          (offset, limit) => _exports.linesPage(businessId, branch, r.from, r.to, offset, limit),
          what: 'order items',
          onProgress: progress,
          cancel: cancel,
        );
        return linesBook(scope, data);
      case ExportDataset.tax:
        return taxBook(scope, await single(() => _exports.taxSummary(businessId, branch, r.from, r.to)));
      case ExportDataset.sales:
        return salesBook(scope, await single(() => _reports.overview(businessId, branch, r.from, r.to)));
      case ExportDataset.dishes:
        return dishesBook(scope, await single(() => _insights.menuEngineering(businessId, branch, r.from, r.to)));
      case ExportDataset.payments:
        return paymentsBook(scope, await single(() => _reports.payments(businessId, branch, r.from, r.to)));
      case ExportDataset.customers:
        return customersBook(scope, await single(() => _reports.customers(businessId, branch, r.from, r.to)));
    }
  }

  /// Reads the data and writes the file. Throws [ExportCancelled] when [cancel] is pressed.
  Future<ExportResult> run(
    String businessId,
    ExportRequest r, {
    ExportProgress? onProgress,
    ExportCancelToken? cancel,
  }) async {
    final isPdf = r.format == ExportFormat.pdf;
    final book = await buildBook(
      businessId,
      r,
      onProgress: onProgress,
      cancel: cancel,
      downloadEnd: isPdf ? 0.4 : 0.9,
    );
    cancel?.check();

    if (!isPdf) {
      onProgress?.call(0.95, 'Writing the ${r.format.label} file');
      final bytes = encodeBook(book, r.format);
      onProgress?.call(1, 'Done');
      return ExportResult(fileName: r.fileName, format: r.format, bytes: bytes, rows: book.rowCount, notes: book.notes);
    }

    final rendered = await renderReportPages(
      book,
      generatedText: 'Created ${shortDateTime(DateTime.now())}',
      onProgress: sliceProgress(onProgress, 0.4, 0.95),
      cancel: cancel,
    );
    cancel?.check();
    onProgress?.call(0.97, 'Putting the pages in a PDF');
    final bytes = await buildReportPdf(rendered, title: book.title);
    onProgress?.call(1, 'Done');
    return ExportResult(
      fileName: r.fileName,
      format: r.format,
      bytes: bytes,
      rows: book.rowCount,
      notes: [
        ...book.notes,
        if (rendered.truncated) 'This PDF shows ${rendered.rowsShown} of ${rendered.rowsTotal} rows. Download Excel or CSV for every row.',
        if (book.tables.any((t) => t.pdfIsPartial)) 'Wide tables show their main columns in the PDF. Excel and CSV hold every column.',
      ],
      rendered: rendered,
    );
  }
}

final exportServiceProvider = Provider<ExportService>(
  (ref) => ExportService(
    ref.watch(exportRepositoryProvider),
    ref.watch(reportsRepositoryProvider),
    ref.watch(insightRepositoryProvider),
  ),
);
