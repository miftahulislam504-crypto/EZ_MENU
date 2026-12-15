import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/logic/money.dart';
import '../../../core/supabase/error_text.dart';
import '../../../core/widgets/widgets.dart';
import '../../orders/payment_logic.dart';
import '../table_logic.dart';
import '../table_models.dart';
import '../tables_repository.dart';
import 'count_stepper.dart';
import 'payment_entry_form.dart';

/// Takes a payment against the whole bill. Returns the updated sitting.
Future<SessionView?> showPayBillSheet(BuildContext context, {required SessionView view}) {
  return showAppSheet<SessionView>(
    context,
    title: 'Collect payment',
    builder: (_) => _PayBill(view: view),
  );
}

/// Splits the bill by dishes or into equal shares. Returns the last state of
/// the sitting once the bill is settled; closing the sheet earlier returns
/// nothing, so the caller refreshes the sitting either way.
Future<SessionView?> showSplitBillSheet(BuildContext context, {required SessionView view}) {
  return showAppSheet<SessionView>(
    context,
    title: 'Split the bill',
    builder: (_) => _SplitBill(view: view),
  );
}

Widget _sheetPadding(Widget child) => Padding(
      padding: const EdgeInsets.fromLTRB(Sp.xl, Sp.sm, Sp.xl, Sp.xl),
      child: child,
    );

class _DueLine extends StatelessWidget {
  const _DueLine({required this.label, required this.value, required this.currency});

  final String label;
  final double value;
  final String currency;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: Text(label, style: context.textStyles.bodyMedium?.copyWith(color: context.palette.muted)),
        ),
        Text(formatMoney(value, currency: currency), style: context.textStyles.titleLarge),
      ],
    );
  }
}

class _Hint extends StatelessWidget {
  const _Hint(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(Sp.md),
      decoration: BoxDecoration(
        color: context.colors.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(Rad.control),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.info_outline_rounded, size: 18, color: context.palette.muted),
          const SizedBox(width: Sp.sm),
          Expanded(
            child: Text(text, style: context.textStyles.bodySmall?.copyWith(color: context.palette.muted)),
          ),
        ],
      ),
    );
  }
}

// ---- the whole bill --------------------------------------------------------------------------

class _PayBill extends ConsumerWidget {
  const _PayBill({required this.view});

  final SessionView view;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final cur = view.money.currency;
    return _sheetPadding(
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _DueLine(label: 'Amount due', value: view.money.due, currency: cur),
          const SizedBox(height: Sp.lg),
          PaymentEntryForm(
            due: view.money.due,
            currency: cur,
            amountHelper: 'Lower the amount to record a part payment.',
            onSubmit: (input) async {
              final updated = await ref.read(tablesRepositoryProvider).payBill(
                    view.session.id,
                    method: input.method,
                    amount: input.amount,
                    reference: input.reference,
                    tendered: input.tendered,
                    note: input.note,
                  );
              if (context.mounted) Navigator.of(context).pop(updated);
            },
          ),
          const SizedBox(height: Sp.md),
          const _Hint('The payment is spread over the orders, oldest first.'),
        ],
      ),
    );
  }
}

// ---- split -----------------------------------------------------------------------------------

enum _SplitMode { items, equal }

class _SplitBill extends StatefulWidget {
  const _SplitBill({required this.view});

  final SessionView view;

  @override
  State<_SplitBill> createState() => _SplitBillState();
}

class _SplitBillState extends State<_SplitBill> {
  _SplitMode _mode = _SplitMode.items;
  late SessionView _view = widget.view;
  bool _changed = false;

  void _updated(SessionView view) {
    setState(() {
      _view = view;
      _changed = true;
    });
  }

  void _finish() {
    if (mounted) Navigator.of(context).pop(_changed ? _view : null);
  }

  @override
  Widget build(BuildContext context) {
    return _sheetPadding(
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SegmentedChoice<_SplitMode>(
            options: const [
              ChoiceOption(value: _SplitMode.items, label: 'By dish', icon: Icons.restaurant_menu_rounded),
              ChoiceOption(value: _SplitMode.equal, label: 'Equally', icon: Icons.groups_2_outlined),
            ],
            value: _mode,
            onChanged: (m) => setState(() => _mode = m),
          ),
          const SizedBox(height: Sp.lg),
          if (_mode == _SplitMode.items)
            _SplitByItem(view: _view, onUpdated: _updated, onDone: _finish)
          else
            _SplitEqually(view: _view, onUpdated: _updated, onDone: _finish),
        ],
      ),
    );
  }
}

class _SplitEqually extends ConsumerStatefulWidget {
  const _SplitEqually({required this.view, required this.onUpdated, required this.onDone});

  final SessionView view;
  final ValueChanged<SessionView> onUpdated;
  final VoidCallback onDone;

  @override
  ConsumerState<_SplitEqually> createState() => _SplitEquallyState();
}

class _SplitEquallyState extends ConsumerState<_SplitEqually> {
  late int _parts = (widget.view.session.guests ?? 2).clamp(2, 20);
  int _paid = 0;

  @override
  Widget build(BuildContext context) {
    final view = widget.view;
    final cur = view.money.currency;
    final due = view.money.due;
    final left = _parts - _paid;

    if (due <= 0.004) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const _Hint('The bill is fully paid.'),
          const SizedBox(height: Sp.lg),
          AppButton(label: 'Done', expand: true, onPressed: widget.onDone),
        ],
      );
    }

    final shares = equalShares(due, left < 1 ? 1 : left);
    final next = shares.first;
    final unequal = shares.any((s) => (s - next).abs() > 0.004);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _DueLine(label: 'Amount due', value: due, currency: cur),
        const SizedBox(height: Sp.lg),
        if (_paid == 0) ...[
          Row(
            children: [
              Expanded(child: Text('Guests sharing the bill', style: context.textStyles.titleSmall)),
              CountStepper(
                value: _parts,
                min: 2,
                max: 20,
                label: 'Guests sharing the bill',
                onChanged: (v) => setState(() => _parts = v),
              ),
            ],
          ),
          const SizedBox(height: Sp.md),
        ] else
          Padding(
            padding: const EdgeInsets.only(bottom: Sp.md),
            child: Text(
              'Share ${_paid + 1} of $_parts',
              style: context.textStyles.titleSmall,
            ),
          ),
        Container(
          padding: const EdgeInsets.all(Sp.md),
          decoration: BoxDecoration(
            color: context.palette.successSoft,
            borderRadius: BorderRadius.circular(Rad.control),
          ),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  left > 1 ? 'Each of the next $left guests pays' : 'The last guest pays',
                  style: context.textStyles.titleSmall,
                ),
              ),
              Text(
                '${unequal ? 'about ' : ''}${formatMoney(next, currency: cur)}',
                style: context.textStyles.titleMedium?.copyWith(color: context.palette.success),
              ),
            ],
          ),
        ),
        const SizedBox(height: Sp.lg),
        PaymentEntryForm(
          // A new form for every share, so the fields start clean.
          key: ValueKey('share-$_paid-${due.toStringAsFixed(2)}'),
          due: due,
          initialAmount: next,
          currency: cur,
          submitLabel: 'Collect share',
          onSubmit: (input) async {
            final updated = await ref.read(tablesRepositoryProvider).payBill(
                  view.session.id,
                  method: input.method,
                  amount: input.amount,
                  reference: input.reference,
                  tendered: input.tendered,
                  note: input.note ?? 'Split share ${_paid + 1} of $_parts',
                );
            if (!mounted) return;
            widget.onUpdated(updated);
            setState(() => _paid += 1);
            if (updated.money.due <= 0.004) {
              widget.onDone();
            } else {
              showToast(context, 'Share recorded. ${formatMoney(updated.money.due, currency: cur)} still due.');
            }
          },
        ),
        const SizedBox(height: Sp.md),
        const _Hint(
          'Each share is recorded as its own payment on the bill. The split itself is not stored.',
        ),
      ],
    );
  }
}

class _SplitByItem extends ConsumerStatefulWidget {
  const _SplitByItem({required this.view, required this.onUpdated, required this.onDone});

  final SessionView view;
  final ValueChanged<SessionView> onUpdated;
  final VoidCallback onDone;

  @override
  ConsumerState<_SplitByItem> createState() => _SplitByItemState();
}

class _SplitByItemState extends ConsumerState<_SplitByItem> {
  final Set<String> _picked = <String>{};
  ItemsQuote? _quote;
  bool _quoting = false;
  String? _quoteError;
  int _ticket = 0;

  Future<void> _requote() async {
    final ids = _picked.toList();
    final ticket = ++_ticket;
    if (ids.isEmpty) {
      setState(() {
        _quote = null;
        _quoting = false;
        _quoteError = null;
      });
      return;
    }
    setState(() {
      _quoting = true;
      _quoteError = null;
    });
    try {
      final quote = await ref.read(tablesRepositoryProvider).quoteItems(widget.view.session.id, ids);
      if (!mounted || ticket != _ticket) return;
      setState(() {
        _quote = quote;
        _quoting = false;
      });
    } catch (e) {
      if (!mounted || ticket != _ticket) return;
      setState(() {
        _quote = null;
        _quoting = false;
        _quoteError = friendlyError(e);
      });
    }
  }

  void _toggle(String id, bool on) {
    setState(() {
      if (on) {
        _picked.add(id);
      } else {
        _picked.remove(id);
      }
    });
    _requote();
  }

  void _toggleOrder(SessionOrder order, bool on) {
    setState(() {
      for (final i in order.items) {
        if (i.settled) continue;
        if (on) {
          _picked.add(i.id);
        } else {
          _picked.remove(i.id);
        }
      }
    });
    _requote();
  }

  @override
  Widget build(BuildContext context) {
    final view = widget.view;
    final cur = view.money.currency;
    final orders = ordersWithDue(view);
    final any = payableItems(view).isNotEmpty;

    if (!any) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const _Hint('Every dish on this bill is paid for already.'),
          const SizedBox(height: Sp.lg),
          AppButton(label: 'Done', expand: true, onPressed: widget.onDone),
        ],
      );
    }

    final quote = _quote;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('Choose what this guest ordered', style: context.textStyles.titleSmall),
        const SizedBox(height: Sp.sm),
        for (final order in orders) ...[
          Builder(builder: (context) {
            final open = order.items.where((i) => !i.settled).toList();
            final allOn = open.isNotEmpty && open.every((i) => _picked.contains(i.id));
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  controlAffinity: ListTileControlAffinity.leading,
                  dense: true,
                  value: allOn,
                  onChanged: (v) => _toggleOrder(order, v ?? false),
                  title: Text('Order #${order.orderNo}', style: context.textStyles.labelLarge),
                ),
                for (final item in order.items)
                  CheckboxListTile(
                    contentPadding: const EdgeInsets.only(left: Sp.xl),
                    controlAffinity: ListTileControlAffinity.leading,
                    dense: true,
                    value: item.settled || _picked.contains(item.id),
                    onChanged: item.settled ? null : (v) => _toggle(item.id, v ?? false),
                    title: Text('${item.quantity} x ${item.name}'),
                    subtitle: item.settled
                        ? const Text('Paid')
                        : item.optionsText.isEmpty
                            ? null
                            : Text(item.optionsText.join(', ')),
                    secondary: Text(
                      formatMoney(item.lineTotal, currency: cur),
                      style: context.textStyles.bodyMedium,
                    ),
                  ),
              ],
            );
          }),
        ],
        const SizedBox(height: Sp.md),
        if (_quoteError != null)
          Text(_quoteError!, style: context.textStyles.bodySmall?.copyWith(color: context.palette.danger))
        else if (_picked.isEmpty)
          const _Hint('Tick the dishes this guest is paying for. Service charge and tax are added.')
        else if (_quoting && quote == null)
          const Center(child: Padding(padding: EdgeInsets.all(Sp.md), child: CircularProgressIndicator()))
        else if (quote != null) ...[
          _DueLine(label: 'This guest owes', value: quote.amount, currency: cur),
          const SizedBox(height: Sp.lg),
          PaymentEntryForm(
            key: ValueKey('items-${quote.amount.toStringAsFixed(2)}-${_picked.length}'),
            due: quote.amount,
            initialAmount: quote.amount,
            amountLocked: true,
            currency: cur,
            amountHelper: 'The amount comes from the dishes chosen.',
            onSubmit: (input) async {
              final updated = await ref.read(tablesRepositoryProvider).payItems(
                    view.session.id,
                    _picked.toList(),
                    method: input.method,
                    reference: input.reference,
                    tendered: input.tendered,
                    note: input.note,
                  );
              if (!mounted) return;
              widget.onUpdated(updated);
              setState(() {
                _picked.clear();
                _quote = null;
              });
              if (updated.money.due <= 0.004 || payableItems(updated).isEmpty) {
                widget.onDone();
              } else {
                showToast(context, 'Payment recorded. ${formatMoney(updated.money.due, currency: cur)} still due.');
              }
            },
          ),
        ],
      ],
    );
  }
}
