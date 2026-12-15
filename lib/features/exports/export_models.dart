import '../../core/logic/localized.dart';
import '../../core/utils/json_utils.dart';

/// Models for the data the export centre downloads: the tax summary and the order and order line
/// ledgers. Pure Dart.

Map<String, dynamic>? _asMap(Object? data) => data is Map ? Map<String, dynamic>.from(data) : null;

/// The amounts the tax summary adds up, for a day, a branch or the whole period.
class TaxAmounts {
  const TaxAmounts({
    this.orders = 0,
    this.taxableSales = 0,
    this.vat = 0,
    this.serviceCharge = 0,
    this.discounts = 0,
    this.delivery = 0,
    this.sales = 0,
    this.refunded = 0,
  });

  final int orders;

  /// What tax is worked out on: dishes minus discounts plus service charge. Delivery is not taxed.
  final double taxableSales;
  final double vat;
  final double serviceCharge;
  final double discounts;
  final double delivery;
  final double sales;
  final double refunded;

  factory TaxAmounts.fromJson(Map<String, dynamic> j) => TaxAmounts(
        orders: j.integer('orders'),
        taxableSales: j.number('taxable_sales'),
        vat: j.number('vat'),
        serviceCharge: j.number('service_charge'),
        discounts: j.number('discounts'),
        delivery: j.number('delivery'),
        sales: j.number('sales'),
        refunded: j.number('refunded'),
      );
}

/// A day of the tax summary. [date] is `2026-12-06`.
class TaxDayRow {
  const TaxDayRow({required this.date, required this.amounts});

  final String date;
  final TaxAmounts amounts;
}

class TaxBranchRow {
  const TaxBranchRow({required this.branchId, this.nameEn, this.nameBn, required this.amounts});

  final String branchId;
  final String? nameEn;
  final String? nameBn;
  final TaxAmounts amounts;

  String get name => dashboardName(nameEn, nameBn, fallback: 'Branch');
}

class TaxRateRow {
  const TaxRateRow({
    this.label = 'VAT',
    this.rate = 0,
    this.mode = 'exclusive',
    this.orders = 0,
    this.taxableSales = 0,
    this.vat = 0,
  });

  final String label;

  /// Percent, for example 5 for 5 percent.
  final double rate;

  /// `exclusive` (added to the price) or `inclusive` (already in the price).
  final String mode;
  final int orders;
  final double taxableSales;
  final double vat;
}

/// The totals line of the tax summary, with the figures only the whole period has.
class TaxTotals {
  const TaxTotals({
    this.amounts = const TaxAmounts(),
    this.subtotal = 0,
    this.netAfterRefunds = 0,
    this.netExclVat = 0,
  });

  final TaxAmounts amounts;

  /// The value of the dishes before discounts.
  final double subtotal;
  final double netAfterRefunds;
  final double netExclVat;
}

/// `get_tax_summary`.
class TaxSummary {
  const TaxSummary({
    required this.from,
    required this.to,
    this.totals = const TaxTotals(),
    this.byDay = const [],
    this.byBranch = const [],
    this.byRate = const [],
  });

  final DateTime from;
  final DateTime to;
  final TaxTotals totals;
  final List<TaxDayRow> byDay;
  final List<TaxBranchRow> byBranch;
  final List<TaxRateRow> byRate;

  static TaxSummary? tryParse(Object? data) {
    final j = _asMap(data);
    if (j == null) return null;
    final from = j.date('from');
    final to = j.date('to');
    if (from == null || to == null) return null;
    final t = j.jsonMap('totals');
    return TaxSummary(
      from: from,
      to: to,
      totals: TaxTotals(
        amounts: TaxAmounts.fromJson(t),
        subtotal: t.number('subtotal'),
        netAfterRefunds: t.number('net_after_refunds'),
        netExclVat: t.number('net_excl_vat'),
      ),
      byDay: [for (final r in j.mapList('by_day')) TaxDayRow(date: r.str('date') ?? '', amounts: TaxAmounts.fromJson(r))],
      byBranch: [
        for (final r in j.mapList('by_branch'))
          TaxBranchRow(
            branchId: r.str('branch_id') ?? '',
            nameEn: r.str('name_en'),
            nameBn: r.str('name_bn'),
            amounts: TaxAmounts.fromJson(r),
          ),
      ],
      byRate: [
        for (final r in j.mapList('by_rate'))
          TaxRateRow(
            label: r.str('tax_label') ?? 'VAT',
            rate: r.number('tax_rate'),
            mode: r.str('tax_mode') ?? 'exclusive',
            orders: r.integer('orders'),
            taxableSales: r.number('taxable_sales'),
            vat: r.number('vat'),
          ),
      ],
    );
  }
}

// ---- ledgers ----------------------------------------------------------------------------------

/// One page of a ledger (`get_orders_ledger` or `get_order_lines_ledger`).
class LedgerPage<T> {
  const LedgerPage({
    required this.rows,
    this.totalCount = 0,
    this.limit = 0,
    this.offset = 0,
    this.hasMore = false,
    this.phoneIncluded = false,
  });

  final List<T> rows;

  /// Every row of the period, not only this page.
  final int totalCount;
  final int limit;
  final int offset;
  final bool hasMore;

  /// False when the person's role cannot see customer phone numbers; the column is then empty.
  final bool phoneIncluded;

  static LedgerPage<T>? tryParse<T>(Object? data, T Function(Map<String, dynamic> row) parseRow) {
    final j = _asMap(data);
    if (j == null) return null;
    return LedgerPage<T>(
      rows: [for (final r in j.mapList('rows')) parseRow(r)],
      totalCount: j.integer('total_count'),
      limit: j.integer('limit'),
      offset: j.integer('offset'),
      hasMore: j.boolean('has_more'),
      phoneIncluded: j.boolean('phone_included'),
    );
  }
}

/// One order of the orders ledger.
class OrderLedgerRow {
  const OrderLedgerRow({
    required this.orderId,
    this.orderNo = '',
    this.localDate = '',
    this.localTime = '',
    this.branchNameEn,
    this.branchNameBn,
    this.orderType = '',
    this.source = '',
    this.status = '',
    this.tableName,
    this.customerName,
    this.customerPhone,
    this.subtotal = 0,
    this.discountTotal = 0,
    this.deliveryCharge = 0,
    this.serviceCharge = 0,
    this.taxLabel,
    this.taxTotal = 0,
    this.total = 0,
    this.amountPaid = 0,
    this.amountRefunded = 0,
    this.paymentStatus = '',
    this.paymentMethods = '',
    this.gatewayRefs = '',
    this.cashier = '',
    this.cancelReason,
  });

  final String orderId;
  final String orderNo;

  /// `2026-12-06` and `19:45`, in the business time zone.
  final String localDate;
  final String localTime;
  final String? branchNameEn;
  final String? branchNameBn;
  final String orderType;
  final String source;
  final String status;
  final String? tableName;
  final String? customerName;
  final String? customerPhone;
  final double subtotal;
  final double discountTotal;
  final double deliveryCharge;
  final double serviceCharge;
  final String? taxLabel;
  final double taxTotal;
  final double total;
  final double amountPaid;
  final double amountRefunded;
  final String paymentStatus;

  /// Payment method codes separated by a comma, for example `cash, bkash`.
  final String paymentMethods;
  final String gatewayRefs;
  final String cashier;
  final String? cancelReason;

  String get branchName => dashboardName(branchNameEn, branchNameBn, fallback: '');

  static OrderLedgerRow fromJson(Map<String, dynamic> j) => OrderLedgerRow(
        orderId: j.str('order_id') ?? '',
        orderNo: j.str('order_no') ?? '',
        localDate: j.str('local_date') ?? '',
        localTime: j.str('local_time') ?? '',
        branchNameEn: j.str('branch_name_en'),
        branchNameBn: j.str('branch_name_bn'),
        orderType: j.str('order_type') ?? '',
        source: j.str('source') ?? '',
        status: j.str('status') ?? '',
        tableName: j.str('table_name'),
        customerName: j.str('customer_name'),
        customerPhone: j.str('customer_phone'),
        subtotal: j.number('subtotal'),
        discountTotal: j.number('discount_total'),
        deliveryCharge: j.number('delivery_charge'),
        serviceCharge: j.number('service_charge'),
        taxLabel: j.str('tax_label'),
        taxTotal: j.number('tax_total'),
        total: j.number('total'),
        amountPaid: j.number('amount_paid'),
        amountRefunded: j.number('amount_refunded'),
        paymentStatus: j.str('payment_status') ?? '',
        paymentMethods: j.str('payment_methods') ?? '',
        gatewayRefs: j.str('gateway_refs') ?? '',
        cashier: j.str('cashier') ?? '',
        cancelReason: j.str('cancel_reason'),
      );
}

/// One order line of the order lines ledger.
class LineLedgerRow {
  const LineLedgerRow({
    required this.orderId,
    this.orderNo = '',
    this.localDate = '',
    this.localTime = '',
    this.branchNameEn,
    this.status = '',
    this.lineNo = 0,
    this.nameEn,
    this.nameBn,
    this.quantity = 0,
    this.unitPrice = 0,
    this.lineTotal = 0,
    this.optionsText = '',
    this.note,
    this.isVoided = false,
    this.comboName,
  });

  final String orderId;
  final String orderNo;
  final String localDate;
  final String localTime;
  final String? branchNameEn;
  final String status;
  final int lineNo;
  final String? nameEn;
  final String? nameBn;
  final int quantity;
  final double unitPrice;
  final double lineTotal;

  /// "Size: Large; Spice: Hot".
  final String optionsText;
  final String? note;
  final bool isVoided;
  final String? comboName;

  String get dish => dashboardName(nameEn, nameBn, fallback: 'Dish');

  static LineLedgerRow fromJson(Map<String, dynamic> j) => LineLedgerRow(
        orderId: j.str('order_id') ?? '',
        orderNo: j.str('order_no') ?? '',
        localDate: j.str('local_date') ?? '',
        localTime: j.str('local_time') ?? '',
        branchNameEn: j.str('branch_name_en'),
        status: j.str('status') ?? '',
        lineNo: j.integer('line_no'),
        nameEn: j.str('name_en'),
        nameBn: j.str('name_bn'),
        quantity: j.integer('quantity'),
        unitPrice: j.number('unit_price'),
        lineTotal: j.number('line_total'),
        optionsText: j.str('options_text') ?? '',
        note: j.str('note'),
        isVoided: j.boolean('is_voided'),
        comboName: j.str('combo_name'),
      );
}
