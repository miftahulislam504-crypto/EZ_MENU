import 'dart:typed_data';

import 'package:ez_menu/features/orders/alert_tone.dart';
import 'package:flutter_test/flutter_test.dart';

String ascii(Uint8List bytes, int start, int length) =>
    String.fromCharCodes(bytes.sublist(start, start + length));

void main() {
  group('buildAlertWav', () {
    for (final tone in AlertTone.values) {
      test('${tone.name} is a valid 16 bit mono WAV file', () {
        final bytes = buildAlertWav(tone);
        final data = ByteData.sublistView(bytes);
        expect(ascii(bytes, 0, 4), 'RIFF');
        expect(ascii(bytes, 8, 4), 'WAVE');
        expect(ascii(bytes, 12, 4), 'fmt ');
        expect(ascii(bytes, 36, 4), 'data');
        expect(data.getUint16(20, Endian.little), 1); // PCM
        expect(data.getUint16(22, Endian.little), 1); // mono
        expect(data.getUint32(24, Endian.little), alertSampleRate);
        expect(data.getUint16(34, Endian.little), 16);
        final dataLength = data.getUint32(40, Endian.little);
        expect(dataLength, bytes.length - 44);
        expect(data.getUint32(4, Endian.little), bytes.length - 8);
        expect(dataLength % 2, 0);
      });

      test('${tone.name} is audible, not clipped, and ends quietly', () {
        final bytes = buildAlertWav(tone);
        final data = ByteData.sublistView(bytes);
        final count = (bytes.length - 44) ~/ 2;
        var peak = 0;
        for (var i = 0; i < count; i++) {
          final v = data.getInt16(44 + i * 2, Endian.little).abs();
          if (v > peak) peak = v;
        }
        expect(peak, greaterThan(4000), reason: 'too quiet');
        expect(peak, lessThanOrEqualTo(32000), reason: 'clipped');
        final last = data.getInt16(44 + (count - 1) * 2, Endian.little).abs();
        final first = data.getInt16(44, Endian.little).abs();
        expect(last, lessThan(500), reason: 'click at the end');
        expect(first, lessThan(500), reason: 'click at the start');
      });
    }

    test('lengths are short enough to repeat without annoying', () {
      for (final tone in AlertTone.values) {
        final length = alertToneLength(tone);
        expect(length.inMilliseconds, inInclusiveRange(500, 2000), reason: tone.name);
      }
    });

    test('the same tone always gives the same bytes', () {
      expect(buildAlertWav(AlertTone.bell), orderedEquals(buildAlertWav(AlertTone.bell)));
    });

    test('tones differ', () {
      final a = buildAlertWav(AlertTone.chime);
      final b = buildAlertWav(AlertTone.beep);
      expect(a.length == b.length && a.toString() == b.toString(), isFalse);
    });
  });

  group('tone names', () {
    test('round trip and fallback', () {
      for (final tone in AlertTone.values) {
        expect(alertToneFromName(tone.name), tone);
        expect(alertToneLabel(tone), isNotEmpty);
        expect(alertToneHint(tone), isNotEmpty);
      }
      expect(alertToneFromName('foghorn'), AlertTone.chime);
      expect(alertToneFromName(null), AlertTone.chime);
    });
  });

  group('OrderAlertPrefs', () {
    test('encode and decode keep everything', () {
      const prefs = OrderAlertPrefs(
        soundOn: false,
        tone: AlertTone.bell,
        volume: 0.5,
        repeatWhileOverdue: false,
        quietHoursOn: true,
        quietStartMinute: 23 * 60 + 30,
        quietEndMinute: 6 * 60,
      );
      final back = OrderAlertPrefs.decode(prefs.encode());
      expect(back.soundOn, isFalse);
      expect(back.tone, AlertTone.bell);
      expect(back.volume, 0.5);
      expect(back.repeatWhileOverdue, isFalse);
      expect(back.quietHoursOn, isTrue);
      expect(back.quietStartMinute, 23 * 60 + 30);
      expect(back.quietEndMinute, 6 * 60);
    });

    test('nothing saved gives the defaults', () {
      final p = OrderAlertPrefs.decode(null);
      expect(p.soundOn, isTrue);
      expect(p.tone, AlertTone.chime);
      expect(p.quietHoursOn, isFalse);
      expect(OrderAlertPrefs.decode('').soundOn, isTrue);
    });

    test('garbage gives the defaults instead of an error', () {
      expect(OrderAlertPrefs.decode('{not json').soundOn, isTrue);
      expect(OrderAlertPrefs.decode('[1,2]').tone, AlertTone.chime);
      final p = OrderAlertPrefs.decode(
        '{"soundOn":"yes","tone":7,"volume":"loud","quietStartMinute":99999,"quietEndMinute":-4}',
      );
      expect(p.soundOn, isTrue);
      expect(p.volume, 0.8);
      expect(p.quietStartMinute, 22 * 60);
      expect(p.quietEndMinute, 7 * 60);
    });

    test('volume stays inside the allowed range', () {
      expect(OrderAlertPrefs.decode('{"volume": 5}').volume, 1.0);
      expect(OrderAlertPrefs.decode('{"volume": 0}').volume, 0.2);
    });

    test('quiet hours across midnight', () {
      const p = OrderAlertPrefs(quietHoursOn: true, quietStartMinute: 22 * 60, quietEndMinute: 7 * 60);
      expect(p.isQuietNow(DateTime(2026, 11, 26, 23, 0)), isTrue);
      expect(p.isQuietNow(DateTime(2026, 11, 26, 3, 0)), isTrue);
      expect(p.isQuietNow(DateTime(2026, 11, 26, 6, 59)), isTrue);
      expect(p.isQuietNow(DateTime(2026, 11, 26, 7, 0)), isFalse);
      expect(p.isQuietNow(DateTime(2026, 11, 26, 14, 0)), isFalse);
      expect(p.isQuietNow(DateTime(2026, 11, 26, 22, 0)), isTrue);
    });

    test('quiet hours inside one day', () {
      const p = OrderAlertPrefs(quietHoursOn: true, quietStartMinute: 14 * 60, quietEndMinute: 16 * 60);
      expect(p.isQuietNow(DateTime(2026, 11, 26, 15, 0)), isTrue);
      expect(p.isQuietNow(DateTime(2026, 11, 26, 16, 0)), isFalse);
      expect(p.isQuietNow(DateTime(2026, 11, 26, 13, 59)), isFalse);
    });

    test('off, or an empty window, is never quiet', () {
      expect(const OrderAlertPrefs().isQuietNow(DateTime(2026, 11, 26, 23)), isFalse);
      const same = OrderAlertPrefs(quietHoursOn: true, quietStartMinute: 600, quietEndMinute: 600);
      expect(same.isQuietNow(DateTime(2026, 11, 26, 10)), isFalse);
    });

    test('copyWith changes only what it is given', () {
      const p = OrderAlertPrefs();
      final q = p.copyWith(tone: AlertTone.beep);
      expect(q.tone, AlertTone.beep);
      expect(q.soundOn, p.soundOn);
      expect(q.volume, p.volume);
    });

    test('clock text', () {
      expect(formatMinuteOfDay(0), '12:00 AM');
      expect(formatMinuteOfDay(7 * 60 + 5), '7:05 AM');
      expect(formatMinuteOfDay(12 * 60), '12:00 PM');
      expect(formatMinuteOfDay(22 * 60 + 30), '10:30 PM');
      expect(formatMinuteOfDay(99999), '11:59 PM');
    });
  });

  group('decideAlert', () {
    final now = DateTime(2026, 11, 26, 14, 0);
    const on = OrderAlertPrefs();

    test('rings for an arrival', () {
      expect(decideAlert(prefs: on, now: now, newArrivals: 1, overdue: 0), AlertDecision.arrival);
    });

    test('is silent with sound off', () {
      expect(
        decideAlert(prefs: on.copyWith(soundOn: false), now: now, newArrivals: 3, overdue: 2),
        AlertDecision.none,
      );
    });

    test('is silent in quiet hours', () {
      final quiet = on.copyWith(quietHoursOn: true, quietStartMinute: 13 * 60, quietEndMinute: 15 * 60);
      expect(decideAlert(prefs: quiet, now: now, newArrivals: 1, overdue: 1), AlertDecision.none);
    });

    test('repeats for an overdue order once a minute', () {
      expect(decideAlert(prefs: on, now: now, newArrivals: 0, overdue: 1), AlertDecision.overdueRepeat);
      expect(
        decideAlert(
          prefs: on,
          now: now,
          newArrivals: 0,
          overdue: 1,
          lastRingAt: now.subtract(const Duration(seconds: 30)),
        ),
        AlertDecision.none,
      );
      expect(
        decideAlert(
          prefs: on,
          now: now,
          newArrivals: 0,
          overdue: 1,
          lastRingAt: now.subtract(const Duration(seconds: 61)),
        ),
        AlertDecision.overdueRepeat,
      );
    });

    test('does not repeat when the person turned repeating off', () {
      expect(
        decideAlert(prefs: on.copyWith(repeatWhileOverdue: false), now: now, newArrivals: 0, overdue: 4),
        AlertDecision.none,
      );
    });

    test('an arrival beats the repeat timer', () {
      expect(
        decideAlert(prefs: on, now: now, newArrivals: 1, overdue: 1, lastRingAt: now),
        AlertDecision.arrival,
      );
    });

    test('nothing happening, nothing rings', () {
      expect(decideAlert(prefs: on, now: now, newArrivals: 0, overdue: 0), AlertDecision.none);
    });
  });
}
