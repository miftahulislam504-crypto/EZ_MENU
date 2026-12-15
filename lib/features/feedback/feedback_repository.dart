import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/session/session_providers.dart';
import '../../core/supabase/supabase_providers.dart';
import 'feedback_models.dart';

/// Reads and moderates guest feedback. The database checks `customers.contact`.
class FeedbackRepository {
  FeedbackRepository(this._client);

  final SupabaseClient _client;

  Future<FeedbackPage> list(
    String businessId, {
    String? kind,
    String? status,
    String? branchId,
    int limit = 50,
    int offset = 0,
  }) async {
    final data = await _client.rpc('list_feedback', params: {
      'p_business_id': businessId,
      'p_kind': kind,
      'p_status': status,
      'p_branch_id': branchId,
      'p_limit': limit,
      'p_offset': offset,
    });
    return FeedbackPage.parse(data);
  }

  Future<FeedbackSummary> summary(String businessId, {String? branchId}) async {
    final data = await _client.rpc('get_feedback_summary', params: {
      'p_business_id': businessId,
      'p_branch_id': branchId,
    });
    return FeedbackSummary.parse(data);
  }

  /// Saves a reply. Without [status] a review keeps its status and a complaint
  /// moves to in progress.
  Future<void> reply(String id, String text, {String? status}) async {
    await _client.rpc('reply_feedback', params: {'p_id': id, 'p_reply': text, 'p_status': status});
  }

  Future<void> setStatus(String id, String status) async {
    await _client.rpc('set_feedback_status', params: {'p_id': id, 'p_status': status});
  }
}

final feedbackRepositoryProvider = Provider<FeedbackRepository>(
  (ref) => FeedbackRepository(ref.watch(supabaseClientProvider)),
);

/// The filter of the feedback screen.
class FeedbackQuery {
  const FeedbackQuery({this.kind, this.status, this.needsReplyOnly = false, this.limit = 50});

  final String? kind;
  final String? status;
  final bool needsReplyOnly;
  final int limit;

  FeedbackQuery copyWith({
    String? kind,
    bool clearKind = false,
    String? status,
    bool clearStatus = false,
    bool? needsReplyOnly,
    int? limit,
  }) =>
      FeedbackQuery(
        kind: clearKind ? null : (kind ?? this.kind),
        status: clearStatus ? null : (status ?? this.status),
        needsReplyOnly: needsReplyOnly ?? this.needsReplyOnly,
        limit: limit ?? this.limit,
      );
}

class FeedbackQueryNotifier extends AutoDisposeNotifier<FeedbackQuery> {
  @override
  FeedbackQuery build() => const FeedbackQuery();

  /// A new kind clears the status, because each kind has its own statuses.
  void pickKind(String? kind) =>
      state = FeedbackQuery(kind: kind, needsReplyOnly: state.needsReplyOnly);

  void pickStatus(String? status) =>
      state = state.copyWith(status: status, clearStatus: status == null, limit: 50);

  void needsReplyOnly(bool value) => state = state.copyWith(needsReplyOnly: value);

  void more() => state = state.copyWith(limit: state.limit + 50);
}

final feedbackQueryProvider = NotifierProvider.autoDispose<FeedbackQueryNotifier, FeedbackQuery>(
  FeedbackQueryNotifier.new,
);

final feedbackPageProvider = FutureProvider.autoDispose<FeedbackPage>((ref) async {
  final businessId = ref.watch(currentBusinessIdProvider);
  final query = ref.watch(feedbackQueryProvider);
  if (businessId == null) return const FeedbackPage();
  return ref.watch(feedbackRepositoryProvider).list(
        businessId,
        kind: query.kind,
        status: query.status,
        limit: query.limit,
      );
});

final feedbackSummaryProvider = FutureProvider.autoDispose<FeedbackSummary>((ref) async {
  final businessId = ref.watch(currentBusinessIdProvider);
  if (businessId == null) return const FeedbackSummary();
  return ref.watch(feedbackRepositoryProvider).summary(businessId);
});
