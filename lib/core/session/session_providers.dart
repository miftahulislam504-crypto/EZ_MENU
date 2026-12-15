import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../logic/access.dart';
import '../supabase/supabase_providers.dart';
import 'business_choice.dart';
import 'models.dart';

/// Every business the signed-in person belongs to (row level security does the
/// filtering). The dashboard works on one of them: see [currentBusinessProvider].
final businessesProvider = FutureProvider<List<Business>>((ref) async {
  final userId = ref.watch(currentUserIdProvider);
  if (userId == null) return const <Business>[];
  // A person with no team yet joins the business that invited their email.
  try {
    await ref.watch(supabaseClientProvider).rpc('accept_staff_invites');
  } catch (_) {
    // Not being able to check invitations must never stop the dashboard from opening.
  }
  final rows = await ref
      .watch(supabaseClientProvider)
      .from('businesses')
      .select()
      .order('created_at');
  return rows.map((row) => Business.fromJson(row)).toList();
});

/// Remembers which business the dashboard works on between launches. A person with one
/// business never needs it: [pickBusiness] gives that business whatever is remembered.
class SelectedBusinessNotifier extends Notifier<String?> {
  static const String _key = 'selected_business_id';

  @override
  String? build() {
    _restore();
    return null;
  }

  Future<void> _restore() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getString(_key);
      // A choice made while this was loading wins over the remembered one.
      if (saved != null && state == null) state = saved;
    } catch (_) {
      // Storage can be unavailable (private browsing); the first business is used.
    }
  }

  Future<void> select(String? businessId) async {
    if (state == businessId) return;
    state = businessId;
    // A branch of the business that was left must not stay selected in the new one.
    await ref.read(selectedBranchIdProvider.notifier).select(null);
    try {
      final prefs = await SharedPreferences.getInstance();
      if (businessId == null) {
        await prefs.remove(_key);
      } else {
        await prefs.setString(_key, businessId);
      }
    } catch (_) {
      // Ignore: the choice still applies for this session.
    }
  }
}

final selectedBusinessIdProvider =
    NotifierProvider<SelectedBusinessNotifier, String?>(
      SelectedBusinessNotifier.new,
    );

/// The business the dashboard is working on, or null before onboarding. The one the person
/// chose when they run several, otherwise the first.
final currentBusinessProvider = Provider<AsyncValue<Business?>>((ref) {
  final selectedId = ref.watch(selectedBusinessIdProvider);
  return ref
      .watch(businessesProvider)
      .whenData((list) => pickBusiness(list, selectedId));
});

final currentBusinessIdProvider = Provider<String?>(
  (ref) => ref.watch(currentBusinessProvider).valueOrNull?.id,
);

/// All branches of the current business, in display order.
final branchesProvider = FutureProvider<List<Branch>>((ref) async {
  final businessId = ref.watch(currentBusinessIdProvider);
  if (businessId == null) return const <Branch>[];
  final rows = await ref
      .watch(supabaseClientProvider)
      .from('branches')
      .select()
      .eq('business_id', businessId)
      .order('sort_order')
      .order('created_at');
  return rows.map((row) => Branch.fromJson(row)).toList();
});

/// What the signed-in person may do in the current business: permissions, the
/// branches they are limited to and whether a PIN is set. The database decides
/// every rule; this only drives what the app offers.
final accessProvider = FutureProvider<AccessProfile>((ref) async {
  final businessId = ref.watch(currentBusinessIdProvider);
  final userId = ref.watch(currentUserIdProvider);
  if (businessId == null || userId == null) return AccessProfile.none;
  final data = await ref
      .watch(supabaseClientProvider)
      .rpc('get_my_access', params: {'p_business_id': businessId});
  return AccessProfile.fromJson(data);
});

/// The access profile, or [AccessProfile.none] until it is known.
final accessProfileProvider = Provider<AccessProfile>(
  (ref) => ref.watch(accessProvider).valueOrNull ?? AccessProfile.none,
);

/// The branches this person may work in. Everyone sees every branch unless the
/// owner limited them to some.
final accessibleBranchesProvider = Provider<AsyncValue<List<Branch>>>((ref) {
  final access = ref.watch(accessProfileProvider);
  return ref.watch(branchesProvider).whenData(
        (all) => access.isBranchRestricted
            ? all.where((b) => access.allowsBranch(b.id)).toList()
            : all,
      );
});

/// Remembers which branch the dashboard shows between launches.
class SelectedBranchNotifier extends Notifier<String?> {
  static const String _key = 'selected_branch_id';

  @override
  String? build() {
    _restore();
    return null;
  }

  Future<void> _restore() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getString(_key);
      if (saved != null) state = saved;
    } catch (_) {
      // Storage can be unavailable (private browsing); the first branch is used.
    }
  }

  Future<void> select(String? branchId) async {
    state = branchId;
    try {
      final prefs = await SharedPreferences.getInstance();
      if (branchId == null) {
        await prefs.remove(_key);
      } else {
        await prefs.setString(_key, branchId);
      }
    } catch (_) {
      // Ignore: the choice still applies for this session.
    }
  }
}

final selectedBranchIdProvider =
    NotifierProvider<SelectedBranchNotifier, String?>(
      SelectedBranchNotifier.new,
    );

/// The branch the dashboard is showing: the remembered one if it still exists
/// and is active, otherwise the first active branch.
final selectedBranchProvider = Provider<Branch?>((ref) {
  final branches =
      ref.watch(accessibleBranchesProvider).valueOrNull ?? const <Branch>[];
  if (branches.isEmpty) return null;
  final active = branches.where((b) => b.isActive).toList();
  final pool = active.isEmpty ? branches : active;
  final savedId = ref.watch(selectedBranchIdProvider);
  for (final branch in pool) {
    if (branch.id == savedId) return branch;
  }
  return pool.first;
});

/// Reload helpers for screens that just changed business or branch data.
extension SessionRefresh on WidgetRef {
  void refreshBusiness() {
    invalidate(businessesProvider);
    invalidate(branchesProvider);
  }

  void refreshBranches() => invalidate(branchesProvider);

  /// Reload what the person may do (after roles or branch limits changed).
  void refreshAccess() => invalidate(accessProvider);
}
