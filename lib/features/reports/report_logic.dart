import 'dart:math' as math;

import '../growth/growth_format.dart';
import 'report_models.dart';

/// The periods the report screens offer.
enum ReportRange { today, yesterday, last7, last30, thisMonth, lastMonth, custom }

String reportRangeLabel(ReportRange r) => switch (r) {
      ReportRange.today => 'Today',
      ReportRange.yesterday => 'Yesterday',
      ReportRange.last7 => 'Last 7 days',
      ReportRange.last30 => 'Last 30 days',
      ReportRange.thisMonth => 'This month',
      ReportRange.lastMonth => 'Last month',
      ReportRange.custom => 'Choose dates',
    };

/// The start (included) and end (excluded) of a period, in local time. Whole
/// days, so the figures before it compare a full period with a full period.
({DateTime from, DateTime to}) resolveRange(ReportRange range, DateTime now, {DateTime? customFrom, DateTime? customTo}) {
  final today = DateTime(now.year, now.month, now.day);
  DateTime day(int offset) => DateTime(today.year, today.month, today.day + offset);
  switch (range) {
    case ReportRange.today:
      return (from: today, to: day(1));
    case ReportRange.yesterday:
      return (from: day(-1), to: today);
    case ReportRange.last7:
      return (from: day(-6), to: day(1));
    case ReportRange.last30:
      return (from: day(-29), to: day(1));
    case ReportRange.thisMonth:
      return (from: DateTime(now.year, now.month), to: day(1));
    case ReportRange.lastMonth:
      return (from: DateTime(now.year, now.month - 1), to: DateTime(now.year, now.month));
    case ReportRange.custom:
      final from = customFrom == null ? day(-6) : DateTime(customFrom.year, customFrom.month, customFrom.day);
      final end = customTo ?? today;
      var to = DateTime(end.year, end.month, end.day + 1);
      if (!to.isAfter(from)) to = DateTime(from.year, from.month, from.day + 1);
      return (from: from, to: to);
  }
}

/// "6 Dec 2026" or "1 Dec to 6 Dec 2026".
String periodText(DateTime from, DateTime to) {
  final last = to.subtract(const Duration(seconds: 1));
  final sameDay = from.year == last.year && from.month == last.month && from.day == last.day;
  if (sameDay) return shortDate(from);
  return '${dayMonthShort(from)} to ${shortDate(last)}';
}

String dayMonthShort(DateTime d) => shortDate(d).replaceFirst(RegExp(r' \d{4}$'), '');

/// How much [current] changed against [previous] in percent. Null when there
/// is nothing to compare with.
double? changePercent(num current, num previous) {
  if (previous <= 0) return null;
  return (current - previous) / previous * 100;
}

/// "Up 12% on the period before", "Down 5% ...", "Same as ..." or an
/// explanation when there is nothing to compare.
String changeText(num current, num previous) {
  final p = changePercent(current, previous);
  if (p == null) return current > 0 ? 'Nothing to compare with before' : 'No change';
  final r = p.abs() < 0.5 ? 0 : p.abs().round();
  if (r == 0) return 'Same as the period before';
  return '${p > 0 ? 'Up' : 'Down'} $r% on the period before';
}

/// Whether a rise is good news. For cancellations and discounts it is not.
enum Trend { good, bad, flat }

Trend trendOf(num current, num previous, {bool higherIsBetter = true}) {
  final p = changePercent(current, previous);
  if (p == null || p.abs() < 0.5) return Trend.flat;
  final up = p > 0;
  return up == higherIsBetter ? Trend.good : Trend.bad;
}

/// The share of [part] in [total] from 0 to 1.
double shareOf(num part, num total) => total <= 0 ? 0 : (part / total).clamp(0, 1).toDouble();

/// "42%".
String percentText(double share) => '${(share * 100).round()}%';

String orderTypeLabel(String type) => switch (type) {
      'dine_in' => 'Dine in',
      'takeaway' => 'Takeaway',
      'delivery' => 'Delivery',
      _ => humanize(type),
    };

String orderSourceLabel(String source) => switch (source) {
      'qr' => 'Table QR',
      'menu' => 'Online menu',
      'staff' => 'Taken by staff',
      'web' => 'Website',
      '' => 'Unknown',
      _ => humanize(source),
    };

String paymentMethodLabel(String method) => switch (method) {
      'cash' => 'Cash',
      'card' => 'Card',
      'bkash' => 'bKash',
      'nagad' => 'Nagad',
      'rocket' => 'Rocket',
      'upay' => 'Upay',
      'mfs' => 'Mobile banking',
      'online' => 'Online payment',
      'bank_transfer' => 'Bank transfer',
      _ => humanize(method),
    };

/// "7 PM" for hour 19.
String hourLabel(int hour) {
  final h = hour % 12 == 0 ? 12 : hour % 12;
  return '$h ${hour < 12 ? 'AM' : 'PM'}';
}

const _weekdayNames = ['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'];

String weekdayName(int isoDay) => _weekdayNames[(isoDay - 1).clamp(0, 6)];

/// "6 Dec" from `2026-12-06`.
String bucketDayLabel(String key) {
  final d = DateTime.tryParse(key);
  return d == null ? key : dayMonthShort(d);
}

/// The bucket with the most sales, or null when nothing was sold.
ReportBucket? peakBucket(List<ReportBucket> list) {
  ReportBucket? best;
  for (final b in list) {
    if (b.sales > 0 && (best == null || b.sales > best.sales)) best = b;
  }
  return best;
}

/// A round number above [max] for the top of a chart axis: 87 gives 100.
double niceMax(double max) {
  if (max <= 0) return 1;
  final exp = math.pow(10, (math.log(max) / math.ln10).floor()).toDouble();
  final f = max / exp;
  final step = f <= 1 ? 1 : f <= 2 ? 2 : f <= 5 ? 5 : 10;
  return step * exp;
}

/// Shortens a number for a chart: 1250 gives 1.3K, 2500000 gives 2.5M.
String compactMoney(num v) {
  final a = v.abs();
  String trim(double x) => x.toStringAsFixed(x >= 10 ? 0 : 1).replaceFirst(RegExp(r'\.0$'), '');
  if (a >= 1000000) return '${trim(v / 1000000)}M';
  if (a >= 1000) return '${trim(v / 1000)}K';
  return v.toStringAsFixed(0);
}

String _n(num v) => v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toStringAsFixed(2);

// ---- CSV rows (plain numbers, no currency signs, so a sheet can add them up)

List<List<String>> salesCsv(ReportOverview o) => [
      ['Date', 'Orders', 'Sales'],
      for (final b in o.byDay) [b.key, '${b.orders}', _n(b.sales)],
      [],
      ['Summary', 'This period', 'Period before'],
      ['Orders', '${o.totals.orders}', '${o.previous.orders}'],
      ['Sales', _n(o.totals.sales), _n(o.previous.sales)],
      ['Average order', _n(o.totals.averageOrder), _n(o.previous.averageOrder)],
      ['Discounts', _n(o.totals.discounts), _n(o.previous.discounts)],
      ['Service charge', _n(o.totals.serviceCharge), _n(o.previous.serviceCharge)],
      ['Tax', _n(o.totals.tax), _n(o.previous.tax)],
      ['Delivery charge', _n(o.totals.delivery), _n(o.previous.delivery)],
      ['Cancelled orders', '${o.totals.cancelled}', '${o.previous.cancelled}'],
      ['Refunded', _n(o.totals.refunded), _n(o.previous.refunded)],
      [],
      ['Order type', 'Orders', 'Sales'],
      for (final b in o.byType) [orderTypeLabel(b.key), '${b.orders}', _n(b.sales)],
      [],
      ['Hour', 'Orders', 'Sales'],
      for (final b in o.byHour) [hourLabel(int.tryParse(b.key) ?? 0), '${b.orders}', _n(b.sales)],
    ];

List<List<String>> itemsCsv(ReportItems r) => [
      ['Dish', 'Sold', 'Revenue'],
      for (final i in r.byRevenue) [i.name, '${i.quantity}', _n(i.revenue)],
      [],
      ['Category', 'Sold', 'Revenue'],
      for (final i in r.byCategory) [i.name, '${i.quantity}', _n(i.revenue)],
      [],
      ['Combo', 'Sold', 'Revenue'],
      for (final i in r.combos) [i.name, '${i.quantity}', _n(i.revenue)],
      [],
      ['Slow dish', 'Sold'],
      for (final i in r.slowMovers) [i.name, '${i.quantity}'],
    ];

List<List<String>> paymentsCsv(ReportPayments p) => [
      ['Method', 'Payments', 'Collected', 'Refunded', 'Net'],
      for (final m in p.byMethod) [paymentMethodLabel(m.method), '${m.count}', _n(m.collected), _n(m.refunded), _n(m.net)],
      ['Total', '', _n(p.collected), _n(p.refunded), _n(p.net)],
      [],
      ['Date', 'Net'],
      for (final d in p.byDay) [d.key, _n(d.sales)],
      [],
      ['Unpaid orders', '${p.outstandingOrders}', _n(p.outstandingAmount)],
    ];

List<List<String>> customersCsv(ReportCustomers c) => [
      ['Guests who ordered', '${c.active}'],
      ['New guests', '${c.newGuests}'],
      ['Returning guests', '${c.returning}'],
      ['Repeat rate percent', _n(c.repeatRate)],
      ['Orders without a phone number', '${c.ordersWithoutPhone}'],
      ['Sign ups', '${c.signups}'],
      ['Verified sign ups', '${c.verifiedSignups}'],
      [],
      ['Top guest', 'Orders', 'Spent'],
      for (final t in c.top) [t.label, '${t.orders}', _n(t.spent)],
    ];

List<List<String>> demandCsv(ReportDemand d) => [
      ['Dish', 'Total', 'Per day', ..._weekdayNames, 'Last 7 days', 'Before that'],
      for (final i in d.items)
        [
          i.name,
          '${i.total}',
          _n(i.perDay),
          for (var w = 0; w < 7; w++) w < i.weekdayAvg.length ? _n(i.weekdayAvg[w]) : '0',
          '${i.last7}',
          '${i.prev7}',
        ],
      [],
      ['Hour', 'Orders per day'],
      for (final h in d.hours) [hourLabel(h.hour), _n(h.ordersPerDay)],
    ];

List<List<String>> branchesCsv(List<BranchStats> list) => [
      ['Branch', 'Orders', 'Sales', 'Average order', 'Discounts', 'Cancelled', 'Cancel rate percent', 'Prep minutes', 'Rating', 'Reviews'],
      for (final b in list)
        [
          b.name,
          '${b.orders}',
          _n(b.sales),
          _n(b.averageOrder),
          _n(b.discounts),
          '${b.cancelled}',
          _n(b.cancelRate),
          b.avgPrepMin == null ? '' : _n(b.avgPrepMin!),
          b.rating == null ? '' : _n(b.rating!),
          '${b.reviews}',
        ],
    ];

/// A name for a downloaded file: `sales-2026-12-01-to-2026-12-06`.
String reportFileName(String kind, DateTime from, DateTime to) {
  String d(DateTime x) => '${x.year.toString().padLeft(4, '0')}-${x.month.toString().padLeft(2, '0')}-${x.day.toString().padLeft(2, '0')}';
  final last = to.subtract(const Duration(seconds: 1));
  return '$kind-${d(from)}-to-${d(last)}';
}
