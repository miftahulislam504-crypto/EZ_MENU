import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/logic/access.dart';
import '../../core/session/session_providers.dart';
import '../../core/widgets/widgets.dart';
import '../segments/segment_widgets.dart';
import 'campaign_edit_screen.dart';
import 'campaign_logic.dart';
import 'campaign_models.dart';
import 'campaign_providers.dart';
import 'campaign_results_screen.dart';

/// Campaigns: one-time messages to a group of customers, and automatic messages
/// (welcome, thank you, win back, birthday). Only customers who agreed to offers are messaged.
class CampaignsScreen extends ConsumerStatefulWidget {
  const CampaignsScreen({super.key});

  @override
  ConsumerState<CampaignsScreen> createState() => _CampaignsScreenState();
}

class _CampaignsScreenState extends ConsumerState<CampaignsScreen> {
  Future<void> _reload() async {
    ref.invalidate(campaignListProvider);
    try {
      await ref.read(campaignListProvider.future);
    } catch (_) {
      // The view shows the error.
    }
  }

  Future<void> _open(Campaign c) async {
    await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(builder: (_) => CampaignResultsScreen(campaignId: c.id)),
    );
    await _reload();
  }

  Future<void> _add() async {
    final choice = await showAppSheet<String>(
      context,
      title: 'New campaign',
      builder: (sheetContext) => Padding(
        padding: const EdgeInsets.only(bottom: Sp.lg),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const IconBadge(Icons.campaign_outlined),
              title: const Text('One-time campaign'),
              subtitle: const Text('Send a message once to a group of customers.'),
              onTap: () => Navigator.of(sheetContext).pop('one_time'),
            ),
            for (final k in automationKinds)
              ListTile(
                leading: IconBadge(_automationIcon(k.key)),
                title: Text('${k.label} automation'),
                subtitle: Text(k.hint),
                onTap: () => Navigator.of(sheetContext).pop(k.key),
              ),
          ],
        ),
      ),
    );
    if (choice == null || !mounted) return;
    final changed = await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(
        builder: (_) => CampaignEditScreen(newAutomation: choice == 'one_time' ? null : choice),
      ),
    );
    if (changed == true) await _reload();
  }

  @override
  Widget build(BuildContext context) {
    final access = ref.watch(accessProfileProvider);
    if (!access.has(Perm.discountApprove)) {
      return const AppPage(
        title: 'Campaigns',
        body: EmptyState(
          icon: Icons.lock_outline_rounded,
          title: 'You cannot work with campaigns',
          message: 'Ask the owner to give you the permission to approve discounts.',
        ),
      );
    }
    final async = ref.watch(campaignListProvider);
    return AppPage(
      title: 'Campaigns',
      subtitle: 'Reach the right customers with SMS or email, once or automatically',
      onRefresh: _reload,
      actions: [
        IconButton(tooltip: 'New campaign', icon: const Icon(Icons.add_rounded), onPressed: _add),
      ],
      body: AsyncValueView<CampaignList?>(
        value: async,
        onRetry: _reload,
        loading: const SkeletonBox(height: 160, radius: 16),
        data: (data) {
          final all = data?.campaigns ?? const <Campaign>[];
          final automations = [for (final c in all) if (c.isAutomation) c];
          final oneTime = [for (final c in all) if (!c.isAutomation) c];
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SegmentNote(
                'A customer is messaged only if they agreed to offers, never twice for the same reason, and not during quiet hours.',
                icon: Icons.verified_user_outlined,
              ),
              const SizedBox(height: Sp.lg),
              if (all.isEmpty)
                EmptyState(
                  icon: Icons.campaign_outlined,
                  title: 'No campaigns yet',
                  message: 'Start with a welcome message for new customers, or send an offer to a group.',
                  actionLabel: 'New campaign',
                  onAction: _add,
                )
              else ...[
                ListGroup(
                  title: 'Automations',
                  children: [
                    if (automations.isEmpty)
                      const Padding(
                        padding: EdgeInsets.all(Sp.lg),
                        child: SegmentNote('Automations send by themselves when a customer is due, such as a thank you after an order.'),
                      ),
                    for (final c in automations) _row(c),
                  ],
                ),
                const SizedBox(height: Sp.lg),
                ListGroup(
                  title: 'Campaigns',
                  children: [
                    if (oneTime.isEmpty)
                      const Padding(
                        padding: EdgeInsets.all(Sp.lg),
                        child: SegmentNote('One-time campaigns go to a segment or a ready-made group.'),
                      ),
                    for (final c in oneTime) _row(c),
                  ],
                ),
              ],
            ],
          );
        },
      ),
    );
  }

  Widget _row(Campaign c) {
    final counts = c.messages == 0
        ? 'No messages yet'
        : '${c.sent} sent${c.failed > 0 ? ', ${c.failed} failed' : ''}${c.queued > 0 ? ', ${c.queued} waiting' : ''}';
    return ListRow(
      leading: IconBadge(c.isAutomation ? _automationIcon(c.automation ?? '') : Icons.campaign_outlined),
      title: c.name,
      subtitle: '${campaignSubtitle(c, when: formatDateTime)}\n$counts',
      trailing: StatusPill(campaignStatusLabel(c.status), tone: pillToneFromName(campaignStatusTone(c.status))),
      onTap: () => _open(c),
    );
  }
}

IconData _automationIcon(String key) {
  switch (key) {
    case 'welcome':
      return Icons.waving_hand_outlined;
    case 'thank_you':
      return Icons.favorite_border_rounded;
    case 'win_back':
      return Icons.replay_rounded;
    case 'birthday':
      return Icons.cake_outlined;
  }
  return Icons.auto_mode_outlined;
}
