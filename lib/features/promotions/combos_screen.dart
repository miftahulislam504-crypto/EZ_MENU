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
import 'combo_logic.dart';
import 'combo_models.dart';
import 'promotions_repository.dart';

/// Combos, set menus and meal packages: a list with a switch for each.
class CombosScreen extends ConsumerStatefulWidget {
  const CombosScreen({super.key});

  @override
  ConsumerState<CombosScreen> createState() => _CombosScreenState();
}

class _CombosScreenState extends ConsumerState<CombosScreen> {
  final Set<String> _busy = {};

  Future<void> _reload() async {
    ref.invalidate(combosProvider);
    try {
      await ref.read(combosProvider.future);
    } catch (_) {
      // The view shows the error.
    }
  }

  Future<void> _toggle(Combo c, bool value) async {
    setState(() => _busy.add(c.id));
    try {
      await ref.read(promotionsRepositoryProvider).setComboActive(c.id, value);
      await _reload();
    } catch (error) {
      if (mounted) showToast(context, friendlyError(error), isError: true);
    } finally {
      if (mounted) setState(() => _busy.remove(c.id));
    }
  }

  Future<void> _delete(Combo c) async {
    final ok = await confirmAction(
      context,
      title: 'Delete this combo?',
      message: '"${c.name}" will be removed from the menu. Past orders keep it.',
      confirmLabel: 'Delete',
      destructive: true,
    );
    if (!ok) return;
    try {
      await ref.read(promotionsRepositoryProvider).deleteCombo(c.id);
      await _reload();
      if (mounted) showToast(context, 'Combo deleted.');
    } catch (error) {
      if (mounted) showToast(context, friendlyError(error), isError: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final async = ref.watch(combosProvider);
    final canEdit = ref.watch(accessProfileProvider).has(Perm.operationsManage);
    final currency = ref.watch(businessCurrencyProvider);
    String money(num v) => formatMoney(v, currency: currency);

    return AppPage(
      title: 'Combos and set menus',
      subtitle: 'Meal deals guests can order as one item',
      onRefresh: _reload,
      floatingActionButton: canEdit
          ? FloatingActionButton.extended(
              onPressed: () => context.push(AppRoutes.comboNew),
              icon: const Icon(Icons.add_rounded),
              label: const Text('New combo'),
            )
          : null,
      body: AsyncValueView<List<Combo>>(
        value: async,
        onRetry: _reload,
        loading: const SkeletonList(rows: 4),
        data: (list) {
          if (list.isEmpty) {
            return EmptyState(
              icon: Icons.restaurant_menu_rounded,
              title: 'No combos yet',
              message: 'Bundle dishes into a combo, a set menu, a family pack or a lunch special.',
              actionLabel: canEdit ? 'Create a combo' : null,
              onAction: canEdit ? () => context.push(AppRoutes.comboNew) : null,
            );
          }
          return Column(
            children: [
              for (final c in list)
                Padding(
                  padding: const EdgeInsets.only(bottom: Sp.md),
                  child: _ComboCard(
                    combo: c,
                    money: money,
                    canEdit: canEdit,
                    busy: _busy.contains(c.id),
                    onToggle: (v) => _toggle(c, v),
                    onDelete: () => _delete(c),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}

class _ComboCard extends StatelessWidget {
  const _ComboCard({
    required this.combo,
    required this.money,
    required this.canEdit,
    required this.busy,
    required this.onToggle,
    required this.onDelete,
  });

  final Combo combo;
  final String Function(num) money;
  final bool canEdit;
  final bool busy;
  final ValueChanged<bool> onToggle;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final c = combo;
    final palette = context.palette;
    final text = context.textStyles;
    final saving = savingText(c.listPrice, c.price, money);
    final when = <String>[
      if (c.startsAt != null || c.endsAt != null)
        '${c.startsAt == null ? 'Now' : shortDate(c.startsAt!)} to ${c.endsAt == null ? 'no end' : shortDate(c.endsAt!)}',
      if (c.daysOfWeek.isNotEmpty && c.daysOfWeek.length < 7) daysText(c.daysOfWeek),
      if (c.timeFrom != null && c.timeTo != null) '${timeText(c.timeFrom)} to ${timeText(c.timeTo)}',
    ];

    return Material(
      color: context.colors.surface,
      borderRadius: BorderRadius.circular(Rad.panel),
      child: InkWell(
        borderRadius: BorderRadius.circular(Rad.panel),
        onTap: canEdit ? () => context.push(AppRoutes.comboEdit(c.id)) : null,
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
                  NetworkImageBox(url: c.imageUrl, width: 64, height: 64),
                  const SizedBox(width: Sp.md),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(c.name, style: text.titleMedium),
                        const SizedBox(height: 2),
                        Text(comboOverview(c), style: text.bodySmall?.copyWith(color: palette.muted)),
                        const SizedBox(height: Sp.xs),
                        Row(
                          children: [
                            Text(money(c.price), style: text.titleSmall),
                            if (saving.isNotEmpty) ...[
                              const SizedBox(width: Sp.sm),
                              StatusPill(saving, tone: PillTone.success),
                            ],
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              if (when.isNotEmpty) ...[
                const SizedBox(height: Sp.sm),
                Text(when.join('. '), style: text.bodySmall?.copyWith(color: palette.muted)),
              ],
              if (canEdit) ...[
                const SizedBox(height: Sp.sm),
                Row(
                  children: [
                    Expanded(
                      child: Row(
                        children: [
                          Switch(value: c.isActive, onChanged: busy ? null : onToggle),
                          const SizedBox(width: Sp.xs),
                          Text(c.isActive ? 'On the menu' : 'Hidden', style: text.bodyMedium),
                        ],
                      ),
                    ),
                    IconButton(tooltip: 'Delete', icon: const Icon(Icons.delete_outline_rounded), onPressed: onDelete),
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
