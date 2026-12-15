import 'package:ez_menu/features/growth/growth_format.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('shortDate writes day, month name and year', () {
    expect(shortDate(DateTime(2026, 12, 6)), '6 Dec 2026');
  });

  test('clockText uses a twelve hour clock', () {
    expect(clockText(DateTime(2026, 12, 6, 0, 5)), '12:05 AM');
    expect(clockText(DateTime(2026, 12, 6, 12, 0)), '12:00 PM');
    expect(clockText(DateTime(2026, 12, 6, 19, 30)), '7:30 PM');
  });

  test('plural picks one or many', () {
    expect(plural(1, 'order'), '1 order');
    expect(plural(3, 'order'), '3 orders');
    expect(plural(2, 'dish', 'dishes'), '2 dishes');
    expect(plural(0, 'guest'), '0 guests');
  });

  test('hhmmOf trims seconds and timeText shows a clock', () {
    expect(hhmmOf('18:30:00'), '18:30');
    expect(hhmmOf(null), isNull);
    expect(timeText('18:30'), '6:30 PM');
  });

  test('daysText names the days, Monday is 1', () {
    expect(daysText([1, 3, 5]), contains('Mon'));
    expect(daysText([1, 3, 5]), contains('Fri'));
  });

  test('humanize turns a database word into plain text', () {
    expect(humanize('dine_in'), 'Dine in');
    expect(humanize('no_show'), 'No show');
  });

  test('compactCount shortens big numbers', () {
    expect(compactCount(950), '950');
    expect(compactCount(1200), isNot('1200'));
  });
}
