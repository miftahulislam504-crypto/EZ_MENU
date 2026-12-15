import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/supabase/error_text.dart';
import '../../core/supabase/supabase_providers.dart';
import 'insight_models.dart';

/// What the insight screens read and change. Every call goes through a database function that checks
/// `reports.view` and leaves out branches the person cannot see.
///
/// Every method throws on failure; screens show the message with `friendlyError`.
class InsightRepository {
  InsightRepository(this._client);

  final SupabaseClient _client;

  Map<String, dynamic> _period(String businessId, String? branchId, DateTime from, DateTime to) => {
        'p_business_id': businessId,
        'p_branch_id': branchId,
        'p_from': from.toUtc().toIso8601String(),
        'p_to': to.toUtc().toIso8601String(),
      };

  Never _unreadable() => throw const AppException('The numbers came back in a form the app could not read. Try again.');

  Future<InsightsData> insights(String businessId, String? branchId, DateTime from, DateTime to) async {
    final data = await _client.rpc('get_insights', params: _period(businessId, branchId, from, to));
    return InsightsData.tryParse(data) ?? _unreadable();
  }

  Future<SalesHeatmap> heatmap(String businessId, String? branchId, DateTime from, DateTime to) async {
    final data = await _client.rpc('get_sales_heatmap', params: _period(businessId, branchId, from, to));
    return SalesHeatmap.tryParse(data) ?? _unreadable();
  }

  Future<MenuEngineering> menuEngineering(String businessId, String? branchId, DateTime from, DateTime to) async {
    final data = await _client.rpc('get_menu_engineering', params: _period(businessId, branchId, from, to));
    return MenuEngineering.tryParse(data) ?? _unreadable();
  }

  Future<VariantPopularity> variants(String businessId, String? branchId, DateTime from, DateTime to, {int limit = 30}) async {
    final data = await _client.rpc('get_variant_popularity', params: {..._period(businessId, branchId, from, to), 'p_limit': limit});
    return VariantPopularity.tryParse(data) ?? _unreadable();
  }

  // ---- report schedules ----

  Future<List<ReportSchedule>> schedules(String businessId) async {
    final data = await _client.rpc('list_report_schedules', params: {'p_business_id': businessId});
    return ReportSchedule.listFrom(data);
  }

  /// Adds a schedule, or changes it when the draft has an id.
  Future<ReportSchedule> saveSchedule(String businessId, ScheduleDraft draft) async {
    final data = await _client.rpc('save_report_schedule', params: draft.rpcParams(businessId));
    return ReportSchedule.tryParse(data) ?? _unreadable();
  }

  Future<ReportSchedule> setScheduleActive(String businessId, String scheduleId, bool active) async {
    final data = await _client.rpc('set_report_schedule_active', params: {
      'p_business_id': businessId,
      'p_schedule_id': scheduleId,
      'p_active': active,
    });
    return ReportSchedule.tryParse(data) ?? _unreadable();
  }

  Future<void> deleteSchedule(String businessId, String scheduleId) async {
    await _client.rpc('delete_report_schedule', params: {'p_business_id': businessId, 'p_schedule_id': scheduleId});
  }
}

final insightRepositoryProvider = Provider<InsightRepository>(
  (ref) => InsightRepository(ref.watch(supabaseClientProvider)),
);
