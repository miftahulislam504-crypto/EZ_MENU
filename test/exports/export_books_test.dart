import 'package:ez_menu/features/exports/export_books.dart';
import 'package:ez_menu/features/exports/export_datasets.dart';
import 'package:ez_menu/features/exports/export_models.dart';
import 'package:ez_menu/features/exports/export_table.dart';
import 'package:ez_menu/features/insights/insight_models.dart';
import 'package:ez_menu/features/reports/report_models.dart';
import 'package:flutter_test/flutter_test.dart';

final scope = ExportScope(from: DateTime(2026, 12, 1), to: DateTime(2026, 12, 7), branchLabel: 'All branches', currency: 'BDT');

ExportTable table(ExportBook b, String name) => b.tables.firstWhere((t) => t.name == name);

List<String> titles(ExportTable t) => [for (final c in t.columns) c.title];

/// Every row and the totals row must be as long as the column list, or a spreadsheet would shift cells.
void expectRectangular(ExportBook book) {
  for (final t in book.tables) {
    for (final r in t.rows) {
      expect(r.length, t.columns.length, reason: '${t.name} row $r');
    }
    if (t.totals != null) expect(t.totals!.length, t.columns.length, reason: '${t.name} totals');
  }
}

OrderLedgerRow order(String no, {double total = 100, String? phone = '01700000000', String methods = 'cash', String status = 'completed'}) => OrderLedgerRow(
      orderId: 'id-$no',
      orderNo: no,
      localDate: '2026-12-06',
      localTime: '19:45',
      branchNameEn: 'Gulshan',
      orderType: 'dine_in',
      source: 'qr',
      status: status,
      customerName: 'Rahim',
      customerPhone: phone,
      total: total,
      amountPaid: total,
      paymentStatus: 'paid',
      paymentMethods: methods,
    );

void main() {
  group('ordersBook', () {
    test('has one row per order and every column filled for each', () {
      final book = ordersBook(scope, PagedRows(rows: [order('A1'), order('A2', total: 250.5)], total: 2, phoneIncluded: true));
      final t = table(book, 'Orders');
      expect(t.rows.length, 2);
      expect(book.fileBase, 'orders-2026-12-01-to-2026-12-06');
      expect(book.subtitle, '1 Dec to 6 Dec 2026, All branches');
      expectRectangular(book);
    });

    test('reads values the way a person would write them', () {
      final book = ordersBook(scope, PagedRows(rows: [order('A1', methods: 'cash, bkash', status: 'partially_refunded')], total: 1, phoneIncluded: true));
      final t = table(book, 'Orders');
      final row = t.rows.single;
      final at = titles(t);
      expect(row[at.indexOf('Type')], 'Dine in');
      expect(row[at.indexOf('Source')], 'Table QR');
      expect(row[at.indexOf('Status')], 'Partially refunded');
      expect(row[at.indexOf('Payment methods')], 'Cash, bKash');
      expect(row[at.indexOf('Payment status')], 'Paid');
      expect(row[at.indexOf('Total')], 100);
    });

    test('money columns hold numbers so a spreadsheet can add them', () {
      final t = table(ordersBook(scope, PagedRows(rows: [order('A1')], total: 1, phoneIncluded: true)), 'Orders');
      for (final name in ['Subtotal', 'Discounts', 'Tax', 'Total', 'Paid', 'Refunded']) {
        final c = t.columns[titles(t).indexOf(name)];
        expect(c.kind, ExportKind.money, reason: name);
      }
    });

    test('keeps the phone column when the role may see phone numbers', () {
      final book = ordersBook(scope, PagedRows(rows: [order('A1')], total: 1, phoneIncluded: true));
      final t = table(book, 'Orders');
      expect(titles(t), contains('Phone'));
      expect(t.rows.single[titles(t).indexOf('Phone')], '01700000000');
      expect(book.notes.where((n) => n.contains('phone')), isEmpty);
    });

    test('leaves the phone column and its numbers out when the role may not see them', () {
      final book = ordersBook(scope, PagedRows(rows: [order('A1', phone: '01700000000')], total: 1, phoneIncluded: false));
      final t = table(book, 'Orders');
      expect(titles(t), isNot(contains('Phone')));
      for (final row in t.rows) {
        expect(row.contains('01700000000'), isFalse);
      }
      expect(book.notes.any((n) => n.contains('phone numbers are left out')), isTrue);
      expectRectangular(book);
    });

    test('says so when the list was cut at the limit', () {
      final book = ordersBook(scope, PagedRows(rows: [order('A1')], total: 73120, phoneIncluded: true));
      expect(book.notes.any((n) => n.startsWith('Only the first 1 of 73,120 orders are included')), isTrue);
    });

    test('adds no truncation note when everything is there', () {
      final book = ordersBook(scope, PagedRows(rows: [order('A1')], total: 1, phoneIncluded: true));
      expect(book.notes.any((n) => n.startsWith('Only the first')), isFalse);
      expect(book.notes.first, 'Amounts are in BDT.');
    });

    test('an empty period still gives a readable book with headers only', () {
      final book = ordersBook(scope, const PagedRows(rows: [], total: 0, phoneIncluded: true));
      expect(table(book, 'Orders').rows, isEmpty);
      expect(table(book, 'Orders').columns, isNotEmpty);
      expect(book.rowCount, 0);
    });

    test('the PDF keeps the main columns and leaves the detail to CSV and Excel', () {
      final t = table(ordersBook(scope, PagedRows(rows: [order('A1')], total: 1, phoneIncluded: true)), 'Orders');
      expect(t.pdfIsPartial, isTrue);
      expect(t.pdfColumns.length, 12);
      final inPdf = [for (final i in t.pdfColumns) t.columns[i].title];
      expect(inPdf, containsAll(['Order', 'Date', 'Customer', 'Total', 'Paid']));
      expect(inPdf, isNot(contains('Phone')));
    });

    test('the PDF still shows 12 columns without the phone column', () {
      final t = table(ordersBook(scope, PagedRows(rows: [order('A1')], total: 1, phoneIncluded: false)), 'Orders');
      expect(t.pdfColumns.length, 12);
    });
  });

  group('linesBook', () {
    test('has one row per order line with numbers in the number columns', () {
      final book = linesBook(
        scope,
        const PagedRows(
          rows: [
            LineLedgerRow(orderId: 'o1', orderNo: 'A1', lineNo: 1, nameEn: 'Chicken Burger', quantity: 2, unitPrice: 300, lineTotal: 600, optionsText: 'Size: Large'),
            LineLedgerRow(orderId: 'o1', orderNo: 'A1', lineNo: 2, nameBn: 'Bangla', quantity: 1, unitPrice: 50, lineTotal: 50, isVoided: true, note: 'No ice'),
          ],
          total: 2,
          phoneIncluded: false,
        ),
      );
      final t = table(book, 'Order items');
      expect(t.rows.length, 2);
      expect(book.fileBase, 'order-items-2026-12-01-to-2026-12-06');
      final at = titles(t);
      expect(t.rows.first[at.indexOf('Dish')], 'Chicken Burger');
      expect(t.rows.first[at.indexOf('Quantity')], 2);
      expect(t.rows.first[at.indexOf('Line total')], 600);
      expect(t.rows.first[at.indexOf('Voided')], '');
      expect(t.rows.last[at.indexOf('Dish')], 'Bangla');
      expect(t.rows.last[at.indexOf('Voided')], 'Yes');
      expect(t.columns[at.indexOf('Quantity')].kind, ExportKind.integer);
      expectRectangular(book);
    });

    test('says so when the list was cut at the limit', () {
      final book = linesBook(scope, const PagedRows(rows: [LineLedgerRow(orderId: 'o1')], total: 90000, phoneIncluded: false));
      expect(book.notes.any((n) => n.contains('of 90,000 order items are included')), isTrue);
    });
  });

  group('taxBook', () {
    final summary = TaxSummary(
      from: DateTime(2026, 12, 1),
      to: DateTime(2026, 12, 7),
      totals: const TaxTotals(
        amounts: TaxAmounts(orders: 12, taxableSales: 10000, vat: 500, serviceCharge: 800, discounts: 300, delivery: 150, sales: 11450, refunded: 200),
        subtotal: 9500,
        netAfterRefunds: 11250,
        netExclVat: 10750,
      ),
      byDay: const [
        TaxDayRow(date: '2026-12-01', amounts: TaxAmounts(orders: 5, taxableSales: 4000, vat: 200, sales: 4600)),
        TaxDayRow(date: '2026-12-02', amounts: TaxAmounts(orders: 7, taxableSales: 6000, vat: 300, sales: 6850)),
      ],
      byBranch: const [
        TaxBranchRow(branchId: 'b1', nameEn: 'Gulshan', amounts: TaxAmounts(orders: 8, vat: 350)),
        TaxBranchRow(branchId: 'b2', nameEn: 'Banani', amounts: TaxAmounts(orders: 4, vat: 150)),
      ],
      byRate: const [TaxRateRow(label: 'VAT', rate: 5, orders: 12, taxableSales: 10000, vat: 500)],
    );

    test('has a summary, a day table, a branch table and a rate table', () {
      final book = taxBook(scope, summary);
      expect(book.tables.map((t) => t.name), ['Summary', 'By day', 'By branch', 'By tax rate']);
      expectRectangular(book);
    });

    test('the summary reads down as a list of measures', () {
      final t = table(taxBook(scope, summary), 'Summary');
      final byName = {for (final r in t.rows) r.first as String: r.last};
      expect(byName['Dishes before discounts'], 9500);
      expect(byName['VAT'], 500);
      expect(byName['Taxable sales'], 10000);
      expect(byName['Net after refunds'], 11250);
      expect(byName['Net after refunds, without VAT'], 10750);
      expect(t.note, startsWith('12 orders.'));
    });

    test('the day table adds up to its totals row', () {
      final t = table(taxBook(scope, summary), 'By day');
      expect(t.totals, isNotNull);
      expect(t.totals!.first, 'Total');
      final at = titles(t);
      expect(t.totals![at.indexOf('Orders')], 12);
      expect(t.totals![at.indexOf('VAT')], 500);
      expect(t.totals![at.indexOf('Taxable sales')], 10000);
    });

    test('the branch table adds up its branches', () {
      final t = table(taxBook(scope, summary), 'By branch');
      expect(t.rows.map((r) => r.first), ['Gulshan', 'Banani']);
      expect(t.totals![titles(t).indexOf('VAT')], 500);
      expect(t.totals![titles(t).indexOf('Orders')], 12);
    });

    test('a business with one branch gets no branch table', () {
      final one = TaxSummary(
        from: summary.from,
        to: summary.to,
        totals: summary.totals,
        byDay: summary.byDay,
        byBranch: [summary.byBranch.first],
        byRate: summary.byRate,
      );
      expect(taxBook(scope, one).tables.map((t) => t.name), ['Summary', 'By day', 'By tax rate']);
    });

    test('the rate table says how the tax is charged', () {
      final t = table(taxBook(scope, summary), 'By tax rate');
      final row = t.rows.single;
      expect(row[0], 'VAT');
      expect(row[1], 5);
      expect(row[2], 'Added to prices');
      expect(t.columns[1].kind, ExportKind.percent);
      expect(taxModeLabel('inclusive'), 'Included in prices');
      expect(taxModeLabel('exclusive'), 'Added to prices');
    });

    test('a period with no orders still has its summary', () {
      final empty = TaxSummary(from: summary.from, to: summary.to);
      final book = taxBook(scope, empty);
      expect(book.tables.map((t) => t.name), ['Summary']);
      expect(table(book, 'Summary').note, startsWith('0 orders.'));
      expect(table(book, 'Summary').rows.length, 10);
    });

    test('says the amounts are in the business currency', () {
      expect(taxBook(ExportScope(from: scope.from, to: scope.to, currency: 'USD'), summary).notes, ['Amounts are in USD.']);
    });
  });

  group('salesBook', () {
    final overview = ReportOverview(
      from: DateTime(2026, 12, 1),
      to: DateTime(2026, 12, 7),
      totals: const ReportTotals(orders: 20, sales: 12000, averageOrder: 600, discounts: 100, serviceCharge: 500, tax: 400, delivery: 150, cancelled: 2, refunded: 50),
      previous: const ReportTotals(orders: 10, sales: 6000, averageOrder: 600),
      byType: const [ReportBucket(key: 'dine_in', orders: 15, sales: 9000), ReportBucket(key: 'delivery', orders: 5, sales: 3000)],
      bySource: const [ReportBucket(key: 'qr', orders: 20, sales: 12000)],
      byDay: const [ReportBucket(key: '2026-12-01', orders: 20, sales: 12000)],
      byHour: const [ReportBucket(key: '19', orders: 12, sales: 7000), ReportBucket(key: '20', orders: 8, sales: 5000)],
      byWeekday: const [ReportBucket(key: '5', orders: 20, sales: 12000)],
    );

    test('compares this period with the one before', () {
      final t = table(salesBook(scope, overview), 'Summary');
      expect(t.rows.map((r) => r.first), ['This period', 'Period before']);
      expect(t.rows.first[1], 20);
      expect(t.rows.last[2], 6000);
      expectRectangular(salesBook(scope, overview));
    });

    test('writes order types, sources, hours and weekdays as words', () {
      final book = salesBook(scope, overview);
      expect(table(book, 'By order type').rows.map((r) => r.first), ['Dine in', 'Delivery']);
      expect(table(book, 'By source').rows.single.first, 'Table QR');
      expect(table(book, 'By hour').rows.map((r) => r.first), ['7 PM', '8 PM']);
      expect(table(book, 'By weekday').rows.single.first, 'Friday');
    });

    test('each breakdown adds up to its totals row', () {
      final book = salesBook(scope, overview);
      final hour = table(book, 'By hour');
      expect(hour.totals, ['Total', 20, 12000]);
      final type = table(book, 'By order type');
      expect(type.totals, ['Total', 20, 12000]);
    });

    test('leaves out a breakdown that has no rows and notes an empty period', () {
      final empty = ReportOverview(from: scope.from, to: scope.to);
      final book = salesBook(scope, empty);
      expect(book.tables.map((t) => t.name), ['Summary']);
      expect(book.notes, contains('There are no orders in this period.'));
    });
  });

  group('dishesBook', () {
    final m = MenuEngineering(
      from: DateTime(2026, 12, 1),
      to: DateTime(2026, 12, 7),
      enoughData: true,
      summary: const EngineeringSummary(dishes: 3, units: 60, revenue: 15000, averagePrice: 250, thresholdPct: 11, star: 1, workhorse: 1, dog: 1),
      items: const [
        EngineeringItem(itemId: 'a', nameEn: 'Chicken Burger', categoryEn: 'Burgers', units: 30, revenue: 9000, avgPrice: 300, unitsShare: 50, revenueShare: 60, group: DishGroup.star),
        EngineeringItem(itemId: 'b', nameEn: 'Fries', units: 20, revenue: 4000, avgPrice: 200, unitsShare: 33.3, revenueShare: 26.7, group: DishGroup.workhorse),
        EngineeringItem(itemId: 'c', nameEn: 'Soup', units: 10, revenue: 2000, avgPrice: 200, unitsShare: 16.7, revenueShare: 13.3, group: DishGroup.dog),
      ],
      unsoldCount: 4,
      unsold: const [UnsoldDish(itemId: 'z', nameEn: 'Salad'), UnsoldDish(itemId: 'y', nameEn: 'Cake')],
    );

    test('lists each dish with its group', () {
      final book = dishesBook(scope, m);
      final t = table(book, 'Dishes sold');
      final at = titles(t);
      expect(t.rows.map((r) => r[at.indexOf('Menu group')]), ['Star', 'Workhorse', 'Low seller']);
      expect(t.rows.first[at.indexOf('Category')], 'Burgers');
      expect(t.rows[1][at.indexOf('Category')], 'No category');
      expect(t.note, contains('not a profit report'));
      expectRectangular(book);
    });

    test('the totals row holds units and revenue, not an average price', () {
      final t = table(dishesBook(scope, m), 'Dishes sold');
      final at = titles(t);
      expect(t.totals![at.indexOf('Units sold')], 60);
      expect(t.totals![at.indexOf('Revenue')], 15000);
      expect(t.totals![at.indexOf('Average price')], isNull);
    });

    test('lists the dishes that did not sell and says when the list is partial', () {
      final book = dishesBook(scope, m);
      expect(table(book, 'Not sold').rows.map((r) => r.first), ['Salad', 'Cake']);
      expect(book.notes.any((n) => n.contains('shows 2 of 4')), isTrue);
    });

    test('says so when only the top dishes are listed', () {
      final partial = MenuEngineering(
        from: m.from,
        to: m.to,
        enoughData: true,
        summary: const EngineeringSummary(dishes: 400, units: 60, revenue: 15000),
        items: m.items,
      );
      final book = dishesBook(scope, partial);
      expect(book.notes.any((n) => n.contains('the 3 dishes with the most revenue, out of 400 sold')), isTrue);
    });

    test('leaves the group empty when there are too few dishes for groups', () {
      final few = MenuEngineering(
        from: m.from,
        to: m.to,
        enoughData: false,
        minimumDishes: 4,
        summary: const EngineeringSummary(dishes: 2, units: 5),
        items: [m.items.first],
      );
      final t = table(dishesBook(scope, few), 'Dishes sold');
      expect(t.rows.single[titles(t).indexOf('Menu group')], '');
      expect(t.note, contains('at least 4 different dishes'));
    });

    test('no dishes sold gives no totals row and no unsold table when nothing is unsold', () {
      final none = MenuEngineering(from: m.from, to: m.to);
      final book = dishesBook(scope, none);
      expect(table(book, 'Dishes sold').rows, isEmpty);
      expect(table(book, 'Dishes sold').totals, isNull);
      expect(book.tables.length, 1);
    });
  });

  group('paymentsBook', () {
    const payments = ReportPayments(
      byMethod: [
        PaymentMethodRow(method: 'cash', collected: 8000, refunded: 100, net: 7900, count: 20),
        PaymentMethodRow(method: 'bkash', collected: 4000, refunded: 0, net: 4000, count: 9),
      ],
      collected: 12000,
      refunded: 100,
      net: 11900,
      byDay: [ReportBucket(key: '2026-12-01', sales: 5000), ReportBucket(key: '2026-12-02', sales: 6900)],
      outstandingOrders: 2,
      outstandingAmount: 750,
    );

    test('lists methods by name with a totals row', () {
      final book = paymentsBook(scope, payments);
      final t = table(book, 'By method');
      expect(t.rows.map((r) => r.first), ['Cash', 'bKash']);
      expect(t.totals, ['Total', 29, 12000, 100, 11900]);
      expectRectangular(book);
    });

    test('has net by day and the unpaid orders', () {
      final book = paymentsBook(scope, payments);
      expect(table(book, 'Net by day').totals, ['Total', 11900]);
      expect(table(book, 'Unpaid').rows.single, [2, 750]);
    });

    test('an empty period has just the method table and the unpaid table', () {
      final book = paymentsBook(scope, const ReportPayments());
      expect(book.tables.map((t) => t.name), ['By method', 'Unpaid']);
      expect(table(book, 'By method').rows, isEmpty);
    });
  });

  group('customersBook', () {
    const customers = ReportCustomers(
      active: 30,
      newGuests: 10,
      returning: 20,
      repeatRate: 66.7,
      ordersWithoutPhone: 3,
      signups: 12,
      verifiedSignups: 9,
      top: [TopCustomerRow(id: '1', name: 'Rahim', orders: 8, spent: 5200), TopCustomerRow(id: '2', phoneTail: '4321', orders: 5, spent: 3000)],
    );

    test('has one guests row and the top guests', () {
      final book = customersBook(scope, customers);
      expect(book.tables.map((t) => t.name), ['Guests', 'Top guests']);
      expect(table(book, 'Guests').rows.single, [30, 10, 20, 66.7, 3, 12, 9]);
      expect(table(book, 'Top guests').rows.map((r) => r.first), ['Rahim', 'Guest ending 4321']);
      expectRectangular(book);
    });

    test('shows the repeat rate as a percent', () {
      final t = table(customersBook(scope, customers), 'Guests');
      expect(t.columns[titles(t).indexOf('Repeat rate')].kind, ExportKind.percent);
    });

    test('no top guests gives no top table', () {
      expect(customersBook(scope, const ReportCustomers()).tables.map((t) => t.name), ['Guests']);
    });

    test('holds no phone numbers', () {
      final book = customersBook(scope, customers);
      for (final t in book.tables) {
        expect(titles(t).any((x) => x.toLowerCase() == 'phone'), isFalse);
      }
    });
  });

  group('helpers', () {
    test('methodsText names each method and skips blanks', () {
      expect(methodsText('cash, bkash'), 'Cash, bKash');
      expect(methodsText('cash,,card'), 'Cash, Card');
      expect(methodsText(''), '');
      expect(methodsText('bank_transfer'), 'Bank transfer');
    });

    test('bucketNumber reads a whole number or a fallback', () {
      expect(bucketNumber('19'), 19);
      expect(bucketNumber('x'), 0);
      expect(bucketNumber('x', fallback: 1), 1);
    });
  });
}
