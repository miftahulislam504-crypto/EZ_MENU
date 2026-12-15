import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../app/routes.dart';
import '../../../core/supabase/error_text.dart';
import '../../../core/widgets/widgets.dart';
import '../../ordering/order_models.dart';
import '../../tables/tables_providers.dart';
import '../order_board_controller.dart';
import '../staff_order_controller.dart';
import '../staff_order_flow.dart';
import 'staff_order_details.dart';
import 'staff_order_lines.dart';
import 'staff_order_savings.dart';
import 'staff_order_totals.dart';

/// The order as it stands: dishes, details, price and the send button. It is
/// the right-hand side on a wide screen and a page of its own on a phone.
class StaffOrderPanel extends ConsumerWidget {
  const StaffOrderPanel({
    super.key,
    required this.args,
    required this.branchId,
    required this.options,
    required this.currency,
    required this.onEditNote,
  });

  final StaffOrderArgs args;
  final String branchId;
  final OrderOptions? options;
  final String currency;

  /// Opens the note editor of one dish line.
  final void Function(String lineId, String? current) onEditNote;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(staffOrderProvider(args));
    final controller = ref.read(staffOrderProvider(args).notifier);
    final addition = args.isAddition;
    final zonesExist = (options?.zones ?? const <DeliveryZone>[]).isNotEmpty;
    final problems = staffSendProblems(state, zonesExist: zonesExist, isAddition: addition);
    final canSend = problems.isEmpty && !state.sending && !state.quoting && (addition || state.quote != null);
    final palette = context.palette;
    final canDiscount = ref.watch(orderPermissionsProvider).canDiscount;

    return Column(
      children: [
        Expanded(
          child: state.isEmpty
              ? const EmptyState(
                  icon: Icons.receipt_long_outlined,
                  title: 'No dishes yet',
                  message: 'Pick dishes from the menu and they will appear here.',
                )
              : ListView(
                  padding: const EdgeInsets.fromLTRB(Sp.lg, Sp.md, Sp.lg, Sp.xl),
                  children: [
                    SectionTitle(dishCountText(state.count)),
                    StaffOrderLines(
                      lines: state.lines,
                      currency: currency,
                      quote: state.quote,
                      onQuantity: (id, quantity) =>
                          quantity <= 0 ? controller.removeLine(id) : controller.setQuantity(id, quantity),
                      onNote: (line) => onEditNote(line.id, line.note),
                    ),
                    const SizedBox(height: Sp.lg),
                    if (!addition) ...[
                      StaffOrderDetails(
                        branchId: branchId,
                        draft: state.draft,
                        options: options,
                        onChange: controller.updateDraft,
                      ),
                      const SizedBox(height: Sp.lg),
                      StaffOrderSavings(
                        draft: state.draft,
                        quote: state.quote,
                        quoting: state.quoting,
                        currency: currency,
                        canDiscount: canDiscount,
                        onChange: controller.updateDraft,
                      ),
                      const SizedBox(height: Sp.lg),
                    ],
                    StaffOrderTotals(
                      quote: state.quote,
                      currency: currency,
                      loading: state.quoting,
                      error: state.quoteError,
                      dishesOnly: addition,
                    ),
                  ],
                ),
        ),
        StickyActionBar(
          maxWidth: 560,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (problems.isNotEmpty && !state.isEmpty)
                Padding(
                  padding: const EdgeInsets.only(bottom: Sp.sm),
                  child: Text(
                    problems.first,
                    style: context.textStyles.bodySmall?.copyWith(color: palette.danger),
                  ),
                ),
              AppButton(
                label: addition ? 'Add to order' : 'Send order',
                icon: Icons.send_rounded,
                expand: true,
                loading: state.sending,
                onPressed: canSend ? () => _send(context, ref) : null,
              ),
            ],
          ),
        ),
      ],
    );
  }

  Future<void> _send(BuildContext context, WidgetRef ref) async {
    final controller = ref.read(staffOrderProvider(args).notifier);
    final router = GoRouter.of(context);
    try {
      if (args.isAddition) {
        final view = await controller.sendAddition(args.addTo!);
        unawaited(ref.read(orderBoardProvider.notifier).refresh());
        if (!context.mounted) return;
        showToast(context, 'Dishes added to order ${view.order.orderNo}.');
        router.go(AppRoutes.orderDetail(view.order.id));
        return;
      }
      final result = await controller.send();
      if (!context.mounted) return;
      if (!result.ok) {
        await _showRefusal(context, result.problems);
        return;
      }
      unawaited(ref.read(orderBoardProvider.notifier).refresh());
      ref.invalidate(tableBoardProvider);
      final draft = ref.read(staffOrderProvider(args)).draft;
      final session = result.sessionId;
      showToast(
        context,
        result.duplicate
            ? 'This order was already sent: ${result.orderNo ?? ''}'.trim()
            : 'Order ${result.orderNo ?? ''} sent to the kitchen.'.replaceAll('  ', ' '),
      );
      if (draft.isDineIn && session != null) {
        router.go(AppRoutes.tableSession(session));
      } else if (result.orderId != null) {
        router.go(AppRoutes.orderDetail(result.orderId!));
      } else {
        router.go(AppRoutes.orders);
      }
    } catch (error) {
      if (context.mounted) showToast(context, friendlyError(error), isError: true);
    }
  }

  Future<void> _showRefusal(BuildContext context, List<String> problems) {
    return showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('The order was not sent'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final text in problems.isEmpty ? const ['Something is not right with this order.'] : problems)
              Padding(
                padding: const EdgeInsets.only(bottom: Sp.sm),
                child: Text(text),
              ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(dialogContext).pop(), child: const Text('Back to the order')),
        ],
      ),
    );
  }
}
