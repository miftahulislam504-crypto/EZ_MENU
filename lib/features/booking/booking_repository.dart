import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/supabase/supabase_providers.dart';
import '../reservations/reservation_models.dart' show ReservationSlot;
import 'booking_models.dart';

String _day(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

/// Online table bookings. Every call is public: the booking token is the key.
class BookingRepository {
  BookingRepository(this._client);

  final SupabaseClient _client;

  Future<BookingInfo> info(String branchId) async =>
      BookingInfo.parse(await _client.rpc('get_reservation_info', params: {'p_branch_id': branchId}));

  Future<List<ReservationSlot>> slots(String branchId, DateTime day, int guests) async => ReservationSlot.listFrom(
        await _client.rpc('get_reservation_slots', params: {'p_branch_id': branchId, 'p_date': _day(day), 'p_guests': guests}),
      );

  Future<BookingResult> create(
    String branchId, {
    required DateTime at,
    required int guests,
    required String name,
    required String phone,
    String? note,
    required bool bangla,
    String? customerToken,
    required String requestId,
  }) async {
    final data = await _client.rpc('create_reservation', params: {
      'p_branch_id': branchId,
      'p_reserved_at': at.toUtc().toIso8601String(),
      'p_guests': guests,
      'p_name': name,
      'p_phone': phone,
      'p_note': (note ?? '').trim().isEmpty ? null : note!.trim(),
      'p_language': bangla ? 'bn' : 'en',
      'p_customer_token': customerToken,
      'p_client_request_id': requestId,
    });
    return BookingResult.parse(data);
  }

  Future<BookingView?> tracking(String token) async =>
      BookingView.tryParse(await _client.rpc('get_reservation_tracking', params: {'p_token': token}));

  /// Null on success, otherwise a reason code.
  Future<String?> cancel(String token, {String? reason}) async {
    final data = await _client.rpc('cancel_reservation_customer', params: {'p_token': token, 'p_reason': reason});
    if (data is Map && data['ok'] == false) return '${data['error'] ?? 'unknown'}';
    return null;
  }
}

final bookingRepositoryProvider = Provider<BookingRepository>(
  (ref) => BookingRepository(ref.watch(supabaseClientProvider)),
);

final bookingInfoProvider = FutureProvider.autoDispose.family<BookingInfo, String>(
  (ref, branchId) => ref.watch(bookingRepositoryProvider).info(branchId),
);

final bookingSlotsProvider = FutureProvider.autoDispose.family<List<ReservationSlot>, ({String branchId, DateTime day, int guests})>(
  (ref, q) => ref.watch(bookingRepositoryProvider).slots(q.branchId, q.day, q.guests),
);
