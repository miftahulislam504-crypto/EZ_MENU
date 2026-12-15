import 'package:ez_menu/features/ordering/order_labels.dart';
import 'package:ez_menu/features/ordering/order_models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('statuses', () {
    test('every status has a label in both languages', () {
      for (final status in OrderStatus.all) {
        final en = statusLabel(status, bangla: false);
        final bn = statusLabel(status, bangla: true);
        expect(en.isNotEmpty && en != status, isTrue, reason: status);
        expect(bn.isNotEmpty && bn != status, isTrue, reason: status);
      }
    });

    test('wording follows the order type', () {
      expect(statusLabel(OrderStatus.ready, bangla: false, orderType: 'takeaway'), 'Ready for pickup');
      expect(statusLabel(OrderStatus.served, bangla: false, orderType: 'delivery'), 'Delivered');
      expect(statusLabel(OrderStatus.served, bangla: false, orderType: 'dine_in'), 'Served');
    });

    test('final and active', () {
      expect(OrderStatus.isFinal(OrderStatus.completed), isTrue);
      expect(OrderStatus.isFinal(OrderStatus.cancelled), isTrue);
      expect(OrderStatus.isFinal(OrderStatus.rejected), isTrue);
      expect(OrderStatus.isActive(OrderStatus.preparing), isTrue);
      expect(OrderStatus.isActive(OrderStatus.pendingPayment), isTrue);
    });
  });

  group('progress', () {
    test('delivery has a rider step, others have a ready step', () {
      expect(progressSteps('delivery'), contains(OrderStatus.outForDelivery));
      expect(progressSteps('delivery'), isNot(contains(OrderStatus.ready)));
      expect(progressSteps('takeaway'), contains(OrderStatus.ready));
      expect(progressSteps('dine_in').last, OrderStatus.served);
    });

    test('index of a status', () {
      expect(progressIndex(OrderStatus.pendingPayment, 'takeaway'), -1);
      expect(progressIndex(OrderStatus.fresh, 'takeaway'), 0);
      expect(progressIndex(OrderStatus.completed, 'takeaway'), 4);
      expect(progressIndex(OrderStatus.ready, 'delivery'), progressIndex(OrderStatus.preparing, 'delivery'));
    });
  });

  group('refusal codes', () {
    const blockers = [
      'branch_not_found', 'ordering_disabled', 'type_disabled', 'schedule_required', 'temporarily_closed',
      'branch_closed', 'schedule_not_allowed', 'schedule_too_soon', 'schedule_too_far', 'closed_at_time',
      'empty_cart', 'too_many_lines', 'zone_required', 'zone_invalid', 'min_order', 'payment_unavailable',
      'table_required', 'table_invalid', 'name_required', 'phone_required', 'phone_invalid',
      'address_required', 'payment_invalid', 'online_required', 'online_unavailable', 'too_many_orders',
    ];

    test('every blocker has a sentence in both languages', () {
      for (final code in blockers) {
        expect(blockerText(code, bangla: false).contains('cannot be placed right now'), isFalse, reason: code);
        expect(blockerText(code, bangla: true).contains('দেওয়া যাচ্ছে না'), isFalse, reason: code);
      }
    });

    test('an unknown code falls back to a generic line', () {
      expect(blockerText('something_new', bangla: false), contains('cannot be placed'));
    });

    test('the minimum order is spelled out', () {
      final text = blockerText('min_order', bangla: false, minOrder: 300);
      expect(text, contains('300'));
      expect(blockerText('min_order', bangla: false), isNot(contains('300')));
    });

    test('line issues and what can be removed', () {
      for (final code in ['bad_quantity', 'item_removed', 'sold_out', 'not_served_now', 'unknown_option',
        'option_unavailable', 'option_required', 'option_too_few', 'option_too_many']) {
        expect(issueText(code, bangla: false).isNotEmpty, isTrue);
      }
      expect(issueMeansRemove('sold_out'), isTrue);
      expect(issueMeansRemove('item_removed'), isTrue);
      expect(issueMeansRemove('not_served_now'), isTrue);
      expect(issueMeansRemove('option_required'), isFalse);
    });

    test('cancel and payment messages', () {
      expect(cancelErrorText('already_accepted', bangla: false), contains('accepted'));
      expect(cancelErrorText('paid', bangla: false), contains('paid'));
      expect(cancelErrorText(null, bangla: false), contains('could not be cancelled'));
      for (final r in ['success', 'failed', 'cancelled', 'pending', 'unknown', null]) {
        expect(payResultText(r, bangla: false).isNotEmpty, isTrue);
        expect(payResultText(r, bangla: true).isNotEmpty, isTrue);
      }
    });
  });

  group('dates and times', () {
    final now = DateTime(2026, 11, 25, 12);

    test('clock', () {
      expect(formatClock(DateTime(2026, 11, 25, 17, 30)), '5:30 PM');
      expect(formatClock(DateTime(2026, 11, 25, 0, 5)), '12:05 AM');
      expect(formatClock(DateTime(2026, 11, 25, 12, 0)), '12:00 PM');
      expect(formatClock(DateTime(2026, 11, 25, 17, 30), bangla: true), '৫:৩০ PM');
    });

    test('when', () {
      expect(formatWhen(DateTime(2026, 11, 25, 17, 30), now: now), 'Today, 5:30 PM');
      expect(formatWhen(DateTime(2026, 11, 26, 13), now: now), 'Tomorrow, 1:00 PM');
      expect(formatWhen(DateTime(2026, 11, 28, 13), now: now), '28 Nov, 1:00 PM');
    });

    test('minutes', () {
      expect(formatMinutes(25), '25 min');
      expect(formatMinutes(60), '1 hr');
      expect(formatMinutes(70), '1 hr 10 min');
      expect(formatMinutes(25, bangla: true), '২৫ মিনিট');
    });

    test('ago', () {
      expect(formatAgo(now.subtract(const Duration(seconds: 20)), now: now), 'just now');
      expect(formatAgo(now.subtract(const Duration(minutes: 5)), now: now), '5 min ago');
      expect(formatAgo(now.subtract(const Duration(hours: 2)), now: now), '2 hr ago');
      expect(formatAgo(now.subtract(const Duration(days: 2)), now: now), '23 Nov, 12:00 PM');
    });
  });
}
