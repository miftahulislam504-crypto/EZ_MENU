import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/supabase/error_text.dart';
import '../../core/supabase/supabase_providers.dart';
import 'brand_models.dart';

/// What the brand screens read and change. Every call goes through a database function that
/// checks that the person owns the business or the group. Calls throw on failure; screens show
/// the message with `friendlyError`.
class BrandRepository {
  BrandRepository(this._client);

  final SupabaseClient _client;

  Map<String, dynamic> _period(String groupId, DateTime from, DateTime to) => {
        'p_group_id': groupId,
        'p_from': from.toUtc().toIso8601String(),
        'p_to': to.toUtc().toIso8601String(),
      };

  BrandGroup _group(Object? data) {
    if (data is Map) return BrandGroup.fromJson(Map<String, dynamic>.from(data));
    throw AppException('The group could not be saved. Try again.');
  }

  /// Every business of the person with today's figures, and the groups they own.
  Future<MyBusinesses> listMine() async => MyBusinesses.parse(await _client.rpc('list_my_businesses'));

  Future<BrandGroup> createGroup(String name, List<String> businessIds) async =>
      _group(await _client.rpc('create_brand_group', params: {'p_name': name.trim(), 'p_business_ids': businessIds}));

  Future<BrandGroup> renameGroup(String groupId, String name) async =>
      _group(await _client.rpc('rename_brand_group', params: {'p_group_id': groupId, 'p_name': name.trim()}));

  Future<BrandGroup> addToGroup(String groupId, String businessId) async =>
      _group(await _client.rpc('add_business_to_group', params: {'p_group_id': groupId, 'p_business_id': businessId}));

  Future<void> removeFromGroup(String businessId) async {
    await _client.rpc('remove_business_from_group', params: {'p_business_id': businessId});
  }

  /// Deletes the group only. Its businesses stay exactly as they are.
  Future<void> deleteGroup(String groupId) async {
    await _client.rpc('delete_brand_group', params: {'p_group_id': groupId});
  }

  Future<GroupOverview> overview(String groupId, DateTime from, DateTime to) async =>
      GroupOverview.parse(await _client.rpc('get_group_overview', params: _period(groupId, from, to)));

  Future<GroupTrend> trend(String groupId, DateTime from, DateTime to) async =>
      GroupTrend.parse(await _client.rpc('get_group_trend', params: _period(groupId, from, to)));

  Future<GroupBestItems> bestItems(String groupId, DateTime from, DateTime to, {int limit = 10}) async =>
      GroupBestItems.parse(
        await _client.rpc('get_group_best_items', params: {..._period(groupId, from, to), 'p_limit': limit}),
      );
}

final brandRepositoryProvider = Provider<BrandRepository>(
  (ref) => BrandRepository(ref.watch(supabaseClientProvider)),
);
