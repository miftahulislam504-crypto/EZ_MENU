import 'package:ez_menu/features/ordering/order_models.dart';
import 'package:ez_menu/features/orders/timeline_text.dart';
import 'package:flutter_test/flutter_test.dart';

OrderEventView ev(
  String kind, {
  String? from,
  String? to,
  String actor = 'staff',
  String? message,
  Map<String, dynamic> meta = const {},
}) =>
    OrderEventView(
      id: '$kind${message ?? ''}${to ?? ''}',
      kind: kind,
      fromStatus: from,
      toStatus: to,
      actorKind: actor,
      message: message,
      meta: meta,
      createdAt: DateTime(2026, 11, 26, 12),
    );

void main() {
  test('actor labels', () {
    expect(actorLabel('customer'), 'Customer');
    expect(actorLabel('gateway'), 'Payment gateway');
    expect(actorLabel('staff'), 'Staff');
    expect(actorLabel('system'), 'System');
    expect(actorLabel(null), '');
  });

  test('placed and an accepted-by-system order', () {
    final t = buildTimeline([
      ev('placed', actor: 'customer', to: 'new', message: 'Order placed'),
      ev('status', from: 'new', to: 'confirmed', actor: 'system', message: 'Accepted automatically'),
    ]);
    expect(t.length, 2);
    expect(t.first.title, 'Order placed');
    expect(t.first.details, isEmpty);
    expect(t.first.actor, 'Customer');
    expect(t.last.title, 'Accepted');
    expect(t.last.details, ['Accepted automatically']);
    expect(t.last.actor, 'System');
  });

  test('a placed order waiting for online payment keeps its message', () {
    final t = buildTimeline([
      ev('placed', actor: 'customer', message: 'Order placed, waiting for online payment'),
    ]);
    expect(t.single.details, ['Order placed, waiting for online payment']);
  });

  test('a plain status move has no details', () {
    final t = buildTimeline([ev('status', from: 'confirmed', to: 'preparing')]);
    expect(t.single.title, 'Preparing');
    expect(t.single.details, isEmpty);
    expect(t.single.warning, isFalse);
  });

  test('cancel and decline show the reason and stand out', () {
    final t = buildTimeline([
      ev('status', from: 'new', to: 'rejected', message: 'An item is sold out'),
      ev('status', from: 'preparing', to: 'cancelled', message: 'Duplicate order'),
    ]);
    expect(t.first.title, 'Declined');
    expect(t.first.details, ['Reason: An item is sold out']);
    expect(t.first.warning, isTrue);
    expect(t.last.title, 'Cancelled');
    expect(t.last.warning, isTrue);
  });

  test('a payment with amount, method and reference', () {
    final t = buildTimeline([
      ev('payment', message: 'Payment received', meta: {'method': 'mfs', 'amount': 500, 'reference': '9XK2LM'}),
    ]);
    expect(t.single.title, 'Payment received');
    expect(t.single.details.first, contains('500'));
    expect(t.single.details.first, contains('bKash'));
    expect(t.single.details.last, 'Reference: 9XK2LM');
    expect(t.single.warning, isFalse);
  });

  test('gateway messages', () {
    final t = buildTimeline([
      ev('payment', actor: 'gateway', message: 'Online payment confirmed by the gateway', meta: {'amount': 800, 'channel': 'bKash'}),
      ev('payment', actor: 'gateway', message: 'Online payment failed', meta: {'tran_id': 'x', 'reason': 'Insufficient balance'}),
      ev('payment', actor: 'gateway', message: 'Gateway confirmed a different amount.', meta: {'expected': 800, 'received': 700}),
    ]);
    expect(t[0].details, contains('Channel: bKash'));
    expect(t[0].warning, isFalse);
    expect(t[1].warning, isTrue);
    expect(t[1].details, contains('Reason: Insufficient balance'));
    expect(t[2].warning, isTrue);
    expect(t[2].details.single, contains('Expected'));
  });

  test('a refund', () {
    final t = buildTimeline([
      ev('refund', message: 'Paid twice', meta: {'method': 'cash', 'amount': 120}),
    ]);
    expect(t.single.title, startsWith('Refund'));
    expect(t.single.title, contains('120'));
    expect(t.single.details, ['Returned by Cash', 'Reason: Paid twice']);
  });

  test('an edit lists lines, totals and the reason', () {
    final t = buildTimeline([
      ev('edit', message: 'Item sold out', meta: {
        'changes': [
          {'line_no': 1, 'name': 'Beef burger', 'from': 2, 'to': 1},
          {'line_no': 2, 'name': 'Cola', 'from': 1, 'to': 0},
        ],
        'total_before': 760,
        'total_after': 400,
      }),
    ]);
    final d = t.single.details;
    expect(t.single.title, 'Items changed');
    expect(d[0], 'Beef burger: 2 to 1');
    expect(d[1], 'Cola: removed');
    expect(d[2], contains('760'));
    expect(d[2], contains('400'));
    expect(d.last, 'Reason: Item sold out');
  });

  test('a discount shows what was taken off, why and the new total', () {
    final t = buildTimeline([
      ev('discount', meta: {
        'amount': 150,
        'reason': 'Regular guest',
        'total_before': 900,
        'total_after': 750,
      }),
    ]);
    final entry = t.single;
    expect(entry.kind, TimelineKind.discount);
    expect(entry.title, startsWith('Discount'));
    expect(entry.title, contains('150'));
    expect(entry.details.first, 'Reason: Regular guest');
    expect(entry.details.last, contains('900'));
    expect(entry.details.last, contains('750'));
    expect(entry.actor, 'Staff');
  });

  test('a discount taken off again is said so and shows no reason', () {
    final t = buildTimeline([
      ev('discount', meta: {'amount': 0, 'reason': 'old reason', 'total_before': 750, 'total_after': 900}),
    ]);
    expect(t.single.title, 'Discount removed');
    expect(t.single.details.any((d) => d.startsWith('Reason')), isFalse);
    expect(t.single.details.single, contains('900'));
  });

  test('a discount with odd or missing meta does not crash', () {
    final t = buildTimeline([
      ev('discount'),
      ev('discount', meta: {'amount': 'abc', 'reason': 5}),
      ev('discount', meta: {'amount': '40', 'reason': '   '}),
    ]);
    expect(t.length, 3);
    expect(t[0].title, 'Discount removed');
    expect(t[1].title, 'Discount removed');
    expect(t[2].title, contains('40'));
    expect(t[2].details, isEmpty);
  });

  test('odd meta does not crash', () {
    final t = buildTimeline([
      ev('edit', meta: {'changes': 'nope'}),
      ev('payment', message: 'x', meta: {'amount': 'abc'}),
      ev('refund', meta: {}),
    ]);
    expect(t.length, 3);
  });

  test('notes and system messages show; empty ones are skipped', () {
    final t = buildTimeline([
      ev('note', message: 'Customer called'),
      ev('system'),
      ev('system', message: 'Reminder sent', actor: 'system'),
    ]);
    expect(t.map((e) => e.title).toList(), ['Customer called', 'Reminder sent']);
  });

  test('uses the order currency', () {
    final t = buildTimeline(
      [ev('payment', message: 'Payment received', meta: {'method': 'cash', 'amount': 5})],
      currency: 'USD',
    );
    expect(t.single.details.first.contains('\$') || t.single.details.first.contains('USD'), isTrue);
  });
}
