/// What the export centre can download, in which file formats, and the limits. Pure Dart.
library;

import 'dart:math' as math;

import '../reports/report_logic.dart' show periodText, reportFileName;
import 'export_models.dart';
import 'export_progress.dart';
import 'export_table.dart';

/// The rows downloaded in one request. The database allows up to 1000.
const int exportPageSize = 500;

/// The most rows of a ledger one export holds. Beyond this the file says how many are left out.
const int exportMaxRows = 50000;

/// The file formats of an export.
enum ExportFormat {
  csv('csv', 'CSV', 'text/csv', 'Opens in any spreadsheet or accounting program.'),
  xlsx('xlsx', 'Excel', 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet', 'One sheet for each table, with formatted columns.'),
  pdf('pdf', 'PDF', 'application/pdf', 'A printable report. Wide tables show the main columns only.');

  const ExportFormat(this.extension, this.label, this.mimeType, this.hint);

  final String extension;
  final String label;
  final String mimeType;
  final String hint;
}

/// The reports that can be downloaded. [paged] datasets are read from the database a page at a time.
enum ExportDataset {
  orders('orders', 'Orders', 'One row for each order: who, what type, totals, payment and status.', true),
  orderItems('order-items', 'Order items', 'One row for each dish on every order, with options and notes.', true),
  tax('tax-summary', 'Tax and VAT', 'Taxable sales, VAT, service charge, discounts and refunds by day, branch and rate.', false),
  sales('sales', 'Sales', 'Sales by day, order type, source, hour and weekday, against the period before.', false),
  dishes('dishes', 'Dishes', 'Every dish sold with units, revenue, price and its menu group, plus dishes that did not sell.', false),
  payments('payments', 'Payments', 'What was collected and refunded by method and day, and what is unpaid.', false),
  customers('customers', 'Customers', 'New and returning guests, repeat rate and the top guests.', false);

  const ExportDataset(this.fileKind, this.label, this.description, this.paged);

  /// The start of the file name.
  final String fileKind;
  final String label;
  final String description;
  final bool paged;
}

/// Everything one export needs to know.
class ExportRequest {
  const ExportRequest({
    required this.dataset,
    required this.format,
    required this.from,
    required this.to,
    this.branchId,
    this.branchLabel = 'All branches',
    this.currency = 'BDT',
  });

  final ExportDataset dataset;
  final ExportFormat format;

  /// The start (included) and end (excluded) of the period, in local time.
  final DateTime from;
  final DateTime to;

  /// Null means every branch the person can see.
  final String? branchId;
  final String branchLabel;
  final String currency;

  ExportScope get scope => ExportScope(from: from, to: to, branchLabel: branchLabel, currency: currency);

  /// File name without the extension, for example `orders-2026-12-01-to-2026-12-06`.
  String get fileBase => reportFileName(dataset.fileKind, from, to);

  String get fileName => '$fileBase.${format.extension}';
}

/// The period, branch and currency a book is written for.
class ExportScope {
  const ExportScope({required this.from, required this.to, this.branchLabel = 'All branches', this.currency = 'BDT'});

  final DateTime from;
  final DateTime to;
  final String branchLabel;
  final String currency;

  /// "1 Dec to 6 Dec 2026, All branches", shown under the title.
  String get subtitle => '${periodText(from, to)}, $branchLabel';

  String get currencyNote => 'Amounts are in $currency.';
}

/// What a paged download gives back.
class PagedRows<T> {
  const PagedRows({required this.rows, required this.total, required this.phoneIncluded});

  final List<T> rows;

  /// Every row of the period, which is more than [rows] when the download stopped at the limit.
  final int total;
  final bool phoneIncluded;

  bool get truncated => total > rows.length;
}

/// Reads one page: [offset] rows in, at most [limit] rows.
typedef PageFetcher<T> = Future<LedgerPage<T>> Function(int offset, int limit);

/// Downloads a ledger a page at a time until every row is read or [maxRows] is reached. Reports progress
/// and stops between pages when [cancel] is pressed. An empty page ends the loop, so a database that
/// keeps saying "more" cannot make it run forever.
Future<PagedRows<T>> collectPages<T>(
  PageFetcher<T> fetch, {
  int pageSize = exportPageSize,
  int maxRows = exportMaxRows,
  String what = 'rows',
  ExportProgress? onProgress,
  ExportCancelToken? cancel,
}) async {
  assert(pageSize >= 1 && maxRows >= 1);
  final rows = <T>[];
  var total = 0;
  var phone = false;
  while (true) {
    cancel?.check();
    final limit = math.min(pageSize, maxRows - rows.length);
    final page = await fetch(rows.length, limit);
    cancel?.check();
    total = page.totalCount;
    phone = page.phoneIncluded;
    rows.addAll(page.rows);
    final want = math.min(math.max(total, rows.length), maxRows);
    onProgress?.call(want == 0 ? 1.0 : rows.length / want, 'Downloading $what: ${rows.length} of $want');
    if (page.rows.isEmpty || !page.hasMore || rows.length >= maxRows) break;
  }
  return PagedRows<T>(rows: rows, total: math.max(total, rows.length), phoneIncluded: phone);
}

/// "Only the first 50,000 of 73,120 orders are included. Choose a shorter period to get all of them."
String truncationNote(int shown, int total, String what) =>
    'Only the first ${groupedNumber(shown, decimals: 0)} of ${groupedNumber(total, decimals: 0)} $what are included. '
    'Choose a shorter period to get all of them.';
