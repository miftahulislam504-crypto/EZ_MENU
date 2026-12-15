import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/session/session_providers.dart';
import 'staff_models.dart';
import 'staff_repository.dart';

/// The team, its invitations and roles, for people who manage staff.
final staffDirectoryProvider = FutureProvider.autoDispose<StaffDirectory>((ref) async {
  final businessId = ref.watch(currentBusinessIdProvider);
  if (businessId == null) return const StaffDirectory();
  return ref.watch(staffRepositoryProvider).directory(businessId);
});

/// Which part of the activity log to show.
class ActivityFilter {
  const ActivityFilter({this.actorId, this.days = 7});

  /// Only this person, or everyone when null.
  final String? actorId;

  /// How many days back, counted from now.
  final int days;

  ActivityFilter copyWith({String? actorId, bool clearActor = false, int? days}) => ActivityFilter(
        actorId: clearActor ? null : (actorId ?? this.actorId),
        days: days ?? this.days,
      );

  @override
  bool operator ==(Object other) => other is ActivityFilter && other.actorId == actorId && other.days == days;

  @override
  int get hashCode => Object.hash(actorId, days);
}

class ActivityFilterNotifier extends AutoDisposeNotifier<ActivityFilter> {
  @override
  ActivityFilter build() => const ActivityFilter();

  void set(ActivityFilter filter) => state = filter;
}

final activityFilterProvider = NotifierProvider.autoDispose<ActivityFilterNotifier, ActivityFilter>(
  ActivityFilterNotifier.new,
);

/// The newest 100 lines of the activity log for the chosen filter.
final activityProvider = FutureProvider.autoDispose<List<ActivityRow>>((ref) async {
  final businessId = ref.watch(currentBusinessIdProvider);
  final filter = ref.watch(activityFilterProvider);
  if (businessId == null) return const <ActivityRow>[];
  final now = DateTime.now();
  return ref.watch(staffRepositoryProvider).activity(
        businessId,
        actorId: filter.actorId,
        from: now.subtract(Duration(days: filter.days)),
        to: now.add(const Duration(minutes: 1)),
        limit: 100,
      );
});
