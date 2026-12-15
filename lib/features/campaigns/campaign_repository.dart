import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/supabase/error_text.dart';
import '../../core/supabase/supabase_providers.dart';
import '../segments/segment_models.dart' show segmentErrorCode, segmentErrorText;
import 'campaign_logic.dart';
import 'campaign_models.dart';

/// What the campaign screens read and change. Every call goes through a
/// database function that checks the person's permission.
///
/// Every method throws on failure; screens show the message with
/// `friendlyError`.
class CampaignRepository {
  CampaignRepository(this._client);

  final SupabaseClient _client;

  Never _fail(Object? data) => throw AppException(segmentErrorText(segmentErrorCode(data) ?? ''));

  Future<CampaignList> list(String businessId) async {
    final data = await _client.rpc('list_campaigns', params: {'p_business_id': businessId});
    return CampaignList.tryParse(data) ?? _fail(data);
  }

  Future<Campaign> get(String campaignId) async {
    final data = await _client.rpc('get_campaign', params: {'p_campaign_id': campaignId});
    if (segmentErrorCode(data) != null) _fail(data);
    return Campaign.tryParse(data) ?? _fail(data);
  }

  /// Adds a campaign, or changes it when the draft has an id.
  Future<Campaign> save(String businessId, CampaignDraft draft) async {
    final data = await _client.rpc('save_campaign', params: draft.rpcParams(businessId));
    return Campaign.tryParse(data) ?? _fail(data);
  }

  /// Moves a campaign on: `launch` (schedules a one-time campaign, starts an automation),
  /// `draft`, `paused`, `active` or `cancelled`.
  Future<Campaign> setStatus(String campaignId, String status) async {
    final data = await _client.rpc('set_campaign_status', params: {'p_campaign_id': campaignId, 'p_status': status});
    return Campaign.tryParse(data) ?? _fail(data);
  }

  /// Sends a scheduled one-time campaign now instead of waiting for the scheduler. Returns how many
  /// messages were queued.
  Future<int> sendNow(String campaignId) async {
    final data = await _client.rpc('run_campaign_now', params: {'p_campaign_id': campaignId});
    if (data is Map && data['queued'] is num) return (data['queued'] as num).toInt();
    return 0;
  }

  Future<void> delete(String campaignId) async {
    await _client.rpc('delete_campaign', params: {'p_campaign_id': campaignId});
  }

  Future<CampaignPreview> preview(String campaignId) async {
    final data = await _client.rpc('preview_campaign', params: {'p_campaign_id': campaignId});
    return CampaignPreview.tryParse(data) ?? _fail(data);
  }

  Future<CampaignResults> results(String campaignId) async {
    final data = await _client.rpc('get_campaign_results', params: {'p_campaign_id': campaignId});
    return CampaignResults.tryParse(data) ?? _fail(data);
  }
}

final campaignRepositoryProvider = Provider<CampaignRepository>(
  (ref) => CampaignRepository(ref.watch(supabaseClientProvider)),
);
