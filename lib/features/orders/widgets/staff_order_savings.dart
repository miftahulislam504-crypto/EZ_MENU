import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/logic/money.dart';
import '../../../core/widgets/widgets.dart';
import '../../ordering/order_labels.dart';
import '../../ordering/order_models.dart';
import '../staff_order_logic.dart';
import 'order_sheets.dart' show ReasonPicker;

/// A promo code the guest gave and, for staff who may approve discounts, a
/// discount of the restaurant's own (a percentage or an amount, with a reason).
/// The draft holds the choices; what a code or a discount is worth always comes
/// from the server's quote.
class StaffOrderSavings extends StatefulWidget {
  const StaffOrderSavings({
    super.key,
    required this.draft,
    required this.quote,
    required this.quoting,
    required this.currency,
    required this.canDiscount,
    required this.onChange,
  });

  final StaffOrderDraft draft;
  final OrderQuote? quote;

  /// A new price is being asked for.
  final bool quoting;
  final String currency;

  /// The person may give discounts (the discount permission).
  final bool canDiscount;
  final void Function(StaffOrderDraft Function(StaffOrderDraft draft) change) onChange;

  @override
  State<StaffOrderSavings> createState() => _StaffOrderSavingsState();
}

class _StaffOrderSavingsState extends State<StaffOrderSavings> {
  final TextEditingController _code = TextEditingController();
  late final TextEditingController _value = TextEditingController(text: _valueText(widget.draft.discountValue));
  late final TextEditingController _reason = TextEditingController(text: widget.draft.discountReason);
  String? _picked;

  @override
  void dispose() {
    _code.dispose();
    _value.dispose();
    _reason.dispose();
    super.dispose();
  }

  static String _valueText(double value) {
    if (value <= 0) return '';
    return value == value.roundToDouble() ? value.toStringAsFixed(0) : value.toString();
  }

  void _applyCode() {
    final text = _code.text.trim().toUpperCase();
    if (text.isEmpty) return;
    FocusScope.of(context).unfocus();
    _code.clear();
    widget.onChange((d) => d.copyWith(promoCode: text));
  }

  void _removeCode() => widget.onChange((d) => d.copyWith(promoCode: ''));

  void _setKind(StaffDiscountKind kind) {
    if (kind == StaffDiscountKind.none) {
      _value.clear();
      _reason.clear();
      setState(() => _picked = null);
    }
    widget.onChange((d) => d.copyWith(discountKind: kind));
  }

  void _pushValue() {
    final value = parseDiscountValue(_value.text);
    widget.onChange((d) => d.copyWith(discountValue: value));
  }

  void _pushReason() {
    final reason = composeDiscountReason(_picked, _reason.text);
    widget.onChange((d) => d.copyWith(discountReason: reason));
  }

  @override
  Widget build(BuildContext context) {
    final draft = widget.draft;
    final palette = context.palette;
    final quote = widget.quote;
    final kind = draft.discountKind;

    return FormSection(
      title: widget.canDiscount ? 'Offers and discount' : 'Promo code',
      children: [
        if (draft.cleanPromoCode != null)
          _AppliedCode(
            code: draft.cleanPromoCode!,
            quote: quote,
            quoting: widget.quoting,
            currency: widget.currency,
            onRemove: _removeCode,
          )
        else
          AppTextField(
            label: 'Promo code',
            optional: true,
            controller: _code,
            hint: 'Type the code the guest gave',
            textCapitalization: TextCapitalization.characters,
            textInputAction: TextInputAction.done,
            maxLength: 30,
            inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[A-Za-z0-9_\-]'))],
            onSubmitted: (_) => _applyCode(),
            suffix: TextButton(onPressed: _applyCode, child: const Text('Apply')),
          ),
        if (widget.canDiscount) ...[
          SegmentedChoice<StaffDiscountKind>(
            label: 'Discount from the restaurant',
            value: kind,
            onChanged: _setKind,
            options: const [
              ChoiceOption(value: StaffDiscountKind.none, label: 'None'),
              ChoiceOption(value: StaffDiscountKind.percent, label: 'Percent'),
              ChoiceOption(value: StaffDiscountKind.fixed, label: 'Amount'),
            ],
          ),
          if (kind != StaffDiscountKind.none) ...[
            AppTextField(
              label: kind == StaffDiscountKind.percent ? 'Percentage off the dishes' : 'Amount off the dishes',
              controller: _value,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              prefixText: kind == StaffDiscountKind.fixed ? '${currencySymbol(widget.currency)} ' : null,
              suffix: kind == StaffDiscountKind.percent
                  ? Padding(
                      padding: const EdgeInsets.only(right: Sp.md),
                      child: Text('%', style: context.textStyles.bodyLarge),
                    )
                  : null,
              inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]'))],
              onChanged: (_) => _pushValue(),
            ),
            if (quote != null && quote.manualDiscount > 0.004)
              Row(
                children: [
                  Icon(Icons.check_circle_outline_rounded, size: 18, color: palette.success),
                  const SizedBox(width: Sp.sm),
                  Expanded(
                    child: Text(
                      'Takes ${formatMoney(quote.manualDiscount, currency: widget.currency)} off the dishes.',
                      style: context.textStyles.bodyMedium?.copyWith(color: palette.success),
                    ),
                  ),
                ],
              ),
            ReasonPicker(
              reasons: staffDiscountReasons,
              selected: _picked,
              onSelect: (reason) => setState(() => _picked = reason),
              controller: _reason,
              label: 'Why is the discount given?',
              hint: 'Add a few words (needed for Other)',
              onChanged: _pushReason,
            ),
          ],
        ],
      ],
    );
  }
}

/// The promo code that was typed and how the server took it.
class _AppliedCode extends StatelessWidget {
  const _AppliedCode({
    required this.code,
    required this.quote,
    required this.quoting,
    required this.currency,
    required this.onRemove,
  });

  final String code;
  final OrderQuote? quote;
  final bool quoting;
  final String currency;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final q = quote;
    final status = q?.codeStatus;
    final waiting = q == null || (status == null && quoting);
    final ok = q != null && q.codeApplied;
    final message = ok
        ? 'Code applied. Takes ${formatMoney(q.promoDiscount, currency: currency)} off.'
        : (waiting
            ? 'Checking the code...'
            : promoStatusText(status, bangla: false, minOrder: q.minOrder, currency: currency) ??
                'This code cannot be used on this order.');
    final color = ok ? palette.success : (waiting ? palette.muted : palette.warning);
    final soft = ok ? palette.successSoft : (waiting ? context.colors.surfaceContainerHigh : palette.warningSoft);

    return Container(
      padding: const EdgeInsets.fromLTRB(Sp.md, Sp.sm, Sp.xs, Sp.sm),
      decoration: BoxDecoration(
        color: soft,
        borderRadius: BorderRadius.circular(Rad.control),
      ),
      child: Row(
        children: [
          Icon(ok ? Icons.check_circle_outline_rounded : Icons.info_outline_rounded, size: 20, color: color),
          const SizedBox(width: Sp.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(code, style: context.textStyles.titleSmall?.copyWith(letterSpacing: 1)),
                const SizedBox(height: 2),
                Text(message, style: context.textStyles.bodySmall?.copyWith(color: color)),
              ],
            ),
          ),
          IconButton(
            tooltip: 'Remove code',
            icon: Icon(Icons.close_rounded, color: palette.muted),
            onPressed: onRemove,
          ),
        ],
      ),
    );
  }
}
