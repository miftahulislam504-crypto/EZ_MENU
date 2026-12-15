import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/logic/money.dart';
import '../../core/supabase/error_text.dart';
import '../../core/widgets/widgets.dart';
import '../segments/segment_logic.dart' show audienceText;
import '../segments/segment_widgets.dart';
import 'campaign_edit_screen.dart';
import 'campaign_logic.dart';
import 'campaign_models.dart';
import 'campaign_providers.dart';
import 'campaign_repository.dart';

/// One campaign: its status and what can be done with it, who would receive it now,
/// how the messages went, and what customers ordered afterwards.
class CampaignResultsScreen extends ConsumerStatefulWidget {
  const CampaignResultsScreen({super.key, required this.campaignId});

  final String campaignId;

  @override
  ConsumerState<CampaignResultsScreen> createState() => _CampaignResultsScreenState();
}

class _CampaignResultsScreenState extends ConsumerState<CampaignResultsScreen> {
  bool _busy = false;
  String? _error;

  String get _id => widget.campaignId;

  Future<void> _reload() async {
    ref.invalidate(campaignResultsProvider(_id));
    ref.invalidate(campaignPreviewProvider(_id));
    try {
      await ref.read(campaignResultsProvider(_id).future);
    } catch (_) {
      // The view shows the error.
    }
  }

  /// Runs a change, then refreshes the page. The job returns the message to show, or null for none.
  Future<void> _run(Future<String?> Function() job) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final message = await job();
      ref.invalidate(campaignListProvider);
      ref.invalidate(campaignResultsProvider(_id));
      ref.invalidate(campaignPreviewProvider(_id));
      if (mounted && message != null) showToast(context, message);
    } catch (error) {
      if (mounted) setState(() => _error = friendlyError(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _launch(Campaign c) async {
    final go = await confirmAction(
      context,
      title: c.isAutomation ? 'Start this automation?' : 'Schedule this campaign?',
      message: c.isAutomation
          ? 'It checks every few minutes and messages each customer who is due. You can pause it at any time.'
          : 'It goes to every customer who matches and agreed to offers, at the set time and outside quiet hours.',
      confirmLabel: c.isAutomation ? 'Start' : 'Schedule',
    );
    if (!go || !mounted) return;
    await _run(() async {
      await ref.read(campaignRepositoryProvider).setStatus(_id, 'launch');
      return c.isAutomation ? 'Automation started.' : 'Campaign scheduled.';
    });
  }

  Future<void> _sendNow() async {
    final go = await confirmAction(
      context,
      title: 'Send now?',
      message: 'Messages are queued right away for everyone who is ready to receive them.',
      confirmLabel: 'Send now',
    );
    if (!go || !mounted) return;
    await _run(() async {
      final queued = await ref.read(campaignRepositoryProvider).sendNow(_id);
      return queued == 0 ? 'Nobody was ready to receive it.' : (queued == 1 ? '1 message queued.' : '$queued messages queued.');
    });
  }

  Future<void> _cancel() async {
    final go = await confirmAction(
      context,
      title: 'Cancel this campaign?',
      message: 'Nothing more is sent. Messages already sent stay as they are.',
      confirmLabel: 'Cancel campaign',
      cancelLabel: 'Keep it',
      destructive: true,
    );
    if (!go || !mounted) return;
    await _run(() async {
      await ref.read(campaignRepositoryProvider).setStatus(_id, 'cancelled');
      return 'Campaign cancelled.';
    });
  }

  Future<void> _delete() async {
    final go = await confirmAction(
      context,
      title: 'Delete this campaign?',
      message: 'It is removed for good.',
      confirmLabel: 'Delete',
      destructive: true,
    );
    if (!go || !mounted) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref.read(campaignRepositoryProvider).delete(_id);
      ref.invalidate(campaignListProvider);
      if (mounted) Navigator.of(context).pop(true);
    } catch (error) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = friendlyError(error);
        });
      }
    }
  }

  Future<void> _edit() async {
    final changed = await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(builder: (_) => CampaignEditScreen(campaignId: _id)),
    );
    if (changed == true) await _reload();
  }

  Future<void> _status(String status, String done) => _run(() async {
        await ref.read(campaignRepositoryProvider).setStatus(_id, status);
        return done;
      });

  @override
  Widget build(BuildContext context) {
    final async = ref.watch(campaignResultsProvider(_id));
    final name = async.valueOrNull?.campaign.name ?? 'Campaign';
    return AppPage(
      title: name,
      onRefresh: _reload,
      body: AsyncValueView<CampaignResults>(
        value: async,
        onRetry: _reload,
        loading: const SkeletonBox(height: 200, radius: 16),
        data: (r) => _content(context, r),
      ),
    );
  }

  Widget _content(BuildContext context, CampaignResults r) {
    final palette = context.palette;
    final c = r.campaign;
    final actions = campaignActions(c);
    final buttons = <Widget>[
      if (actions.launch) AppButton(label: launchLabel(c), icon: Icons.play_arrow_rounded, onPressed: _busy ? null : () => _launch(c)),
      if (actions.sendNow) AppButton(label: 'Send now', icon: Icons.send_rounded, onPressed: _busy ? null : _sendNow),
      if (actions.resume) AppButton(label: 'Resume', icon: Icons.play_arrow_rounded, onPressed: _busy ? null : () => _status('active', 'Automation resumed.')),
      if (actions.pause) AppButton(label: 'Pause', icon: Icons.pause_rounded, kind: AppButtonKind.tonal, onPressed: _busy ? null : () => _status('paused', 'Automation paused.')),
      if (actions.backToDraft) AppButton(label: 'Back to draft', kind: AppButtonKind.tonal, onPressed: _busy ? null : () => _status('draft', 'Moved back to draft.')),
      if (actions.edit) AppButton(label: 'Edit', icon: Icons.edit_outlined, kind: AppButtonKind.secondary, onPressed: _busy ? null : _edit),
      if (actions.cancel) AppButton(label: 'Cancel', kind: AppButtonKind.text, onPressed: _busy ? null : _cancel),
      if (actions.delete) AppButton(label: 'Delete', kind: AppButtonKind.text, onPressed: _busy ? null : _delete),
    ];
    final offerOff = c.promoId != null && c.promoActive == false;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Panel(
          children: [
            Row(
              children: [
                StatusPill(campaignStatusLabel(c.status), tone: pillToneFromName(campaignStatusTone(c.status))),
                const SizedBox(width: Sp.sm),
                Expanded(child: Text(campaignSubtitle(c, when: formatDateTime), style: context.textStyles.bodyMedium?.copyWith(color: palette.muted))),
              ],
            ),
            const SizedBox(height: Sp.sm),
            Text(_audienceLine(c), style: context.textStyles.bodyMedium),
            if (c.promoCode != null) ...[
              const SizedBox(height: Sp.xs),
              Text('Offer code ${c.promoCode}', style: context.textStyles.bodyMedium),
            ],
            if (c.lastRunAt != null) ...[
              const SizedBox(height: Sp.xs),
              Text(
                'Last run ${formatDateTime(c.lastRunAt)}${c.lastNote == null ? '' : '. ${c.lastNote}'}',
                style: context.textStyles.bodySmall?.copyWith(color: palette.muted),
              ),
            ],
            if (offerOff) ...[
              const SizedBox(height: Sp.sm),
              const SegmentNote('The offer is turned off, so nothing is sent until you turn it on again.', warning: true, icon: Icons.warning_amber_rounded),
            ],
            if (buttons.isNotEmpty) ...[
              const SizedBox(height: Sp.md),
              Wrap(spacing: Sp.sm, runSpacing: Sp.sm, children: buttons),
            ],
            if (_error != null) ...[
              const SizedBox(height: Sp.sm),
              Text(_error!, style: context.textStyles.bodyMedium?.copyWith(color: palette.danger)),
            ],
          ],
        ),
        const SizedBox(height: Sp.lg),
        _AudienceSection(campaign: c),
        const SizedBox(height: Sp.lg),
        _ResultsSection(results: r),
      ],
    );
  }

  String _audienceLine(Campaign c) {
    final who = c.segmentName != null
        ? 'Segment: ${c.segmentName}'
        : (c.presetKey != null ? 'Group: ${c.presetKey!.replaceAll('_', ' ')}' : (c.isAutomation ? 'Everyone who is due' : 'No audience'));
    return '$who. Cooldown ${c.cooldownDays} days. ${quietText(c.quietFrom, c.quietTo)}.';
  }
}

/// A glass card with a title.
class _Panel extends StatelessWidget {
  const _Panel({required this.children, this.title});

  final String? title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Container(
      padding: const EdgeInsets.all(Sp.lg),
      decoration: BoxDecoration(
        color: context.colors.surface.withValues(alpha: 0.82),
        borderRadius: BorderRadius.circular(Rad.panel),
        border: Border.all(color: palette.line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (title != null) ...[
            Text(title!, style: context.textStyles.titleMedium),
            const SizedBox(height: Sp.md),
          ],
          ...children,
        ],
      ),
    );
  }
}

class _AudienceSection extends ConsumerWidget {
  const _AudienceSection({required this.campaign});

  final Campaign campaign;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(campaignPreviewProvider(campaign.id));
    return _Panel(
      title: 'Who gets it',
      children: [
        async.when(
          loading: () => const SkeletonBox(height: 80),
          error: (error, _) => SegmentNote(friendlyError(error), icon: Icons.error_outline_rounded, warning: true),
          data: (p) {
            final notes = audienceNotes(p, email: campaign.channel == 'email');
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: Sp.xl,
                  runSpacing: Sp.md,
                  children: [
                    if (p.audienceKnown) SegmentFigure(value: '${p.members}', label: 'In the audience'),
                    if (p.audienceKnown) SegmentFigure(value: '${p.consented}', label: 'Agreed to offers'),
                    if (campaign.isAutomation) SegmentFigure(value: '${p.dueNow}', label: 'Due now'),
                    SegmentFigure(value: '${p.eligibleNow}', label: 'Ready to receive'),
                  ],
                ),
                if (p.audienceKnown && !campaign.isAutomation)
                  Padding(
                    padding: const EdgeInsets.only(top: Sp.sm),
                    child: Text(audienceText(p.members, p.consented), style: context.textStyles.bodySmall?.copyWith(color: context.palette.muted)),
                  ),
                for (final n in notes)
                  Padding(padding: const EdgeInsets.only(top: Sp.sm), child: SegmentNote(n, warning: true)),
                const SizedBox(height: Sp.lg),
                _Example(label: 'English example', subject: p.exampleEn.subject, body: p.exampleEn.body, email: campaign.channel == 'email'),
                const SizedBox(height: Sp.md),
                _Example(label: 'Bangla example', subject: p.exampleBn.subject, body: p.exampleBn.body, email: campaign.channel == 'email'),
              ],
            );
          },
        ),
      ],
    );
  }
}

class _Example extends StatelessWidget {
  const _Example({required this.label, required this.subject, required this.body, required this.email});

  final String label;
  final String? subject;
  final String? body;
  final bool email;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final text = (body ?? '').trim();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: context.textStyles.labelLarge?.copyWith(color: palette.muted)),
        const SizedBox(height: Sp.xs),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(Sp.md),
          decoration: BoxDecoration(
            color: context.colors.surfaceContainerHigh,
            borderRadius: BorderRadius.circular(Rad.control),
          ),
          child: text.isEmpty
              ? Text('Not written', style: context.textStyles.bodyMedium?.copyWith(color: palette.muted))
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (email && (subject ?? '').isNotEmpty) Text(subject!, style: context.textStyles.titleSmall),
                    Text(text, style: context.textStyles.bodyMedium),
                  ],
                ),
        ),
      ],
    );
  }
}

class _ResultsSection extends StatelessWidget {
  const _ResultsSection({required this.results});

  final CampaignResults results;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final r = results;
    if (r.total == 0) {
      return const _Panel(
        title: 'Results',
        children: [SegmentNote('No messages have been sent yet. Results appear here once the first message goes out.')],
      );
    }
    final reached = r.sent;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Panel(
          title: 'Messages',
          children: [
            Wrap(
              spacing: Sp.xl,
              runSpacing: Sp.md,
              children: [
                SegmentFigure(value: '${r.sent}', label: 'Sent'),
                SegmentFigure(value: '${r.failed}', label: 'Failed'),
                SegmentFigure(value: '${r.queued}', label: 'Waiting'),
              ],
            ),
          ],
        ),
        const SizedBox(height: Sp.lg),
        _Panel(
          title: 'What happened next',
          children: [
            Wrap(
              spacing: Sp.xl,
              runSpacing: Sp.md,
              children: [
                SegmentFigure(value: '${r.customersOrdered}', label: reached > 0 ? 'Customers ordered (${percentText(r.customersOrdered, reached)})' : 'Customers ordered'),
                SegmentFigure(value: '${r.ordersAfter}', label: 'Orders'),
                SegmentFigure(value: formatMoney(r.revenueAfter), label: 'Order value'),
                if (r.campaign.promoId != null) SegmentFigure(value: '${r.ordersWithCode}', label: 'Used the code'),
                if (r.campaign.promoId != null) SegmentFigure(value: formatMoney(r.revenueWithCode), label: 'Value with the code'),
              ],
            ),
            const SizedBox(height: Sp.md),
            Text(
              'Completed orders in the ${r.windowDays} days after a customer was messaged. Customers whose message failed are not counted. Orders may have happened without the message.',
              style: context.textStyles.bodySmall?.copyWith(color: palette.muted),
            ),
          ],
        ),
        const SizedBox(height: Sp.lg),
        ListGroup(
          title: 'Latest messages',
          children: [
            for (final m in r.recent)
              ListRow(
                title: memberLabel(m),
                subtitle: _messageSubtitle(m),
                trailing: StatusPill(messageStatusLabel(m.status), tone: pillToneFromName(messageStatusTone(m.status))),
              ),
          ],
        ),
      ],
    );
  }

  String _messageSubtitle(CampaignMessageRow m) {
    final parts = <String>[
      if (m.recipient != null) m.recipient!,
      if (m.status == 'sent' && m.sentAt != null) 'Sent ${formatDateTime(m.sentAt)}' else if (m.createdAt != null) 'Queued ${formatDateTime(m.createdAt)}',
      if (m.status == 'failed' && (m.error ?? '').isNotEmpty) m.error!,
    ];
    return parts.join('. ');
  }
}

/// The name to show for a message row, with a fallback for a customer who has no name.
String memberLabel(CampaignMessageRow m) => (m.name ?? '').trim().isEmpty ? 'Customer without a name' : m.name!.trim();
