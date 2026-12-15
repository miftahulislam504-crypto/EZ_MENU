import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/supabase/error_text.dart';
import '../../core/supabase/supabase_providers.dart';
import 'routing_logic.dart';
import 'routing_models.dart';

/// What the station routing screen reads and changes. Every call goes through
/// a database function that checks the person's role and branch.
///
/// Every method throws on failure; screens show the message with
/// `friendlyError`.
class RoutingRepository {
  RoutingRepository(this._client);

  final SupabaseClient _client;

  /// Stations, rules, categories and dishes of a branch.
  Future<StationRoutingView> load(String branchId) async {
    final data = await _client.rpc('get_station_routing', params: {'p_branch_id': branchId});
    final view = StationRoutingView.tryParse(data);
    if (view == null) throw AppException(routingErrorText(routingErrorCode(data) ?? ''));
    return view;
  }

  /// Adds a rule, or changes it when the draft has an id. A rule for the same
  /// dish or category and order type is replaced by the database.
  Future<void> saveRoute(String branchId, RouteDraft draft) async {
    await _client.rpc('save_station_route', params: draft.rpcParams(branchId));
  }

  Future<void> deleteRoute(String routeId) async {
    await _client.rpc('delete_station_route', params: {'p_route_id': routeId});
  }

  /// Sets the station that gets dishes no rule matches. Null clears it.
  Future<void> setDefaultStation(String branchId, String? stationId) async {
    await _client.rpc('set_default_station', params: {
      'p_branch_id': branchId,
      'p_station_id': stationId,
    });
  }

  /// Where a dish goes and why. [orderType] null asks about any order type.
  Future<RoutePreview> preview(String branchId, String itemId, String? orderType) async {
    final data = await _client.rpc('preview_station_route', params: {
      'p_branch_id': branchId,
      'p_item_id': itemId,
      'p_order_type': orderType,
    });
    final preview = RoutePreview.tryParse(data);
    if (preview == null) throw AppException(routingErrorText(routingErrorCode(data) ?? ''));
    return preview;
  }

  /// Moves waiting lines of open orders to the station the rules give now.
  Future<RerouteResult> reroute(String branchId) async {
    final data = await _client.rpc('reroute_open_orders', params: {'p_branch_id': branchId});
    final result = RerouteResult.tryParse(data);
    if (result == null) throw AppException(routingErrorText(routingErrorCode(data) ?? ''));
    return result;
  }
}

final routingRepositoryProvider = Provider<RoutingRepository>(
  (ref) => RoutingRepository(ref.watch(supabaseClientProvider)),
);
