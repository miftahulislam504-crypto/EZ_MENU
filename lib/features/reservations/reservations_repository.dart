import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/session/session_providers.dart';
import '../../core/supabase/supabase_providers.dart';
import 'reservation_models.dart';

/// Table bookings of a branch. The database checks `tables.operate` for
/// answering bookings and `operations.manage` for the rules.
class ReservationsRepository {
  ReservationsRepository(this._client);

  final SupabaseClient _client;

  Future<ReservationList> list(String branchId, {DateTime? date, String? status}) async {
    final data = await _client.rpc('list_reservations', params: {
      'p_branch_id': branchId,
      'p_date': date == null ? null : '${date.year.toString().padLeft(4, '0')}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}',
      'p_status': status,
    });
    return ReservationList.parse(data);
  }

  Future<ReservationSettings> settings(String branchId) async {
    final data = await _client.rpc('get_reservation_settings', params: {'p_branch_id': branchId});
    return ReservationSettings.parse(data);
  }

  Future<ReservationSettings> saveSettings(String branchId, Map<String, dynamic> data) async {
    final out = await _client.rpc('save_reservation_settings', params: {'p_branch_id': branchId, 'p_data': data});
    return ReservationSettings.parse(out);
  }

  Future<List<ReservationSlot>> slots(String branchId, DateTime date, int guests) async {
    final day = '${date.year.toString().padLeft(4, '0')}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';
    final data = await _client.rpc('get_reservation_slots', params: {
      'p_branch_id': branchId,
      'p_date': day,
      'p_guests': guests,
    });
    return ReservationSlot.listFrom(data);
  }

  Future<Reservation> create(
    String branchId, {
    required DateTime at,
    required int guests,
    required String name,
    String? phone,
    String? note,
    String? tableId,
    required String requestId,
  }) async {
    final data = await _client.rpc('create_staff_reservation', params: {
      'p_branch_id': branchId,
      'p_reserved_at': at.toUtc().toIso8601String(),
      'p_guests': guests,
      'p_name': name,
      'p_phone': (phone ?? '').trim().isEmpty ? null : phone!.trim(),
      'p_note': (note ?? '').trim().isEmpty ? null : note!.trim(),
      'p_table_id': tableId,
      'p_client_request_id': requestId,
    });
    return _one(data is Map && data['reservation'] is Map ? data['reservation'] : data);
  }

  Future<Reservation> confirm(String id, {String? tableId}) async =>
      _one(await _client.rpc('confirm_reservation', params: {'p_id': id, 'p_table_id': tableId}));

  Future<Reservation> reject(String id, {String? reason}) async =>
      _one(await _client.rpc('reject_reservation', params: {'p_id': id, 'p_reason': _clean(reason)}));

  Future<Reservation> cancel(String id, {String? reason}) async =>
      _one(await _client.rpc('cancel_reservation_staff', params: {'p_id': id, 'p_reason': _clean(reason)}));

  Future<Reservation> assignTable(String id, String tableId) async =>
      _one(await _client.rpc('assign_reservation_table', params: {'p_id': id, 'p_table_id': tableId}));

  Future<Reservation> markNoShow(String id) async =>
      _one(await _client.rpc('mark_reservation_no_show', params: {'p_id': id}));

  Future<Reservation> seat(String id, {String? tableId}) async =>
      _one(await _client.rpc('seat_reservation', params: {'p_id': id, 'p_table_id': tableId}));

  static String? _clean(String? v) => (v ?? '').trim().isEmpty ? null : v!.trim();

  static Reservation _one(Object? data) {
    if (data is! Map) throw StateError('The reservation could not be read.');
    return Reservation.fromJson(Map<String, dynamic>.from(data));
  }
}

final reservationsRepositoryProvider = Provider<ReservationsRepository>(
  (ref) => ReservationsRepository(ref.watch(supabaseClientProvider)),
);

/// Every booking of the branch for the next 60 days, and today's.
final reservationsProvider = FutureProvider.autoDispose<ReservationList>((ref) async {
  final branch = ref.watch(selectedBranchProvider);
  if (branch == null) return const ReservationList();
  return ref.watch(reservationsRepositoryProvider).list(branch.id);
});

final reservationSettingsProvider = FutureProvider.autoDispose<ReservationSettings>((ref) async {
  final branch = ref.watch(selectedBranchProvider);
  if (branch == null) return const ReservationSettings();
  return ref.watch(reservationsRepositoryProvider).settings(branch.id);
});

/// The number on the Reservations button: requests nobody has answered.
final pendingReservationsProvider = Provider<int>((ref) {
  return ref.watch(reservationsProvider).valueOrNull?.pending ?? 0;
});

/// The bookings of one day, for looking back. The key is a date at midnight.
final reservationsOnDayProvider = FutureProvider.autoDispose.family<ReservationList, DateTime>((ref, day) async {
  final branch = ref.watch(selectedBranchProvider);
  if (branch == null) return const ReservationList();
  return ref.watch(reservationsRepositoryProvider).list(branch.id, date: day);
});

/// Times of one day that can be booked for a party size.
final reservationSlotsProvider =
    FutureProvider.autoDispose.family<List<ReservationSlot>, ({DateTime date, int guests})>((ref, q) async {
  final branch = ref.watch(selectedBranchProvider);
  if (branch == null) return const <ReservationSlot>[];
  return ref.watch(reservationsRepositoryProvider).slots(branch.id, q.date, q.guests);
});
