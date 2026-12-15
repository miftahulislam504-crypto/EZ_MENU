import 'package:ez_menu/features/orders/alert_tone.dart';
import 'package:ez_menu/features/orders/board_engine.dart';
import 'package:ez_menu/features/orders/order_summary.dart';
import 'package:flutter_test/flutter_test.dart';

OrderSummary o(String no, {String status = 'new', DateTime? placed}) => OrderSummary(
      id: 'id$no',
      orderNo: no,
      orderType: 'dine_in',
      status: status,
      placedAt: placed,
    );

void main() {
  final t0 = DateTime(2026, 11, 26, 12, 0);
  const on = OrderAlertPrefs();

  test('the first refresh announces nothing but still counts', () {
    final engine = BoardEngine();
    final u = engine.apply([o('1', placed: t0), o('2', placed: t0)], now: t0, alertMinutes: 5);
    expect(u.firstLoad, isTrue);
    expect(u.arrivals, isEmpty);
    expect(u.attention, 2);
    expect(u.overdue, 0);
  });

  test('a later order is an arrival once', () {
    final engine = BoardEngine();
    engine.apply([o('1', placed: t0)], now: t0, alertMinutes: 5);
    final list = [o('1', placed: t0), o('2', placed: t0)];
    final second = engine.apply(list, now: t0, alertMinutes: 5);
    expect(second.firstLoad, isFalse);
    expect(second.arrivals.map((e) => e.orderNo).toList(), ['2']);
    final third = engine.apply(list, now: t0, alertMinutes: 5);
    expect(third.arrivals, isEmpty);
  });

  test('an auto-accepted order still rings', () {
    final engine = BoardEngine();
    engine.apply(const [], now: t0, alertMinutes: 5);
    final u = engine.apply([o('7', status: 'confirmed')], now: t0, alertMinutes: 5);
    expect(u.arrivals.length, 1);
    expect(u.attention, 0);
  });

  test('an online order rings when it is paid, not while pending', () {
    final engine = BoardEngine();
    engine.apply(const [], now: t0, alertMinutes: 5);
    final pending = engine.apply([o('9', status: 'pending_payment')], now: t0, alertMinutes: 5);
    expect(pending.arrivals, isEmpty);
    final paid = engine.apply([o('9', status: 'new')], now: t0, alertMinutes: 5);
    expect(paid.arrivals.map((e) => e.orderNo).toList(), ['9']);
  });

  test('an order this device changed does not ring', () {
    final engine = BoardEngine();
    engine.apply(const [], now: t0, alertMinutes: 5);
    engine.markKnown('id5');
    final u = engine.apply([o('5', status: 'confirmed')], now: t0, alertMinutes: 5);
    expect(u.arrivals, isEmpty);
  });

  test('an order that left and a new one with another id', () {
    final engine = BoardEngine();
    engine.apply([o('1')], now: t0, alertMinutes: 5);
    engine.apply(const [], now: t0, alertMinutes: 5);
    final u = engine.apply([o('2')], now: t0, alertMinutes: 5);
    expect(u.arrivals.single.orderNo, '2');
  });

  test('overdue grows with time', () {
    final engine = BoardEngine();
    final list = [o('1', placed: t0)];
    expect(engine.apply(list, now: t0.add(const Duration(minutes: 4)), alertMinutes: 5).overdue, 0);
    expect(engine.apply(list, now: t0.add(const Duration(minutes: 5)), alertMinutes: 5).overdue, 1);
  });

  test('reset starts a fresh baseline', () {
    final engine = BoardEngine();
    engine.apply([o('1')], now: t0, alertMinutes: 5);
    engine.reset();
    final u = engine.apply([o('1'), o('2')], now: t0, alertMinutes: 5);
    expect(u.firstLoad, isTrue);
    expect(u.arrivals, isEmpty);
    expect(engine.lastRingAt, isNull);
  });

  group('ringing', () {
    test('rings for an arrival and remembers when', () {
      final engine = BoardEngine();
      engine.apply(const [], now: t0, alertMinutes: 5);
      final u = engine.apply([o('1', placed: t0)], now: t0, alertMinutes: 5);
      expect(engine.decide(u, on, t0), AlertDecision.arrival);
      expect(engine.lastRingAt, t0);
    });

    test('an overdue order repeats once a minute, not on every refresh', () {
      final engine = BoardEngine();
      final list = [o('1', placed: t0)];
      var now = t0.add(const Duration(minutes: 6));
      var u = engine.apply(list, now: now, alertMinutes: 5);
      expect(engine.decide(u, on, now), AlertDecision.overdueRepeat);
      now = now.add(const Duration(seconds: 15));
      u = engine.apply(list, now: now, alertMinutes: 5);
      expect(engine.decide(u, on, now), AlertDecision.none);
      now = now.add(const Duration(seconds: 50));
      u = engine.apply(list, now: now, alertMinutes: 5);
      expect(engine.decide(u, on, now), AlertDecision.overdueRepeat);
    });

    test('accepting the order stops the repeat', () {
      final engine = BoardEngine();
      var now = t0.add(const Duration(minutes: 6));
      var u = engine.apply([o('1', placed: t0)], now: now, alertMinutes: 5);
      expect(engine.decide(u, on, now), AlertDecision.overdueRepeat);
      now = now.add(const Duration(minutes: 2));
      u = engine.apply([o('1', status: 'confirmed', placed: t0)], now: now, alertMinutes: 5);
      expect(engine.decide(u, on, now), AlertDecision.none);
    });

    test('sound off stays silent but arrivals are still consumed', () {
      final engine = BoardEngine();
      engine.apply(const [], now: t0, alertMinutes: 5);
      final list = [o('1', placed: t0)];
      final u = engine.apply(list, now: t0, alertMinutes: 5);
      expect(engine.decide(u, on.copyWith(soundOn: false), t0), AlertDecision.none);
      expect(engine.lastRingAt, isNull);
      final later = engine.apply(list, now: t0, alertMinutes: 5);
      expect(engine.decide(later, on, t0), AlertDecision.none);
    });
  });
}
