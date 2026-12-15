import '../../core/utils/json_utils.dart';

/// The states of a reservation (`reservations.status`).
class ReservationStatus {
  static const String requested = 'requested';
  static const String confirmed = 'confirmed';
  static const String rejected = 'rejected';
  static const String cancelled = 'cancelled';
  static const String seated = 'seated';
  static const String completed = 'completed';
  static const String noShow = 'no_show';

  /// Reservations that still hold a table.
  static const List<String> open = [requested, confirmed, seated];
}

/// A table booking as `_reservation_staff_json` returns it. The phone and
/// email are empty when the staff member may not contact guests.
class Reservation {
  const Reservation({
    required this.id,
    required this.branchId,
    required this.number,
    required this.status,
    required this.reservedAt,
    this.durationMin = 90,
    this.guests = 2,
    this.customerId,
    this.customerName,
    this.customerPhone,
    this.customerEmail,
    this.note,
    this.tableId,
    this.tableName,
    this.sessionId,
    this.source,
    this.rejectReason,
    this.cancelReason,
    this.cancelledBy,
    this.confirmedAt,
    this.seatedAt,
    this.completedAt,
    this.createdAt,
  });

  final String id;
  final String branchId;
  final int number;
  final String status;
  final DateTime reservedAt;
  final int durationMin;
  final int guests;
  final String? customerId;
  final String? customerName;
  final String? customerPhone;
  final String? customerEmail;
  final String? note;
  final String? tableId;
  final String? tableName;
  final String? sessionId;
  final String? source;
  final String? rejectReason;
  final String? cancelReason;
  final String? cancelledBy;
  final DateTime? confirmedAt;
  final DateTime? seatedAt;
  final DateTime? completedAt;
  final DateTime? createdAt;

  String get guestName {
    final n = customerName?.trim() ?? '';
    return n.isEmpty ? 'Guest' : n;
  }

  DateTime get endsAt => reservedAt.add(Duration(minutes: durationMin));

  bool get isOpen => ReservationStatus.open.contains(status);

  factory Reservation.fromJson(Map<String, dynamic> j) => Reservation(
        id: j.requireStr('id'),
        branchId: j.str('branch_id') ?? '',
        number: j.integer('reservation_no'),
        status: j.str('status') ?? ReservationStatus.requested,
        reservedAt: (j.date('reserved_at') ?? DateTime.now()).toLocal(),
        durationMin: j.integer('duration_min', fallback: 90),
        guests: j.integer('guests', fallback: 2),
        customerId: j.str('customer_id'),
        customerName: j.str('customer_name'),
        customerPhone: j.str('customer_phone'),
        customerEmail: j.str('customer_email'),
        note: j.str('note'),
        tableId: j.str('table_id'),
        tableName: j.str('table_name'),
        sessionId: j.str('session_id'),
        source: j.str('source'),
        rejectReason: j.str('reject_reason'),
        cancelReason: j.str('cancel_reason'),
        cancelledBy: j.str('cancelled_by'),
        confirmedAt: j.date('confirmed_at')?.toLocal(),
        seatedAt: j.date('seated_at')?.toLocal(),
        completedAt: j.date('completed_at')?.toLocal(),
        createdAt: j.date('created_at')?.toLocal(),
      );
}

/// What `list_reservations` returns.
class ReservationList {
  const ReservationList({this.pending = 0, this.reservations = const []});

  /// Requests that still wait for an answer.
  final int pending;
  final List<Reservation> reservations;

  static ReservationList parse(Object? data) {
    if (data is! Map) return const ReservationList();
    final j = Map<String, dynamic>.from(data);
    return ReservationList(
      pending: j.integer('pending'),
      reservations: [for (final r in j.mapList('reservations')) Reservation.fromJson(r)],
    );
  }
}

/// The booking rules of one branch (`reservation_settings`).
class ReservationSettings {
  const ReservationSettings({
    this.isEnabled = false,
    this.autoConfirm = false,
    this.slotMinutes = 90,
    this.stepMinutes = 30,
    this.minGuests = 1,
    this.maxGuests = 12,
    this.minNoticeMin = 60,
    this.maxDaysAhead = 30,
    this.maxParallel,
    this.graceMin = 15,
    this.holdBeforeMin = 30,
    this.reminderMin = 120,
    this.customerCancelUntilMin = 60,
    this.maxOpenPerPhone = 3,
    this.notifySms = false,
    this.noteEn,
    this.noteBn,
  });

  final bool isEnabled;
  final bool autoConfirm;
  final int slotMinutes;
  final int stepMinutes;
  final int minGuests;
  final int maxGuests;
  final int minNoticeMin;
  final int maxDaysAhead;

  /// Most bookings at the same time. Empty means as many as there are tables.
  final int? maxParallel;
  final int graceMin;
  final int holdBeforeMin;
  final int reminderMin;
  final int customerCancelUntilMin;
  final int maxOpenPerPhone;
  final bool notifySms;
  final String? noteEn;
  final String? noteBn;

  factory ReservationSettings.fromJson(Map<String, dynamic> j) => ReservationSettings(
        isEnabled: j.boolean('is_enabled'),
        autoConfirm: j.boolean('auto_confirm'),
        slotMinutes: j.integer('slot_minutes', fallback: 90),
        stepMinutes: j.integer('step_minutes', fallback: 30),
        minGuests: j.integer('min_guests', fallback: 1),
        maxGuests: j.integer('max_guests', fallback: 12),
        minNoticeMin: j.integer('min_notice_min', fallback: 60),
        maxDaysAhead: j.integer('max_days_ahead', fallback: 30),
        maxParallel: j.intOrNull('max_parallel'),
        graceMin: j.integer('grace_min', fallback: 15),
        holdBeforeMin: j.integer('hold_before_min', fallback: 30),
        reminderMin: j.integer('reminder_min', fallback: 120),
        customerCancelUntilMin: j.integer('customer_cancel_until_min', fallback: 60),
        maxOpenPerPhone: j.integer('max_open_per_phone', fallback: 3),
        notifySms: j.boolean('notify_sms'),
        noteEn: j.str('note_en'),
        noteBn: j.str('note_bn'),
      );

  static ReservationSettings parse(Object? data) {
    if (data is! Map || data['error'] != null) return const ReservationSettings();
    return ReservationSettings.fromJson(Map<String, dynamic>.from(data));
  }
}

/// A bookable time of a day (`get_reservation_slots`).
class ReservationSlot {
  const ReservationSlot({required this.at, required this.time, required this.available});

  final DateTime at;
  final String time;
  final bool available;

  static List<ReservationSlot> listFrom(Object? data) {
    if (data is! List) return const [];
    return [
      for (final row in data)
        if (row is Map)
          ReservationSlot(
            at: (Map<String, dynamic>.from(row).date('at') ?? DateTime.now()).toLocal(),
            time: Map<String, dynamic>.from(row).str('time') ?? '',
            available: row['available'] == true,
          ),
    ];
  }
}
