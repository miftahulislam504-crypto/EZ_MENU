import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/supabase/error_text.dart';
import '../../core/supabase/supabase_providers.dart';
import 'segment_logic.dart';
import 'segment_models.dart';

/// What the segment screens read and change. Every call goes through a
/// database function that checks the person's permission.
///
/// Every method throws on failure; screens show the message with
/// `friendlyError`.
class SegmentRepository {
  SegmentRepository(this._client);

  final SupabaseClient _client;

  Never _fail(Object? data) => throw AppException(segmentErrorText(segmentErrorCode(data) ?? ''));

  Future<SegmentList> list(String businessId) async {
    final data = await _client.rpc('list_segments', params: {'p_business_id': businessId});
    return SegmentList.tryParse(data) ?? _fail(data);
  }

  /// The ready-made groups with how many customers are in each.
  Future<SegmentOverview> overview(String businessId) async {
    final data = await _client.rpc('get_segment_overview', params: {'p_business_id': businessId});
    return SegmentOverview.tryParse(data) ?? _fail(data);
  }

  /// Adds a segment, or changes it when the draft has an id.
  Future<void> save(String businessId, SegmentDraft draft) async {
    await _client.rpc('save_segment', params: draft.rpcParams(businessId));
  }

  Future<void> delete(String segmentId) async {
    await _client.rpc('delete_segment', params: {'p_segment_id': segmentId});
  }

  /// How big an audience is before it is saved.
  Future<SegmentPreview> preview(String businessId, SegmentRules rules, String? presetKey) async {
    final data = await _client.rpc('preview_segment', params: {
      'p_business_id': businessId,
      'p_rules': rules.toJson(),
      'p_preset': presetKey,
    });
    return SegmentPreview.tryParse(data) ?? _fail(data);
  }

  /// The customers of an audience, newest orders first.
  Future<SegmentMembersPage> members(String businessId, SegmentRules rules, String? presetKey, {int limit = 100, int offset = 0}) async {
    final data = await _client.rpc('get_segment_members', params: {
      'p_business_id': businessId,
      'p_rules': rules.toJson(),
      'p_preset': presetKey,
      'p_limit': limit,
      'p_offset': offset,
    });
    return SegmentMembersPage.tryParse(data) ?? _fail(data);
  }
}

final segmentRepositoryProvider = Provider<SegmentRepository>(
  (ref) => SegmentRepository(ref.watch(supabaseClientProvider)),
);
