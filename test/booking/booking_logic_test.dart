import 'package:ez_menu/features/booking/booking_logic.dart';
import 'package:ez_menu/features/booking/booking_models.dart';
import 'package:flutter_test/flutter_test.dart';

BookingInfo info({int min = 1, int max = 8, int notice = 60, int ahead = 14}) => BookingInfo.parse({
      'enabled': true,
      'min_guests': min,
      'max_guests': max,
      'min_notice_min': notice,
      'max_days_ahead': ahead,
    });

void main() {
  group('bookingErrorText', () {
    test('known codes have their own sentence in both languages', () {
      for (final code in [
        'disabled',
        'name_required',
        'phone_invalid',
        'guests_invalid',
        'too_soon',
        'too_far',
        'time_invalid',
        'closed_then',
        'too_many_open',
        'unavailable',
      ]) {
        final en = bookingErrorText(code, bangla: false);
        final bn = bookingErrorText(code, bangla: true);
        expect(en, isNotEmpty);
        expect(bn, isNotEmpty);
        expect(en, isNot(bookingErrorText('whatever', bangla: false)));
        expect(bn, isNot(en));
      }
    });

    test('an unknown code gives the general sentence', () {
      expect(bookingErrorText(null, bangla: false), contains('could not be made'));
      expect(bookingErrorText('x', bangla: true), isNotEmpty);
    });
  });

  group('bookingStatusInfo', () {
    test('every state has a label and a tone', () {
      const tones = {
        'requested': 'wait',
        'confirmed': 'ok',
        'seated': 'ok',
        'completed': 'neutral',
        'rejected': 'bad',
        'cancelled': 'neutral',
        'no_show': 'bad',
      };
      tones.forEach((status, tone) {
        final i = bookingStatusInfo(status, bangla: false);
        expect(i.tone, tone, reason: status);
        expect(i.label, isNotEmpty);
        expect(i.text, isNotEmpty);
        expect(bookingStatusInfo(status, bangla: true).label, isNot(i.label));
      });
    });

    test('an unknown state falls back to the raw word', () {
      final i = bookingStatusInfo('later', bangla: false);
      expect(i.label, 'later');
      expect(i.tone, 'neutral');
    });
  });

  group('validateBookingForm', () {
    final rules = info(min: 2, max: 6);

    test('accepts a complete form, Bangla digits included', () {
      expect(validateBookingForm(name: 'Rafi', phone: '01712345678', guests: '4', info: rules, bangla: false), isNull);
      expect(validateBookingForm(name: 'Rafi', phone: '০১৭১২৩৪৫৬৭৮', guests: '৪', info: rules, bangla: true), isNull);
    });

    test('asks for a name first, then the number, then the guests', () {
      expect(validateBookingForm(name: ' ', phone: '017', guests: '4', info: rules, bangla: false),
          bookingErrorText('name_required', bangla: false));
      expect(validateBookingForm(name: 'Rafi', phone: '123', guests: '4', info: rules, bangla: false),
          bookingErrorText('phone_invalid', bangla: false));
      expect(validateBookingForm(name: 'Rafi', phone: '01712345678', guests: '1', info: rules, bangla: false),
          contains('2 to 6'));
      expect(validateBookingForm(name: 'Rafi', phone: '01712345678', guests: '7', info: rules, bangla: false),
          contains('2 to 6'));
      expect(validateBookingForm(name: 'Rafi', phone: '01712345678', guests: 'many', info: rules, bangla: false),
          isNotNull);
    });
  });

  group('booking days', () {
    final rules = info(notice: 120, ahead: 3);

    test('the first day moves to tomorrow when the notice runs past midnight', () {
      final late = DateTime(2026, 12, 7, 23, 0);
      expect(firstBookableDay(late, rules), DateTime(2026, 12, 8));
      expect(firstBookableDay(DateTime(2026, 12, 7, 10, 0), rules), DateTime(2026, 12, 7));
    });

    test('the list stops at the last day that may be booked', () {
      final now = DateTime(2026, 12, 7, 10, 0);
      final days = bookingDays(now, rules, count: 10);
      expect(days.first, DateTime(2026, 12, 7));
      expect(days.last, DateTime(2026, 12, 10));
      expect(days, hasLength(4));
    });

    test('labels say today and tomorrow, then the weekday and date', () {
      final now = DateTime(2026, 12, 7, 10, 0);
      expect(bookingDayLabel(DateTime(2026, 12, 7), now, bangla: false), 'Today');
      expect(bookingDayLabel(DateTime(2026, 12, 8), now, bangla: false), 'Tomorrow');
      expect(bookingDayLabel(DateTime(2026, 12, 9), now, bangla: false), 'Wed 9 Dec');
      expect(bookingDayLabel(DateTime(2026, 12, 7), now, bangla: true), 'আজ');
    });
  });

  group('parsing', () {
    test('a disabled branch gives the empty info', () {
      expect(BookingInfo.parse({'enabled': false}).enabled, isFalse);
      expect(BookingInfo.parse(null).enabled, isFalse);
      expect(BookingInfo.parse({'enabled': true, 'max_guests': 5}).enabled, isTrue);
    });

    test('a booking that came back with an error is not a view', () {
      expect(BookingView.tryParse({'error': 'not_found'}), isNull);
      expect(BookingView.tryParse('nope'), isNull);
    });

    test('a failed result keeps the error code', () {
      final r = BookingResult.parse({'ok': false, 'error': 'unavailable'});
      expect(r.ok, isFalse);
      expect(r.error, 'unavailable');
      expect(BookingResult.parse(null).error, 'unknown');
    });
  });
}
