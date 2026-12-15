import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/supabase/error_text.dart';
import '../../core/supabase/supabase_providers.dart';
import 'kitchen_models.dart';

/// What the kitchen screens read and change. Reads come from database
/// functions that check the person's role and branch; stations are plain rows
/// that row level security limits to people who manage operations.
///
/// Every method throws on failure; screens show the message with
/// `friendlyError`.
class KitchenRepository {
  KitchenRepository(this._client);

  final SupabaseClient _client;

  // ---- the display ------------------------------------------------------------------------

  /// The live tickets of a branch. [stationId] limits the dishes to one
  /// station.
  Future<KitchenBoard> board(String branchId, {String? stationId}) async {
    final data = await _client.rpc('get_kitchen_board', params: {
      'p_branch_id': branchId,
      'p_station_id': stationId,
    });
    final board = KitchenBoard.tryParse(data, fetchedAt: DateTime.now());
    if (board == null) {
      throw const AppException('You do not have access to the kitchen display of this branch.');
    }
    return board;
  }

  /// Moves dishes to [status] (pending, preparing, ready or served). The
  /// database moves the order along when its dishes allow it.
  Future<void> setItemStatus(List<String> itemIds, String status) async {
    await _client.rpc('set_item_status', params: {
      'p_item_ids': itemIds,
      'p_status': status,
    });
  }

  Future<void> setPriority(String orderId, bool priority) async {
    await _client.rpc('set_order_priority', params: {
      'p_order_id': orderId,
      'p_priority': priority,
    });
  }

  // ---- stations ---------------------------------------------------------------------------

  Future<KitchenSetup> setup(String branchId) async {
    final data = await _client.rpc('get_kitchen_setup', params: {'p_branch_id': branchId});
    final setup = KitchenSetup.tryParse(data);
    if (setup == null) throw const AppException('You do not have access to the kitchen setup.');
    return setup;
  }

  /// Adds a station when [id] is null, otherwise changes it. Returns its id.
  Future<String> saveStation({
    String? id,
    required String branchId,
    String? nameEn,
    String? nameBn,
    required String color,
    bool isActive = true,
    int sortOrder = 0,
  }) async {
    final values = <String, dynamic>{
      'name_en': _blankToNull(nameEn),
      'name_bn': _blankToNull(nameBn),
      'color': color,
      'is_active': isActive,
      'sort_order': sortOrder,
    };
    if (id == null) {
      final row = await _client
          .from('kitchen_stations')
          .insert({'branch_id': branchId, ...values})
          .select('id')
          .single();
      return row['id'] as String;
    }
    await _client.from('kitchen_stations').update(values).eq('id', id);
    return id;
  }

  Future<void> deleteStation(String id) async {
    await _client.from('kitchen_stations').delete().eq('id', id);
  }

  /// Sets the categories a station prepares. A category belongs to one station
  /// per branch, so choosing it here takes it from another.
  Future<KitchenSetup> setStationCategories(String stationId, List<String> categoryIds) async {
    final data = await _client.rpc('set_station_categories', params: {
      'p_station_id': stationId,
      'p_category_ids': categoryIds,
    });
    final setup = KitchenSetup.tryParse(data);
    if (setup == null) throw const AppException('The station could not be saved.');
    return setup;
  }

  // ---- sold out ---------------------------------------------------------------------------

  Future<List<AvailabilityItem>> availability(String branchId) async {
    final data = await _client.rpc('get_availability_board', params: {'p_branch_id': branchId});
    if (data is Map && data['error'] != null) {
      throw const AppException('You do not have access to the sold out list.');
    }
    return AvailabilityItem.listFrom(data);
  }

  /// Marks a dish sold out (until [until], or until someone turns it back on)
  /// for one branch, or makes it available again.
  Future<void> setAvailability({
    required String itemId,
    required bool soldOut,
    DateTime? until,
    required String branchId,
  }) async {
    await _client.rpc('set_dish_availability', params: {
      'p_item_id': itemId,
      'p_sold_out': soldOut,
      'p_until': until?.toUtc().toIso8601String(),
      'p_branch_id': branchId,
    });
  }

  // ---- numbers ----------------------------------------------------------------------------

  Future<KitchenPerformance> performance(
    String businessId, {
    String? branchId,
    required DateTime from,
    required DateTime to,
  }) async {
    final data = await _client.rpc('get_kitchen_performance', params: {
      'p_business_id': businessId,
      'p_branch_id': branchId,
      'p_from': from.toUtc().toIso8601String(),
      'p_to': to.toUtc().toIso8601String(),
    });
    final result = KitchenPerformance.tryParse(data);
    if (result == null) throw const AppException('You do not have access to the kitchen numbers.');
    return result;
  }

  static String? _blankToNull(String? value) {
    final text = value?.trim() ?? '';
    return text.isEmpty ? null : text;
  }
}

final kitchenRepositoryProvider = Provider<KitchenRepository>(
  (ref) => KitchenRepository(ref.watch(supabaseClientProvider)),
);
