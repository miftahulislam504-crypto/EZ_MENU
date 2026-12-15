import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/logic/money.dart';
import '../../core/session/session_providers.dart';
import '../../core/supabase/error_text.dart';
import '../../core/widgets/widgets.dart';
import '../ordering/cart_builders.dart';
import '../ordering/cart_logic.dart';
import '../ordering/growth_models.dart';
import '../ordering/order_models.dart';
import '../public_menu/public_menu_logic.dart';
import '../public_menu/public_menu_models.dart';
import 'order_board_controller.dart';
import 'staff_order_controller.dart';
import 'staff_order_flow.dart';
import 'widgets/staff_combo_sheet.dart';
import 'widgets/staff_dish_picker.dart';
import 'widgets/staff_dish_sheet.dart';
import 'widgets/staff_order_panel.dart';

/// Takes an order from a staff device, or adds dishes to a running order.
///
/// On a wide screen the menu is on the left and the order on the right. On a
/// phone the menu fills the screen and a bar at the bottom opens the order.
class StaffOrderScreen extends ConsumerWidget {
  const StaffOrderScreen({super.key, required this.args});

  final StaffOrderArgs args;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final title = args.isAddition ? 'Add dishes' : 'New order';
    final can = ref.watch(orderPermissionsProvider);
    final branch = ref.watch(selectedBranchProvider);

    if (!can.known) {
      return AppPage(title: title, scroll: false, body: const LoadingView());
    }
    if (!can.canCreateOrders) {
      return AppPage(
        title: title,
        scroll: false,
        body: const EmptyState(
          icon: Icons.lock_outline_rounded,
          title: 'You cannot take orders',
          message: 'Ask the owner to allow taking orders for your role.',
        ),
      );
    }
    if (branch == null) {
      return AppPage(
        title: title,
        scroll: false,
        body: const EmptyState(
          icon: Icons.storefront_outlined,
          title: 'No branch selected',
          message: 'Choose a branch first.',
        ),
      );
    }
    if (args.isAddition) {
      final target = ref.watch(staffAddTargetProvider(args.addTo!));
      return target.when(
        loading: () => AppPage(title: title, scroll: false, body: const LoadingView()),
        error: (error, _) => AppPage(
          title: title,
          scroll: false,
          body: ErrorState(
            message: friendlyError(error),
            onRetry: () => ref.invalidate(staffAddTargetProvider(args.addTo!)),
          ),
        ),
        data: (view) => view == null
            ? AppPage(
                title: title,
                scroll: false,
                body: const EmptyState(
                  icon: Icons.receipt_long_outlined,
                  title: 'Order not found',
                  message: 'This order may have been removed.',
                ),
              )
            : _Builder(args: args, branchId: branch.id, subtitle: 'Order ${view.order.orderNo}'),
      );
    }
    return _Builder(args: args, branchId: branch.id);
  }
}

class _Builder extends ConsumerStatefulWidget {
  const _Builder({required this.args, required this.branchId, this.subtitle});

  final StaffOrderArgs args;
  final String branchId;
  final String? subtitle;

  @override
  ConsumerState<_Builder> createState() => _BuilderState();
}

class _BuilderState extends ConsumerState<_Builder> {
  StaffOrderArgs get _args => widget.args;

  Future<void> _addItem(PublicItem item, String currency) async {
    final controller = ref.read(staffOrderProvider(_args).notifier);
    final hasChoices = item.optionGroups.any((g) => g.options.isNotEmpty);
    CartLine? line;
    if (hasChoices) {
      line = await showStaffDishSheet(context, item: item, currency: currency);
    } else {
      line = cartLineFor(item, initialSelections(item), quantity: 1);
    }
    if (line == null) return;
    final status = controller.addLine(line);
    if (status == CartAddStatus.full && mounted) {
      showToast(context, 'The order is full. Send it first, then start another.', isError: true);
    }
  }

  /// A combo with nothing to choose goes straight on; any other opens its choices.
  Future<void> _addCombo(PublicCombo combo, String currency) async {
    final controller = ref.read(staffOrderProvider(_args).notifier);
    CartLine? line;
    if (combo.needsNoChoice && combo.check(combo.defaultPicks).ok) {
      line = cartLineForCombo(combo, combo.defaultPicks);
    } else {
      line = await showStaffComboSheet(context, combo: combo, currency: currency);
    }
    if (line == null) return;
    final status = controller.addLine(line);
    if (status == CartAddStatus.full && mounted) {
      showToast(context, 'The order is full. Send it first, then start another.', isError: true);
    }
  }

  /// Minus on a dish or a combo: the last line with that id gets one less.
  void _lessOf(String id) {
    final state = ref.read(staffOrderProvider(_args));
    final line = staffLastLineOf(state.lines, id);
    if (line == null) return;
    final controller = ref.read(staffOrderProvider(_args).notifier);
    if (line.quantity <= 1) {
      controller.removeLine(line.id);
    } else {
      controller.setQuantity(line.id, line.quantity - 1);
    }
  }

  Future<void> _editNote(String lineId, String? current) async {
    final text = await showTextPrompt(
      context,
      title: 'Note for the kitchen',
      label: 'Note',
      initial: current,
      hint: 'For example: no onion',
      allowEmpty: true,
    );
    if (text == null) return;
    ref.read(staffOrderProvider(_args).notifier).setLineNote(lineId, text.trim().isEmpty ? null : text.trim());
  }

  @override
  Widget build(BuildContext context) {
    final title = _args.isAddition ? 'Add dishes' : 'New order';
    final menu = ref.watch(staffMenuProvider);
    final optionsAsync = ref.watch(staffOrderOptionsProvider(widget.branchId));
    final options = optionsAsync.valueOrNull;
    final state = ref.watch(staffOrderProvider(_args));

    ref.listen<AsyncValue<OrderOptions>>(staffOrderOptionsProvider(widget.branchId), (_, next) {
      final value = next.valueOrNull;
      if (value != null) ref.read(staffOrderProvider(_args).notifier).adoptOptions(value);
    });

    final currency = state.quote?.currency ?? options?.currency ?? 'BDT';

    // Combos follow the kind of order being taken. When dishes are added to an
    // order that is already running every combo on sale is listed, and the
    // server checks the choice.
    final combos = ref
            .watch(staffCombosProvider((
              branchId: widget.branchId,
              type: _args.isAddition ? null : state.draft.type.wire,
            )))
            .valueOrNull ??
        const <PublicCombo>[];

    return menu.when(
      loading: () => AppPage(title: title, subtitle: widget.subtitle, scroll: false, body: const LoadingView()),
      error: (error, _) => AppPage(
        title: title,
        subtitle: widget.subtitle,
        scroll: false,
        body: ErrorState(message: friendlyError(error), onRetry: () => ref.invalidate(staffMenuProvider)),
      ),
      data: (data) {
        if (data == null) {
          return AppPage(
            title: title,
            scroll: false,
            body: const EmptyState(
              icon: Icons.restaurant_menu_rounded,
              title: 'The menu is not ready',
              message: 'Add dishes to the menu first.',
            ),
          );
        }
        final picker = StaffDishPicker(
          menu: data,
          lines: state.lines,
          currency: currency,
          onAdd: (item) => _addItem(item, currency),
          onLess: (item) => _lessOf(item.id),
          combos: combos,
          onAddCombo: (combo) => _addCombo(combo, currency),
          onLessCombo: (combo) => _lessOf(combo.id),
        );
        final panel = StaffOrderPanel(
          args: _args,
          branchId: widget.branchId,
          options: options,
          currency: currency,
          onEditNote: _editNote,
        );

        return LayoutBuilder(
          builder: (context, constraints) {
            final wide = constraints.maxWidth >= Breakpoints.wide - 100;
            if (wide) {
              return AppPage(
                title: title,
                subtitle: widget.subtitle,
                scroll: false,
                maxWidth: 1400,
                body: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(flex: 5, child: picker),
                    VerticalDivider(width: 1, color: context.palette.line),
                    Expanded(flex: 4, child: panel),
                  ],
                ),
              );
            }
            return AppPage(
              title: title,
              subtitle: widget.subtitle,
              scroll: false,
              body: picker,
              bottomBar: state.isEmpty
                  ? null
                  : StickyActionBar(
                      child: AppButton(
                        label: '${dishCountText(state.count)}'
                            '${state.quote == null ? '' : ' - ${formatMoney(state.quote!.total, currency: currency)}'}'
                            '   View order',
                        icon: Icons.receipt_long_rounded,
                        expand: true,
                        onPressed: () => Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            fullscreenDialog: true,
                            builder: (_) => _ReviewPage(
                              args: _args,
                              branchId: widget.branchId,
                              options: options,
                              currency: currency,
                              onEditNote: _editNote,
                              subtitle: widget.subtitle,
                            ),
                          ),
                        ),
                      ),
                    ),
            );
          },
        );
      },
    );
  }
}

class _ReviewPage extends ConsumerWidget {
  const _ReviewPage({
    required this.args,
    required this.branchId,
    required this.options,
    required this.currency,
    required this.onEditNote,
    this.subtitle,
  });

  final StaffOrderArgs args;
  final String branchId;
  final OrderOptions? options;
  final String currency;
  final void Function(String lineId, String? current) onEditNote;
  final String? subtitle;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return AppPage(
      title: 'Review order',
      subtitle: subtitle,
      scroll: false,
      body: StaffOrderPanel(
        args: args,
        branchId: branchId,
        options: options,
        currency: currency,
        onEditNote: onEditNote,
      ),
    );
  }
}
