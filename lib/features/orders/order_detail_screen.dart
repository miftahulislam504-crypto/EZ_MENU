import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/routes.dart';
import '../../core/logic/bd_phone.dart';
import '../../core/logic/money.dart';
import '../../core/supabase/error_text.dart';
import '../../core/utils/launch.dart';
import '../../core/widgets/widgets.dart';
import '../ordering/growth_logic.dart';
import '../ordering/order_labels.dart';
import '../ordering/order_models.dart';
import '../printing/print_on_printer_sheet.dart';
import '../receipt/receipt_sheet.dart';
import 'order_actions.dart';
import 'order_board_controller.dart';
import 'order_permissions.dart';
import 'orders_repository.dart';
import 'payment_logic.dart';
import 'timeline_text.dart';
import 'widgets/order_bits.dart';
import 'widgets/order_flow.dart';
import 'widgets/order_ops_card.dart';

/// One order for staff: who, what, money, history, and the buttons that move
/// it along. Opened from the live board and from history (`/orders/:id`).
class OrderDetailScreen extends ConsumerStatefulWidget {
  const OrderDetailScreen({super.key, required this.orderId});

  final String orderId;

  @override
  ConsumerState<OrderDetailScreen> createState() => _OrderDetailScreenState();
}

class _OrderDetailScreenState extends ConsumerState<OrderDetailScreen> {
  OrderView? _view;
  Object? _error;
  bool _loading = true;
  bool _missing = false;
  bool _busy = false;
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load({bool quiet = false}) async {
    final generation = ++_generation;
    if (!quiet) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      final view = await ref.read(ordersRepositoryProvider).view(widget.orderId);
      if (!mounted || generation != _generation) return;
      setState(() {
        _view = view;
        _missing = view == null;
        _loading = false;
        _error = null;
      });
    } catch (e) {
      if (!mounted || generation != _generation) return;
      // A quiet reload that fails keeps what is on screen.
      if (quiet && _view != null) return;
      setState(() {
        _error = e;
        _loading = false;
      });
    }
  }

  void _apply(OrderView? updated) {
    if (updated != null && mounted) {
      _generation++;
      setState(() => _view = updated);
    }
  }

  Future<void> _primary(PrimaryAction action, OrderView view) async {
    setState(() => _busy = true);
    try {
      if (action.kind == PrimaryKind.collectPayment) {
        _apply(await OrderFlow.collect(
          context,
          ref,
          orderId: view.order.id,
          orderNo: view.order.orderNo,
          due: view.order.amountDue,
          currency: view.order.currency,
        ));
      } else {
        _apply(await OrderFlow.advance(context, ref, orderId: view.order.id, step: action.step!));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _secondary(SecondaryAction action, OrderView view) async {
    switch (action) {
      case SecondaryAction.collectPayment:
        _apply(await OrderFlow.collect(
          context,
          ref,
          orderId: view.order.id,
          orderNo: view.order.orderNo,
          due: view.order.amountDue,
          currency: view.order.currency,
        ));
      case SecondaryAction.editItems:
        _apply(await OrderFlow.editItems(context, ref, view: view));
      case SecondaryAction.discount:
        _apply(await OrderFlow.discount(context, ref, view: view));
      case SecondaryAction.refund:
        _apply(await OrderFlow.refund(context, ref, view: view));
      case SecondaryAction.receipt:
        await showReceiptSheet(context, ref, view);
      case SecondaryAction.cancel:
        _apply(await OrderFlow.cancel(
          context,
          ref,
          orderId: view.order.id,
          orderNo: view.order.orderNo,
          status: view.order.status,
          orderType: view.order.orderType,
        ));
    }
  }

  /// Sends the kitchen ticket or the receipt to one of the branch printers.
  Future<void> _printOnPrinter(OrderView view) async {
    final branchId = view.order.branchId;
    if (branchId == null) return;
    final kind = await showAppSheet<String>(
      context,
      title: 'Print order #${view.order.orderNo}',
      builder: (sheetContext) => Padding(
        padding: const EdgeInsets.only(bottom: Sp.lg),
        child: Column(
          children: [
            ListTile(
              leading: const Icon(Icons.soup_kitchen_outlined),
              title: const Text('Kitchen ticket'),
              onTap: () => Navigator.of(sheetContext).pop('kitchen_ticket'),
            ),
            ListTile(
              leading: const Icon(Icons.receipt_long_outlined),
              title: const Text('Receipt'),
              onTap: () => Navigator.of(sheetContext).pop('receipt'),
            ),
          ],
        ),
      ),
    );
    if (kind == null || !mounted) return;
    await showPrintOnPrinterSheet(context, ref, orderId: view.order.id, branchId: branchId, kind: kind);
  }

  Future<void> _moreActions(List<SecondaryAction> actions, OrderView view) async {
    final picked = await showAppSheet<SecondaryAction>(
      context,
      title: 'Order #${view.order.orderNo}',
      builder: (sheetContext) => Padding(
        padding: const EdgeInsets.only(bottom: Sp.lg),
        child: Column(
          children: [
            for (final action in actions)
              ListTile(
                leading: Icon(
                  _actionIcon(action),
                  color: action == SecondaryAction.cancel ? context.palette.danger : null,
                ),
                title: Text(
                  _actionLabel(action, view.order.status),
                  style: action == SecondaryAction.cancel
                      ? TextStyle(color: context.palette.danger)
                      : null,
                ),
                onTap: () => Navigator.of(sheetContext).pop(action),
              ),
          ],
        ),
      ),
    );
    if (picked != null && mounted) await _secondary(picked, view);
  }

  @override
  Widget build(BuildContext context) {
    // Follow the board: whenever it refreshes (an update arrived, or this
    // device changed something) read this order again, unless it is finished.
    ref.listen<int>(orderBoardProvider.select((s) => s.revision), (_, _) {
      final view = _view;
      if (view == null || OrderStatus.isFinal(view.order.status)) return;
      _load(quiet: true);
    });

    final view = _view;
    if (view == null) {
      return AppPage(
        title: 'Order',
        scroll: false,
        body: _loading
            ? const LoadingView()
            : _missing
                ? EmptyState(
                    icon: Icons.search_off_rounded,
                    title: 'Order not found',
                    message: 'It may belong to another business, or it was removed.',
                    actionLabel: 'Back to orders',
                    onAction: () => context.go(AppRoutes.orders),
                  )
                : ErrorState(
                    title: 'Could not load this order',
                    message: friendlyError(_error ?? 'Unknown error'),
                    onRetry: _load,
                  ),
      );
    }

    final can = ref.watch(orderPermissionsProvider);
    final order = view.order;
    final alertMinutes = ref.watch(orderBoardProvider.select((s) => s.alertMinutes));
    final refundable = refundableAmount(
      amountPaid: order.amountPaid,
      amountRefunded: order.amountRefunded,
    );
    final primary = primaryActionFor(
      status: order.status,
      orderType: order.orderType,
      amountDue: order.amountDue,
      can: can,
    );
    final secondary = secondaryActionsFor(
      status: order.status,
      amountDue: order.amountDue,
      refundable: refundable,
      can: can,
      primaryIsCollect: primary?.kind == PrimaryKind.collectPayment,
    );
    final inlineDecline = order.status == OrderStatus.fresh && secondary.contains(SecondaryAction.cancel);
    final more = [
      for (final a in secondary)
        if (!(inlineDecline && a == SecondaryAction.cancel)) a,
    ];
    final note = waitingNote(status: order.status, amountDue: order.amountDue, can: can);

    final header = NowBuilder(
      builder: (context, now) => _HeaderCard(
        view: view,
        now: now,
        alertMinutes: alertMinutes,
        note: primary == null ? note : null,
      ),
    );
    final customer = _CustomerCard(view: view, can: can);
    final customerNote = (order.note ?? '').trim().isEmpty ? null : _NoteCard(text: order.note!.trim());
    final items = _ItemsCard(view: view);
    final payments = view.payments.isEmpty ? null : _PaymentsCard(view: view);
    final timeline = _TimelineCard(view: view);
    final handling = OrderOpsCard(
      view: view,
      can: can,
      onChanged: _apply,
      onReload: () => _load(quiet: true),
    );

    return AppPage(
      title: 'Order #${order.orderNo}',
      subtitle: statusLabel(order.status, bangla: false, orderType: order.orderType),
      maxWidth: 1100,
      onRefresh: () => _load(quiet: true),
      actions: [
        if (can.canOperate && order.branchId != null)
          IconButton(
            tooltip: 'Print on a printer',
            icon: const Icon(Icons.print_outlined),
            onPressed: () => _printOnPrinter(view),
          ),
        IconButton(
          tooltip: 'Receipt',
          icon: const Icon(Icons.receipt_long_outlined),
          onPressed: () => showReceiptSheet(context, ref, view),
        ),
      ],
      bottomBar: (primary == null && more.isEmpty && !inlineDecline)
          ? null
          : StickyActionBar(
              maxWidth: 1100,
              child: Row(
                children: [
                  if (primary != null)
                    Expanded(
                      child: AppButton(
                        label: primary.text,
                        loading: _busy,
                        onPressed: () => _primary(primary, view),
                      ),
                    ),
                  if (primary != null && inlineDecline) const SizedBox(width: Sp.sm),
                  if (inlineDecline)
                    AppButton(
                      label: 'Decline',
                      kind: AppButtonKind.secondary,
                      onPressed: _busy ? null : () => _secondary(SecondaryAction.cancel, view),
                    ),
                  if (more.isNotEmpty) ...[
                    if (primary != null || inlineDecline) const SizedBox(width: Sp.sm),
                    if (primary == null && !inlineDecline)
                      Expanded(
                        child: AppButton(
                          label: 'More actions',
                          icon: Icons.more_horiz_rounded,
                          kind: AppButtonKind.secondary,
                          onPressed: () => _moreActions(more, view),
                        ),
                      )
                    else
                      AppButton(
                        label: 'More',
                        icon: Icons.more_horiz_rounded,
                        kind: AppButtonKind.secondary,
                        onPressed: _busy ? null : () => _moreActions(more, view),
                      ),
                  ],
                ],
              ),
            ),
      body: LayoutBuilder(
        builder: (context, box) {
          final twoColumns = box.maxWidth >= 900;
          if (!twoColumns) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [header, handling, customer, ?customerNote, items, ?payments, timeline],
            );
          }
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                flex: 6,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [header, items, ?payments],
                ),
              ),
              const SizedBox(width: Sp.lg),
              Expanded(
                flex: 5,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [handling, customer, ?customerNote, timeline],
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

IconData _actionIcon(SecondaryAction action) {
  switch (action) {
    case SecondaryAction.collectPayment:
      return Icons.payments_outlined;
    case SecondaryAction.editItems:
      return Icons.edit_outlined;
    case SecondaryAction.discount:
      return Icons.local_offer_outlined;
    case SecondaryAction.refund:
      return Icons.undo_rounded;
    case SecondaryAction.receipt:
      return Icons.receipt_long_outlined;
    case SecondaryAction.cancel:
      return Icons.cancel_outlined;
  }
}

String _actionLabel(SecondaryAction action, String status) {
  switch (action) {
    case SecondaryAction.collectPayment:
      return 'Collect payment';
    case SecondaryAction.editItems:
      return 'Edit items';
    case SecondaryAction.discount:
      return 'Give a discount';
    case SecondaryAction.refund:
      return 'Record a refund';
    case SecondaryAction.receipt:
      return 'Receipt: print or share';
    case SecondaryAction.cancel:
      return cancelButtonLabel(status);
  }
}

// ---- header ---------------------------------------------------------------------------------

class _HeaderCard extends StatelessWidget {
  const _HeaderCard({
    required this.view,
    required this.now,
    required this.alertMinutes,
    this.note,
  });

  final OrderView view;
  final DateTime now;
  final int alertMinutes;
  final String? note;

  @override
  Widget build(BuildContext context) {
    final order = view.order;
    final palette = context.palette;
    final status = statusBadge(order.status, order.orderType);
    final pay = paymentBadge(
      status: order.paymentStatus,
      orderStatus: order.status,
      amountDue: order.amountDue,
    );
    final placed = order.placedAt;
    final waited = placed == null ? null : now.difference(placed);
    final overdue = order.status == OrderStatus.fresh &&
        waited != null &&
        waited >= Duration(minutes: alertMinutes);
    final cancelled = order.status == OrderStatus.cancelled || order.status == OrderStatus.rejected;

    final lines = <Widget>[
      if (placed != null)
        IconText(
          Icons.schedule_rounded,
          'Placed ${formatAgo(placed, now: now)} (${formatWhen(placed, now: now)})',
        ),
      if (order.scheduledFor != null)
        IconText(
          Icons.event_available_outlined,
          'Wanted for ${formatWhen(order.scheduledFor!, now: now)}',
          color: palette.accent,
          bold: true,
        ),
      if (order.estimatedReadyAt != null && order.isActive)
        IconText(Icons.timer_outlined, 'Ready by ${formatClock(order.estimatedReadyAt!)}'),
    ];

    return FormSection(
      children: [
        Wrap(
          spacing: Sp.sm,
          runSpacing: Sp.sm,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            StatusPill(status.label, tone: status.tone),
            OrderTypePill(order.orderType),
            StatusPill(pay.label, tone: pay.tone),
          ],
        ),
        if (lines.isNotEmpty)
          Wrap(spacing: Sp.lg, runSpacing: 6, children: lines),
        if (overdue)
          _Callout(
            icon: Icons.notifications_active_outlined,
            text: 'This order has waited ${formatMinutes(waited.inMinutes)}. Accept it or decline it.',
            danger: true,
          ),
        if (cancelled)
          _Callout(
            icon: Icons.info_outline_rounded,
            text: [
              order.status == OrderStatus.rejected ? 'Declined' : 'Cancelled',
              if (order.cancelledBy != null && order.cancelledBy!.isNotEmpty)
                'by ${order.cancelledBy == 'customer' ? 'the customer' : 'staff'}',
              if ((order.cancelReason ?? '').trim().isNotEmpty) ': ${order.cancelReason!.trim()}',
            ].join(' ').replaceAll(' :', ':'),
            danger: true,
          ),
        if (note != null) _Callout(icon: Icons.hourglass_bottom_rounded, text: note!),
      ],
    );
  }
}

class _Callout extends StatelessWidget {
  const _Callout({required this.icon, required this.text, this.danger = false});

  final IconData icon;
  final String text;
  final bool danger;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final foreground = danger ? palette.danger : palette.warning;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(Sp.md),
      decoration: BoxDecoration(
        color: danger ? palette.dangerSoft : palette.warningSoft,
        borderRadius: BorderRadius.circular(Rad.control),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 18, color: foreground),
          const SizedBox(width: Sp.sm),
          Expanded(
            child: Text(text, style: context.textStyles.bodyMedium?.copyWith(color: foreground)),
          ),
        ],
      ),
    );
  }
}

// ---- customer -------------------------------------------------------------------------------

class _CustomerCard extends StatelessWidget {
  const _CustomerCard({required this.view, required this.can});

  final OrderView view;
  final OrderPermissions can;

  @override
  Widget build(BuildContext context) {
    final order = view.order;
    final delivery = order.delivery;
    final name = (order.customerName ?? '').trim();
    final phone = (order.customerPhone ?? '').trim();
    final email = (order.customerEmail ?? '').trim();
    final table = (order.tableName ?? '').trim();
    final showContact = can.canContactCustomer;

    final rows = <Widget>[
      if (order.orderType == 'dine_in' && table.isNotEmpty)
        ListRow(
          title: table,
          subtitle: 'Table',
          leading: const IconBadge(Icons.table_restaurant_outlined),
        ),
      ListRow(
        title: name.isEmpty ? 'No name given' : name,
        subtitle: 'Customer',
        leading: const IconBadge(Icons.person_outline_rounded),
        titleColor: name.isEmpty ? context.palette.muted : null,
      ),
      if (showContact && phone.isNotEmpty)
        ListRow(
          title: BdPhone.format(phone),
          subtitle: 'Mobile number',
          leading: const IconBadge(Icons.phone_outlined),
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              IconButton(
                tooltip: 'Call',
                icon: const Icon(Icons.call_rounded),
                onPressed: () async {
                  final ok = await callPhone(phone);
                  if (!ok && context.mounted) showToast(context, 'Could not start the call', isError: true);
                },
              ),
              if (BdPhone.whatsappLink(phone) != null)
                IconButton(
                  tooltip: 'WhatsApp',
                  icon: const Icon(Icons.chat_rounded),
                  onPressed: () async {
                    final base = BdPhone.whatsappLink(phone)!;
                    final text = Uri.encodeComponent(
                      'Hello${name.isEmpty ? '' : ' $name'}, about your order #${order.orderNo} '
                      'at ${view.business.nameEn ?? view.business.nameBn ?? 'our restaurant'}.',
                    );
                    final ok = await openUrl('$base?text=$text');
                    if (!ok && context.mounted) showToast(context, 'Could not open WhatsApp', isError: true);
                  },
                ),
            ],
          ),
          onTap: () async {
            await Clipboard.setData(ClipboardData(text: phone));
            if (context.mounted) showToast(context, 'Number copied');
          },
        ),
      if (showContact && email.isNotEmpty)
        ListRow(
          title: email,
          subtitle: 'Email',
          leading: const IconBadge(Icons.alternate_email_rounded),
        ),
      if (order.orderType == 'delivery' && showContact && !delivery.isEmpty)
        ListRow(
          title: delivery.oneLine,
          subtitle: [
            'Delivery address',
            if ((delivery.zone ?? '').trim().isNotEmpty) 'Zone: ${delivery.zone!.trim()}',
          ].join('  |  '),
          leading: const IconBadge(Icons.location_on_outlined),
          onTap: () async {
            await Clipboard.setData(ClipboardData(text: delivery.oneLine));
            if (context.mounted) showToast(context, 'Address copied');
          },
        ),
      if (order.orderType == 'delivery' && showContact && (delivery.instructions ?? '').trim().isNotEmpty)
        ListRow(
          title: delivery.instructions!.trim(),
          subtitle: 'Delivery instructions',
          leading: const IconBadge(Icons.directions_outlined),
        ),
      if (!showContact && (phone.isNotEmpty || email.isNotEmpty || !delivery.isEmpty))
        ListRow(
          title: 'Contact details are hidden for your role',
          leading: const IconBadge(Icons.lock_outline_rounded),
          titleColor: context.palette.muted,
        ),
    ];
    return ListGroup(title: 'Customer', children: rows);
  }
}

class _NoteCard extends StatelessWidget {
  const _NoteCard({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Padding(
      padding: const EdgeInsets.only(bottom: Sp.xl),
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.all(Sp.lg),
        decoration: BoxDecoration(
          color: palette.warningSoft,
          borderRadius: BorderRadius.circular(Rad.panel),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.sticky_note_2_outlined, size: 18, color: palette.warning),
                const SizedBox(width: 6),
                Text(
                  'Note from the customer',
                  style: context.textStyles.titleSmall?.copyWith(color: palette.warning),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(text, style: context.textStyles.bodyLarge),
          ],
        ),
      ),
    );
  }
}

// ---- items and totals ----------------------------------------------------------------------

String _name(String? en, String? bn) {
  final e = (en ?? '').trim();
  return e.isNotEmpty ? e : (bn ?? '').trim();
}

class _ItemsCard extends StatelessWidget {
  const _ItemsCard({required this.view});

  final OrderView view;

  @override
  Widget build(BuildContext context) {
    final order = view.order;
    final palette = context.palette;
    final cur = order.currency;

    Widget total(String label, double value, {bool bold = false, Color? color, String? prefix}) {
      final style = bold ? context.textStyles.titleMedium : context.textStyles.bodyMedium;
      return Row(
        children: [
          Expanded(child: Text(label, style: style?.copyWith(color: color ?? (bold ? null : palette.muted)))),
          Text('${prefix ?? ''}${formatMoney(value, currency: cur)}', style: style?.copyWith(color: color)),
        ],
      );
    }

    final taxName = (order.taxLabel ?? '').trim().isEmpty ? 'Tax' : order.taxLabel!.trim();

    // One dish: how many, its name, its choices and note, and its price. A dish
    // that belongs to a combo has no price of its own (the combo has one).
    Widget dishRow(OrderItemView item, {bool inCombo = false}) {
      return Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 38,
            child: Text(
              '${item.quantity} x',
              style: (inCombo ? context.textStyles.bodyMedium : context.textStyles.titleSmall)
                  ?.copyWith(color: palette.muted),
            ),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _name(item.nameEn, item.nameBn),
                  style: inCombo
                      ? context.textStyles.bodyMedium?.copyWith(color: palette.muted)
                      : context.textStyles.titleSmall,
                ),
                for (final option in item.options)
                  Text(
                    '+ ${_name(option.nameEn, option.nameBn)}'
                    '${option.price > 0 ? '  (${formatMoney(option.price, currency: cur)})' : ''}',
                    style: context.textStyles.bodySmall?.copyWith(color: palette.muted),
                  ),
                if ((item.note ?? '').trim().isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(
                      'Note: ${item.note!.trim()}',
                      style: context.textStyles.bodySmall?.copyWith(color: palette.warning),
                    ),
                  ),
              ],
            ),
          ),
          if (!inCombo) ...[
            const SizedBox(width: Sp.sm),
            Text(formatMoney(item.lineTotal, currency: cur), style: context.textStyles.bodyMedium),
          ],
        ],
      );
    }

    // A combo: its name and price, then the dishes the guest chose inside it.
    Widget comboGroup(OrderItemGroup group) {
      final name = group.combo!.name(bangla: false).trim();
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: 38,
                child: Text('1 x', style: context.textStyles.titleSmall?.copyWith(color: palette.muted)),
              ),
              Expanded(
                child: Row(
                  children: [
                    Flexible(
                      child: Text(name.isEmpty ? 'Combo' : name, style: context.textStyles.titleSmall),
                    ),
                    const SizedBox(width: Sp.sm),
                    const StatusPill('Combo', tone: PillTone.info),
                  ],
                ),
              ),
              const SizedBox(width: Sp.sm),
              Text(formatMoney(group.total, currency: cur), style: context.textStyles.bodyMedium),
            ],
          ),
          for (final dish in group.items)
            Padding(
              padding: const EdgeInsets.only(left: Sp.lg, top: Sp.xs),
              child: dishRow(dish, inCombo: true),
            ),
        ],
      );
    }

    return FormSection(
      title: 'Items (${view.itemCount})',
      gap: Sp.md,
      children: [
        for (final group in groupOrderItems(view.items))
          if (group.isCombo) comboGroup(group) else dishRow(group.items.first),
        Divider(height: 1, color: palette.line),
        total('Subtotal', order.subtotal),
        for (final row in orderDiscountRows(order, bangla: false))
          total(row.label, row.amount, prefix: '-', color: palette.success),
        if (order.hasService)
          total(
            order.serviceRate > 0 ? 'Service charge (${formatAmount(order.serviceRate)}%)' : 'Service charge',
            order.serviceCharge,
          ),
        if (order.hasTax)
          total(
            '$taxName${order.taxRate > 0 ? ' (${formatAmount(order.taxRate)}%)' : ''}'
            '${order.taxIncluded ? ', included' : ''}',
            order.taxTotal,
          ),
        if (order.deliveryCharge > 0.004) total('Delivery charge', order.deliveryCharge),
        total('Total', order.total, bold: true),
        if (order.amountPaid > 0.004 || order.amountRefunded > 0.004) ...[
          Divider(height: 1, color: palette.line),
          total('Paid', order.amountPaid, color: palette.success),
          if (order.amountRefunded > 0.004) total('Refunded', order.amountRefunded, prefix: '-'),
        ],
        if (order.amountDue > 0.004 && order.status != OrderStatus.cancelled && order.status != OrderStatus.rejected)
          total('Still due', order.amountDue, bold: true, color: palette.warning),
      ],
    );
  }
}

// ---- payments -------------------------------------------------------------------------------

class _PaymentsCard extends StatelessWidget {
  const _PaymentsCard({required this.view});

  final OrderView view;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final cur = view.order.currency;
    return ListGroup(
      title: 'Payments',
      children: [
        for (final p in view.payments)
          ListRow(
            title: '${p.isRefund ? 'Refund by ' : ''}${paymentMethodLabel(p.method, bangla: false, channel: p.channel)}',
            subtitle: [
              if (p.createdAt != null) formatWhen(p.createdAt!),
              if ((p.reference ?? '').trim().isNotEmpty) 'Ref ${p.reference!.trim()}',
              if (!p.succeeded) p.status,
              if ((p.failureReason ?? '').trim().isNotEmpty) p.failureReason!.trim(),
              if (p.changeGiven != null && p.changeGiven! > 0.004)
                'Change ${formatMoney(p.changeGiven!, currency: cur)}',
            ].join('  |  '),
            leading: IconBadge(
              p.isRefund ? Icons.undo_rounded : Icons.payments_outlined,
              background: p.isRefund ? palette.warningSoft : null,
              color: p.isRefund ? palette.warning : null,
            ),
            trailing: Text(
              '${p.isRefund ? '-' : ''}${formatMoney(p.amount, currency: cur)}',
              style: context.textStyles.titleSmall?.copyWith(
                color: !p.succeeded
                    ? palette.muted
                    : (p.isRefund ? palette.warning : null),
                decoration: p.succeeded ? null : TextDecoration.lineThrough,
              ),
            ),
          ),
      ],
    );
  }
}

// ---- timeline -------------------------------------------------------------------------------

class _TimelineCard extends StatelessWidget {
  const _TimelineCard({required this.view});

  final OrderView view;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final entries = buildTimeline(view.events, currency: view.order.currency);
    if (entries.isEmpty) return const SizedBox.shrink();
    // Newest at the top: what just happened is what staff look for.
    final shown = entries.reversed.toList();
    return FormSection(
      title: 'History',
      gap: 0,
      children: [
        for (var i = 0; i < shown.length; i++)
          _TimelineRow(entry: shown[i], last: i == shown.length - 1, palette: palette),
      ],
    );
  }
}

class _TimelineRow extends StatelessWidget {
  const _TimelineRow({required this.entry, required this.last, required this.palette});

  final TimelineEntry entry;
  final bool last;
  final AppPalette palette;

  IconData get _icon {
    switch (entry.kind) {
      case TimelineKind.placed:
        return Icons.add_circle_outline_rounded;
      case TimelineKind.status:
        return Icons.sync_alt_rounded;
      case TimelineKind.payment:
        return Icons.payments_outlined;
      case TimelineKind.refund:
        return Icons.undo_rounded;
      case TimelineKind.edit:
        return Icons.edit_outlined;
      case TimelineKind.discount:
        return Icons.local_offer_outlined;
      case TimelineKind.note:
        return Icons.chat_bubble_outline_rounded;
    }
  }

  @override
  Widget build(BuildContext context) {
    final tone = entry.warning ? palette.danger : context.colors.primary;
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            width: 32,
            child: Column(
              children: [
                Container(
                  width: 26,
                  height: 26,
                  decoration: BoxDecoration(
                    color: entry.warning ? palette.dangerSoft : context.colors.primaryContainer,
                    shape: BoxShape.circle,
                  ),
                  child: Icon(_icon, size: 15, color: tone),
                ),
                if (!last) Expanded(child: Container(width: 2, color: palette.line)),
              ],
            ),
          ),
          const SizedBox(width: Sp.md),
          Expanded(
            child: Padding(
              padding: EdgeInsets.only(bottom: last ? 0 : Sp.lg),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(entry.title, style: context.textStyles.titleSmall),
                  for (final line in entry.details)
                    Text(line, style: context.textStyles.bodySmall?.copyWith(color: palette.muted)),
                  Text(
                    [
                      if (entry.at != null) formatWhen(entry.at!),
                      if (entry.actor.isNotEmpty) entry.actor,
                    ].join('  |  '),
                    style: context.textStyles.labelSmall?.copyWith(color: palette.muted),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
