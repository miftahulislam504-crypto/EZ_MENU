import '../../core/utils/json_utils.dart';

/// What a branch lets guests book online (`get_reservation_info`).
class BookingInfo {
  const BookingInfo({
    this.enabled = false,
    this.autoConfirm = false,
    this.minGuests = 1,
    this.maxGuests = 12,
    this.maxDaysAhead = 30,
    this.minNoticeMin = 60,
    this.slotMinutes = 90,
    this.stepMinutes = 30,
    this.cancelUntilMin = 60,
    this.noteEn,
    this.noteBn,
  });

  final bool enabled;
  final bool autoConfirm;
  final int minGuests;
  final int maxGuests;
  final int maxDaysAhead;
  final int minNoticeMin;
  final int slotMinutes;
  final int stepMinutes;
  final int cancelUntilMin;
  final String? noteEn;
  final String? noteBn;

  String? note(bool bangla) {
    final bn = (noteBn ?? '').trim();
    final en = (noteEn ?? '').trim();
    final v = bangla ? (bn.isNotEmpty ? bn : en) : (en.isNotEmpty ? en : bn);
    return v.isEmpty ? null : v;
  }

  static BookingInfo parse(Object? data) {
    if (data is! Map) return const BookingInfo();
    final j = Map<String, dynamic>.from(data);
    if (!j.boolean('enabled')) return const BookingInfo();
    return BookingInfo(
      enabled: true,
      autoConfirm: j.boolean('auto_confirm'),
      minGuests: j.integer('min_guests', fallback: 1),
      maxGuests: j.integer('max_guests', fallback: 12),
      maxDaysAhead: j.integer('max_days_ahead', fallback: 30),
      minNoticeMin: j.integer('min_notice_min', fallback: 60),
      slotMinutes: j.integer('slot_minutes', fallback: 90),
      stepMinutes: j.integer('step_minutes', fallback: 30),
      cancelUntilMin: j.integer('customer_cancel_until_min', fallback: 60),
      noteEn: j.str('note_en'),
      noteBn: j.str('note_bn'),
    );
  }
}

/// The booking as the guest sees it.
class BookingReservation {
  const BookingReservation({
    required this.number,
    required this.token,
    required this.status,
    required this.reservedAt,
    this.durationMin = 90,
    this.guests = 2,
    this.customerName,
    this.note,
    this.tableName,
    this.rejectReason,
    this.cancelReason,
  });

  final int number;
  final String token;
  final String status;
  final DateTime reservedAt;
  final int durationMin;
  final int guests;
  final String? customerName;
  final String? note;
  final String? tableName;
  final String? rejectReason;
  final String? cancelReason;

  DateTime get endsAt => reservedAt.add(Duration(minutes: durationMin));

  bool get isOpen => status == 'requested' || status == 'confirmed';
}

class BookingPlace {
  const BookingPlace({
    this.id,
    this.nameEn,
    this.nameBn,
    this.address,
    this.area,
    this.phone,
    this.mapUrl,
    this.logoUrl,
    this.brandColor,
    this.menuTheme,
    this.slug,
  });

  final String? id;
  final String? nameEn;
  final String? nameBn;
  final String? address;
  final String? area;
  final String? phone;
  final String? mapUrl;
  final String? logoUrl;
  final String? brandColor;
  final String? menuTheme;
  final String? slug;

  String name(bool bangla) {
    final bn = (nameBn ?? '').trim();
    final en = (nameEn ?? '').trim();
    final v = bangla ? (bn.isNotEmpty ? bn : en) : (en.isNotEmpty ? en : bn);
    return v;
  }
}

/// `_reservation_public`: the booking, the restaurant, the branch, and whether
/// the guest may still cancel.
class BookingView {
  const BookingView({
    required this.reservation,
    this.business = const BookingPlace(),
    this.branch = const BookingPlace(),
    this.canCancel = false,
  });

  final BookingReservation reservation;
  final BookingPlace business;
  final BookingPlace branch;
  final bool canCancel;

  static BookingView? tryParse(Object? data) {
    if (data is! Map) return null;
    final j = Map<String, dynamic>.from(data);
    if (j['error'] != null) return null;
    final r = j.jsonMap('reservation');
    final token = r.str('public_token');
    if (token == null) return null;
    final b = j.jsonMap('business');
    final br = j.jsonMap('branch');
    return BookingView(
      reservation: BookingReservation(
        number: r.integer('reservation_no'),
        token: token,
        status: r.str('status') ?? 'requested',
        reservedAt: (r.date('reserved_at') ?? DateTime.now()).toLocal(),
        durationMin: r.integer('duration_min', fallback: 90),
        guests: r.integer('guests', fallback: 2),
        customerName: r.str('customer_name'),
        note: r.str('note'),
        tableName: r.str('table_name'),
        rejectReason: r.str('reject_reason'),
        cancelReason: r.str('cancel_reason'),
      ),
      business: BookingPlace(
        id: b.str('id'),
        slug: b.str('slug'),
        nameEn: b.str('name_en'),
        nameBn: b.str('name_bn'),
        logoUrl: b.str('logo_url'),
        brandColor: b.str('brand_color'),
        menuTheme: b.str('menu_theme'),
        phone: b.str('phone'),
      ),
      branch: BookingPlace(
        id: br.str('id'),
        slug: br.str('slug'),
        nameEn: br.str('name_en'),
        nameBn: br.str('name_bn'),
        address: br.str('address'),
        area: br.str('area'),
        phone: br.str('phone'),
        mapUrl: br.str('map_url'),
      ),
      canCancel: j.boolean('can_cancel'),
    );
  }
}

/// The answer of `create_reservation`.
class BookingResult {
  const BookingResult({this.ok = false, this.duplicate = false, this.error, this.view});

  final bool ok;
  final bool duplicate;

  /// A reason code such as `too_soon` when [ok] is false.
  final String? error;
  final BookingView? view;

  static BookingResult parse(Object? data) {
    if (data is! Map) return const BookingResult(error: 'unknown');
    final j = Map<String, dynamic>.from(data);
    if (j['ok'] != true) return BookingResult(error: j.str('error') ?? 'unknown');
    return BookingResult(ok: true, duplicate: j.boolean('duplicate'), view: BookingView.tryParse(j));
  }
}
