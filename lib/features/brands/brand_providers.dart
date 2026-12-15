import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/session/session_providers.dart';
import '../../core/supabase/supabase_providers.dart';
import 'brand_models.dart';
import 'brand_repository.dart';

/// Every business of the signed-in person with today's figures, and the groups they own.
/// It follows [businessesProvider], so a business that was just added shows up here too.
final myBusinessesProvider = FutureProvider.autoDispose<MyBusinesses>((ref) async {
  final userId = ref.watch(currentUserIdProvider);
  if (userId == null) return MyBusinesses.empty;
  ref.watch(businessesProvider);
  return ref.watch(brandRepositoryProvider).listMine();
});

/// What a combined view asks for: the group and a period of whole days.
typedef GroupQuery = ({String groupId, DateTime from, DateTime to});

final groupOverviewProvider = FutureProvider.autoDispose.family<GroupOverview, GroupQuery>(
  (ref, q) => ref.watch(brandRepositoryProvider).overview(q.groupId, q.from, q.to),
);

final groupTrendProvider = FutureProvider.autoDispose.family<GroupTrend, GroupQuery>(
  (ref, q) => ref.watch(brandRepositoryProvider).trend(q.groupId, q.from, q.to),
);

final groupBestItemsProvider = FutureProvider.autoDispose.family<GroupBestItems, GroupQuery>(
  (ref, q) => ref.watch(brandRepositoryProvider).bestItems(q.groupId, q.from, q.to),
);
