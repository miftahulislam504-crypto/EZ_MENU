import 'package:ez_menu/features/ordering/order_labels.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const serviceCodes = ['disabled', 'no_bill', 'too_many', 'table_not_found'];
  const rescheduleCodes = [
    'not_allowed',
    'limit',
    'already_accepted',
    'too_late',
    'too_soon',
    'too_far',
    'closed_at_time',
    'slot_full',
    'not_scheduled',
  ];

  group('serviceErrorText', () {
    test('every code of create_service_request has wording in both languages', () {
      final seen = <String>{};
      for (final code in serviceCodes) {
        final en = serviceErrorText(code, bangla: false);
        final bn = serviceErrorText(code, bangla: true);
        expect(en, isNotEmpty, reason: code);
        expect(bn, isNotEmpty, reason: code);
        expect(en == bn, isFalse, reason: code);
        seen.add(en);
      }
      expect(seen.length, serviceCodes.length);
    });

    test('an unknown code gets the general sentence', () {
      expect(serviceErrorText('weird', bangla: false), 'The request could not be sent. Please try again.');
      expect(serviceErrorText(null, bangla: false), 'The request could not be sent. Please try again.');
    });

    test('some wording is specific', () {
      expect(serviceErrorText('no_bill', bangla: false), 'There is nothing to pay yet.');
    });
  });

  group('rescheduleErrorText', () {
    test('every code of reschedule_order_customer has its own wording in both languages', () {
      final seen = <String>{};
      for (final code in rescheduleCodes) {
        final en = rescheduleErrorText(code, bangla: false);
        final bn = rescheduleErrorText(code, bangla: true);
        expect(en, isNotEmpty, reason: code);
        expect(bn, isNotEmpty, reason: code);
        expect(en == bn, isFalse, reason: code);
        seen.add(en);
      }
      expect(seen.length, rescheduleCodes.length);
    });

    test('an unknown code gets the general sentence', () {
      expect(rescheduleErrorText('weird', bangla: false), 'The time could not be changed.');
      expect(rescheduleErrorText(null, bangla: true), 'সময় বদলানো যায়নি।');
    });

    test('the limit is named', () {
      expect(rescheduleErrorText('limit', bangla: false).contains('3 times'), isTrue);
    });

    test('the sentences that need a phone call say so', () {
      for (final code in ['not_allowed', 'limit', 'already_accepted', 'too_late']) {
        expect(rescheduleErrorText(code, bangla: false).contains('call'), isTrue, reason: code);
      }
    });
  });

  group('formatWhen', () {
    final now = DateTime(2026, 12, 2, 9);

    test('today and tomorrow are named', () {
      expect(formatWhen(DateTime(2026, 12, 2, 19, 30), now: now).startsWith('Today, '), isTrue);
      expect(formatWhen(DateTime(2026, 12, 3, 8, 0), now: now).startsWith('Tomorrow, '), isTrue);
      expect(formatWhen(DateTime(2026, 12, 2, 19, 30), now: now, bangla: true).startsWith('আজ, '), isTrue);
    });

    test('later days show the day', () {
      final text = formatWhen(DateTime(2026, 12, 9, 12, 0), now: now);
      expect(text.startsWith('Today'), isFalse);
      expect(text.startsWith('Tomorrow'), isFalse);
      expect(text.contains('12'), isTrue);
    });
  });
}
