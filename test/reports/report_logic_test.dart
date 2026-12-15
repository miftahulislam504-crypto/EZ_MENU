import 'package:ez_menu/features/reports/report_logic.dart';
import 'package:ez_menu/features/reports/report_models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final now = DateTime(2026, 12, 6, 15, 30);

  group('resolveRange', () {
    test('today is one whole day', () {
      final r = resolveRange(ReportRange.today, now);
      expect(r.from, DateTime(2026, 12, 6));
      expect(r.to, DateTime(2026, 12, 7));
    });

    test('yesterday ends where today starts', () {
      final r = resolveRange(ReportRange.yesterday, now);
      expect(r.from, DateTime(2026, 12, 5));
      expect(r.to, DateTime(2026, 12, 6));
    });

    test('last 7 days includes today', () {
      final r = resolveRange(ReportRange.last7, now);
      expect(r.from, DateTime(2026, 11, 30));
      expect(r.to, DateTime(2026, 12, 7));
      expect(r.to.difference(r.from).inDays, 7);
    });

    test('this month and last month', () {
      expect(resolveRange(ReportRange.thisMonth, now).from, DateTime(2026, 12));
      final last = resolveRange(ReportRange.lastMonth, now);
      expect(last.from, DateTime(2026, 11));
      expect(last.to, DateTime(2026, 12));
    });

    test('last month works in January', () {
      final r = resolveRange(ReportRange.lastMonth, DateTime(2027, 1, 10));
      expect(r.from, DateTime(2026, 12));
      expect(r.to, DateTime(2027, 1));
    });

    test('custom includes the last chosen day', () {
      final r = resolveRange(ReportRange.custom, now, customFrom: DateTime(2026, 12, 1, 9), customTo: DateTime(2026, 12, 3, 22));
      expect(r.from, DateTime(2026, 12, 1));
      expect(r.to, DateTime(2026, 12, 4));
    });

    test('custom with the end before the start still gives one day', () {
      final r = resolveRange(ReportRange.custom, now, customFrom: DateTime(2026, 12, 5), customTo: DateTime(2026, 12, 1));
      expect(r.to.isAfter(r.from), isTrue);
    });
  });

  test('periodText shows one day or a span', () {
    expect(periodText(DateTime(2026, 12, 6), DateTime(2026, 12, 7)), '6 Dec 2026');
    expect(periodText(DateTime(2026, 12, 1), DateTime(2026, 12, 7)), '1 Dec to 6 Dec 2026');
  });

  group('change', () {
    test('changePercent is null with nothing before', () {
      expect(changePercent(100, 0), isNull);
      expect(changePercent(150, 100), 50);
      expect(changePercent(50, 100), -50);
    });

    test('changeText reads well', () {
      expect(changeText(112, 100), 'Up 12% on the period before');
      expect(changeText(95, 100), 'Down 5% on the period before');
      expect(changeText(100, 100), 'Same as the period before');
      expect(changeText(0, 0), 'No change');
      expect(changeText(40, 0), 'Nothing to compare with before');
    });

    test('trendOf flips for things where less is better', () {
      expect(trendOf(120, 100), Trend.good);
      expect(trendOf(120, 100, higherIsBetter: false), Trend.bad);
      expect(trendOf(80, 100, higherIsBetter: false), Trend.good);
      expect(trendOf(100, 100), Trend.flat);
      expect(trendOf(5, 0), Trend.flat);
    });
  });

  test('shareOf stays between 0 and 1', () {
    expect(shareOf(25, 100), 0.25);
    expect(shareOf(5, 0), 0);
    expect(shareOf(200, 100), 1);
    expect(percentText(0.426), '43%');
  });

  test('labels', () {
    expect(orderTypeLabel('dine_in'), 'Dine in');
    expect(paymentMethodLabel('bkash'), 'bKash');
    expect(paymentMethodLabel('weird_thing'), 'Weird thing');
    expect(hourLabel(0), '12 AM');
    expect(hourLabel(12), '12 PM');
    expect(hourLabel(19), '7 PM');
    expect(weekdayName(1), 'Monday');
    expect(weekdayName(7), 'Sunday');
    expect(bucketDayLabel('2026-12-06'), '6 Dec');
  });

  test('peakBucket finds the biggest sale, or null', () {
    expect(peakBucket(const []), isNull);
    expect(peakBucket(const [ReportBucket(key: 'a'), ReportBucket(key: 'b')]), isNull);
    final best = peakBucket(const [ReportBucket(key: 'a', sales: 10), ReportBucket(key: 'b', sales: 30), ReportBucket(key: 'c', sales: 20)]);
    expect(best!.key, 'b');
  });

  test('niceMax rounds up to a clean number', () {
    expect(niceMax(0), 1);
    expect(niceMax(87), 100);
    expect(niceMax(120), 200);
    expect(niceMax(430), 500);
    expect(niceMax(5200), 10000);
    expect(niceMax(1), 1);
  });

  test('compactMoney shortens', () {
    expect(compactMoney(950), '950');
    expect(compactMoney(1250), '1.3K');
    expect(compactMoney(12000), '12K');
    expect(compactMoney(2500000), '2.5M');
  });

  group('models', () {
    test('ReportOverview parses the database json', () {
      final o = ReportOverview.parse({
        'from': '2026-12-01T00:00:00Z',
        'to': '2026-12-07T00:00:00Z',
        'totals': {'orders': 10, 'sales': 5200.5, 'average_order': 520.05, 'cancelled': 1},
        'previous': {'orders': 8, 'sales': 4000},
        'by_type': [{'type': 'dine_in', 'orders': 6, 'sales': 3000}],
        'by_day': [{'date': '2026-12-01', 'orders': 2, 'sales': 900}],
        'discounts': {'offers': 100, 'loyalty': 50, 'manual': 25, 'orders_with_discount': 3},
        'top_offers': [{'name_en': 'Eid', 'code': 'EID', 'uses': 4, 'amount': 100}],
        'loyalty': {'earned': 120, 'redeemed': 40},
      });
      expect(o.totals.orders, 10);
      expect(o.totals.sales, 5200.5);
      expect(o.previous.sales, 4000);
      expect(o.byType.single.key, 'dine_in');
      expect(o.discounts.total, 175);
      expect(o.topOffers.single.name, 'Eid');
      expect(o.pointsEarned, 120);
      expect(ReportOverview.parse(null).totals.orders, 0);
    });

    test('items, payments, customers, demand, branches and trend parse', () {
      final items = ReportItems.parse({
        'top_by_quantity': [{'item_id': 'i1', 'name_en': 'Biryani', 'quantity': 30, 'revenue': 9000}],
        'combos': [{'combo_id': 'c1', 'name_en': 'Family', 'sold': 5, 'revenue': 6000}],
      });
      expect(items.byQuantity.single.quantity, 30);
      expect(items.combos.single.quantity, 5);

      final pay = ReportPayments.parse({
        'by_method': [{'method': 'cash', 'collected': 500, 'refunded': 50, 'net': 450, 'count': 3}],
        'totals': {'collected': 500, 'refunded': 50, 'net': 450},
        'outstanding': {'orders': 2, 'amount': 300},
      });
      expect(pay.byMethod.single.count, 3);
      expect(pay.outstandingAmount, 300);

      final cust = ReportCustomers.parse({
        'active': 10,
        'new': 4,
        'returning': 6,
        'repeat_rate': 60,
        'top': [{'id': 'c', 'name': '', 'phone_tail': '678', 'orders': 3, 'spent': 900}],
      });
      expect(cust.returning, 6);
      expect(cust.top.single.label, 'Guest ending 678');

      final demand = ReportDemand.parse({
        'days': 28,
        'items': [
          {'item_id': 'i1', 'name_en': 'Kebab', 'total': 56, 'per_day': 2, 'weekday_avg': [1, 2, 3, 2, 5, 4, 1], 'last7': 20, 'prev7': 10},
        ],
        'busiest_hours': [{'hour': 13, 'orders_per_day': 4.5}],
      });
      expect(demand.items.single.weekdayAvg.length, 7);
      expect(demand.hours.single.hour, 13);

      final branches = BranchStats.listFrom({
        'branches': [
          {'branch_id': 'b', 'name_en': 'Gulshan', 'orders': 5, 'sales': 2000, 'rating': 4.5, 'avg_prep_min': 12.4},
        ],
      });
      expect(branches.single.rating, 4.5);
      expect(branches.single.avgPrepMin, 12.4);

      final trend = SalesTrend.parse({
        'days': [{'date': '2026-12-06', 'orders': 1, 'sales': 100}],
        'sales': 100,
        'previous_sales': 80,
      });
      expect(trend.days.single.sales, 100);
    });
  });

  group('csv', () {
    final overview = ReportOverview.parse({
      'from': '2026-12-01T00:00:00Z',
      'to': '2026-12-07T00:00:00Z',
      'totals': {'orders': 2, 'sales': 1000},
      'by_day': [
        {'date': '2026-12-01', 'orders': 2, 'sales': 1000},
      ],
    });

    test('salesCsv has plain numbers a sheet can add up', () {
      final rows = salesCsv(overview);
      expect(rows.first, ['Date', 'Orders', 'Sales']);
      expect(rows[1], ['2026-12-01', '2', '1000']);
    });

    test('every report builds rows', () {
      expect(itemsCsv(const ReportItems()).isNotEmpty, isTrue);
      expect(paymentsCsv(const ReportPayments()).isNotEmpty, isTrue);
      expect(customersCsv(const ReportCustomers()).isNotEmpty, isTrue);
      expect(demandCsv(const ReportDemand()).isNotEmpty, isTrue);
      expect(branchesCsv(const []).length, 1);
    });

    test('reportFileName names the period', () {
      expect(reportFileName('sales', DateTime(2026, 12, 1), DateTime(2026, 12, 7)), 'sales-2026-12-01-to-2026-12-06');
    });
  });
}
