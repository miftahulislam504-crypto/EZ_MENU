import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/session/session_providers.dart';
import '../../core/supabase/supabase_providers.dart';
import 'report_logic.dart';
import 'report_models.dart';

/// Reports read the orders, payments and guests of the business. The database
/// checks `reports.view` and leaves out branches the staff member cannot see.
class ReportsRepository {
  ReportsRepository(this._client);

  final SupabaseClient _client;

  Map<String, dynamic> _args(String businessId, String? branchId, DateTime from, DateTime to) => {
        'p_business_id': businessId,
        'p_branch_id': branchId,
        'p_from': from.toUtc().toIso8601String(),
        'p_to': to.toUtc().toIso8601String(),
      };

  Future<ReportOverview> overview(String businessId, String? branchId, DateTime from, DateTime to) async =>
      ReportOverview.parse(await _client.rpc('get_report_overview', params: _args(businessId, branchId, from, to)));

  Future<ReportItems> items(String businessId, String? branchId, DateTime from, DateTime to) async =>
      ReportItems.parse(await _client.rpc('get_report_items', params: {..._args(businessId, branchId, from, to), 'p_limit': 15}));

  Future<ReportPayments> payments(String businessId, String? branchId, DateTime from, DateTime to) async =>
      ReportPayments.parse(await _client.rpc('get_report_payments', params: _args(businessId, branchId, from, to)));

  Future<ReportCustomers> customers(String businessId, String? branchId, DateTime from, DateTime to) async =>
      ReportCustomers.parse(await _client.rpc('get_report_customers', params: _args(businessId, branchId, from, to)));

  Future<ReportDemand> demand(String businessId, String? branchId, int days) async =>
      ReportDemand.parse(await _client.rpc('get_item_demand', params: {
        'p_business_id': businessId,
        'p_branch_id': branchId,
        'p_days': days,
      }));

  Future<List<BranchStats>> branches(String businessId, DateTime from, DateTime to) async => BranchStats.listFrom(
        await _client.rpc('get_branch_comparison', params: {
          'p_business_id': businessId,
          'p_from': from.toUtc().toIso8601String(),
          'p_to': to.toUtc().toIso8601String(),
        }),
      );

  Future<SalesTrend> trend(String businessId, String? branchId, int days) async =>
      SalesTrend.parse(await _client.rpc('get_sales_trend', params: {
        'p_business_id': businessId,
        'p_branch_id': branchId,
        'p_days': days,
      }));
}

final reportsRepositoryProvider = Provider<ReportsRepository>(
  (ref) => ReportsRepository(ref.watch(supabaseClientProvider)),
);

/// The period and branch the report screens show.
class ReportFilter {
  const ReportFilter({this.range = ReportRange.last7, this.customFrom, this.customTo, this.branchId});

  final ReportRange range;
  final DateTime? customFrom;
  final DateTime? customTo;

  /// Empty means every branch the staff member can see.
  final String? branchId;

  ({DateTime from, DateTime to}) get period => resolveRange(range, DateTime.now(), customFrom: customFrom, customTo: customTo);

  ReportFilter copyWith({ReportRange? range, DateTime? customFrom, DateTime? customTo, String? branchId, bool clearBranch = false}) =>
      ReportFilter(
        range: range ?? this.range,
        customFrom: customFrom ?? this.customFrom,
        customTo: customTo ?? this.customTo,
        branchId: clearBranch ? null : (branchId ?? this.branchId),
      );
}

class ReportFilterNotifier extends Notifier<ReportFilter> {
  @override
  ReportFilter build() => const ReportFilter();

  void setRange(ReportRange range) => state = state.copyWith(range: range);

  void setCustom(DateTime from, DateTime to) =>
      state = state.copyWith(range: ReportRange.custom, customFrom: from, customTo: to);

  void setBranch(String? id) => state = state.copyWith(branchId: id, clearBranch: id == null);
}

final reportFilterProvider = NotifierProvider<ReportFilterNotifier, ReportFilter>(ReportFilterNotifier.new);

/// Reads the filter once per build: the period is worked out when the screen
/// asks, so "Today" moves on at midnight.
({String businessId, String? branchId, DateTime from, DateTime to})? _query(Ref ref) {
  final businessId = ref.watch(currentBusinessIdProvider);
  if (businessId == null) return null;
  final f = ref.watch(reportFilterProvider);
  final p = f.period;
  return (businessId: businessId, branchId: f.branchId, from: p.from, to: p.to);
}

final reportOverviewProvider = FutureProvider.autoDispose<ReportOverview?>((ref) async {
  final q = _query(ref);
  if (q == null) return null;
  return ref.watch(reportsRepositoryProvider).overview(q.businessId, q.branchId, q.from, q.to);
});

final reportItemsProvider = FutureProvider.autoDispose<ReportItems?>((ref) async {
  final q = _query(ref);
  if (q == null) return null;
  return ref.watch(reportsRepositoryProvider).items(q.businessId, q.branchId, q.from, q.to);
});

final reportPaymentsProvider = FutureProvider.autoDispose<ReportPayments?>((ref) async {
  final q = _query(ref);
  if (q == null) return null;
  return ref.watch(reportsRepositoryProvider).payments(q.businessId, q.branchId, q.from, q.to);
});

final reportCustomersProvider = FutureProvider.autoDispose<ReportCustomers?>((ref) async {
  final q = _query(ref);
  if (q == null) return null;
  return ref.watch(reportsRepositoryProvider).customers(q.businessId, q.branchId, q.from, q.to);
});

final reportBranchesProvider = FutureProvider.autoDispose<List<BranchStats>>((ref) async {
  final q = _query(ref);
  if (q == null) return const <BranchStats>[];
  return ref.watch(reportsRepositoryProvider).branches(q.businessId, q.from, q.to);
});

/// Days the demand report looks back: 7 to 120.
final demandDaysProvider = StateProvider<int>((ref) => 28);

final reportDemandProvider = FutureProvider.autoDispose<ReportDemand?>((ref) async {
  final businessId = ref.watch(currentBusinessIdProvider);
  if (businessId == null) return null;
  final branchId = ref.watch(reportFilterProvider).branchId;
  return ref.watch(reportsRepositoryProvider).demand(businessId, branchId, ref.watch(demandDaysProvider));
});

/// The last [days] days for the Home card, for the branch being worked on or
/// every branch.
final salesTrendProvider = FutureProvider.autoDispose.family<SalesTrend?, int>((ref, days) async {
  final businessId = ref.watch(currentBusinessIdProvider);
  if (businessId == null) return null;
  return ref.watch(reportsRepositoryProvider).trend(businessId, null, days);
});
