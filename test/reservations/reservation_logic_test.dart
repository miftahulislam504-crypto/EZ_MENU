import 'package:ez_menu/features/reservations/reservation_logic.dart';
import 'package:ez_menu/features/reservations/reservation_models.dart';
import 'package:flutter_test/flutter_test.dart';

Reservation res(String id, String status, DateTime at, {String? table}) => Reservation.fromJson({
      'id': id,
      'branch_id': 'b1',
      'reservation_no': 7,
      'status': status,
      'reserved_at': at.toUtc().toIso8601String(),
      'duration_min': 90,
      'guests': 4,
      'customer_name': 'Rahim',
      'table_id': table,
      'table_name': table == null ? null : 'T$table',
    });

void main() {
  final noon = DateTime(2026, 12, 6, 12);

  group('actionsFor', () {
    test('a request can be confirmed, declined or given a table', () {
      final a = actionsFor(res('1', 'requested', noon));
      expect(a.confirm, isTrue);
      expect(a.reject, isTrue);
      expect(a.assignTable, isTrue);
      expect(a.seat, isFalse);
    });

    test('a confirmed booking can be seated or cancelled, no show only after its time', () {
      final r = res('2', 'confirmed', noon);
      final before = actionsFor(r, now: noon.subtract(const Duration(minutes: 10)));
      expect(before.seat, isTrue);
      expect(before.cancel, isTrue);
      expect(before.noShow, isFalse);
      final after = actionsFor(r, now: noon.add(const Duration(minutes: 20)));
      expect(after.noShow, isTrue);
    });

    test('finished bookings have no actions', () {
      for (final s in ['seated', 'completed', 'rejected', 'cancelled', 'no_show']) {
        expect(actionsFor(res('3', s, noon)).any, isFalse, reason: s);
      }
    });
  });

  group('lists', () {
    final list = [
      res('a', 'requested', noon),
      res('b', 'confirmed', noon.add(const Duration(hours: 2))),
      res('c', 'seated', noon.subtract(const Duration(hours: 1))),
      res('d', 'completed', noon.subtract(const Duration(hours: 5))),
      res('e', 'no_show', noon.subtract(const Duration(hours: 3))),
    ];

    test('tabs split waiting, upcoming and past', () {
      expect(filterReservations(list, ReservationTab.waiting).map((r) => r.id), ['a']);
      expect(filterReservations(list, ReservationTab.upcoming).map((r) => r.id), ['c', 'b']);
      expect(filterReservations(list, ReservationTab.past).map((r) => r.id), ['e', 'd']);
    });

    test('groupByDay groups by calendar day', () {
      final next = res('f', 'confirmed', DateTime(2026, 12, 7, 9));
      final g = groupByDay([...list, next]);
      expect(g.length, 2);
      expect(g[DateTime(2026, 12, 7)]!.single.id, 'f');
    });
  });

  test('status labels and lines', () {
    expect(reservationStatusInfo('requested').label, 'Waiting');
    expect(reservationStatusInfo('no_show').label, 'No show');
    expect(reservationLine(res('x', 'confirmed', noon, table: '5')), '4 guests, T5');
    expect(reservationLine(res('x', 'confirmed', noon)), '4 guests');
  });

  test('Reservation reads the database json', () {
    final r = res('x', 'confirmed', noon);
    expect(r.number, 7);
    expect(r.guestName, 'Rahim');
    expect(r.endsAt.difference(r.reservedAt).inMinutes, 90);
    expect(r.isOpen, isTrue);
    expect(ReservationList.parse({'pending': 2, 'reservations': []}).pending, 2);
    expect(ReservationList.parse(null).reservations, isEmpty);
  });

  group('validateNewReservation', () {
    final now = DateTime(2026, 12, 6, 10);
    final later = DateTime(2026, 12, 6, 19);

    test('a good booking passes', () {
      expect(validateNewReservation(name: 'Rahim', phone: '01712345678', guests: '4', at: later, now: now), isNull);
      expect(validateNewReservation(name: 'Rahim', phone: '', guests: '4', at: later, now: now), isNull);
    });

    test('refuses a missing name, bad phone, bad party or past time', () {
      expect(validateNewReservation(name: ' ', phone: '', guests: '4', at: later, now: now), isNotNull);
      expect(validateNewReservation(name: 'R', phone: '123', guests: '4', at: later, now: now), isNotNull);
      expect(validateNewReservation(name: 'R', phone: '', guests: '0', at: later, now: now), isNotNull);
      expect(validateNewReservation(name: 'R', phone: '', guests: '4', at: null, now: now), isNotNull);
      expect(validateNewReservation(name: 'R', phone: '', guests: '4', at: now.subtract(const Duration(hours: 3)), now: now), isNotNull);
    });
  });

  group('settings', () {
    test('defaults are valid', () => expect(validateReservationSettings(const ReservationSettings()), isNull));

    test('refuses nonsense', () {
      expect(validateReservationSettings(const ReservationSettings(slotMinutes: 5)), isNotNull);
      expect(validateReservationSettings(const ReservationSettings(minGuests: 5, maxGuests: 2)), isNotNull);
      expect(validateReservationSettings(const ReservationSettings(maxDaysAhead: 0)), isNotNull);
      expect(validateReservationSettings(const ReservationSettings(graceMin: -1)), isNotNull);
      expect(validateReservationSettings(const ReservationSettings(maxParallel: 0)), isNotNull);
    });

    test('settingsToRpc sends every rule', () {
      final m = settingsToRpc(const ReservationSettings(isEnabled: true, maxParallel: 6), noteEn: ' Deposit needed ');
      expect(m['is_enabled'], isTrue);
      expect(m['max_parallel'], 6);
      expect(m['note_en'], 'Deposit needed');
      expect(m.length, 17);
    });

    test('ReservationSettings parses and survives an error answer', () {
      expect(ReservationSettings.parse({'slot_minutes': 120, 'is_enabled': true}).slotMinutes, 120);
      expect(ReservationSettings.parse({'error': 'not_found'}).isEnabled, isFalse);
    });
  });
}
