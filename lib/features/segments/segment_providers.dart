import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/session/session_providers.dart';
import 'segment_models.dart';
import 'segment_repository.dart';

/// The saved segments of the business, with their sizes. Null when no business is selected.
final segmentListProvider = FutureProvider.autoDispose<SegmentList?>((ref) async {
  final businessId = ref.watch(currentBusinessIdProvider);
  if (businessId == null) return null;
  return ref.watch(segmentRepositoryProvider).list(businessId);
});

/// The ready-made groups (and RFM groups) with their sizes.
final segmentOverviewProvider = FutureProvider.autoDispose<SegmentOverview?>((ref) async {
  final businessId = ref.watch(currentBusinessIdProvider);
  if (businessId == null) return null;
  return ref.watch(segmentRepositoryProvider).overview(businessId);
});

/// The audience an editor is building: its rules and its group, or null for none.
typedef AudienceKey = (SegmentRules, String?);

/// The size and a sample of an audience.
final segmentPreviewProvider = FutureProvider.autoDispose.family<SegmentPreview?, AudienceKey>((ref, key) async {
  final businessId = ref.watch(currentBusinessIdProvider);
  if (businessId == null) return null;
  if (key.$1.isEmpty && key.$2 == null) return null;
  return ref.watch(segmentRepositoryProvider).preview(businessId, key.$1, key.$2);
});

/// Everyone in an audience, for the member list.
final segmentMembersProvider = FutureProvider.autoDispose.family<SegmentMembersPage?, AudienceKey>((ref, key) async {
  final businessId = ref.watch(currentBusinessIdProvider);
  if (businessId == null) return null;
  return ref.watch(segmentRepositoryProvider).members(businessId, key.$1, key.$2, limit: 200);
});
