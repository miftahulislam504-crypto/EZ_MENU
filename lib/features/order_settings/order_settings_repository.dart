import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/supabase/supabase_providers.dart';
import 'order_settings_models.dart';

/// Reads and writes the order rules of a branch, its delivery zones and the
/// business's payment gateway. Row level security lets only owners and admins
/// change order rules and managers and above change zones; the database is
/// what enforces that, the screens only hide what would be refused.
///
/// Every method throws on failure; screens show the message with
/// `friendlyError`.
class OrderSettingsRepository {
  OrderSettingsRepository(this._client);

  final SupabaseClient _client;

  /// One row of `order_settings` with the given [columns].
  Future<Map<String, dynamic>> row(String branchId, String columns) async {
    final data = await _client
        .from('order_settings')
        .select(columns)
        .eq('branch_id', branchId)
        .maybeSingle();
    if (data == null) {
      throw Exception('The order settings of this branch could not be found.');
    }
    return Map<String, dynamic>.from(data);
  }

  /// Writes only [values] (the columns of one screen). A change the database
  /// refused silently (no permission) updates no row, which is reported.
  Future<void> update(String branchId, Map<String, dynamic> values) async {
    final rows = await _client
        .from('order_settings')
        .update(values)
        .eq('branch_id', branchId)
        .select('branch_id');
    if (rows.isEmpty) {
      throw Exception('Only an owner or admin can change these settings.');
    }
  }

  // ---- delivery zones -------------------------------------------------------------------------

  Future<List<DeliveryZoneRow>> zones(String branchId) async {
    final rows = await _client
        .from('delivery_zones')
        .select(DeliveryZoneRow.selectColumns)
        .eq('branch_id', branchId)
        .order('sort_order', ascending: true)
        .order('created_at', ascending: true);
    return [for (final row in rows) DeliveryZoneRow.fromRow(row)];
  }

  Future<void> insertZone(Map<String, dynamic> row) async {
    await _client.from('delivery_zones').insert(row);
  }

  Future<void> updateZone(String id, Map<String, dynamic> values) async {
    final rows = await _client
        .from('delivery_zones')
        .update(values)
        .eq('id', id)
        .select('id');
    if (rows.isEmpty) throw Exception('This zone could not be changed.');
  }

  Future<void> deleteZone(String id) async {
    await _client.from('delivery_zones').delete().eq('id', id);
  }

  /// Saves new positions (each one its own small update).
  Future<void> reorderZones(List<({String id, int sortOrder})> updates) async {
    for (final u in updates) {
      await _client.from('delivery_zones').update({'sort_order': u.sortOrder}).eq('id', u.id);
    }
  }

  // ---- payment gateway ------------------------------------------------------------------------

  Future<GatewayStatus> gatewayStatus(String businessId) async {
    final data = await _client.rpc('get_gateway_status', params: {'p_business_id': businessId});
    return GatewayStatus.parse(data);
  }

  /// Connects (or updates) SSLCommerz. An empty [secret] keeps the saved one.
  Future<GatewayStatus> saveGateway(
    String businessId, {
    required String mode,
    required String storeId,
    String? secret,
  }) async {
    final text = secret?.trim() ?? '';
    final data = await _client.rpc('save_gateway_credentials', params: {
      'p_business_id': businessId,
      'p_provider': 'sslcommerz',
      'p_mode': mode,
      'p_store_id': storeId.trim(),
      'p_secret': text.isEmpty ? null : text,
    });
    return GatewayStatus.parse(data);
  }

  Future<void> disconnectGateway(String businessId) async {
    await _client.rpc('disconnect_gateway', params: {'p_business_id': businessId});
  }
}

final orderSettingsRepositoryProvider = Provider<OrderSettingsRepository>(
  (ref) => OrderSettingsRepository(ref.watch(supabaseClientProvider)),
);
