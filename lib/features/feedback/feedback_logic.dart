import '../growth/growth_format.dart';
import 'feedback_models.dart';

/// Statuses a piece of feedback may be moved to, with the label for each.
/// Reviews are moderated; complaints and support requests are worked through.
List<MapEntry<String, String>> statusChoices(String kind) {
  if (kind == 'review') {
    return const [
      MapEntry('pending', 'Waiting for approval'),
      MapEntry('published', 'Published'),
      MapEntry('hidden', 'Hidden'),
    ];
  }
  return const [
    MapEntry('open', 'Open'),
    MapEntry('in_progress', 'In progress'),
    MapEntry('resolved', 'Resolved'),
  ];
}

String feedbackStatusLabel(String status) {
  for (final kind in const ['review', 'complaint']) {
    for (final entry in statusChoices(kind)) {
      if (entry.key == status) return entry.value;
    }
  }
  return humanize(status);
}

String feedbackKindLabel(String kind) {
  switch (kind) {
    case 'review':
      return 'Review';
    case 'complaint':
      return 'Complaint';
    case 'support':
      return 'Support request';
    default:
      return humanize(kind);
  }
}

/// Keeps the entries that still wait for a reply when [needsReplyOnly] is on.
List<FeedbackEntry> filterEntries(List<FeedbackEntry> items, {required bool needsReplyOnly}) =>
    needsReplyOnly ? [for (final e in items) if (e.needsReply) e] : items;

/// Share of reviews with this star, 0 to 1.
double starShare(FeedbackSummary s, int star) => s.reviews == 0 ? 0 : s.countFor(star) / s.reviews;
