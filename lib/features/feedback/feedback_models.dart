import '../../core/logic/localized.dart';
import '../../core/utils/json_utils.dart';

/// One review, complaint or support request (`list_feedback`).
class FeedbackEntry {
  const FeedbackEntry({
    required this.id,
    this.kind = 'review',
    this.rating,
    this.foodRating,
    this.serviceRating,
    this.comment,
    this.status = '',
    this.reply,
    this.repliedAt,
    this.createdAt,
    this.customerName,
    this.customerPhone,
    this.orderId,
    this.orderNo,
    this.branchNameEn,
    this.branchNameBn,
  });

  final String id;

  /// `review`, `complaint` or `support`.
  final String kind;
  final int? rating;
  final int? foodRating;
  final int? serviceRating;
  final String? comment;

  /// Reviews: pending, published, hidden. Others: open, in_progress, resolved.
  final String status;
  final String? reply;
  final DateTime? repliedAt;
  final DateTime? createdAt;
  final String? customerName;
  final String? customerPhone;
  final String? orderId;
  final String? orderNo;
  final String? branchNameEn;
  final String? branchNameBn;

  bool get isReview => kind == 'review';
  bool get needsReply => (reply ?? '').trim().isEmpty;
  String get branchName => dashboardName(branchNameEn, branchNameBn, fallback: '');

  String get who {
    final n = customerName?.trim() ?? '';
    if (n.isNotEmpty) return n;
    final p = customerPhone?.trim() ?? '';
    return p.isNotEmpty ? p : 'Guest';
  }

  factory FeedbackEntry.fromJson(Map<String, dynamic> j) => FeedbackEntry(
        id: j.requireStr('id'),
        kind: j.str('kind') ?? 'review',
        rating: j.intOrNull('rating'),
        foodRating: j.intOrNull('food_rating'),
        serviceRating: j.intOrNull('service_rating'),
        comment: j.str('comment'),
        status: j.requireStr('status'),
        reply: j.str('reply'),
        repliedAt: j.date('replied_at'),
        createdAt: j.date('created_at'),
        customerName: j.str('customer_name'),
        customerPhone: j.str('customer_phone'),
        orderId: j.str('order_id'),
        orderNo: j.str('order_no'),
        branchNameEn: j.str('branch_name_en'),
        branchNameBn: j.str('branch_name_bn'),
      );
}

class FeedbackPage {
  const FeedbackPage({this.total = 0, this.items = const []});

  final int total;
  final List<FeedbackEntry> items;

  static FeedbackPage parse(Object? data) {
    if (data is! Map) return const FeedbackPage();
    final map = Map<String, dynamic>.from(data);
    return FeedbackPage(
      total: map.integer('total'),
      items: [for (final r in map.mapList('items')) FeedbackEntry.fromJson(r)],
    );
  }
}

class BranchRating {
  const BranchRating({required this.name, this.reviews = 0, this.average});

  final String name;
  final int reviews;
  final double? average;
}

/// The numbers at the top of the feedback screen (`get_feedback_summary`).
class FeedbackSummary {
  const FeedbackSummary({
    this.reviews = 0,
    this.average,
    this.foodAverage,
    this.serviceAverage,
    this.distribution = const {},
    this.pendingReviews = 0,
    this.openComplaints = 0,
    this.branches = const [],
  });

  final int reviews;
  final double? average;
  final double? foodAverage;
  final double? serviceAverage;

  /// Star (1 to 5) to number of reviews.
  final Map<int, int> distribution;
  final int pendingReviews;
  final int openComplaints;
  final List<BranchRating> branches;

  int countFor(int star) => distribution[star] ?? 0;

  factory FeedbackSummary.parse(Object? data) {
    if (data is! Map) return const FeedbackSummary();
    final map = Map<String, dynamic>.from(data);
    final dist = map.jsonMap('distribution');
    return FeedbackSummary(
      reviews: map.integer('reviews'),
      average: map.numberOrNull('average'),
      foodAverage: map.numberOrNull('food_average'),
      serviceAverage: map.numberOrNull('service_average'),
      distribution: {for (var s = 1; s <= 5; s++) s: dist.integer('$s')},
      pendingReviews: map.integer('pending_reviews'),
      openComplaints: map.integer('open_complaints'),
      branches: [
        for (final b in map.mapList('branches'))
          BranchRating(
            name: dashboardName(b.str('name_en'), b.str('name_bn')),
            reviews: b.integer('reviews'),
            average: b.numberOrNull('average'),
          ),
      ],
    );
  }
}
