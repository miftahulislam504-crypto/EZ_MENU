import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/routes.dart';
import '../../core/logic/access.dart';
import '../../core/logic/money.dart';
import '../../core/session/session_providers.dart';
import '../../core/supabase/error_text.dart';
import '../../core/widgets/widgets.dart';
import '../growth/growth_format.dart';
import '../growth/growth_providers.dart';
import 'promotion_logic.dart';
import 'promotion_models.dart';
import 'promotions_repository.dart';

PillTone _tone(String name) {
  switch (name) {
    case 'success':
      return PillTone.success;
    case 'warning':
      return PillTone.warning;
    case 'danger':
      return PillTone.danger;
    case 'info':
      return PillTone.info;
    default:
      return PillTone.neutral;
  }
}

/// Offers and promo codes: a list with the state of each one, switches to
/// pause them, and the way into the editor.
class OffersScreen extends ConsumerStatefulWidget {
  const OffersScreen({super.key});

  @override
  ConsumerState<OffersScreen> createState() => _OffersScreenState();
}

class _OffersScreenState extends ConsumerState<OffersScreen> {
  OfferFilter _filter = OfferFilter.all;
  String _search = '';
  final Set<String> _busy = {};

  Future<void> _reload() async {
    ref.invalidate(promotionsProvider);
    try {
      await ref.read(promotionsProvider.future);
    } catch (_) {
      // The view shows the error.
    }
  }

  Future<void> _toggle(Promotion p, bool value) async {
    setState(() => _busy.add(p.id));
    try {
      await ref.read(promotionsRepositoryProvider).setPromotionActive(p.id, value);
      await _reload();
    } catch (error) {
      if (mounted) showToast(context, friendlyError(error), isError: true);
    } finally {
      if (mounted) setState(() => _busy.remove(p.id));
    }
  }

  Future<void> _delete(Promotion p) async {
    final ok = await confirmAction(
      context,
      title: 'Delete this offer?',
      message: p.used > 0
          ? '"${p.name}" has been used ${plural(p.used, 'time')}. Its past orders keep their discount, but the offer can no longer be used.'
          : '"${p.name}" will be removed.',
      confirmLabel: 'Delete',
      destructive: true,
    );
    if (!ok) return;
    try {
      await ref.read(promotionsRepositoryProvider).deletePromotion(p.id);
      await _reload();
      if (mounted) showToast(context, 'Offer deleted.');
    } catch (error) {
      if (mounted) showToast(context, friendlyError(error), isError: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final async = ref.watch(promotionsProvider);
    final canEdit = ref.watch(accessProfileProvider).has(Perm.discountApprove);
    final currency = ref.watch(businessCurrencyProvider);
    String money(num v) => formatMoney(v, currency: currency);

    return AppPage(
      title: 'Offers and codes',
      subtitle: 'Discounts that apply by themselves, and codes guests type in',
      onRefresh: _reload,
      actions: [
        if (canEdit)
          IconButton(
            tooltip: 'New offer',
            icon: const Icon(Icons.add_rounded),
            onPressed: () => context.push(AppRoutes.offerNew),
          ),
      ],
      floatingActionButton: canEdit
          ? FloatingActionButton.extended(
              onPressed: () => context.push(AppRoutes.offerNew),
              icon: const Icon(Icons.add_rounded),
              label: const Text('New offer'),
            )
          : null,
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SegmentedChoice<OfferFilter>(
            value: _filter,
            onChanged: (v) => setState(() => _filter = v),
            options: const [
              ChoiceOption(value: OfferFilter.all, label: 'All'),
              ChoiceOption(value: OfferFilter.automatic, label: 'Automatic'),
              ChoiceOption(value: OfferFilter.codes, label: 'Promo codes'),
            ],
          ),
          const SizedBox(height: Sp.md),
          AppTextField(
            label: 'Search',
            prefixIcon: Icons.search_rounded,
            onChanged: (v) => setState(() => _search = v),
            optional: true,
          ),
          const SizedBox(height: Sp.lg),
          AsyncValueView<List<Promotion>>(
            value: async,
            onRetry: _reload,
            loading: const SkeletonList(rows: 5),
            data: (all) {
              if (all.isEmpty) {
                return EmptyState(
                  icon: Icons.local_offer_outlined,
                  title: 'No offers yet',
                  message: 'Create a percent or amount discount, a buy and get deal, a bundle price or a promo code.',
                  actionLabel: canEdit ? 'Create an offer' : null,
                  onAction: canEdit ? () => context.push(AppRoutes.offerNew) : null,
                );
              }
              final list = filterPromotions(all, _filter, _search);
              if (list.isEmpty) {
                return const EmptyState(
                  icon: Icons.search_off_rounded,
                  title: 'Nothing matches',
                  message: 'Try another tab or other search words.',
                );
              }
              return Column(
                children: [
                  for (final p in list)
                    Padding(
                      padding: const EdgeInsets.only(bottom: Sp.md),
                      child: _OfferCard(
                        promotion: p,
                        money: money,
                        canEdit: canEdit,
                        busy: _busy.contains(p.id),
                        onToggle: (v) => _toggle(p, v),
                        onDelete: () => _delete(p),
                      ),
                    ),
                ],
              );
            },
          ),
        ],
      ),
    );
  }
}

class _OfferCard extends StatelessWidget {
  const _OfferCard({
    required this.promotion,
    required this.money,
    required this.canEdit,
    required this.busy,
    required this.onToggle,
    required this.onDelete,
  });

  final Promotion promotion;
  final String Function(num) money;
  final bool canEdit;
  final bool busy;
  final ValueChanged<bool> onToggle;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final p = promotion;
    final palette = context.palette;
    final text = context.textStyles;
    final status = statusInfo(p.status);
    final summary = offerSummary(OfferDraft.from(p), money);
    final schedule = p.scheduleText;
    final range = p.startsAt == null && p.endsAt == null
        ? 'No end date'
        : '${p.startsAt == null ? 'Now' : shortDate(p.startsAt!)} to ${p.endsAt == null ? 'no end' : shortDate(p.endsAt!)}';

    return Material(
      color: context.colors.surface,
      borderRadius: BorderRadius.circular(Rad.panel),
      child: InkWell(
        borderRadius: BorderRadius.circular(Rad.panel),
        onTap: canEdit ? () => context.push(AppRoutes.offerEdit(p.id)) : null,
        child: Container(
          padding: const EdgeInsets.all(Sp.lg),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(Rad.panel),
            border: Border.all(color: palette.line),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  IconBadge(p.isCode ? Icons.confirmation_number_outlined : Icons.local_offer_outlined),
                  const SizedBox(width: Sp.md),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(p.name, style: text.titleMedium),
                        const SizedBox(height: 2),
                        Text(p.kind.label, style: text.bodySmall?.copyWith(color: palette.muted)),
                      ],
                    ),
                  ),
                  const SizedBox(width: Sp.sm),
                  StatusPill(status.label, tone: _tone(status.tone)),
                ],
              ),
              const SizedBox(height: Sp.md),
              Text(summary, style: text.bodyMedium),
              if (p.isCode) ...[
                const SizedBox(height: Sp.sm),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: Sp.md, vertical: Sp.xs + 2),
                  decoration: BoxDecoration(
                    color: palette.paper,
                    borderRadius: BorderRadius.circular(Rad.control),
                  ),
                  child: Text(p.code!, style: text.labelLarge?.copyWith(letterSpacing: 1.2)),
                ),
              ],
              const SizedBox(height: Sp.sm),
              Text(
                [range, if (schedule.isNotEmpty) schedule].join('. '),
                style: text.bodySmall?.copyWith(color: palette.muted),
              ),
              const SizedBox(height: Sp.xs),
              Text(
                p.usageLimit == null
                    ? 'Used ${plural(p.used, 'time')}, ${money(p.discountGiven)} given'
                    : 'Used ${p.used} of ${p.usageLimit}, ${money(p.discountGiven)} given',
                style: text.bodySmall?.copyWith(color: palette.muted),
              ),
              if (canEdit) ...[
                const SizedBox(height: Sp.sm),
                Row(
                  children: [
                    Expanded(
                      child: Row(
                        children: [
                          Switch(value: p.isActive, onChanged: busy ? null : onToggle),
                          const SizedBox(width: Sp.xs),
                          Text(p.isActive ? 'On' : 'Paused', style: text.bodyMedium),
                        ],
                      ),
                    ),
                    IconButton(
                      tooltip: 'Delete',
                      icon: const Icon(Icons.delete_outline_rounded),
                      onPressed: onDelete,
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
