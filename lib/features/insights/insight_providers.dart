import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/session/session_providers.dart';
import '../reports/reports_repository.dart' show reportFilterProvider;
import 'insight_models.dart';
import 'insight_repository.dart';

/// The business, branch and period the insight screens work on. They share the filter of the report
/// screens, so the period chosen there carries over. Read once per build: the period is worked out
/// when the screen asks, so "Today" moves on at midnight.
({String businessId, String? branchId, DateTime from, DateTime to})? _query(Ref ref) {
  final businessId = ref.watch(currentBusinessIdProvider);
  if (businessId == null) return null;
  final f = ref.watch(reportFilterProvider);
  final p = f.period;
  return (businessId: businessId, branchId: f.branchId, from: p.from, to: p.to);
}

final insightsProvider = FutureProvider.autoDispose<InsightsData?>((ref) async {
  final q = _query(ref);
  if (q == null) return null;
  return ref.watch(insightRepositoryProvider).insights(q.businessId, q.branchId, q.from, q.to);
});

final salesHeatmapProvider = FutureProvider.autoDispose<SalesHeatmap?>((ref) async {
  final q = _query(ref);
  if (q == null) return null;
  return ref.watch(insightRepositoryProvider).heatmap(q.businessId, q.branchId, q.from, q.to);
});

final menuEngineeringProvider = FutureProvider.autoDispose<MenuEngineering?>((ref) async {
  final q = _query(ref);
  if (q == null) return null;
  return ref.watch(insightRepositoryProvider).menuEngineering(q.businessId, q.branchId, q.from, q.to);
});

final variantPopularityProvider = FutureProvider.autoDispose<VariantPopularity?>((ref) async {
  final q = _query(ref);
  if (q == null) return null;
  return ref.watch(insightRepositoryProvider).variants(q.businessId, q.branchId, q.from, q.to);
});

/// The emailed report schedules of the business. Null when no business is selected.
final reportSchedulesProvider = FutureProvider.autoDispose<List<ReportSchedule>?>((ref) async {
  final businessId = ref.watch(currentBusinessIdProvider);
  if (businessId == null) return null;
  return ref.watch(insightRepositoryProvider).schedules(businessId);
});
