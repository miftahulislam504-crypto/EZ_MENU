import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/supabase/error_text.dart';
import '../../core/supabase/supabase_providers.dart';
import '../ordering/order_models.dart';
import 'delivery_models.dart';

/// What the delivery screens read and change. Choosing a rider and sending an
/// order out go through database functions that check the person's role.
class DeliveryRepository {
  DeliveryRepository(this._client);

  final SupabaseClient _client;

  Future<DeliveryBoard> board(String branchId) async {
    final data = await _client.rpc('get_delivery_board', params: {'p_branch_id': branchId});
    final board = DeliveryBoard.tryParse(data);
    if (board == null) throw const AppException('You do not have access to the deliveries of this branch.');
    return board;
  }

  /// Chooses a rider from the list, or takes the rider off when every field is
  /// empty. A courier that is not on the list is given by name.
  Future<OrderView> assignRider(
    String orderId, {
    String? riderId,
    String? name,
    String? phone,
    String? reference,
  }) async {
    final data = await _client.rpc('assign_rider', params: {
      'p_order_id': orderId,
      'p_rider_id': riderId,
      'p_rider_name': _blankToNull(name),
      'p_rider_phone': _blankToNull(phone),
      'p_delivery_ref': _blankToNull(reference),
    });
    return _asView(data);
  }

  /// Chooses the rider and sends the order out in one step.
  Future<OrderView> dispatch(
    String orderId, {
    String? riderId,
    String? name,
    String? phone,
    String? reference,
  }) async {
    final data = await _client.rpc('dispatch_order', params: {
      'p_order_id': orderId,
      'p_rider_id': riderId,
      'p_rider_name': _blankToNull(name),
      'p_rider_phone': _blankToNull(phone),
      'p_delivery_ref': _blankToNull(reference),
    });
    return _asView(data);
  }

  Future<DeliveryStats> stats(
    String businessId, {
    String? branchId,
    required DateTime from,
    required DateTime to,
  }) async {
    final data = await _client.rpc('get_delivery_stats', params: {
      'p_business_id': businessId,
      'p_branch_id': branchId,
      'p_from': from.toUtc().toIso8601String(),
      'p_to': to.toUtc().toIso8601String(),
    });
    final stats = DeliveryStats.tryParse(data);
    if (stats == null) throw const AppException('You do not have access to delivery numbers.');
    return stats;
  }

  // ---- riders ------------------------------------------------------------------------------

  /// Every rider of the business, active ones first, with the note the board
  /// does not carry.
  Future<List<Rider>> riders(String businessId) async {
    final rows = await _client
        .from('delivery_riders')
        .select()
        .eq('business_id', businessId)
        .order('is_active', ascending: false)
        .order('name');
    return [for (final row in rows) Rider.fromJson(Map<String, dynamic>.from(row))];
  }

  /// Adds a rider (when [id] is null) or changes one. [branchId] null lets the
  /// rider work for every branch.
  Future<void> saveRider({
    String? id,
    required String businessId,
    String? branchId,
    required String name,
    String? phone,
    String kind = RiderKind.own,
    String? providerName,
    String? note,
  }) async {
    final values = <String, dynamic>{
      'branch_id': branchId,
      'name': name.trim(),
      'phone': _blankToNull(phone),
      'kind': kind,
      'provider_name': kind == RiderKind.thirdParty ? _blankToNull(providerName) : null,
      'note': _blankToNull(note),
    };
    if (id == null) {
      await _client.from('delivery_riders').insert({'business_id': businessId, ...values});
    } else {
      await _client.from('delivery_riders').update(values).eq('id', id);
    }
  }

  /// A rider who leaves is switched off, so past deliveries keep the name.
  Future<void> setRiderActive(String id, bool active) async {
    await _client.from('delivery_riders').update({'is_active': active}).eq('id', id);
  }

  OrderView _asView(Object? data) {
    final view = OrderView.tryParse(data);
    if (view == null) throw const AppException('This order could not be found.');
    return view;
  }

  static String? _blankToNull(String? value) {
    final text = value?.trim() ?? '';
    return text.isEmpty ? null : text;
  }
}

final deliveryRepositoryProvider = Provider<DeliveryRepository>(
  (ref) => DeliveryRepository(ref.watch(supabaseClientProvider)),
);
