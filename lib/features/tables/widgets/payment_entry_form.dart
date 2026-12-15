import 'package:flutter/material.dart';

import '../../../core/logic/money.dart';
import '../../../core/supabase/error_text.dart';
import '../../../core/widgets/widgets.dart';
import '../../orders/payment_logic.dart';

/// What the person filled in: handed to the screen that knows how to record it
/// (against the whole bill, against chosen dishes, or one share of a split).
class PaymentInput {
  const PaymentInput({
    required this.method,
    required this.amount,
    this.reference,
    this.tendered,
    this.note,
  });

  final String method;
  final double amount;
  final String? reference;
  final double? tendered;
  final String? note;
}

IconData payMethodIcon(String method) {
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

/// Method, amount, cash handed over, reference and note, with the same rules
/// as the order payment sheet ([PaymentDraft]). The caller supplies [onSubmit];
/// an error it throws is shown under the fields.
class PaymentEntryForm extends StatefulWidget {
  const PaymentEntryForm({
    super.key,
    required this.due,
    required this.currency,
    required this.onSubmit,
    this.initialAmount,
    this.amountLocked = false,
    this.amountHelper,
    this.submitLabel = 'Record payment',
  });

  /// The most that can be taken in this payment.
  final double due;
  final String currency;
  final Future<void> Function(PaymentInput input) onSubmit;

  /// What the amount field starts with (the whole [due] when null).
  final double? initialAmount;

  /// The amount is fixed by the dishes chosen, so it cannot be edited.
  final bool amountLocked;
  final String? amountHelper;
  final String submitLabel;

  @override
  State<PaymentEntryForm> createState() => _PaymentEntryFormState();
}

class _PaymentEntryFormState extends State<PaymentEntryForm> {
  late final TextEditingController _amount =
      TextEditingController(text: amountFieldText(widget.initialAmount ?? widget.due));
  final TextEditingController _tendered = TextEditingController();
  final TextEditingController _reference = TextEditingController();
  final TextEditingController _note = TextEditingController();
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
      await widget.onSubmit(
        PaymentInput(
          method: _method,
          amount: check.amount,
          reference: PayMethod.needsReference(_method) ? _reference.text.trim() : null,
          tendered: _method == PayMethod.cash ? check.tendered : null,
          note: _note.text.trim().isEmpty ? null : _note.text.trim(),
        ),
      );
      if (mounted) setState(() => _busy = false);
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = friendlyError(e);
        });
      }
    }
  }

  Widget _problem(BuildContext context, String text) => Padding(
        padding: const EdgeInsets.only(top: 6),
        child: Text(text, style: context.textStyles.bodySmall?.copyWith(color: context.palette.danger)),
      );

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final check = _draft.check(due: widget.due);
    final cur = widget.currency;
    final amountValid = check.amountError == null;
    final quick = _method == PayMethod.cash && amountValid ? cashQuickAmounts(check.amount) : const <double>[];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const FieldLabel('How did the guest pay?'),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final method in PayMethod.collectable)
              ChoiceChip(
                avatar: Icon(payMethodIcon(method), size: 18),
                label: Text(PayMethod.shortLabel(method)),
                selected: method == _method,
                onSelected: (_) => setState(() {
                  _method = method;
                  _error = null;
                }),
              ),
          ],
        ),
        const SizedBox(height: Sp.lg),
        AppTextField(
          label: 'Amount received',
          controller: _amount,
          readOnly: widget.amountLocked,
          prefixText: '${currencySymbol(cur)} ',
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          onChanged: (_) => setState(() {}),
          helper: widget.amountHelper,
        ),
        if (_tried && check.amountError != null) _problem(context, check.amountError!),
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
          if (check.tenderedError != null)
            _problem(context, check.tenderedError!)
          else if (check.change > 0) ...[
            const SizedBox(height: Sp.md),
            Container(
              padding: const EdgeInsets.all(Sp.md),
              decoration: BoxDecoration(
                color: palette.successSoft,
                borderRadius: BorderRadius.circular(Rad.control),
              ),
              child: Row(
                children: [
                  Icon(Icons.currency_exchange_rounded, size: 18, color: palette.success),
                  const SizedBox(width: Sp.sm),
                  Expanded(child: Text('Give back', style: context.textStyles.titleSmall)),
                  Text(
                    formatMoney(check.change, currency: cur),
                    style: context.textStyles.titleMedium?.copyWith(color: palette.success),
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
          if (_tried && check.referenceError != null) _problem(context, check.referenceError!),
        ],
        const SizedBox(height: Sp.lg),
        AppTextField(
          label: 'Note',
          optional: true,
          controller: _note,
          maxLength: 200,
          textCapitalization: TextCapitalization.sentences,
        ),
        if (_error != null) ...[
          const SizedBox(height: Sp.md),
          Container(
            padding: const EdgeInsets.all(Sp.md),
            decoration: BoxDecoration(
              color: palette.dangerSoft,
              borderRadius: BorderRadius.circular(Rad.control),
            ),
            child: Text(_error!, style: context.textStyles.bodyMedium?.copyWith(color: palette.danger)),
          ),
        ],
        const SizedBox(height: Sp.lg),
        AppButton(
          label: amountValid ? '${widget.submitLabel} ${formatMoney(check.amount, currency: cur)}' : widget.submitLabel,
          expand: true,
          loading: _busy,
          onPressed: _submit,
        ),
      ],
    );
  }
}
