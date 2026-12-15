import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/logic/money.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/images.dart';
import '../../public_menu/widgets/menu_scope.dart';
import '../growth_logic.dart';
import '../growth_models.dart';
import '../growth_repository.dart';
import '../order_labels.dart';

/// Offers that apply by themselves, shown as a row of small cards above the
/// dishes. Hidden when the branch has none, or while they load.
class OffersStrip extends ConsumerWidget {
  const OffersStrip({super.key, required this.branchId});

  final String branchId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final options = ref.watch(growthOptionsProvider(branchId)).valueOrNull;
    if (options == null || !options.hasOffers) return const SizedBox.shrink();
    final menu = context.menu;
    final bangla = menu.bangla;
    final offers = sortOffers(options.offers);
    return Padding(
      padding: const EdgeInsets.only(top: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Text(
              pick(bangla, 'Offers for you', 'আপনার জন্য অফার'),
              style: menu.text(13, weight: FontWeight.w800, color: menu.palette.muted),
            ),
          ),
          const SizedBox(height: 8),
          SizedBox(
            height: 104,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              itemCount: offers.length,
              separatorBuilder: (_, __) => const SizedBox(width: 10),
              itemBuilder: (context, i) => _OfferCard(offer: offers[i]),
            ),
          ),
        ],
      ),
    );
  }
}

class _OfferCard extends StatelessWidget {
  const _OfferCard({required this.offer});

  final PublicOffer offer;

  @override
  Widget build(BuildContext context) {
    final menu = context.menu;
    final bangla = menu.bangla;
    final badge = offerBadge(offer, bangla: bangla, currency: menu.currency);
    final conditions = offerConditions(offer, bangla: bangla, currency: menu.currency);
    final name = offer.name(bangla: bangla);
    return Container(
      width: 220,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: menu.accent.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: menu.accent.withValues(alpha: 0.35)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.local_offer_outlined, size: 16, color: menu.accent),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  badge,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: menu.text(14, weight: FontWeight.w800, color: menu.accent),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            name,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: menu.text(13.5, weight: FontWeight.w700, height: 1.3),
          ),
          const Spacer(),
          if (conditions.isNotEmpty)
            Text(
              conditions.join('. '),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: menu.text(11.5, color: menu.palette.muted, height: 1.3),
            ),
        ],
      ),
    );
  }
}

/// Combos and set menus as a section of cards. Each opens the combo sheet.
/// Hidden when the branch has no combo that can be ordered.
class CombosSection extends ConsumerWidget {
  const CombosSection({super.key, required this.branchId, required this.onOpen});

  final String branchId;
  final ValueChanged<PublicCombo> onOpen;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final all = ref.watch(publicCombosProvider(branchId)).valueOrNull;
    if (all == null) return const SizedBox.shrink();
    final combos = orderableCombos(all);
    if (combos.isEmpty) return const SizedBox.shrink();
    final menu = context.menu;
    final bangla = menu.bangla;
    return Padding(
      padding: const EdgeInsets.only(top: 22),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Text(
              pick(bangla, 'Combos and set menus', 'কম্বো ও সেট মেনু'),
              style: menu.text(20, weight: FontWeight.w800, height: 1.25),
            ),
          ),
          const SizedBox(height: 12),
          SizedBox(
            height: 232,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              itemCount: combos.length,
              separatorBuilder: (_, __) => const SizedBox(width: 12),
              itemBuilder: (context, i) => _ComboCard(combo: combos[i], onTap: () => onOpen(combos[i])),
            ),
          ),
        ],
      ),
    );
  }
}

class _ComboCard extends StatelessWidget {
  const _ComboCard({required this.combo, required this.onTap});

  final PublicCombo combo;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final menu = context.menu;
    final bangla = menu.bangla;
    final saving = comboSavingText(combo, bangla: bangla, currency: menu.currency);
    final name = combo.name(bangla: bangla);
    return Semantics(
      button: true,
      label: name,
      child: Material(
        color: menu.palette.surface,
        borderRadius: BorderRadius.circular(18),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Container(
            width: 220,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: menu.palette.line),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  height: 116,
                  width: double.infinity,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      NetworkImageBox(url: combo.imageUrl, width: 220, height: 116),
                      if (saving.isNotEmpty)
                        Positioned(
                          left: 10,
                          top: 10,
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                            decoration: BoxDecoration(
                              color: menu.brand,
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Text(saving, style: menu.text(11.5, weight: FontWeight.w800, color: menu.onBrand)),
                          ),
                        ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        name,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: menu.text(14.5, weight: FontWeight.w800, height: 1.25),
                      ),
                      const SizedBox(height: 6),
                      Row(
                        children: [
                          Text(
                            formatMoney(combo.price, currency: menu.currency, bangla: bangla),
                            style: withTabularFigures(menu.text(15, weight: FontWeight.w800)),
                          ),
                          if (combo.hasSaving) ...[
                            const SizedBox(width: 8),
                            Flexible(
                              child: Text(
                                formatMoney(combo.listPrice, currency: menu.currency, bangla: bangla),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: withTabularFigures(
                                  menu.text(12.5, color: menu.palette.muted).copyWith(decoration: TextDecoration.lineThrough),
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
