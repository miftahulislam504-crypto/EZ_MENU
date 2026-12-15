/// Turns downloaded data into an [ExportBook]: the one shape that becomes a CSV file, an Excel workbook or a
/// PDF. Pure Dart, tested directly.
///
/// Amounts are plain numbers with no currency sign so a spreadsheet can add them up; the currency is named
/// in a note. Column titles are in English, the names inside (dishes, guests) are as the restaurant wrote
/// them.
library;

import '../growth/growth_format.dart' show humanize, plural;
import '../insights/insight_logic.dart' show dishGroupLabel, engineeringCaveat;
import '../insights/insight_models.dart';
import '../reports/report_logic.dart' show hourLabel, orderSourceLabel, orderTypeLabel, paymentMethodLabel, reportFileName, weekdayName;
import '../reports/report_models.dart';
import 'export_datasets.dart';
import 'export_models.dart';
import 'export_table.dart';

String _base(ExportDataset dataset, ExportScope scope) => reportFileName(dataset.fileKind, scope.from, scope.to);

/// A column and how to read its value from a row.
class _Col<T> {
  const _Col(this.column, this.value);

  final ExportColumn column;
  final Object? Function(T row) value;
}

ExportTable _tableOf<T>(
  String name,
  List<_Col<T>> cols,
  List<T> rows, {
  String? title,
  String? note,
  List<Object?>? totals,
}) {
  return ExportTable(
    name: name,
    title: title,
    note: note,
    columns: [for (final c in cols) c.column],
    rows: [
      for (final r in rows) [for (final c in cols) c.value(r)],
    ],
    totals: totals,
  );
}

double _sum<T>(Iterable<T> rows, num Function(T) pick) => rows.fold<double>(0, (a, r) => a + pick(r));

/// "cash, bkash" as "Cash, bKash".
String methodsText(String raw) {
  final parts = [for (final p in raw.split(',')) if (p.trim().isNotEmpty) paymentMethodLabel(p.trim())];
  return parts.join(', ');
}

// ---- orders ledger ----------------------------------------------------------------------------

ExportBook ordersBook(ExportScope scope, PagedRows<OrderLedgerRow> data) {
  const money = ExportKind.money;
  final cols = <_Col<OrderLedgerRow>>[
    _Col(const ExportColumn('Order', width: 10), (r) => r.orderNo),
    _Col(const ExportColumn('Date', width: 11), (r) => r.localDate),
    _Col(const ExportColumn('Time', width: 7), (r) => r.localTime),
    _Col(const ExportColumn('Branch', width: 14), (r) => r.branchName),
    _Col(const ExportColumn('Type', width: 10), (r) => orderTypeLabel(r.orderType)),
    _Col(const ExportColumn('Source', width: 13, inPdf: false), (r) => orderSourceLabel(r.source)),
    _Col(const ExportColumn('Status', width: 12), (r) => humanize(r.status)),
    _Col(const ExportColumn('Table', width: 9, inPdf: false), (r) => r.tableName ?? ''),
    _Col(const ExportColumn('Customer', width: 16), (r) => r.customerName ?? ''),
    if (data.phoneIncluded) _Col(const ExportColumn('Phone', width: 14, inPdf: false), (r) => r.customerPhone ?? ''),
    _Col(const ExportColumn('Subtotal', kind: money, width: 11, inPdf: false), (r) => r.subtotal),
    _Col(const ExportColumn('Discounts', kind: money, width: 10), (r) => r.discountTotal),
    _Col(const ExportColumn('Delivery charge', kind: money, width: 10, inPdf: false), (r) => r.deliveryCharge),
    _Col(const ExportColumn('Service charge', kind: money, width: 10, inPdf: false), (r) => r.serviceCharge),
    _Col(const ExportColumn('Tax name', width: 9, inPdf: false), (r) => r.taxLabel ?? ''),
    _Col(const ExportColumn('Tax', kind: money, width: 9), (r) => r.taxTotal),
    _Col(const ExportColumn('Total', kind: money, width: 11), (r) => r.total),
    _Col(const ExportColumn('Paid', kind: money, width: 11), (r) => r.amountPaid),
    _Col(const ExportColumn('Refunded', kind: money, width: 10, inPdf: false), (r) => r.amountRefunded),
    _Col(const ExportColumn('Payment status', width: 14, inPdf: false), (r) => humanize(r.paymentStatus)),
    _Col(const ExportColumn('Payment methods', width: 16), (r) => methodsText(r.paymentMethods)),
    _Col(const ExportColumn('Payment reference', width: 20, inPdf: false), (r) => r.gatewayRefs),
    _Col(const ExportColumn('Cashier', width: 14, inPdf: false), (r) => r.cashier),
    _Col(const ExportColumn('Cancel reason', width: 24, inPdf: false), (r) => r.cancelReason ?? ''),
  ];
  return ExportBook(
    fileBase: _base(ExportDataset.orders, scope),
    title: 'Orders',
    subtitle: scope.subtitle,
    tables: [
      _tableOf(
        'Orders',
        cols,
        data.rows,
        note: 'Cancelled and rejected orders are listed with their status, so add up only the orders you count as sales.',
      ),
    ],
    notes: [
      scope.currencyNote,
      if (data.truncated) truncationNote(data.rows.length, data.total, 'orders'),
      if (!data.phoneIncluded) 'Customer phone numbers are left out because your role cannot see customer contacts.',
    ],
  );
}

// ---- order lines ledger -----------------------------------------------------------------------

ExportBook linesBook(ExportScope scope, PagedRows<LineLedgerRow> data) {
  const money = ExportKind.money;
  final cols = <_Col<LineLedgerRow>>[
    _Col(const ExportColumn('Order', width: 10), (r) => r.orderNo),
    _Col(const ExportColumn('Date', width: 11), (r) => r.localDate),
    _Col(const ExportColumn('Time', width: 7, inPdf: false), (r) => r.localTime),
    _Col(const ExportColumn('Branch', width: 14), (r) => r.branchNameEn ?? ''),
    _Col(const ExportColumn('Status', width: 12), (r) => humanize(r.status)),
    _Col(const ExportColumn('Line', kind: ExportKind.integer, width: 6, inPdf: false), (r) => r.lineNo),
    _Col(const ExportColumn('Dish', width: 24), (r) => r.dish),
    _Col(const ExportColumn('Options', width: 26), (r) => r.optionsText),
    _Col(const ExportColumn('Quantity', kind: ExportKind.integer, width: 9), (r) => r.quantity),
    _Col(const ExportColumn('Unit price', kind: money, width: 11), (r) => r.unitPrice),
    _Col(const ExportColumn('Line total', kind: money, width: 11), (r) => r.lineTotal),
    _Col(const ExportColumn('Note', width: 24, inPdf: false), (r) => r.note ?? ''),
    _Col(const ExportColumn('Combo', width: 18, inPdf: false), (r) => r.comboName ?? ''),
    _Col(const ExportColumn('Voided', width: 8, inPdf: false), (r) => r.isVoided ? 'Yes' : ''),
  ];
  return ExportBook(
    fileBase: _base(ExportDataset.orderItems, scope),
    title: 'Order items',
    subtitle: scope.subtitle,
    tables: [
      _tableOf(
        'Order items',
        cols,
        data.rows,
        note: 'Voided lines are marked Yes in the Voided column.',
      ),
    ],
    notes: [
      scope.currencyNote,
      if (data.truncated) truncationNote(data.rows.length, data.total, 'order items'),
    ],
  );
}

// ---- tax summary ------------------------------------------------------------------------------

/// What an order type's tax mode means, in words.
String taxModeLabel(String mode) => mode == 'inclusive' ? 'Included in prices' : 'Added to prices';

ExportBook taxBook(ExportScope scope, TaxSummary s) {
  const money = ExportKind.money;
  const whole = ExportKind.integer;
  final t = s.totals;
  final a = t.amounts;

  final summaryRows = <List<Object?>>[
    ['Dishes before discounts', t.subtotal],
    ['Discounts', a.discounts],
    ['Service charge', a.serviceCharge],
    ['Taxable sales', a.taxableSales],
    ['VAT', a.vat],
    ['Delivery charge', a.delivery],
    ['Total sales', a.sales],
    ['Refunded', a.refunded],
    ['Net after refunds', t.netAfterRefunds],
    ['Net after refunds, without VAT', t.netExclVat],
  ];

  List<_Col<TaxDayRow>> dayCols() => [
        _Col(const ExportColumn('Date', width: 12), (r) => r.date),
        _Col(const ExportColumn('Orders', kind: whole, width: 9), (r) => r.amounts.orders),
        _Col(const ExportColumn('Taxable sales', kind: money, width: 14), (r) => r.amounts.taxableSales),
        _Col(const ExportColumn('VAT', kind: money, width: 12), (r) => r.amounts.vat),
        _Col(const ExportColumn('Service charge', kind: money, width: 13), (r) => r.amounts.serviceCharge),
        _Col(const ExportColumn('Discounts', kind: money, width: 12), (r) => r.amounts.discounts),
        _Col(const ExportColumn('Delivery charge', kind: money, width: 13), (r) => r.amounts.delivery),
        _Col(const ExportColumn('Total sales', kind: money, width: 13), (r) => r.amounts.sales),
        _Col(const ExportColumn('Refunded', kind: money, width: 12), (r) => r.amounts.refunded),
      ];

  List<Object?> totalsFor(String label, Iterable<TaxAmounts> rows) => [
        label,
        rows.fold<int>(0, (n, r) => n + r.orders),
        _sum(rows, (r) => r.taxableSales),
        _sum(rows, (r) => r.vat),
        _sum(rows, (r) => r.serviceCharge),
        _sum(rows, (r) => r.discounts),
        _sum(rows, (r) => r.delivery),
        _sum(rows, (r) => r.sales),
        _sum(rows, (r) => r.refunded),
      ];

  final branchCols = <_Col<TaxBranchRow>>[
    _Col(const ExportColumn('Branch', width: 18), (r) => r.name),
    for (final c in dayCols().skip(1)) _Col<TaxBranchRow>(c.column, (r) => c.value(TaxDayRow(date: '', amounts: r.amounts))),
  ];

  return ExportBook(
    fileBase: _base(ExportDataset.tax, scope),
    title: 'Tax and VAT summary',
    subtitle: scope.subtitle,
    tables: [
      ExportTable(
        name: 'Summary',
        note: '${plural(a.orders, 'order')}. Tax is worked out on dishes minus discounts plus service charge. Delivery is not taxed.',
        columns: const [ExportColumn('Measure', width: 34), ExportColumn('Amount', kind: money, width: 16)],
        rows: summaryRows,
      ),
      if (s.byDay.isNotEmpty)
        _tableOf('By day', dayCols(), s.byDay, title: 'By day', totals: totalsFor('Total', s.byDay.map((r) => r.amounts))),
      if (s.byBranch.length > 1)
        _tableOf('By branch', branchCols, s.byBranch, title: 'By branch', totals: totalsFor('Total', s.byBranch.map((r) => r.amounts))),
      if (s.byRate.isNotEmpty)
        ExportTable(
          name: 'By tax rate',
          columns: const [
            ExportColumn('Tax', width: 14),
            ExportColumn('Rate', kind: ExportKind.percent, width: 9),
            ExportColumn('How it is charged', width: 20),
            ExportColumn('Orders', kind: whole, width: 9),
            ExportColumn('Taxable sales', kind: money, width: 14),
            ExportColumn('VAT', kind: money, width: 12),
          ],
          rows: [
            for (final r in s.byRate) [r.label, r.rate, taxModeLabel(r.mode), r.orders, r.taxableSales, r.vat],
          ],
          totals: [
            'Total',
            null,
            null,
            s.byRate.fold<int>(0, (n, r) => n + r.orders),
            _sum(s.byRate, (r) => r.taxableSales),
            _sum(s.byRate, (r) => r.vat),
          ],
        ),
    ],
    notes: [scope.currencyNote],
  );
}

// ---- sales ------------------------------------------------------------------------------------

ExportBook salesBook(ExportScope scope, ReportOverview o) {
  const money = ExportKind.money;
  const whole = ExportKind.integer;

  List<Object?> summaryRow(String label, ReportTotals t) =>
      [label, t.orders, t.sales, t.averageOrder, t.discounts, t.serviceCharge, t.tax, t.delivery, t.cancelled, t.refunded];

  ExportTable buckets(String name, String firstTitle, List<ReportBucket> list, String Function(ReportBucket) label) {
    return ExportTable(
      name: name,
      columns: [ExportColumn(firstTitle, width: 18), const ExportColumn('Orders', kind: whole, width: 9), const ExportColumn('Sales', kind: money, width: 14)],
      rows: [for (final b in list) [label(b), b.orders, b.sales]],
      totals: ['Total', list.fold<int>(0, (n, b) => n + b.orders), _sum(list, (b) => b.sales)],
    );
  }

  return ExportBook(
    fileBase: _base(ExportDataset.sales, scope),
    title: 'Sales report',
    subtitle: scope.subtitle,
    tables: [
      ExportTable(
        name: 'Summary',
        columns: const [
          ExportColumn('Period', width: 16),
          ExportColumn('Orders', kind: whole, width: 9),
          ExportColumn('Sales', kind: money, width: 13),
          ExportColumn('Average order', kind: money, width: 13),
          ExportColumn('Discounts', kind: money, width: 12),
          ExportColumn('Service charge', kind: money, width: 13),
          ExportColumn('Tax', kind: money, width: 11),
          ExportColumn('Delivery charge', kind: money, width: 13),
          ExportColumn('Cancelled orders', kind: whole, width: 11),
          ExportColumn('Refunded', kind: money, width: 11),
        ],
        rows: [summaryRow('This period', o.totals), summaryRow('Period before', o.previous)],
      ),
      if (o.byDay.isNotEmpty) buckets('By day', 'Date', o.byDay, (b) => b.key),
      if (o.byType.isNotEmpty) buckets('By order type', 'Order type', o.byType, (b) => orderTypeLabel(b.key)),
      if (o.bySource.isNotEmpty) buckets('By source', 'Source', o.bySource, (b) => orderSourceLabel(b.key)),
      if (o.byHour.isNotEmpty) buckets('By hour', 'Hour', o.byHour, (b) => hourLabel(bucketNumber(b.key))),
      if (o.byWeekday.isNotEmpty) buckets('By weekday', 'Weekday', o.byWeekday, (b) => weekdayName(bucketNumber(b.key, fallback: 1))),
    ],
    notes: [
      scope.currencyNote,
      if (o.totals.orders == 0) 'There are no orders in this period.',
    ],
  );
}

/// A bucket key as a whole number, for hours and weekdays.
int bucketNumber(String key, {int fallback = 0}) => int.tryParse(key) ?? fallback;

// ---- dishes -----------------------------------------------------------------------------------

/// Every dish sold, from the menu groups report, and the dishes that did not sell.
ExportBook dishesBook(ExportScope scope, MenuEngineering m) {
  final s = m.summary;
  final partial = m.items.length < s.dishes;
  final tables = <ExportTable>[
    ExportTable(
      name: 'Dishes sold',
      note: m.enoughData ? engineeringCaveat : 'Menu groups need at least ${m.minimumDishes} different dishes sold, so the group column is empty.',
      columns: const [
        ExportColumn('Dish', width: 28),
        ExportColumn('Category', width: 18),
        ExportColumn('Units sold', kind: ExportKind.integer, width: 11),
        ExportColumn('Revenue', kind: ExportKind.money, width: 13),
        ExportColumn('Average price', kind: ExportKind.money, width: 13),
        ExportColumn('Share of units', kind: ExportKind.percent, width: 12),
        ExportColumn('Share of revenue', kind: ExportKind.percent, width: 12),
        ExportColumn('Menu group', width: 13),
      ],
      rows: [
        for (final i in m.items)
          [i.name, i.category, i.units, i.revenue, i.avgPrice, i.unitsShare, i.revenueShare, m.enoughData ? dishGroupLabel(i.group) : ''],
      ],
      totals: m.items.isEmpty ? null : ['Total', null, s.units, s.revenue, null, null, null, null],
    ),
    if (m.unsold.isNotEmpty)
      ExportTable(
        name: 'Not sold',
        title: 'Active dishes that did not sell',
        columns: const [ExportColumn('Dish', width: 34)],
        rows: [for (final d in m.unsold) [d.name]],
      ),
  ];
  return ExportBook(
    fileBase: _base(ExportDataset.dishes, scope),
    title: 'Dishes',
    subtitle: scope.subtitle,
    tables: tables,
    notes: [
      scope.currencyNote,
      if (partial) 'The list shows the ${m.items.length} dishes with the most revenue, out of ${s.dishes} sold.',
      if (m.unsoldCount > m.unsold.length) 'The list of dishes that did not sell shows ${m.unsold.length} of ${m.unsoldCount}.',
    ],
  );
}

// ---- payments ---------------------------------------------------------------------------------

ExportBook paymentsBook(ExportScope scope, ReportPayments p) {
  const money = ExportKind.money;
  return ExportBook(
    fileBase: _base(ExportDataset.payments, scope),
    title: 'Payments',
    subtitle: scope.subtitle,
    tables: [
      ExportTable(
        name: 'By method',
        columns: const [
          ExportColumn('Method', width: 18),
          ExportColumn('Payments', kind: ExportKind.integer, width: 10),
          ExportColumn('Collected', kind: money, width: 14),
          ExportColumn('Refunded', kind: money, width: 14),
          ExportColumn('Net', kind: money, width: 14),
        ],
        rows: [for (final m in p.byMethod) [paymentMethodLabel(m.method), m.count, m.collected, m.refunded, m.net]],
        totals: ['Total', p.byMethod.fold<int>(0, (n, m) => n + m.count), p.collected, p.refunded, p.net],
      ),
      if (p.byDay.isNotEmpty)
        ExportTable(
          name: 'Net by day',
          columns: const [ExportColumn('Date', width: 14), ExportColumn('Net', kind: money, width: 14)],
          rows: [for (final d in p.byDay) [d.key, d.sales]],
          totals: ['Total', _sum(p.byDay, (d) => d.sales)],
        ),
      ExportTable(
        name: 'Unpaid',
        title: 'Unpaid orders',
        columns: const [ExportColumn('Orders', kind: ExportKind.integer, width: 10), ExportColumn('Amount', kind: money, width: 14)],
        rows: [
          [p.outstandingOrders, p.outstandingAmount],
        ],
      ),
    ],
    notes: [scope.currencyNote],
  );
}

// ---- customers --------------------------------------------------------------------------------

ExportBook customersBook(ExportScope scope, ReportCustomers c) {
  const whole = ExportKind.integer;
  return ExportBook(
    fileBase: _base(ExportDataset.customers, scope),
    title: 'Customers',
    subtitle: scope.subtitle,
    tables: [
      ExportTable(
        name: 'Guests',
        columns: const [
          ExportColumn('Guests who ordered', kind: whole, width: 14),
          ExportColumn('New guests', kind: whole, width: 12),
          ExportColumn('Returning guests', kind: whole, width: 14),
          ExportColumn('Repeat rate', kind: ExportKind.percent, width: 12),
          ExportColumn('Orders without a phone number', kind: whole, width: 16),
          ExportColumn('Sign ups', kind: whole, width: 10),
          ExportColumn('Verified sign ups', kind: whole, width: 12),
        ],
        rows: [
          [c.active, c.newGuests, c.returning, c.repeatRate, c.ordersWithoutPhone, c.signups, c.verifiedSignups],
        ],
      ),
      if (c.top.isNotEmpty)
        ExportTable(
          name: 'Top guests',
          columns: const [
            ExportColumn('Guest', width: 28),
            ExportColumn('Orders', kind: whole, width: 10),
            ExportColumn('Spent', kind: ExportKind.money, width: 14),
          ],
          rows: [for (final t in c.top) [t.label, t.orders, t.spent]],
        ),
    ],
    notes: [scope.currencyNote],
  );
}
