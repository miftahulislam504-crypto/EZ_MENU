import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/logic/money.dart';
import '../../../core/supabase/error_text.dart';
import '../../../core/widgets/widgets.dart';
import '../../ordering/order_models.dart';
import '../discount_logic.dart';
import '../orders_repository.dart';
import '../staff_order_logic.dart';
import 'order_sheets.dart' show ReasonPicker;

/// Give a discount on an order that is already taken (at the counter, when the
/// bill is asked for), change it, or take it off. The database checks the
/// permission and the amounts and sends the order back.
class DiscountSheet extends ConsumerStatefulWidget {
  const DiscountSheet({super.key, required this.view});

  final OrderView view;

  @override
  ConsumerState<DiscountSheet> createState() => _DiscountSheetState();
}

class _DiscountSheetState extends ConsumerState<DiscountSheet> {
  StaffDiscountKind _kind = StaffDiscountKind.percent;
  final TextEditingController _value = TextEditingController();
  late final TextEditingController _reason =
      TextEditingController(text: widget.view.order.manualDiscountReason ?? '');
  String? _picked;
  bool _tried = false;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _value.dispose();
    _reason.dispose();
    super.dispose();
  }

  OrderHeader get _order => widget.view.order;

  String get _reasonText => composeDiscountReason(_picked, _reason.text);

  DiscountCheck get _check => checkDiscount(
        kind: _kind,
        value: _value.text,
        reason: _reasonText,
        room: discountRoom(_order),
        currency: _order.currency,
      );

  Future<void> _save() async {
    setState(() => _tried = true);
    final check = _check;
    if (!check.ok) return;
    await _send(type: _kind.wire!, value: parseDiscountValue(_value.text), reason: _reasonText);
  }

  Future<void> _remove() => _send(type: 'fixed', value: 0, reason: null);

  Future<void> _send({required String type, required double value, required String? reason}) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final view = await ref.read(ordersRepositoryProvider).setDiscount(
            _order.id,
            type: type,
            value: value,
            reason: reason,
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
    final palette = context.palette;
    final cur = _order.currency;
    final room = discountRoom(_order);
    final check = _check;
    final hasDiscount = _order.hasManualDiscount;

    return Padding(
      padding: const EdgeInsets.fromLTRB(Sp.xl, Sp.sm, Sp.xl, Sp.xl),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  'Order #${_order.orderNo}',
                  style: context.textStyles.bodyMedium?.copyWith(color: palette.muted),
                ),
              ),
              Text('Dishes after offers', style: context.textStyles.bodySmall?.copyWith(color: palette.muted)),
              const SizedBox(width: Sp.sm),
              Text(formatMoney(room, currency: cur), style: context.textStyles.titleLarge),
            ],
          ),
          if (hasDiscount) ...[
            const SizedBox(height: Sp.md),
            Container(
              padding: const EdgeInsets.all(Sp.md),
              decoration: BoxDecoration(
                color: palette.warningSoft,
                borderRadius: BorderRadius.circular(Rad.control),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(Icons.info_outline_rounded, size: 18, color: palette.warning),
                  const SizedBox(width: Sp.sm),
                  Expanded(
                    child: Text(
                      'A discount of ${formatMoney(_order.manualDiscount, currency: cur)} is already on this order'
                      '${(_order.manualDiscountReason ?? '').trim().isEmpty ? '' : ' (${_order.manualDiscountReason!.trim()})'}. '
                      'A new one replaces it.',
                      style: context.textStyles.bodySmall?.copyWith(color: palette.warning),
                    ),
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: Sp.lg),
          SegmentedChoice<StaffDiscountKind>(
            label: 'Kind of discount',
            value: _kind,
            onChanged: (kind) => setState(() => _kind = kind),
            options: const [
              ChoiceOption(value: StaffDiscountKind.percent, label: 'Percent'),
              ChoiceOption(value: StaffDiscountKind.fixed, label: 'Amount'),
            ],
          ),
          const SizedBox(height: Sp.lg),
          AppTextField(
            label: _kind == StaffDiscountKind.percent ? 'Percentage off the dishes' : 'Amount off the dishes',
            controller: _value,
            autofocus: true,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            prefixText: _kind == StaffDiscountKind.fixed ? '${currencySymbol(cur)} ' : null,
            suffix: _kind == StaffDiscountKind.percent
                ? Padding(
                    padding: const EdgeInsets.only(right: Sp.md),
                    child: Text('%', style: context.textStyles.bodyLarge),
                  )
                : null,
            inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]'))],
            onChanged: (_) => setState(() {}),
          ),
          if (_tried && check.valueError != null) ...[
            const SizedBox(height: 6),
            Text(check.valueError!, style: context.textStyles.bodySmall?.copyWith(color: palette.danger)),
          ] else if (check.valueError == null && check.amount > 0) ...[
            const SizedBox(height: 6),
            Text(
              'Takes ${formatMoney(check.amount, currency: cur)} off the dishes.',
              style: context.textStyles.bodySmall?.copyWith(color: palette.success),
            ),
          ],
          const SizedBox(height: Sp.lg),
          ReasonPicker(
            reasons: staffDiscountReasons,
            selected: _picked,
            onSelect: (reason) => setState(() => _picked = reason),
            controller: _reason,
            label: 'Why is the discount given?',
            hint: 'Add a few words (needed for Other)',
            errorText: _tried ? check.reasonError : null,
            onChanged: () => setState(() {}),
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
            label: check.amount > 0 && check.valueError == null
                ? 'Give discount ${formatMoney(check.amount, currency: cur)}'
                : 'Give discount',
            expand: true,
            loading: _busy,
            onPressed: _busy ? null : _save,
          ),
          if (hasDiscount) ...[
            const SizedBox(height: Sp.sm),
            AppButton(
              label: 'Remove the discount',
              kind: AppButtonKind.danger,
              expand: true,
              onPressed: _busy ? null : _remove,
            ),
          ],
        ],
      ),
    );
  }
}
