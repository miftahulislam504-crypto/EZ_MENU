import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/routes.dart';
import '../../core/logic/access.dart';
import '../../core/session/session_providers.dart';
import '../../core/supabase/error_text.dart';
import '../../core/widgets/widgets.dart';
import '../growth/growth_format.dart';
import 'feedback_logic.dart';
import 'feedback_models.dart';
import 'feedback_repository.dart';

/// Reviews, complaints and support requests from guests, with the numbers on
/// top, replies and moderation.
class FeedbackScreen extends ConsumerWidget {
  const FeedbackScreen({super.key});

  Future<void> _reload(WidgetRef ref) async {
    ref.invalidate(feedbackPageProvider);
    ref.invalidate(feedbackSummaryProvider);
    try {
      await ref.read(feedbackPageProvider.future);
    } catch (_) {
      // The view shows the error.
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final access = ref.watch(accessProfileProvider);
    if (!access.has(Perm.customersContact)) {
      return const AppPage(
        title: 'Feedback',
        body: EmptyState(
          icon: Icons.lock_outline_rounded,
          title: 'No access to feedback',
          message: 'Ask the owner to give your role the customers permission.',
        ),
      );
    }
    final query = ref.watch(feedbackQueryProvider);
    final notifier = ref.read(feedbackQueryProvider.notifier);
    final page = ref.watch(feedbackPageProvider);
    final summary = ref.watch(feedbackSummaryProvider);

    final statusOptions = query.kind == null
        ? const <MapEntry<String, String>>[]
        : statusChoices(query.kind!);

    return AppPage(
      title: 'Feedback',
      subtitle: 'What guests say about their orders',
      onRefresh: () => _reload(ref),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          summary.when(
            data: (s) => _SummaryCard(summary: s),
            loading: () => const SkeletonBox(height: 120, radius: 16),
            error: (_, __) => const SizedBox.shrink(),
          ),
          const SizedBox(height: Sp.lg),
          SegmentedChoice<String?>(
            value: query.kind,
            onChanged: notifier.pickKind,
            options: const [
              ChoiceOption(value: null, label: 'All'),
              ChoiceOption(value: 'review', label: 'Reviews'),
              ChoiceOption(value: 'complaint', label: 'Complaints'),
              ChoiceOption(value: 'support', label: 'Support'),
            ],
          ),
          if (statusOptions.isNotEmpty) ...[
            const SizedBox(height: Sp.md),
            SelectField<String?>(
              label: 'Status',
              optional: true,
              value: query.status,
              hint: 'Any status',
              onChanged: notifier.pickStatus,
              options: [
                const SelectOption<String?>(value: null, label: 'Any status'),
                for (final o in statusOptions) SelectOption<String?>(value: o.key, label: o.value),
              ],
            ),
          ],
          const SizedBox(height: Sp.sm),
          SwitchRow(
            title: 'Needs a reply',
            subtitle: 'Hide what you have already answered',
            value: query.needsReplyOnly,
            onChanged: notifier.needsReplyOnly,
          ),
          const SizedBox(height: Sp.lg),
          AsyncValueView<FeedbackPage>(
            value: page,
            onRetry: () => _reload(ref),
            loading: const SkeletonList(rows: 4),
            data: (data) {
              final items = filterEntries(data.items, needsReplyOnly: query.needsReplyOnly);
              if (items.isEmpty) {
                return const EmptyState(
                  icon: Icons.rate_review_outlined,
                  title: 'No feedback here',
                  message: 'Reviews and complaints from guests appear here after they order. '
                      'Turn feedback on in Loyalty and points.',
                );
              }
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final entry in items) ...[
                    _FeedbackCard(entry: entry, onChanged: () => _reload(ref)),
                    const SizedBox(height: Sp.md),
                  ],
                  if (data.items.length < data.total)
                    AppButton(label: 'Show more', kind: AppButtonKind.secondary, onPressed: notifier.more),
                ],
              );
            },
          ),
        ],
      ),
    );
  }
}

class _SummaryCard extends StatelessWidget {
  const _SummaryCard({required this.summary});

  final FeedbackSummary summary;

  @override
  Widget build(BuildContext context) {
    final average = summary.average;
    return Container(
      padding: const EdgeInsets.all(Sp.lg),
      decoration: BoxDecoration(
        color: context.colors.surface,
        borderRadius: BorderRadius.circular(Rad.panel),
        border: Border.all(color: context.palette.line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(
                average == null ? 'No ratings' : average.toStringAsFixed(1),
                style: context.textStyles.displaySmall,
              ),
              const SizedBox(width: Sp.sm),
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Text(
                  'from ${plural(summary.reviews, 'review')} in 30 days',
                  style: context.textStyles.bodySmall?.copyWith(color: context.palette.muted),
                ),
              ),
            ],
          ),
          const SizedBox(height: Sp.md),
          for (var star = 5; star >= 1; star--)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: Row(
                children: [
                  SizedBox(width: 18, child: Text('$star', style: context.textStyles.labelMedium)),
                  const SizedBox(width: Sp.sm),
                  Expanded(
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(4),
                      child: LinearProgressIndicator(
                        value: starShare(summary, star),
                        minHeight: 8,
                        backgroundColor: context.palette.line,
                      ),
                    ),
                  ),
                  const SizedBox(width: Sp.sm),
                  SizedBox(
                    width: 28,
                    child: Text('${summary.countFor(star)}', textAlign: TextAlign.end, style: context.textStyles.labelMedium),
                  ),
                ],
              ),
            ),
          const SizedBox(height: Sp.md),
          Wrap(
            spacing: Sp.sm,
            runSpacing: Sp.sm,
            children: [
              if (summary.foodAverage != null) StatusPill('Food ${summary.foodAverage!.toStringAsFixed(1)}'),
              if (summary.serviceAverage != null) StatusPill('Service ${summary.serviceAverage!.toStringAsFixed(1)}'),
              if (summary.pendingReviews > 0)
                StatusPill('${summary.pendingReviews} waiting for approval', tone: PillTone.warning),
              if (summary.openComplaints > 0)
                StatusPill('${summary.openComplaints} open complaints', tone: PillTone.danger),
            ],
          ),
        ],
      ),
    );
  }
}

class _FeedbackCard extends ConsumerWidget {
  const _FeedbackCard({required this.entry, required this.onChanged});

  final FeedbackEntry entry;
  final Future<void> Function() onChanged;

  Future<void> _reply(BuildContext context) async {
    final done = await showAppSheet<bool>(
      context,
      title: 'Reply to ${entry.who}',
      builder: (_) => _ReplyForm(entry: entry),
    );
    if (done == true) {
      await onChanged();
      if (context.mounted) showToast(context, 'Reply saved.');
    }
  }

  Future<void> _setStatus(BuildContext context, WidgetRef ref, String status) async {
    try {
      await ref.read(feedbackRepositoryProvider).setStatus(entry.id, status);
      await onChanged();
    } catch (error) {
      if (context.mounted) showToast(context, friendlyError(error), isError: true);
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tone = switch (entry.status) {
      'published' || 'resolved' => PillTone.success,
      'pending' || 'open' => PillTone.warning,
      'hidden' => PillTone.neutral,
      _ => PillTone.info,
    };
    return Container(
      padding: const EdgeInsets.all(Sp.lg),
      decoration: BoxDecoration(
        color: context.colors.surface,
        borderRadius: BorderRadius.circular(Rad.panel),
        border: Border.all(color: context.palette.line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(entry.who, style: context.textStyles.titleSmall, maxLines: 1, overflow: TextOverflow.ellipsis),
              ),
              StatusPill(feedbackStatusLabel(entry.status), tone: tone),
              PopupMenuButton<String>(
                tooltip: 'Change status',
                icon: const Icon(Icons.more_vert_rounded),
                onSelected: (status) => _setStatus(context, ref, status),
                itemBuilder: (_) => [
                  for (final o in statusChoices(entry.kind))
                    if (o.key != entry.status) PopupMenuItem<String>(value: o.key, child: Text('Mark as ${o.value.toLowerCase()}')),
                ],
              ),
            ],
          ),
          Text(
            [
              feedbackKindLabel(entry.kind),
              if (entry.branchName.isNotEmpty) entry.branchName,
              if (entry.createdAt != null) shortDateTime(entry.createdAt!),
            ].join(', '),
            style: context.textStyles.bodySmall?.copyWith(color: context.palette.muted),
          ),
          if (entry.rating != null) ...[
            const SizedBox(height: Sp.sm),
            _Stars(rating: entry.rating!),
            if (entry.foodRating != null || entry.serviceRating != null)
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Text(
                  [
                    if (entry.foodRating != null) 'Food ${entry.foodRating}',
                    if (entry.serviceRating != null) 'Service ${entry.serviceRating}',
                  ].join(', '),
                  style: context.textStyles.bodySmall?.copyWith(color: context.palette.muted),
                ),
              ),
          ],
          if ((entry.comment ?? '').isNotEmpty) ...[
            const SizedBox(height: Sp.sm),
            Text(entry.comment!, style: context.textStyles.bodyMedium),
          ],
          if (!entry.needsReply) ...[
            const SizedBox(height: Sp.md),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(Sp.md),
              decoration: BoxDecoration(
                color: context.palette.line.withValues(alpha: 0.35),
                borderRadius: BorderRadius.circular(Rad.control),
              ),
              child: Text('Your reply: ${entry.reply}', style: context.textStyles.bodySmall),
            ),
          ],
          const SizedBox(height: Sp.md),
          Wrap(
            spacing: Sp.sm,
            runSpacing: Sp.sm,
            children: [
              AppButton(
                label: entry.needsReply ? 'Reply' : 'Edit reply',
                icon: Icons.reply_rounded,
                kind: AppButtonKind.tonal,
                onPressed: () => _reply(context),
              ),
              if (entry.isReview && entry.status != 'published')
                AppButton(
                  label: 'Publish',
                  kind: AppButtonKind.secondary,
                  onPressed: () => _setStatus(context, ref, 'published'),
                ),
              if (entry.isReview && entry.status != 'hidden')
                AppButton(
                  label: 'Hide',
                  kind: AppButtonKind.text,
                  onPressed: () => _setStatus(context, ref, 'hidden'),
                ),
              if (!entry.isReview && entry.status != 'resolved')
                AppButton(
                  label: 'Resolve',
                  kind: AppButtonKind.secondary,
                  onPressed: () => _setStatus(context, ref, 'resolved'),
                ),
              if (entry.orderId != null)
                AppButton(
                  label: entry.orderNo == null ? 'View order' : 'View order ${entry.orderNo}',
                  kind: AppButtonKind.text,
                  onPressed: () => context.push(AppRoutes.orderDetail(entry.orderId!)),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _Stars extends StatelessWidget {
  const _Stars({required this.rating});

  final int rating;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: '$rating out of 5 stars',
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var i = 1; i <= 5; i++)
            Icon(
              i <= rating ? Icons.star_rounded : Icons.star_outline_rounded,
              size: 20,
              color: i <= rating ? context.colors.primary : context.palette.line,
            ),
        ],
      ),
    );
  }
}

class _ReplyForm extends ConsumerStatefulWidget {
  const _ReplyForm({required this.entry});

  final FeedbackEntry entry;

  @override
  ConsumerState<_ReplyForm> createState() => _ReplyFormState();
}

class _ReplyFormState extends ConsumerState<_ReplyForm> {
  late final TextEditingController _text = TextEditingController(text: widget.entry.reply ?? '');
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_text.text.trim().isEmpty) {
      setState(() => _error = 'Write a reply first.');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await ref.read(feedbackRepositoryProvider).reply(widget.entry.id, _text.text.trim());
      if (mounted) Navigator.of(context).pop(true);
    } catch (error) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = friendlyError(error);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(Sp.lg, 0, Sp.lg, Sp.lg),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if ((widget.entry.comment ?? '').isNotEmpty) ...[
            Text(widget.entry.comment!, style: context.textStyles.bodySmall?.copyWith(color: context.palette.muted)),
            const SizedBox(height: Sp.md),
          ],
          AppTextField(label: 'Reply', controller: _text, maxLines: 4, maxLength: 1000),
          if (_error != null) ...[
            const SizedBox(height: Sp.sm),
            Text(_error!, style: context.textStyles.bodySmall?.copyWith(color: context.colors.error)),
          ],
          const SizedBox(height: Sp.lg),
          AppButton(label: 'Save reply', loading: _saving, expand: true, onPressed: _saving ? null : _save),
        ],
      ),
    );
  }
}
