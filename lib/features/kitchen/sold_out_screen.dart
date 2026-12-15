import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/session/session_providers.dart';
import '../../core/supabase/error_text.dart';
import '../../core/widgets/widgets.dart';
import '../menu/widgets/sold_out_sheet.dart';
import 'kitchen_models.dart';
import 'kitchen_providers.dart';
import 'kitchen_repository.dart';
import 'sold_out_logic.dart';

/// Mark a dish sold out, or back in stock, in two taps. Made for the kitchen
/// and the floor: it changes the branch being worked on only.
class SoldOutScreen extends ConsumerStatefulWidget {
  const SoldOutScreen({super.key});

  @override
  ConsumerState<SoldOutScreen> createState() => _SoldOutScreenState();
}

class _SoldOutScreenState extends ConsumerState<SoldOutScreen> {
  final TextEditingController _search = TextEditingController();
  String _query = '';
  bool _onlySoldOut = false;

  /// What each dish shows while its change is being saved.
  final Map<String, AvailabilityItem> _pending = <String, AvailabilityItem>{};

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _refresh() async {
    try {
      await ref.refresh(availabilityProvider.future);
    } catch (_) {
      // The list shows the error.
    }
  }

  Future<void> _change(AvailabilityItem item, bool soldOut) async {
    final branch = ref.read(selectedBranchProvider);
    if (branch == null) return;
    DateTime? until;
    if (soldOut) {
      final choice = await showSoldOutSheet(context, title: 'Mark ${item.name} as sold out');
      if (choice == null || !mounted) return;
      until = choice.until;
    }
    setState(() {
      _pending[item.id] = soldOut
          ? item.copyWith(soldOut: true, soldOutUntil: until)
          : item.copyWith(soldOut: false, clearUntil: true);
    });
    try {
      await ref.read(kitchenRepositoryProvider).setAvailability(
            itemId: item.id,
            soldOut: soldOut,
            until: until,
            branchId: branch.id,
          );
      await _refresh();
      if (mounted) {
        showToast(context, soldOut ? '${item.name} is sold out' : '${item.name} is back in stock');
      }
    } catch (error) {
      if (mounted) showToast(context, friendlyError(error), isError: true);
    } finally {
      if (mounted) setState(() => _pending.remove(item.id));
    }
  }

  @override
  Widget build(BuildContext context) {
    final branch = ref.watch(selectedBranchProvider);
    final async = ref.watch(availabilityProvider);

    return AppPage(
      title: 'Sold out dishes',
      subtitle: branch == null ? null : (branch.nameEn ?? branch.nameBn),
      scroll: false,
      actions: [
        IconButton(tooltip: 'Refresh', icon: const Icon(Icons.refresh_rounded), onPressed: _refresh),
      ],
      body: AsyncValueView<List<AvailabilityItem>>(
        value: async,
        onRetry: _refresh,
        loading: const SkeletonList(),
        data: (loaded) {
          final all = [for (final i in loaded) _pending[i.id] ?? i];
          final shown = filterSoldOut(all, query: _query, onlySoldOut: _onlySoldOut);
          final groups = groupSoldOut(shown);
          final soldOut = soldOutCount(all);
          final now = DateTime.now();
          return RefreshIndicator(
            onRefresh: _refresh,
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(Sp.lg, Sp.sm, Sp.lg, Sp.xxl),
              children: [
                AppTextField(
                  label: 'Search dishes',
                  controller: _search,
                  prefixIcon: Icons.search_rounded,
                  onChanged: (v) => setState(() => _query = v),
                  suffix: _query.isEmpty
                      ? null
                      : IconButton(
                          tooltip: 'Clear',
                          icon: const Icon(Icons.close_rounded),
                          onPressed: () {
                            _search.clear();
                            setState(() => _query = '');
                          },
                        ),
                ),
                const SizedBox(height: Sp.md),
                SegmentedChoice<bool>(
                  value: _onlySoldOut,
                  onChanged: (v) => setState(() => _onlySoldOut = v),
                  options: [
                    const ChoiceOption(value: false, label: 'All dishes'),
                    ChoiceOption(value: true, label: 'Sold out ($soldOut)'),
                  ],
                ),
                const SizedBox(height: Sp.lg),
                if (all.isEmpty)
                  const SizedBox(
                    height: 320,
                    child: EmptyState(
                      icon: Icons.restaurant_menu_rounded,
                      title: 'No dishes yet',
                      message: 'Add dishes to the menu and they appear here.',
                    ),
                  )
                else if (groups.isEmpty)
                  SizedBox(
                    height: 280,
                    child: EmptyState(
                      icon: _onlySoldOut ? Icons.check_circle_outline_rounded : Icons.search_off_rounded,
                      title: _onlySoldOut && _query.trim().isEmpty ? 'Nothing is sold out' : 'No dishes match',
                      message: _onlySoldOut && _query.trim().isEmpty
                          ? 'Every dish is available at this branch.'
                          : 'Try a different word.',
                    ),
                  )
                else
                  for (final group in groups)
                    ListGroup(
                      title: group.name,
                      trailing: group.soldOut == 0
                          ? null
                          : StatusPill('${group.soldOut} sold out', tone: PillTone.warning),
                      children: [
                        for (final item in group.items)
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: Sp.lg, vertical: 2),
                            child: SwitchRow(
                              title: item.name,
                              subtitle: item.soldOut ? soldOutCaption(item, now) : 'Available',
                              value: !item.soldOut,
                              onChanged: _pending.containsKey(item.id)
                                  ? null
                                  : (available) => _change(item, !available),
                            ),
                          ),
                      ],
                    ),
              ],
            ),
          );
        },
      ),
    );
  }
}
