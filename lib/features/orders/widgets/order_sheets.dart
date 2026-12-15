import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/logic/money.dart';
import '../../../core/supabase/error_text.dart';
import '../../../core/widgets/widgets.dart';
import '../../ordering/order_models.dart';
import '../item_edit_logic.dart';
import '../order_actions.dart';
import '../orders_repository.dart';
import '../payment_logic.dart';

// ---- pieces shared by the sheets -----------------------------------------------------------

/// A row of quick reasons with a text field under it.
class ReasonPicker extends StatelessWidget {
  const ReasonPicker({
    super.key,
    required this.reasons,
    required this.selected,
    required this.onSelect,
    required this.controller,
    this.label = 'Reason',
    this.hint = 'Add a few words (optional)',
    this.errorText,
    this.onChanged,
  });

  final List<String> reasons;
  final String? selected;
  final ValueChanged<String?> onSelect;
  final TextEditingController controller;
  final String label;
  final String hint;
  final String? errorText;
  final VoidCallback? onChanged;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        FieldLabel(label),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final reason in reasons)
              ChoiceChip(
                label: Text(reason),
                selected: selected == reason,
                onSelected: (on) {
                  onSelect(on ? reason : null);
                  onChanged?.call();
                },
              ),
          ],
        ),
        const SizedBox(height: Sp.md),
        TextField(
          controller: controller,
          maxLength: 280,
          minLines: 1,
          maxLines: 3,
          textCapitalization: TextCapitalization.sentences,
          onChanged: (_) => onChanged?.call(),
          decoration: InputDecoration(hintText: hint, counterText: ''),
        ),
        if (errorText != null) ...[
          const SizedBox(height: 6),
          Text(
            errorText!,
            style: context.textStyles.bodySmall?.copyWith(color: context.palette.danger),
          ),
        ],
      ],
    );
  }
}

class _SheetBody extends StatelessWidget {
  const _SheetBody({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(Sp.xl, Sp.sm, Sp.xl, Sp.xl),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: children,
      ),
    );
  }
}

class _ErrorLine extends StatelessWidget {
  const _ErrorLine(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Container(
      padding: const EdgeInsets.all(Sp.md),
      decoration: BoxDecoration(
        color: palette.dangerSoft,
        borderRadius: BorderRadius.circular(Rad.control),
      ),
      child: Text(text, style: context.textStyles.bodyMedium?.copyWith(color: palette.danger)),
    );
  }
}

class _Note extends StatelessWidget {
  const _Note(this.text, {this.warn = false});

  final String text;
  final bool warn;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Container(
      padding: const EdgeInsets.all(Sp.md),
      decoration: BoxDecoration(
        color: warn ? palette.warningSoft : context.colors.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(Rad.control),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            warn ? Icons.info_outline_rounded : Icons.lightbulb_outline_rounded,
            size: 18,
            color: warn ? palette.warning : palette.muted,
          ),
          const SizedBox(width: Sp.sm),
          Expanded(
            child: Text(
              text,
              style: context.textStyles.bodySmall?.copyWith(
                color: warn ? palette.warning : palette.muted,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

IconData _methodIcon(String method) {
  switch (method) {
    case PayMethod.cash:
      return Icons.payments_outlined;
    case PayMethod.card:
      return Icons.credit_card_rounded;
    case PayMethod.mfs:
      return Icons.smartphone_rounded;
    case PayMethod.online:
      return Icons.language_rounded;
  }
  return Icons.more_horiz_rounded;
}

class _MethodChips extends StatelessWidget {
  const _MethodChips({required this.methods, required this.value, required this.onChanged});

  final List<String> methods;
  final String value;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (final method in methods)
          ChoiceChip(
            avatar: Icon(_methodIcon(method), size: 18),
            label: Text(PayMethod.shortLabel(method)),
            selected: method == value,
            onSelected: (_) => onChanged(method),
          ),
      ],
    );
  }
}

String _money(double value, String currency) => formatMoney(value, currency: currency);

// ---- cancel or decline ------------------------------------------------------------------------

class CancelOrderSheet extends ConsumerStatefulWidget {
  const CancelOrderSheet({
    super.key,
    required this.orderId,
    required this.orderNo,
    required this.status,
    required this.orderType,
  });

  final String orderId;
  final String orderNo;
  final String status;
  final String orderType;

  @override
  ConsumerState<CancelOrderSheet> createState() => _CancelOrderSheetState();
}

class _CancelOrderSheetState extends ConsumerState<CancelOrderSheet> {
  final _typed = TextEditingController();
  String? _picked;
  String? _reasonError;
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    _typed.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final check = checkReason(picked: _picked, typed: _typed.text);
    if (!check.ok) {
      setState(() => _reasonError = check.error);
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
      _reasonError = null;
    });
    try {
      final view = await ref
          .read(ordersRepositoryProvider)
          .setStatus(widget.orderId, cancelTarget(widget.status), reason: check.reason);
      if (mounted) Navigator.of(context).pop(view);
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = friendlyError(e);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final decline = isDecline(widget.status);
    return _SheetBody(
      children: [
        Text(
          'Order #${widget.orderNo}',
          style: context.textStyles.bodyMedium?.copyWith(color: context.palette.muted),
        ),
        const SizedBox(height: Sp.md),
        _Note(
          decline
              ? 'The customer sees that the order was declined, with the reason you choose.'
              : 'The customer sees that the order was cancelled, with the reason you choose. '
                  'If they already paid, record a refund from the order screen afterwards.',
          warn: !decline,
        ),
        const SizedBox(height: Sp.lg),
        ReasonPicker(
          reasons: cancelReasonsFor(widget.status, widget.orderType),
          selected: _picked,
          onSelect: (r) => setState(() {
            _picked = r;
            _reasonError = null;
          }),
          controller: _typed,
          hint: _picked == otherReason ? 'Write the reason' : 'Add a few words (optional)',
          errorText: _reasonError,
          onChanged: () {
            if (_reasonError != null) setState(() => _reasonError = null);
          },
        ),
        if (_error != null) ...[const SizedBox(height: Sp.md), _ErrorLine(_error!)],
        const SizedBox(height: Sp.lg),
        AppButton(
          label: cancelButtonLabel(widget.status),
          kind: AppButtonKind.danger,
          expand: true,
          loading: _busy,
          onPressed: _submit,
        ),
        const SizedBox(height: Sp.sm),
        AppButton(
          label: 'Keep order',
          kind: AppButtonKind.text,
          expand: true,
          onPressed: _busy ? null : () => Navigator.of(context).pop(),
        ),
      ],
    );
  }
}

// ---- collect payment ------------------------------------------------------------------------

class CollectPaymentSheet extends ConsumerStatefulWidget {
  const CollectPaymentSheet({
    super.key,
    required this.orderId,
    required this.orderNo,
    required this.due,
    required this.currency,
  });

  final String orderId;
  final String orderNo;
  final double due;
  final String currency;

  @override
  ConsumerState<CollectPaymentSheet> createState() => _CollectPaymentSheetState();
}

class _CollectPaymentSheetState extends ConsumerState<CollectPaymentSheet> {
  late final TextEditingController _amount =
      TextEditingController(text: amountFieldText(widget.due));
  final _tendered = TextEditingController();
  final _reference = TextEditingController();
  final _note = TextEditingController();
  String _method = PayMethod.cash;
  bool _tried = false;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _amount.dispose();
    _tendered.dispose();
    _reference.dispose();
    _note.dispose();
    super.dispose();
  }

  PaymentDraft get _draft => PaymentDraft(
        method: _method,
        amount: _amount.text,
        tendered: _tendered.text,
        reference: _reference.text,
        note: _note.text,
      );

  Future<void> _submit() async {
    setState(() => _tried = true);
    final check = _draft.check(due: widget.due);
    if (!check.ok) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final view = await ref.read(ordersRepositoryProvider).recordPayment(
            widget.orderId,
            method: _method,
            amount: check.amount,
            reference: PayMethod.needsReference(_method) ? _reference.text : null,
            tendered: _method == PayMethod.cash ? check.tendered : null,
            note: _note.text,
          );
      if (mounted) Navigator.of(context).pop(view);
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = friendlyError(e);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final check = _draft.check(due: widget.due);
    final cur = widget.currency;
    final amountValid = check.amountError == null;
    final quick = _method == PayMethod.cash && amountValid ? cashQuickAmounts(check.amount) : const <double>[];
    final remaining = amountValid ? check.remainingAfter(widget.due) : widget.due;

    return _SheetBody(
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                'Order #${widget.orderNo}',
                style: context.textStyles.bodyMedium?.copyWith(color: context.palette.muted),
              ),
            ),
            Text('Amount due', style: context.textStyles.bodySmall?.copyWith(color: context.palette.muted)),
            const SizedBox(width: Sp.sm),
            Text(_money(widget.due, cur), style: context.textStyles.titleLarge),
          ],
        ),
        const SizedBox(height: Sp.lg),
        const FieldLabel('How did the customer pay?'),
        const SizedBox(height: 8),
        _MethodChips(
          methods: PayMethod.collectable,
          value: _method,
          onChanged: (m) => setState(() {
            _method = m;
            _error = null;
          }),
        ),
        const SizedBox(height: Sp.lg),
        AppTextField(
          label: 'Amount received',
          controller: _amount,
          prefixText: '${currencySymbol(cur)} ',
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          onChanged: (_) => setState(() {}),
          helper: 'Lower the amount to record a part payment.',
          validator: (_) => null,
        ),
        if (_tried && check.amountError != null) ...[
          const SizedBox(height: 6),
          Text(check.amountError!,
              style: context.textStyles.bodySmall?.copyWith(color: context.palette.danger)),
        ],
        if (_method == PayMethod.cash) ...[
          const SizedBox(height: Sp.lg),
          AppTextField(
            label: 'Cash handed over',
            optional: true,
            controller: _tendered,
            prefixText: '${currencySymbol(cur)} ',
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            onChanged: (_) => setState(() {}),
          ),
          if (quick.isNotEmpty) ...[
            const SizedBox(height: Sp.sm),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final value in quick)
                  ActionChip(
                    label: Text(formatAmount(value)),
                    onPressed: () => setState(() => _tendered.text = amountFieldText(value)),
                  ),
              ],
            ),
          ],
          if (check.tenderedError != null) ...[
            const SizedBox(height: 6),
            Text(check.tenderedError!,
                style: context.textStyles.bodySmall?.copyWith(color: context.palette.danger)),
          ] else if (check.change > 0) ...[
            const SizedBox(height: Sp.md),
            Container(
              padding: const EdgeInsets.all(Sp.md),
              decoration: BoxDecoration(
                color: context.palette.successSoft,
                borderRadius: BorderRadius.circular(Rad.control),
              ),
              child: Row(
                children: [
                  Icon(Icons.currency_exchange_rounded, size: 18, color: context.palette.success),
                  const SizedBox(width: Sp.sm),
                  Expanded(
                    child: Text('Give back', style: context.textStyles.titleSmall),
                  ),
                  Text(
                    _money(check.change, cur),
                    style: context.textStyles.titleMedium?.copyWith(color: context.palette.success),
                  ),
                ],
              ),
            ),
          ],
        ],
        if (PayMethod.needsReference(_method)) ...[
          const SizedBox(height: Sp.lg),
          AppTextField(
            label: PayMethod.referenceLabel(_method),
            controller: _reference,
            onChanged: (_) => setState(() {}),
            textCapitalization: TextCapitalization.characters,
          ),
          if (_tried && check.referenceError != null) ...[
            const SizedBox(height: 6),
            Text(check.referenceError!,
                style: context.textStyles.bodySmall?.copyWith(color: context.palette.danger)),
          ],
        ],
        const SizedBox(height: Sp.lg),
        AppTextField(
          label: 'Note',
          optional: true,
          controller: _note,
          maxLength: 200,
          textCapitalization: TextCapitalization.sentences,
        ),
        if (amountValid && remaining > 0.004) ...[
          const SizedBox(height: Sp.sm),
          _Note('${_money(remaining, cur)} will still be due after this payment.'),
        ],
        if (_error != null) ...[const SizedBox(height: Sp.md), _ErrorLine(_error!)],
        const SizedBox(height: Sp.lg),
        AppButton(
          label: amountValid ? 'Record payment ${_money(check.amount, cur)}' : 'Record payment',
          expand: true,
          loading: _busy,
          onPressed: _submit,
        ),
      ],
    );
  }
}

// ---- refund -------------------------------------------------------------------------------------

class RefundSheet extends ConsumerStatefulWidget {
  const RefundSheet({super.key, required this.view});

  final OrderView view;

  @override
  ConsumerState<RefundSheet> createState() => _RefundSheetState();
}

class _RefundSheetState extends ConsumerState<RefundSheet> {
  late final double _refundable = refundableAmount(
    amountPaid: widget.view.order.amountPaid,
    amountRefunded: widget.view.order.amountRefunded,
  );
  late final List<String> _methods = refundMethodsFor(widget.view.payments);
  late String _method = _methods.contains(suggestedRefundMethod(widget.view.payments))
      ? suggestedRefundMethod(widget.view.payments)
      : PayMethod.cash;
  late final TextEditingController _amount = TextEditingController(text: amountFieldText(_refundable));
  final _reason = TextEditingController();
  final _reference = TextEditingController();
  String? _picked;
  bool _tried = false;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _amount.dispose();
    _reason.dispose();
    _reference.dispose();
    super.dispose();
  }

  String get _reasonText {
    final typed = _reason.text.trim();
    final chip = _picked ?? '';
    if (chip.isEmpty) return typed;
    return typed.isEmpty ? chip : '$chip: $typed';
  }

  RefundDraft get _draft => RefundDraft(
        method: _method,
        amount: _amount.text,
        reason: _reasonText,
        reference: _reference.text,
      );

  Future<void> _submit() async {
    setState(() => _tried = true);
    final check = _draft.check(refundable: _refundable);
    if (!check.ok) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final view = await ref.read(ordersRepositoryProvider).recordRefund(
            widget.view.order.id,
            amount: check.amount,
            method: _method,
            reason: _reasonText,
            reference: _reference.text,
          );
      if (mounted) Navigator.of(context).pop(view);
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = friendlyError(e);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final cur = widget.view.order.currency;
    final check = _draft.check(refundable: _refundable);
    return _SheetBody(
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                'Order #${widget.view.order.orderNo}',
                style: context.textStyles.bodyMedium?.copyWith(color: context.palette.muted),
              ),
            ),
            Text('Can be refunded',
                style: context.textStyles.bodySmall?.copyWith(color: context.palette.muted)),
            const SizedBox(width: Sp.sm),
            Text(_money(_refundable, cur), style: context.textStyles.titleLarge),
          ],
        ),
        const SizedBox(height: Sp.lg),
        const FieldLabel('How is the money returned?'),
        const SizedBox(height: 8),
        _MethodChips(
          methods: _methods,
          value: _method,
          onChanged: (m) => setState(() => _method = m),
        ),
        const SizedBox(height: Sp.sm),
        _Note(refundMethodNote(_method), warn: _method == PayMethod.online),
        const SizedBox(height: Sp.lg),
        AppTextField(
          label: 'Amount to refund',
          controller: _amount,
          prefixText: '${currencySymbol(cur)} ',
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          onChanged: (_) => setState(() {}),
        ),
        if (_tried && check.amountError != null) ...[
          const SizedBox(height: 6),
          Text(check.amountError!,
              style: context.textStyles.bodySmall?.copyWith(color: context.palette.danger)),
        ],
        const SizedBox(height: Sp.lg),
        ReasonPicker(
          reasons: refundReasons,
          selected: _picked,
          onSelect: (r) => setState(() => _picked = r),
          controller: _reason,
          errorText: _tried ? check.reasonError : null,
          onChanged: () => setState(() {}),
        ),
        if (_method == PayMethod.card || _method == PayMethod.mfs || _method == PayMethod.online) ...[
          const SizedBox(height: Sp.lg),
          AppTextField(
            label: 'Reference',
            optional: true,
            controller: _reference,
            helper: 'Slip number or transaction ID of the refund, if you have one.',
          ),
        ],
        if (_error != null) ...[const SizedBox(height: Sp.md), _ErrorLine(_error!)],
        const SizedBox(height: Sp.lg),
        AppButton(
          label: check.amountError == null ? 'Record refund ${_money(check.amount, cur)}' : 'Record refund',
          kind: AppButtonKind.danger,
          expand: true,
          loading: _busy,
          onPressed: _submit,
        ),
      ],
    );
  }
}

// ---- edit items -----------------------------------------------------------------------------------

class EditItemsSheet extends ConsumerStatefulWidget {
  const EditItemsSheet({super.key, required this.view});

  final OrderView view;

  @override
  ConsumerState<EditItemsSheet> createState() => _EditItemsSheetState();
}

class _EditItemsSheetState extends ConsumerState<EditItemsSheet> {
  late ItemEditDraft _draft = ItemEditDraft.fromItems(widget.view.items);
  final _reason = TextEditingController();
  String? _picked;
  String? _error;
  String? _problem;
  bool _busy = false;

  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
  }

  String get _reasonText {
    final typed = _reason.text.trim();
    final chip = _picked ?? '';
    if (chip.isEmpty) return typed;
    return typed.isEmpty ? chip : '$chip: $typed';
  }

  Future<void> _submit() async {
    final problem = _draft.validate(reason: _reasonText);
    if (problem != null) {
      setState(() => _problem = problem);
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
      _problem = null;
    });
    try {
      final view = await ref.read(ordersRepositoryProvider).editItems(
            widget.view.order.id,
            changes: _draft.changes,
            reason: _reasonText,
          );
      if (mounted) Navigator.of(context).pop(view);
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = friendlyError(e);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final order = widget.view.order;
    final cur = order.currency;
    final palette = context.palette;
    return _SheetBody(
      children: [
        Text(
          'Order #${order.orderNo}',
          style: context.textStyles.bodyMedium?.copyWith(color: palette.muted),
        ),
        const SizedBox(height: Sp.md),
        const _Note(
          'Change a quantity, or set it to 0 to remove a line. Tax, service charge and '
          'delivery are worked out again when you save.',
        ),
        const SizedBox(height: Sp.md),
        for (final line in _draft.lines)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        line.name,
                        style: context.textStyles.titleSmall?.copyWith(
                          decoration: line.removed ? TextDecoration.lineThrough : null,
                          color: line.removed ? palette.muted : null,
                        ),
                      ),
                      if (line.detail != null)
                        Text(line.detail!,
                            style: context.textStyles.bodySmall?.copyWith(color: palette.muted)),
                      Text(
                        '${_money(line.unitPrice, cur)} each',
                        style: context.textStyles.bodySmall?.copyWith(color: palette.muted),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: Sp.sm),
                _Stepper(
                  value: line.quantity,
                  changed: line.changed,
                  onMinus: () => setState(() {
                    _draft = _draft.step(line.id, -1);
                    _problem = null;
                  }),
                  onPlus: () => setState(() {
                    _draft = _draft.step(line.id, 1);
                    _problem = null;
                  }),
                ),
              ],
            ),
          ),
        if (_draft.hasChanges) ...[
          const Divider(height: Sp.xl),
          Row(
            children: [
              Expanded(
                child: Text('Items before the change',
                    style: context.textStyles.bodyMedium?.copyWith(color: palette.muted)),
              ),
              Text(_money(_draft.originalSubtotal, cur), style: context.textStyles.bodyMedium),
            ],
          ),
          const SizedBox(height: 4),
          Row(
            children: [
              Expanded(child: Text('Items after the change', style: context.textStyles.titleSmall)),
              Text(_money(_draft.itemsSubtotal, cur), style: context.textStyles.titleSmall),
            ],
          ),
        ],
        if (order.amountPaid > 0.004) ...[
          const SizedBox(height: Sp.md),
          _Note(
            'The customer has already paid ${_money(order.amountPaid, cur)}. If the new total is '
            'lower, record a refund for the difference afterwards.',
            warn: true,
          ),
        ],
        const SizedBox(height: Sp.lg),
        ReasonPicker(
          reasons: editReasons,
          selected: _picked,
          onSelect: (r) => setState(() {
            _picked = r;
            _problem = null;
          }),
          controller: _reason,
          onChanged: () {
            if (_problem != null) setState(() => _problem = null);
          },
        ),
        if (_problem != null) ...[
          const SizedBox(height: 6),
          Text(_problem!, style: context.textStyles.bodySmall?.copyWith(color: palette.danger)),
        ],
        if (_error != null) ...[const SizedBox(height: Sp.md), _ErrorLine(_error!)],
        const SizedBox(height: Sp.lg),
        AppButton(
          label: 'Save changes',
          expand: true,
          loading: _busy,
          onPressed: _draft.hasChanges ? _submit : null,
        ),
      ],
    );
  }
}

class _Stepper extends StatelessWidget {
  const _Stepper({
    required this.value,
    required this.changed,
    required this.onMinus,
    required this.onPlus,
  });

  final int value;
  final bool changed;
  final VoidCallback onMinus;
  final VoidCallback onPlus;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final scheme = context.colors;
    Widget button(IconData icon, bool enabled, VoidCallback onTap, String label) {
      return Semantics(
        button: true,
        enabled: enabled,
        label: label,
        child: InkResponse(
          onTap: enabled ? onTap : null,
          radius: 24,
          child: SizedBox(
            width: 40,
            height: 40,
            child: Icon(icon, size: 20, color: enabled ? scheme.onSurface : palette.line),
          ),
        ),
      );
    }

    return Container(
      decoration: BoxDecoration(
        color: changed ? scheme.primaryContainer : scheme.surface,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: changed ? scheme.primary : palette.line),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          button(
            value <= 1 ? Icons.delete_outline_rounded : Icons.remove_rounded,
            value > 0,
            onMinus,
            value <= 1 ? 'Remove item' : 'Decrease quantity',
          ),
          SizedBox(
            width: 28,
            child: Text(
              '$value',
              textAlign: TextAlign.center,
              style: context.textStyles.titleSmall,
            ),
          ),
          button(Icons.add_rounded, value < maxLineQuantity, onPlus, 'Increase quantity'),
        ],
      ),
    );
  }
}
