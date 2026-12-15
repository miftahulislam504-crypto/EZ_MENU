import 'package:ez_menu/features/ordering/order_models.dart';
import 'package:ez_menu/features/receipt/receipt_doc.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> viewJson({
  Map<String, dynamic>? order,
  List<Map<String, dynamic>>? items,
  List<Map<String, dynamic>>? payments,
  Map<String, dynamic>? receipt,
  Map<String, dynamic>? branch,
}) =>
    {
      'order': {
        'id': 'o1',
        'order_no': '1042',
        'order_type': 'dine_in',
        'status': 'served',
        'table_name': 'T4',
        'customer_name': 'Rahim',
        'customer_phone': '01712345678',
        'currency': 'BDT',
        'placed_at': '2026-11-26T11:30:00',
        'subtotal': 700,
        'service_rate': 10,
        'service_charge': 70,
        'tax_label': 'VAT',
        'tax_rate': 5,
        'tax_mode': 'exclusive',
        'tax_total': 38.5,
        'total': 808.5,
        'amount_paid': 0,
        'amount_due': 808.5,
        ...?order,
      },
      'business': {'id': 'b1', 'slug': 'cafe', 'name_en': 'Biryani House', 'name_bn': 'বিরিয়ানি হাউস', 'phone': '09600000000'},
      'branch': {'id': 'br1', 'slug': 'gulshan', 'name_en': 'Gulshan', 'name_bn': 'গুলশান', 'address': 'Road 11', 'area': 'Gulshan 1', ...?branch},
      'items': items ??
          [
            {
              'id': 'i1',
              'quantity': 2,
              'unit_price': 300,
              'line_total': 600,
              'name_en': 'Beef burger',
              'name_bn': 'বিফ বার্গার',
              'note': 'No onion',
              'options': [
                {'name_en': 'Extra cheese', 'name_bn': 'এক্সট্রা চিজ', 'price': 20},
                {'name_en': 'Sauce', 'price': 0},
              ],
            },
            {'id': 'i2', 'quantity': 1, 'unit_price': 100, 'line_total': 100, 'name_en': 'Cola'},
          ],
      'payments': payments ?? const <Map<String, dynamic>>[],
      'receipt': receipt ?? const <String, dynamic>{},
    };

OrderView view([Map<String, dynamic>? json]) => OrderView.tryParse(json ?? viewJson())!;

List<String> texts(ReceiptDoc doc) => [
      for (final b in doc.blocks)
        switch (b) {
          ReceiptText() => b.text,
          ReceiptRow() => '${b.left}|${b.right}',
          ReceiptItem() => '${b.quantity}|${b.name}|${b.amount}',
          ReceiptDivider() => '--',
          ReceiptGap() => '',
        },
    ];

bool hasRow(ReceiptDoc doc, String left, [String? right]) => doc.blocks.any(
      (b) => b is ReceiptRow && b.left == left && (right == null || b.right == right),
    );

void main() {
  group('an unpaid order is a bill', () {
    final doc = ReceiptDoc.build(view());

    test('kind, title and file name', () {
      expect(doc.kind, ReceiptKind.bill);
      expect(texts(doc), contains('BILL'));
      expect(doc.fileName, 'receipt-1042');
      expect(doc.bangla, isFalse);
    });

    test('names who we are', () {
      final t = texts(doc);
      expect(t.first, 'Biryani House');
      expect(t, contains('Gulshan'));
      expect(t, contains('Road 11, Gulshan 1'));
      expect(t, contains('Tel: 09600000000'));
    });

    test('lists order facts', () {
      expect(hasRow(doc, 'Order', '#1042'), isTrue);
      expect(hasRow(doc, 'Type', 'Dine-in, Table T4'), isTrue);
      expect(hasRow(doc, 'Customer', 'Rahim'), isTrue);
      expect(hasRow(doc, 'Phone', '01712345678'), isTrue);
      expect(doc.blocks.whereType<ReceiptRow>().any((r) => r.left == 'Date' && r.right.contains('26 Nov 2026')), isTrue);
    });

    test('lists items with choices and notes', () {
      final items = doc.blocks.whereType<ReceiptItem>().toList();
      expect(items.length, 2);
      expect(items.first.quantity, '2 x');
      expect(items.first.name, 'Beef burger');
      expect(items.first.amount, contains('600'));
      expect(items.first.details.length, 3);
      expect(items.first.details.first, startsWith('+ Extra cheese'));
      expect(items.first.details.first, contains('20'));
      expect(items.first.details[1], '+ Sauce');
      expect(items.first.details.last, 'Note: No onion');
      expect(items.last.details, isEmpty);
    });

    test('totals', () {
      expect(hasRow(doc, 'Subtotal'), isTrue);
      expect(hasRow(doc, 'Service charge (10%)'), isTrue);
      expect(hasRow(doc, 'VAT (5%)'), isTrue);
      expect(hasRow(doc, 'Total'), isTrue);
      expect(hasRow(doc, 'Discount'), isFalse);
      expect(hasRow(doc, 'Delivery'), isFalse);
    });

    test('shows what is due', () {
      final due = doc.blocks.whereType<ReceiptRow>().firstWhere((r) => r.left == 'Amount due');
      expect(due.right, contains('808.5'));
      expect(due.bold, isTrue);
      expect(texts(doc), isNot(contains('PAID IN FULL')));
    });

    test('ends with thanks', () {
      expect(texts(doc).last, 'Thank you for ordering with us');
    });
  });

  group('a paid order is a receipt', () {
    final paid = viewJson(
      order: {'status': 'completed', 'amount_paid': 808.5, 'amount_due': 0},
      payments: [
        {'id': 'p1', 'kind': 'payment', 'method': 'cash', 'amount': 808.5, 'status': 'succeeded', 'tendered': 1000, 'change_given': 191.5},
      ],
    );

    test('title, paid in full and cash change', () {
      final doc = ReceiptDoc.build(view(paid));
      expect(doc.kind, ReceiptKind.receipt);
      final t = texts(doc);
      expect(t, contains('RECEIPT'));
      expect(t, contains('PAID IN FULL'));
      expect(hasRow(doc, 'Paid - Cash'), isTrue);
      expect(hasRow(doc, 'Cash received'), isTrue);
      expect(hasRow(doc, 'Change'), isTrue);
      expect(hasRow(doc, 'Amount due'), isFalse);
    });

    test('no change lines for card payments', () {
      final json = viewJson(
        order: {'status': 'completed', 'amount_paid': 808.5, 'amount_due': 0},
        payments: [
          {'id': 'p1', 'kind': 'payment', 'method': 'card', 'amount': 808.5, 'status': 'succeeded'},
        ],
      );
      final doc = ReceiptDoc.build(view(json));
      expect(hasRow(doc, 'Paid - Card'), isTrue);
      expect(hasRow(doc, 'Change'), isFalse);
    });

    test('failed payments are not printed', () {
      final json = viewJson(
        order: {'status': 'completed', 'amount_paid': 808.5, 'amount_due': 0},
        payments: [
          {'id': 'p1', 'kind': 'payment', 'method': 'cash', 'amount': 808.5, 'status': 'succeeded'},
          {'id': 'p2', 'kind': 'payment', 'method': 'online', 'amount': 808.5, 'status': 'failed'},
        ],
      );
      final doc = ReceiptDoc.build(view(json));
      expect(doc.blocks.whereType<ReceiptRow>().where((r) => r.left.startsWith('Paid')).length, 1);
    });

    test('a refund is a negative line', () {
      final json = viewJson(
        order: {'status': 'completed', 'amount_paid': 808.5, 'amount_refunded': 100, 'amount_due': 0},
        payments: [
          {'id': 'p1', 'kind': 'payment', 'method': 'cash', 'amount': 808.5, 'status': 'succeeded'},
          {'id': 'p2', 'kind': 'refund', 'method': 'cash', 'amount': 100, 'status': 'succeeded'},
        ],
      );
      final doc = ReceiptDoc.build(view(json));
      final refund = doc.blocks.whereType<ReceiptRow>().firstWhere((r) => r.left.startsWith('Refund'));
      expect(refund.right, startsWith('- '));
    });
  });

  group('other order shapes', () {
    test('delivery shows the address and charge, not the table', () {
      final json = viewJson(order: {
        'order_type': 'delivery',
        'table_name': null,
        'delivery_charge': 60,
        'total': 868.5,
        'amount_due': 868.5,
        'delivery': {'address': 'House 4, Road 2', 'area': 'Dhanmondi', 'district': 'Dhaka'},
      });
      final doc = ReceiptDoc.build(view(json));
      expect(hasRow(doc, 'Type', 'Delivery'), isTrue);
      expect(doc.blocks.whereType<ReceiptRow>().any((r) => r.left == 'Deliver to' && r.right.contains('House 4')), isTrue);
      expect(hasRow(doc, 'Delivery'), isTrue);
    });

    test('inclusive tax is marked as included and kept muted', () {
      final json = viewJson(order: {'tax_mode': 'inclusive', 'total': 770, 'amount_due': 770});
      final doc = ReceiptDoc.build(view(json));
      final row = doc.blocks.whereType<ReceiptRow>().firstWhere((r) => r.left.startsWith('VAT'));
      expect(row.left, 'VAT (5% included)');
      expect(row.muted, isTrue);
    });

    test('discount and savings', () {
      final json = viewJson(order: {'discount_total': 50, 'item_savings': 40});
      final doc = ReceiptDoc.build(view(json));
      expect(hasRow(doc, 'Discount'), isTrue);
      expect(texts(doc).any((t) => t.startsWith('You saved')), isTrue);
    });

    test('every offer and discount is on a line of its own, with the amount taken off', () {
      final json = viewJson(order: {
        'subtotal': 1000,
        'discount_total': 360,
        'promo_label': 'Lunch deal',
        'promo_code': 'EID10',
        'promo_discount': 100,
        'loyalty_discount': 60,
        'loyalty_points_redeemed': 120,
        'manual_discount': 200,
        'manual_discount_reason': 'Regular guest',
      });
      final doc = ReceiptDoc.build(view(json));
      final rows = doc.blocks.whereType<ReceiptRow>().toList();
      final discountRows = rows.where((r) => r.right.startsWith('- ')).toList();
      expect(discountRows.map((r) => r.left), [
        'Lunch deal (EID10)',
        'Points used (120)',
        'Discount from the restaurant',
      ]);
      expect(discountRows.map((r) => r.right.contains('100')), [true, false, false]);
      expect(discountRows.last.right, contains('200'));
      expect(hasRow(doc, 'Discount'), isFalse);
    });

    test('the reason staff gave for a discount is not on the receipt', () {
      final json = viewJson(order: {
        'discount_total': 200,
        'manual_discount': 200,
        'manual_discount_reason': 'Complaint: cold food',
      });
      final doc = ReceiptDoc.build(view(json));
      expect(texts(doc).any((t) => t.contains('Complaint') || t.contains('cold food')), isFalse);
      expect(doc.toPlainText().contains('cold food'), isFalse);
      expect(hasRow(doc, 'Discount from the restaurant'), isTrue);
    });

    test('the discount lines come right after the subtotal and before the charges', () {
      final json = viewJson(order: {'discount_total': 100, 'promo_discount': 100});
      final doc = ReceiptDoc.build(view(json));
      final lefts = [for (final b in doc.blocks.whereType<ReceiptRow>()) b.left];
      final subtotal = lefts.indexOf('Subtotal');
      final offer = lefts.indexOf('Offer');
      final service = lefts.indexWhere((l) => l.startsWith('Service charge'));
      expect(subtotal, greaterThanOrEqualTo(0));
      expect(offer, subtotal + 1);
      expect(service, greaterThan(offer));
    });

    test('an order with no discount has no discount line', () {
      final doc = ReceiptDoc.build(view());
      expect(doc.blocks.whereType<ReceiptRow>().any((r) => r.right.startsWith('- ')), isFalse);
    });

    test('a cancelled order says so and gives the reason, with no amount due', () {
      final json = viewJson(order: {'status': 'cancelled', 'cancel_reason': 'An item is sold out'});
      final doc = ReceiptDoc.build(view(json));
      expect(doc.kind, ReceiptKind.cancelled);
      final t = texts(doc);
      expect(t, contains('CANCELLED ORDER'));
      expect(t, contains('Reason: An item is sold out'));
      expect(hasRow(doc, 'Amount due'), isFalse);
    });

    test('a scheduled order shows its time', () {
      final json = viewJson(order: {'scheduled_for': '2026-11-27T13:00:00'});
      final doc = ReceiptDoc.build(view(json));
      expect(doc.blocks.whereType<ReceiptRow>().any((r) => r.left == 'For' && r.right.contains('27 Nov 2026')), isTrue);
    });

    test('takeaway has no table and no customer lines when empty', () {
      final json = viewJson(order: {
        'order_type': 'takeaway',
        'table_name': null,
        'customer_name': null,
        'customer_phone': null,
      });
      final doc = ReceiptDoc.build(view(json));
      expect(hasRow(doc, 'Type', 'Takeaway'), isTrue);
      expect(hasRow(doc, 'Customer'), isFalse);
      expect(hasRow(doc, 'Phone'), isFalse);
    });
  });

  group('receipt wording from settings', () {
    test('tax registration, header and footer', () {
      final doc = ReceiptDoc.build(view(viewJson(receipt: {
        'tax_registration_no': '1234567890',
        'header_en': 'Open daily 10am to 11pm',
        'footer_en': 'Prices include all taxes',
        'footer_bn': 'সব কর অন্তর্ভুক্ত',
      })));
      final t = texts(doc);
      expect(t, contains('Tax reg. no.: 1234567890'));
      expect(t, contains('Open daily 10am to 11pm'));
      expect(t, contains('Prices include all taxes'));
    });

    test('a missing Bangla text falls back to English', () {
      final doc = ReceiptDoc.build(view(viewJson(receipt: {'header_en': 'Open daily'})), bangla: true);
      expect(texts(doc), contains('Open daily'));
    });
  });

  group('combos on a receipt', () {
    Map<String, dynamic> comboJson() => viewJson(
          order: {'subtotal': 450, 'total': 450, 'amount_due': 450, 'service_rate': 0, 'service_charge': 0, 'tax_total': 0},
          items: [
            {
              'id': 'r1',
              'quantity': 1,
              'unit_price': 250,
              'line_total': 250,
              'name_en': 'Beef burger',
              'name_bn': 'বিফ বার্গার',
              'options': [
                {'name_en': 'Extra cheese', 'name_bn': 'এক্সট্রা চিজ', 'price': 0},
              ],
              'note': 'No onion',
              'combo': {'combo_id': 'c1', 'instance': 1, 'name_en': 'Burger set', 'name_bn': 'বার্গার সেট'},
            },
            {
              'id': 'r2',
              'quantity': 1,
              'unit_price': 80,
              'line_total': 80,
              'name_en': 'Cola',
              'name_bn': 'কোলা',
              'combo': {'combo_id': 'c1', 'instance': 1, 'name_en': 'Burger set', 'name_bn': 'বার্গার সেট'},
            },
            {'id': 'r3', 'quantity': 1, 'unit_price': 120, 'line_total': 120, 'name_en': 'Fries'},
          ],
        );

    test('a combo is one line with its dishes listed under it', () {
      final doc = ReceiptDoc.build(view(comboJson()));
      final items = doc.blocks.whereType<ReceiptItem>().toList();
      expect(items.length, 2);
      expect(items.first.quantity, '1 x');
      expect(items.first.name, 'Burger set');
      expect(items.first.amount, contains('330'));
      expect(items.first.details, [
        '1 x Beef burger (Extra cheese)',
        '1 x Cola',
        'Note: No onion',
      ]);
      expect(items.last.name, 'Fries');
    });

    test('a combo in Bangla', () {
      final doc = ReceiptDoc.build(view(comboJson()), bangla: true);
      final first = doc.blocks.whereType<ReceiptItem>().first;
      expect(first.name, 'বার্গার সেট');
      expect(first.details.first, '১ x বিফ বার্গার (এক্সট্রা চিজ)');
      expect(first.details.last, 'নোট: No onion');
    });

    test('the plain text keeps the combo and its dishes', () {
      final text = ReceiptDoc.build(view(comboJson())).toPlainText();
      expect(text, contains('1 x Burger set'));
      expect(text, contains('1 x Cola'));
    });
  });

  group('Bangla receipts', () {
    final doc = ReceiptDoc.build(view(), bangla: true);

    test('every discount line is in Bangla', () {
      final json = viewJson(order: {
        'discount_total': 300,
        'loyalty_discount': 100,
        'loyalty_points_redeemed': 200,
        'manual_discount': 200,
        'manual_discount_reason': 'Regular guest',
      });
      final bn = ReceiptDoc.build(view(json), bangla: true);
      expect(hasRow(bn, 'পয়েন্ট ব্যবহার (২০০)'), isTrue);
      expect(hasRow(bn, 'রেস্টুরেন্টের ডিসকাউন্ট'), isTrue);
      expect(texts(bn).any((t) => t.contains('Regular guest')), isFalse);
    });

    test('names and labels are in Bangla', () {
      final t = texts(doc);
      expect(t.first, 'বিরিয়ানি হাউস');
      expect(t, contains('গুলশান'));
      expect(t, contains('বিল'));
      expect(hasRow(doc, 'অর্ডার', '#১০৪২'), isTrue);
      expect(hasRow(doc, 'মোট'), isTrue);
    });

    test('digits are Bangla and an item without a Bangla name keeps English', () {
      final items = doc.blocks.whereType<ReceiptItem>().toList();
      expect(items.first.quantity, '২ x');
      expect(items.first.name, 'বিফ বার্গার');
      expect(items.last.name, 'Cola');
      expect(items.first.amount.contains('৬'), isTrue);
    });

    test('flag is kept', () {
      expect(doc.bangla, isTrue);
    });
  });

  group('plain text', () {
    final doc = ReceiptDoc.build(view());

    test('reads like a short message', () {
      final text = doc.toPlainText();
      final lines = text.split('\n');
      expect(lines.first, 'Biryani House');
      expect(text, contains('Order: #1042'));
      expect(text, contains('2 x Beef burger'));
      expect(text, contains('   + Extra cheese'));
      expect(text, contains('Total:'));
      expect(text, contains('Amount due:'));
    });

    test('has no blank line twice in a row and does not end with one', () {
      final text = doc.toPlainText();
      expect(text.contains('\n\n\n'), isFalse);
      expect(text.endsWith('\n'), isFalse);
    });

    test('adds the tracking link when given', () {
      final text = doc.toPlainText(trackingUrl: 'https://menu.example.com/o/abc');
      expect(text.endsWith('Follow your order: https://menu.example.com/o/abc'), isTrue);
    });

    test('ignores an empty link', () {
      expect(doc.toPlainText(trackingUrl: '  '), doc.toPlainText());
    });
  });

  group('receiptDateTime', () {
    final t = DateTime(2026, 11, 26, 17, 5);

    test('English', () {
      expect(receiptDateTime(t), '26 Nov 2026, 5:05 PM');
    });

    test('Bangla digits', () {
      final text = receiptDateTime(t, bangla: true);
      expect(text.contains('২৬'), isTrue);
      expect(text.contains('২০২৬'), isTrue);
    });
  });
}
