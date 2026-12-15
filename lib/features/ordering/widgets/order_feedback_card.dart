import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../public_menu/widgets/menu_scope.dart';
import '../growth_logic.dart';
import '../growth_models.dart';
import '../growth_repository.dart';
import '../order_labels.dart';
import 'checkout_parts.dart';

/// Review and complaint for one finished order, on the order page. Which parts
/// show comes from the server (`OrderFeedbackState`): a review once the order
/// is served, a message to the restaurant while there is nothing open.
class OrderFeedbackCard extends ConsumerStatefulWidget {
  const OrderFeedbackCard({super.key, required this.orderToken, required this.feedback, required this.onChanged});

  final String orderToken;
  final OrderFeedbackState feedback;

  /// Called after something was sent, so the page can load the order again.
  final VoidCallback onChanged;

  @override
  ConsumerState<OrderFeedbackCard> createState() => _OrderFeedbackCardState();
}

class _OrderFeedbackCardState extends ConsumerState<OrderFeedbackCard> {
  int _rating = 0;
  int _food = 0;
  int _service = 0;
  bool _details = false;
  bool _complaint = false;
  String _kind = 'complaint';
  final TextEditingController _comment = TextEditingController();
  final TextEditingController _problem = TextEditingController();
  bool _busy = false;
  String? _error;
  String? _sentNote;

  @override
  void dispose() {
    _comment.dispose();
    _problem.dispose();
    super.dispose();
  }

  Future<void> _sendReview() async {
    final bangla = context.menu.bangla;
    if (_rating < 1) {
      setState(() => _error = feedbackErrorText('rating_invalid', bangla: bangla));
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final error = await ref.read(growthRepositoryProvider).submitReview(
            widget.orderToken,
            rating: _rating,
            foodRating: _food > 0 ? _food : null,
            serviceRating: _service > 0 ? _service : null,
            comment: cleanComment(_comment.text),
          );
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = error == null ? null : feedbackErrorText(error, bangla: bangla);
        if (error == null) _sentNote = pick(bangla, 'Thank you for your review.', 'আপনার রিভিউয়ের জন্য ধন্যবাদ।');
      });
      if (error == null || error == 'already_reviewed') widget.onChanged();
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = feedbackErrorText(null, bangla: bangla);
      });
    }
  }

  Future<void> _sendComplaint() async {
    final bangla = context.menu.bangla;
    final text = cleanComment(_problem.text);
    if (text == null) {
      setState(() => _error = feedbackErrorText('comment_required', bangla: bangla));
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final error = await ref.read(growthRepositoryProvider).submitComplaint(widget.orderToken, kind: _kind, comment: text);
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = error == null ? null : feedbackErrorText(error, bangla: bangla);
        if (error == null) {
          _complaint = false;
          _problem.clear();
          _sentNote = pick(
            bangla,
            'Your message was sent. The restaurant will get back to you.',
            'আপনার বার্তা পাঠানো হয়েছে। রেস্টুরেন্ট আপনার সাথে যোগাযোগ করবে।',
          );
        }
      });
      if (error == null) widget.onChanged();
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = feedbackErrorText(null, bangla: bangla);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final f = widget.feedback;
    if (!f.enabled) return const SizedBox.shrink();
    final review = f.review;
    if (review == null && !f.canReview && !f.canComplain && !f.openComplaint) return const SizedBox.shrink();
    final menu = context.menu;
    final bangla = menu.bangla;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: menu.palette.surface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: menu.palette.line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (review != null) _ReviewView(review: review) else if (f.canReview) ..._reviewForm(menu),
          if (f.openComplaint) ...[
            if (review != null || f.canReview) const SizedBox(height: 14),
            Row(
              children: [
                Icon(Icons.mark_email_read_outlined, size: 18, color: menu.accent),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    pick(
                      bangla,
                      'Your message is with the restaurant. They will get back to you.',
                      'আপনার বার্তা রেস্টুরেন্টের কাছে আছে। তারা যোগাযোগ করবে।',
                    ),
                    style: menu.text(13, color: menu.palette.muted, height: 1.4),
                  ),
                ),
              ],
            ),
          ] else if (f.canComplain) ...[
            if (review != null || f.canReview) Divider(height: 28, color: menu.palette.line),
            ..._complaintArea(menu),
          ],
          if (_sentNote != null) ...[
            const SizedBox(height: 10),
            Text(_sentNote!, style: menu.text(13.5, weight: FontWeight.w700, color: menu.palette.open)),
          ],
          if (_error != null) ...[
            const SizedBox(height: 10),
            CheckoutNotice(messages: [_error!], caution: true),
          ],
        ],
      ),
    );
  }

  List<Widget> _reviewForm(MenuLook menu) {
    final bangla = menu.bangla;
    return [
      Text(pick(bangla, 'How was your order?', 'আপনার অর্ডার কেমন ছিল?'), style: menu.text(16, weight: FontWeight.w800)),
      const SizedBox(height: 10),
      _Stars(value: _rating, size: 36, onChanged: _busy ? null : (v) => setState(() => _rating = v)),
      if (_rating > 0)
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Text(
            ratingWord(_rating, bangla: bangla),
            style: menu.text(13.5, weight: FontWeight.w700, color: menu.palette.muted),
          ),
        ),
      if (_rating > 0) ...[
        const SizedBox(height: 8),
        if (_details) ...[
          _LabeledStars(
            label: pick(bangla, 'Food', 'খাবার'),
            value: _food,
            onChanged: _busy ? null : (v) => setState(() => _food = v),
          ),
          _LabeledStars(
            label: pick(bangla, 'Service', 'সার্ভিস'),
            value: _service,
            onChanged: _busy ? null : (v) => setState(() => _service = v),
          ),
        ] else
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              onPressed: () => setState(() => _details = true),
              child: Text(
                pick(bangla, 'Rate food and service', 'খাবার ও সার্ভিস আলাদা করে রেট দিন'),
                style: menu.text(13.5, weight: FontWeight.w800, color: menu.accent),
              ),
            ),
          ),
        const SizedBox(height: 6),
        CheckoutField(
          label: pick(bangla, 'Tell us more', 'আরও জানান'),
          controller: _comment,
          optional: true,
          maxLines: 3,
          maxLength: 1000,
          textInputAction: TextInputAction.newline,
        ),
        FilledButton(
          onPressed: _busy ? null : _sendReview,
          style: FilledButton.styleFrom(
            minimumSize: const Size.fromHeight(48),
            backgroundColor: menu.brand,
            foregroundColor: menu.onBrand,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
          ),
          child: _busy
              ? SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2.2, color: menu.onBrand))
              : Text(pick(bangla, 'Send review', 'রিভিউ পাঠান')),
        ),
      ],
    ];
  }

  List<Widget> _complaintArea(MenuLook menu) {
    final bangla = menu.bangla;
    if (!_complaint) {
      return [
        Row(
          children: [
            Expanded(
              child: Text(
                pick(bangla, 'Something not right with this order?', 'অর্ডারে কোনো সমস্যা হয়েছে?'),
                style: menu.text(14, weight: FontWeight.w700),
              ),
            ),
            TextButton(
              onPressed: () => setState(() {
                _complaint = true;
                _sentNote = null;
              }),
              child: Text(
                pick(bangla, 'Tell the restaurant', 'রেস্টুরেন্টকে জানান'),
                style: menu.text(13.5, weight: FontWeight.w800, color: menu.accent),
              ),
            ),
          ],
        ),
      ];
    }
    return [
      Text(pick(bangla, 'Tell the restaurant', 'রেস্টুরেন্টকে জানান'), style: menu.text(16, weight: FontWeight.w800)),
      const SizedBox(height: 10),
      Wrap(
        spacing: 8,
        children: [
          PickChip(
            label: pick(bangla, 'A problem', 'সমস্যা'),
            selected: _kind == 'complaint',
            onTap: () => setState(() => _kind = 'complaint'),
          ),
          PickChip(
            label: pick(bangla, 'I need help', 'সাহায্য দরকার'),
            selected: _kind == 'support',
            onTap: () => setState(() => _kind = 'support'),
          ),
        ],
      ),
      const SizedBox(height: 10),
      CheckoutField(
        label: pick(bangla, 'What happened?', 'কী হয়েছে?'),
        controller: _problem,
        maxLines: 4,
        maxLength: 1000,
        textInputAction: TextInputAction.newline,
      ),
      Row(
        children: [
          Expanded(
            child: OutlinedButton(
              onPressed: _busy ? null : () => setState(() => _complaint = false),
              style: OutlinedButton.styleFrom(
                minimumSize: const Size.fromHeight(46),
                side: BorderSide(color: menu.palette.line),
                foregroundColor: menu.palette.muted,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
              ),
              child: Text(pick(bangla, 'Cancel', 'বাতিল')),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: FilledButton(
              onPressed: _busy ? null : _sendComplaint,
              style: FilledButton.styleFrom(
                minimumSize: const Size.fromHeight(46),
                backgroundColor: menu.brand,
                foregroundColor: menu.onBrand,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
              ),
              child: _busy
                  ? SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2.2, color: menu.onBrand))
                  : Text(pick(bangla, 'Send', 'পাঠান')),
            ),
          ),
        ],
      ),
    ];
  }
}

class _ReviewView extends StatelessWidget {
  const _ReviewView({required this.review});

  final OrderReview review;

  @override
  Widget build(BuildContext context) {
    final menu = context.menu;
    final bangla = menu.bangla;
    final comment = (review.comment ?? '').trim();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(pick(bangla, 'Your review', 'আপনার রিভিউ'), style: menu.text(16, weight: FontWeight.w800)),
        const SizedBox(height: 8),
        _Stars(value: review.rating, size: 24),
        if (comment.isNotEmpty) ...[
          const SizedBox(height: 8),
          Text(comment, style: menu.text(14, height: 1.45)),
        ],
        const SizedBox(height: 6),
        Text(
          reviewStatusText(review.status, bangla: bangla),
          style: menu.text(12.5, color: menu.palette.muted),
        ),
        if (review.hasReply) ...[
          const SizedBox(height: 10),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: menu.palette.paper,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  pick(bangla, 'Reply from the restaurant', 'রেস্টুরেন্টের উত্তর'),
                  style: menu.text(12, weight: FontWeight.w800, color: menu.palette.muted),
                ),
                const SizedBox(height: 4),
                Text(review.reply!.trim(), style: menu.text(13.5, height: 1.45)),
              ],
            ),
          ),
        ],
      ],
    );
  }
}

class _LabeledStars extends StatelessWidget {
  const _LabeledStars({required this.label, required this.value, required this.onChanged});

  final String label;
  final int value;
  final ValueChanged<int>? onChanged;

  @override
  Widget build(BuildContext context) {
    final menu = context.menu;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        children: [
          SizedBox(width: 78, child: Text(label, style: menu.text(14, weight: FontWeight.w700))),
          _Stars(value: value, size: 28, onChanged: onChanged),
        ],
      ),
    );
  }
}

/// Five stars; tapping one sets the rating. Read only when [onChanged] is null.
class _Stars extends StatelessWidget {
  const _Stars({required this.value, required this.size, this.onChanged});

  final int value;
  final double size;
  final ValueChanged<int>? onChanged;

  @override
  Widget build(BuildContext context) {
    final menu = context.menu;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 1; i <= 5; i++)
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: onChanged == null ? null : () => onChanged!(i),
            child: Padding(
              padding: const EdgeInsets.only(right: 2),
              child: Icon(
                i <= value ? Icons.star_rounded : Icons.star_outline_rounded,
                size: size,
                color: i <= value ? const Color(0xFFF5A623) : menu.palette.line,
              ),
            ),
          ),
      ],
    );
  }
}
