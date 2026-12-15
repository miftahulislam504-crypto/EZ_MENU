import 'package:ez_menu/features/exports/export_models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('TaxSummary.tryParse', () {
    final s = TaxSummary.tryParse({
      'from': '2026-12-01',
      'to': '2026-12-08',
      'totals': {
        'orders': 12,
        'taxable_sales': 10000,
        'vat': 500,
        'service_charge': 800,
        'discounts': 300,
        'delivery': 150,
        'sales': 11450.5,
        'refunded': 200,
        'subtotal': 9500,
        'net_after_refunds': 11250.5,
        'net_excl_vat': 10750.5,
      },
      'by_day': [
        {'date': '2026-12-01', 'orders': 5, 'vat': 200, 'sales': 4000},
        {'date': '2026-12-02', 'orders': 7, 'vat': 300, 'sales': 7450.5},
      ],
      'by_branch': [
        {'branch_id': 'b1', 'name_en': 'Gulshan', 'orders': 8, 'vat': 350},
        {'branch_id': 'b2', 'name_bn': 'Banani only', 'orders': 4, 'vat': 150},
      ],
      'by_rate': [
        {'tax_label': 'VAT', 'tax_rate': 5, 'tax_mode': 'exclusive', 'orders': 12, 'taxable_sales': 10000, 'vat': 500},
        {'orders': 1},
      ],
    })!;

    test('reads the totals', () {
      expect(s.totals.amounts.orders, 12);
      expect(s.totals.amounts.vat, 500);
      expect(s.totals.amounts.sales, 11450.5);
      expect(s.totals.subtotal, 9500);
      expect(s.totals.netAfterRefunds, 11250.5);
      expect(s.totals.netExclVat, 10750.5);
    });

    test('reads days, branches and rates', () {
      expect(s.byDay.map((d) => d.date), ['2026-12-01', '2026-12-02']);
      expect(s.byDay.last.amounts.vat, 300);
      expect(s.byBranch.map((b) => b.name), ['Gulshan', 'Banani only']);
      expect(s.byRate.length, 2);
      expect(s.byRate.first.rate, 5);
      expect(s.byRate.first.mode, 'exclusive');
    });

    test('a rate without a label is called VAT and charged on top of the price', () {
      expect(s.byRate.last.label, 'VAT');
      expect(s.byRate.last.mode, 'exclusive');
    });

    test('empty lists and a missing totals block read as zeros', () {
      final empty = TaxSummary.tryParse({'from': '2026-12-01', 'to': '2026-12-08'})!;
      expect(empty.totals.amounts.vat, 0);
      expect(empty.byDay, isEmpty);
      expect(empty.byBranch, isEmpty);
      expect(empty.byRate, isEmpty);
    });

    test('is null without a period or when the answer is not an object', () {
      expect(TaxSummary.tryParse({'totals': {}}), isNull);
      expect(TaxSummary.tryParse('nope'), isNull);
      expect(TaxSummary.tryParse(null), isNull);
    });
  });

  group('LedgerPage.tryParse', () {
    test('reads the paging fields and parses each row', () {
      final page = LedgerPage.tryParse<String>(
        {
          'rows': [
            {'order_no': 'A1'},
            {'order_no': 'A2'},
          ],
          'total_count': 42,
          'limit': 2,
          'offset': 10,
          'has_more': true,
          'phone_included': true,
        },
        (r) => '${r['order_no']}',
      )!;
      expect(page.rows, ['A1', 'A2']);
      expect(page.totalCount, 42);
      expect(page.limit, 2);
      expect(page.offset, 10);
      expect(page.hasMore, isTrue);
      expect(page.phoneIncluded, isTrue);
    });

    test('missing fields read as an empty last page without phone numbers', () {
      final page = LedgerPage.tryParse<String>({}, (r) => '')!;
      expect(page.rows, isEmpty);
      expect(page.totalCount, 0);
      expect(page.hasMore, isFalse);
      expect(page.phoneIncluded, isFalse);
    });

    test('is null when the answer is not an object', () {
      expect(LedgerPage.tryParse<String>([1, 2], (r) => ''), isNull);
      expect(LedgerPage.tryParse<String>(null, (r) => ''), isNull);
    });
  });

  group('OrderLedgerRow.fromJson', () {
    test('reads every column', () {
      final r = OrderLedgerRow.fromJson({
        'order_id': 'o1',
        'order_no': 'EZ-1001',
        'local_date': '2026-12-06',
        'local_time': '19:45',
        'branch_name_en': 'Gulshan',
        'order_type': 'dine_in',
        'source': 'qr',
        'status': 'completed',
        'table_name': 'T4',
        'customer_name': 'Rahim',
        'customer_phone': '01700000000',
        'subtotal': 900,
        'discount_total': 50,
        'delivery_charge': 0,
        'service_charge': 85,
        'tax_label': 'VAT',
        'tax_total': 46.5,
        'total': 981.5,
        'amount_paid': 981.5,
        'amount_refunded': 0,
        'payment_status': 'paid',
        'payment_methods': 'cash, bkash',
        'gateway_refs': 'TX123',
        'cashier': 'Sara',
        'cancel_reason': null,
      });
      expect(r.orderNo, 'EZ-1001');
      expect(r.localDate, '2026-12-06');
      expect(r.branchName, 'Gulshan');
      expect(r.customerPhone, '01700000000');
      expect(r.taxTotal, 46.5);
      expect(r.total, 981.5);
      expect(r.paymentMethods, 'cash, bkash');
      expect(r.cancelReason, isNull);
    });

    test('a nearly empty row still reads', () {
      final r = OrderLedgerRow.fromJson({'order_id': 'o2'});
      expect(r.orderNo, '');
      expect(r.total, 0);
      expect(r.branchName, '');
      expect(r.customerName, isNull);
    });

    test('numbers sent as text are still numbers', () {
      final r = OrderLedgerRow.fromJson({'order_id': 'o3', 'total': '120.50'});
      expect(r.total, 120.5);
    });
  });

  group('LineLedgerRow.fromJson', () {
    test('reads a line and falls back to the Bangla name', () {
      final r = LineLedgerRow.fromJson({
        'order_id': 'o1',
        'order_no': 'EZ-1001',
        'line_no': 2,
        'name_bn': 'Bangla dish',
        'quantity': 3,
        'unit_price': 120,
        'line_total': 360,
        'options_text': 'Size: Large',
        'note': 'No onion',
        'is_voided': true,
        'combo_name': 'Lunch combo',
      });
      expect(r.dish, 'Bangla dish');
      expect(r.lineNo, 2);
      expect(r.quantity, 3);
      expect(r.lineTotal, 360);
      expect(r.optionsText, 'Size: Large');
      expect(r.isVoided, isTrue);
      expect(r.comboName, 'Lunch combo');
    });

    test('a line with no name is called Dish', () {
      expect(LineLedgerRow.fromJson({'order_id': 'o1'}).dish, 'Dish');
    });
  });
}
