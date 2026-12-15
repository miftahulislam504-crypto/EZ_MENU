import 'package:ez_menu/features/feedback/feedback_logic.dart';
import 'package:ez_menu/features/feedback/feedback_models.dart';
import 'package:flutter_test/flutter_test.dart';

FeedbackEntry entry(String id, {String kind = 'review', String status = 'pending', String? reply, int? rating}) =>
    FeedbackEntry.fromJson({'id': id, 'kind': kind, 'status': status, 'reply': reply, 'rating': rating});

void main() {
  test('reviews and complaints have their own statuses', () {
    expect(statusChoices('review').map((e) => e.key), ['pending', 'published', 'hidden']);
    expect(statusChoices('complaint').map((e) => e.key), ['open', 'in_progress', 'resolved']);
    expect(statusChoices('support').map((e) => e.key), ['open', 'in_progress', 'resolved']);
  });

  test('labels are plain words', () {
    expect(feedbackStatusLabel('in_progress'), 'In progress');
    expect(feedbackStatusLabel('published'), 'Published');
    expect(feedbackKindLabel('review'), 'Review');
    expect(feedbackKindLabel('support'), 'Support request');
  });

  test('starShare is the share of reviews with that many stars', () {
    const none = FeedbackSummary();
    expect(starShare(none, 5), 0);
    const s = FeedbackSummary(reviews: 4, distribution: {5: 3, 4: 1});
    expect(starShare(s, 5), 0.75);
    expect(starShare(s, 1), 0);
  });

  test('filterEntries keeps only the ones that wait for a reply', () {
    final list = [
      entry('a', kind: 'complaint', status: 'open'),
      entry('b', kind: 'complaint', status: 'resolved', reply: 'Sorry'),
    ];
    final all = filterEntries(list, needsReplyOnly: false);
    expect(all.length, 2);
    final waiting = filterEntries(list, needsReplyOnly: true);
    expect(waiting.every((e) => e.needsReply), isTrue);
  });
}
