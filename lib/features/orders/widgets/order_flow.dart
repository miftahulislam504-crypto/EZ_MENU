import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/supabase/error_text.dart';
import '../../../core/widgets/widgets.dart';
import '../../ordering/order_models.dart';
import '../order_actions.dart';
import '../order_board_controller.dart';
import '../orders_repository.dart';
import 'discount_sheet.dart';
import 'order_sheets.dart';

/// What happens when a person taps an order's main button, shared by the board
/// cards and the order screen so they behave the same.
///
/// Each function returns the order as the database now has it, or null when
/// nothing changed (the person cancelled, or the database refused and a message
/// was shown).
class OrderFlow {
  const OrderFlow._();

  /// Moves the order one step on (Accept, Start preparing, Mark ready ...).
  static Future<OrderView?> advance(
    BuildContext context,
    WidgetRef ref, {
    required String orderId,
    required OrderStep step,
  }) async {
    try {
      final view = await ref.read(ordersRepositoryProvider).setStatus(orderId, step.toStatus);
      if (!context.mounted) return view;
      ref.read(orderBoardProvider.notifier).applyStatus(orderId, view.order.status);
      showToast(context, step.doneText);
      return view;
    } catch (error) {
      if (context.mounted) showToast(context, friendlyError(error), isError: true);
      return null;
    }
  }

  /// Asks for a reason, then declines (a new order) or cancels the order.
  static Future<OrderView?> cancel(
    BuildContext context,
    WidgetRef ref, {
    required String orderId,
    required String orderNo,
    required String status,
    required String orderType,
  }) async {
    final view = await showAppSheet<OrderView>(
      context,
      title: cancelButtonLabel(status),
      builder: (_) => CancelOrderSheet(
        orderId: orderId,
        orderNo: orderNo,
        status: status,
        orderType: orderType,
      ),
    );
    if (view != null && context.mounted) {
      ref.read(orderBoardProvider.notifier).applyStatus(orderId, view.order.status);
      showToast(context, isDecline(status) ? 'Order declined' : 'Order cancelled');
    }
    return view;
  }

  /// Collect payment sheet. [due] and [currency] come from whatever the caller
  /// already has on screen.
  static Future<OrderView?> collect(
    BuildContext context,
    WidgetRef ref, {
    required String orderId,
    required String orderNo,
    required double due,
    required String currency,
  }) async {
    final view = await showAppSheet<OrderView>(
      context,
      title: 'Collect payment',
      builder: (_) => CollectPaymentSheet(
        orderId: orderId,
        orderNo: orderNo,
        due: due,
        currency: currency,
      ),
    );
    if (view != null && context.mounted) {
      ref.read(orderBoardProvider.notifier).applyStatus(orderId, view.order.status);
      showToast(
        context,
        view.order.status == 'completed' ? 'Payment recorded. Order completed.' : 'Payment recorded',
      );
    }
    return view;
  }

  static Future<OrderView?> refund(
    BuildContext context,
    WidgetRef ref, {
    required OrderView view,
  }) async {
    final updated = await showAppSheet<OrderView>(
      context,
      title: 'Refund',
      builder: (_) => RefundSheet(view: view),
    );
    if (updated != null && context.mounted) {
      ref.read(orderBoardProvider.notifier).applyStatus(view.order.id, updated.order.status);
      showToast(context, 'Refund recorded');
    }
    return updated;
  }

  /// Give, change or remove a discount of the restaurant's own.
  static Future<OrderView?> discount(
    BuildContext context,
    WidgetRef ref, {
    required OrderView view,
  }) async {
    final updated = await showAppSheet<OrderView>(
      context,
      title: 'Discount',
      builder: (_) => DiscountSheet(view: view),
    );
    if (updated != null && context.mounted) {
      ref.read(orderBoardProvider.notifier).applyStatus(view.order.id, updated.order.status);
      showToast(context, updated.order.hasManualDiscount ? 'Discount saved' : 'Discount removed');
    }
    return updated;
  }

  static Future<OrderView?> editItems(
    BuildContext context,
    WidgetRef ref, {
    required OrderView view,
  }) async {
    final updated = await showAppSheet<OrderView>(
      context,
      title: 'Edit items',
      builder: (_) => EditItemsSheet(view: view),
    );
    if (updated != null && context.mounted) {
      ref.read(orderBoardProvider.notifier).applyStatus(view.order.id, updated.order.status);
      showToast(context, 'Order updated');
    }
    return updated;
  }
}
