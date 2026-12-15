import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/session/session_providers.dart';
import 'campaign_models.dart';
import 'campaign_repository.dart';

/// The campaigns of the business, newest first. Null when no business is selected.
final campaignListProvider = FutureProvider.autoDispose<CampaignList?>((ref) async {
  final businessId = ref.watch(currentBusinessIdProvider);
  if (businessId == null) return null;
  return ref.watch(campaignRepositoryProvider).list(businessId);
});

/// Who would get a campaign now, who is left out and why, and what the message looks like.
final campaignPreviewProvider = FutureProvider.autoDispose.family<CampaignPreview, String>(
  (ref, campaignId) => ref.watch(campaignRepositoryProvider).preview(campaignId),
);

/// The results of a campaign.
final campaignResultsProvider = FutureProvider.autoDispose.family<CampaignResults, String>(
  (ref, campaignId) => ref.watch(campaignRepositoryProvider).results(campaignId),
);
