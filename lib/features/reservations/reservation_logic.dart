import '../growth/growth_format.dart';
import 'reservation_models.dart';

/// The label and tone name of a reservation state.
({String label, String tone}) reservationStatusInfo(String status) {
  switch (status) {
    case ReservationStatus.requested:
      return (label: 'Waiting', tone: 'warning');
    case ReservationStatus.confirmed:
      return (label: 'Confirmed', tone: 'info');
    case ReservationStatus.seated:
      return (label: 'Seated', tone: 'success');
    case ReservationStatus.completed:
      return (label: 'Completed', tone: 'neutral');
    case ReservationStatus.rejected:
      return (label: 'Declined', tone: 'danger');
    case ReservationStatus.cancelled:
      return (label: 'Cancelled', tone: 'neutral');
    case ReservationStatus.noShow:
      return (label: 'No show', tone: 'danger');
    default:
      return (label: humanize(status), tone: 'neutral');
  }
}

/// The tabs of the reservations list.
enum ReservationTab { upcoming, waiting, past }

String reservationTabLabel(ReservationTab t) => switch (t) {
      ReservationTab.upcoming => 'Upcoming',
      ReservationTab.waiting => 'Waiting',
      ReservationTab.past => 'Past',
    };

/// The bookings that belong to a tab. Waiting ones are requests nobody has
/// answered; past ones are finished, declined, cancelled or missed.
List<Reservation> filterReservations(List<Reservation> all, ReservationTab tab) {
  bool match(Reservation r) {
    switch (tab) {
      case ReservationTab.waiting:
        return r.status == ReservationStatus.requested;
      case ReservationTab.upcoming:
        return r.status == ReservationStatus.confirmed || r.status == ReservationStatus.seated;
      case ReservationTab.past:
        return !r.isOpen;
    }
  }

  final list = [for (final r in all) if (match(r)) r];
  list.sort((a, b) => tab == ReservationTab.past ? b.reservedAt.compareTo(a.reservedAt) : a.reservedAt.compareTo(b.reservedAt));
  return list;
}

/// Bookings of the same calendar day, in the order of the list.
Map<DateTime, List<Reservation>> groupByDay(List<Reservation> list) {
  final out = <DateTime, List<Reservation>>{};
  for (final r in list) {
    final key = DateTime(r.reservedAt.year, r.reservedAt.month, r.reservedAt.day);
    out.putIfAbsent(key, () => []).add(r);
  }
  return out;
}

/// What staff may do with a booking right now.
class ReservationActions {
  const ReservationActions({
    this.confirm = false,
    this.reject = false,
    this.cancel = false,
    this.seat = false,
    this.noShow = false,
    this.assignTable = false,
  });

  final bool confirm;
  final bool reject;
  final bool cancel;
  final bool seat;
  final bool noShow;
  final bool assignTable;

  bool get any => confirm || reject || cancel || seat || noShow || assignTable;
}

ReservationActions actionsFor(Reservation r, {DateTime? now}) {
  final t = now ?? DateTime.now();
  switch (r.status) {
    case ReservationStatus.requested:
      return const ReservationActions(confirm: true, reject: true, assignTable: true);
    case ReservationStatus.confirmed:
      return ReservationActions(
        seat: true,
        cancel: true,
        assignTable: true,
        noShow: !r.reservedAt.isAfter(t),
      );
    default:
      return const ReservationActions();
  }
}

/// "7:30 PM to 9:00 PM".
String timeRangeText(Reservation r) => '${clockText(r.reservedAt)} to ${clockText(r.endsAt)}';

/// A short line for lists: "4 guests, Table 5".
String reservationLine(Reservation r) {
  final parts = [plural(r.guests, 'guest'), if ((r.tableName ?? '').isNotEmpty) r.tableName!];
  return parts.join(', ');
}

/// What is wrong with the form of a booking taken by staff.
String? validateNewReservation({
  required String name,
  required String phone,
  required String guests,
  required DateTime? at,
  DateTime? now,
}) {
  if (name.trim().isEmpty) return 'Enter the guest name.';
  final p = phone.trim();
  if (p.isNotEmpty && !RegExp(r'^(\+?88)?0?1[3-9][0-9]{8}$').hasMatch(p.replaceAll(RegExp(r'[\s-]'), ''))) {
    return 'Enter a valid mobile number, or leave it empty.';
  }
  final g = int.tryParse(guests.trim());
  if (g == null || g < 1 || g > 200) return 'Guests must be a number from 1 to 200.';
  if (at == null) return 'Choose the date and time.';
  if (at.isBefore((now ?? DateTime.now()).subtract(const Duration(hours: 1)))) return 'Choose a time that has not passed.';
  return null;
}

/// What is wrong with the rules form, or null when it can be saved.
String? validateReservationSettings(ReservationSettings s) {
  if (s.slotMinutes < 15 || s.slotMinutes > 480) return 'A booking lasts between 15 minutes and 8 hours.';
  if (s.stepMinutes < 5 || s.stepMinutes > 240) return 'Times are offered every 5 minutes to 4 hours.';
  if (s.minGuests < 1) return 'The smallest party is 1 guest.';
  if (s.maxGuests < s.minGuests) return 'The largest party cannot be smaller than the smallest.';
  if (s.maxGuests > 200) return 'The largest party is 200 guests.';
  if (s.minNoticeMin < 0) return 'Notice cannot be negative.';
  if (s.maxDaysAhead < 1 || s.maxDaysAhead > 365) return 'Guests can book from 1 to 365 days ahead.';
  if (s.maxParallel != null && s.maxParallel! < 1) return 'Bookings at the same time must be 1 or more, or empty.';
  if (s.graceMin < 0 || s.holdBeforeMin < 0 || s.reminderMin < 0 || s.customerCancelUntilMin < 0) {
    return 'Minutes cannot be negative.';
  }
  if (s.maxOpenPerPhone < 1) return 'Open bookings per phone must be 1 or more.';
  return null;
}

/// The payload of `save_reservation_settings`.
Map<String, dynamic> settingsToRpc(ReservationSettings s, {String noteEn = '', String noteBn = ''}) => {
      'is_enabled': s.isEnabled,
      'auto_confirm': s.autoConfirm,
      'slot_minutes': s.slotMinutes,
      'step_minutes': s.stepMinutes,
      'min_guests': s.minGuests,
      'max_guests': s.maxGuests,
      'min_notice_min': s.minNoticeMin,
      'max_days_ahead': s.maxDaysAhead,
      'max_parallel': s.maxParallel,
      'grace_min': s.graceMin,
      'hold_before_min': s.holdBeforeMin,
      'reminder_min': s.reminderMin,
      'customer_cancel_until_min': s.customerCancelUntilMin,
      'max_open_per_phone': s.maxOpenPerPhone,
      'notify_sms': s.notifySms,
      'note_en': noteEn.trim(),
      'note_bn': noteBn.trim(),
    };
