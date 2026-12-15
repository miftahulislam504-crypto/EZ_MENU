import 'package:flutter/material.dart';

import '../../../core/logic/money.dart';
import '../../../core/theme/app_theme.dart';
import '../../public_menu/widgets/menu_scope.dart';
import '../../public_menu/widgets/menu_sheet.dart';
import '../cart_builders.dart';
import '../cart_controller.dart';
import '../cart_logic.dart';
import '../ordering_session.dart';
import 'quantity_stepper.dart';

/// The cart: every line with its quantity and note, and a button to continue to
/// checkout. Prices here are an estimate; checkout shows the real ones.
class CartSheet extends StatelessWidget {
  const CartSheet({
    super.key,
    required this.session,
    required this.onClose,
    required this.onCheckout,
  });

  final OrderingSession session;
  final VoidCallback onClose;
  final VoidCallback onCheckout;

  @override
  Widget build(BuildContext context) {
    final menu = context.menu;
    final bangla = menu.bangla;
    return ListenableBuilder(
      listenable: session.cart,
      builder: (context, _) {
        final cart = session.cart;
        return MenuSheetFrame(
          title: bangla ? 'আপনার কার্ট' : 'Your cart',
          onClose: onClose,
          footer: cart.isEmpty ? null : _CartFooter(session: session, onCheckout: onCheckout),
          body: cart.isEmpty
              ? _EmptyCart(onClose: onClose)
              : SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (final line in cart.lines) ...[
                        _CartLineTile(
                          key: ValueKey('cart-${line.id}'),
                          line: line,
                          cart: cart,
                        ),
                        Divider(height: 1, color: menu.palette.line),
                      ],
                      Align(
                        alignment: AlignmentDirectional.centerStart,
                        child: _ClearButton(onConfirmed: cart.clear),
                      ),
                    ],
                  ),
                ),
        );
      },
    );
  }
}

class _EmptyCart extends StatelessWidget {
  const _EmptyCart({required this.onClose});

  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final menu = context.menu;
    final bangla = menu.bangla;
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 28, 24, 36),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.shopping_bag_outlined, size: 40, color: menu.palette.muted),
          const SizedBox(height: 14),
          Text(
            bangla ? 'কার্ট খালি' : 'Your cart is empty',
            style: menu.text(17, weight: FontWeight.w800),
          ),
          const SizedBox(height: 6),
          Text(
            bangla ? 'মেনু থেকে খাবার বেছে নিন।' : 'Pick something from the menu.',
            style: menu.text(14, color: menu.palette.muted),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 18),
          OutlinedButton(
            onPressed: onClose,
            style: OutlinedButton.styleFrom(
              foregroundColor: menu.accent,
              side: BorderSide(color: menu.palette.line),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            ),
            child: Text(bangla ? 'মেনুতে ফিরুন' : 'Back to menu'),
          ),
        ],
      ),
    );
  }
}

class _CartLineTile extends StatefulWidget {
  const _CartLineTile({super.key, required this.line, required this.cart});

  final CartLine line;
  final CartController cart;

  @override
  State<_CartLineTile> createState() => _CartLineTileState();
}

class _CartLineTileState extends State<_CartLineTile> {
  late final TextEditingController _note = TextEditingController(text: widget.line.note ?? '');
  bool _editing = false;

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  void _commit() {
    final text = _note.text;
    setState(() => _editing = false);
    widget.cart.setNote(widget.line.id, text);
  }

  @override
  Widget build(BuildContext context) {
    final menu = context.menu;
    final bangla = menu.bangla;
    final line = widget.line;
    final choices = cartLineChoices(line, bangla: bangla);
    final hasNote = (line.note ?? '').trim().isNotEmpty;
    final total = formatMoney(line.estimatedTotal, currency: menu.currency, bangla: bangla);

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      cartLineName(line, bangla: bangla),
                      style: menu.text(15.5, weight: FontWeight.w800, height: 1.3),
                    ),
                    if (choices.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(choices, style: menu.text(13, color: menu.palette.muted, height: 1.4)),
                    ],
                    if (hasNote && !_editing) ...[
                      const SizedBox(height: 4),
                      Text(
                        '${bangla ? 'নোট' : 'Note'}: ${line.note}',
                        style: menu.text(12.5, color: menu.palette.muted, height: 1.4),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 12),
              Text(total, style: withTabularFigures(menu.text(15, weight: FontWeight.w700))),
            ],
          ),
          if (_editing) ...[
            const SizedBox(height: 10),
            TextField(
              controller: _note,
              autofocus: true,
              maxLength: 300,
              maxLines: 2,
              minLines: 1,
              style: menu.text(14),
              textInputAction: TextInputAction.done,
              onSubmitted: (_) => _commit(),
              decoration: InputDecoration(
                hintText: bangla ? 'যেমন: পেঁয়াজ ছাড়া' : 'For example: no onion',
                hintStyle: menu.text(14, color: menu.palette.muted),
                counterText: '',
                filled: true,
                fillColor: menu.palette.surface,
                contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
                suffixIcon: IconButton(
                  onPressed: _commit,
                  icon: Icon(Icons.check_rounded, color: menu.accent),
                  tooltip: bangla ? 'সংরক্ষণ' : 'Save note',
                ),
              ),
            ),
          ],
          const SizedBox(height: 10),
          Row(
            children: [
              TextButton.icon(
                onPressed: () => setState(() => _editing = !_editing),
                style: TextButton.styleFrom(
                  foregroundColor: menu.accent,
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  minimumSize: const Size(0, 34),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                icon: const Icon(Icons.edit_note_rounded, size: 20),
                label: Text(
                  hasNote ? (bangla ? 'নোট বদলান' : 'Edit note') : (bangla ? 'নোট যোগ করুন' : 'Add note'),
                  style: menu.text(13, weight: FontWeight.w700, color: menu.accent),
                ),
              ),
              const Spacer(),
              QuantityStepper(
                compact: true,
                allowZero: true,
                value: line.quantity,
                onChanged: (value) => widget.cart.setQuantity(line.id, value),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Needs a second tap, so a stray touch does not empty the cart.
class _ClearButton extends StatefulWidget {
  const _ClearButton({required this.onConfirmed});

  final VoidCallback onConfirmed;

  @override
  State<_ClearButton> createState() => _ClearButtonState();
}

class _ClearButtonState extends State<_ClearButton> {
  bool _armed = false;

  @override
  Widget build(BuildContext context) {
    final menu = context.menu;
    final bangla = menu.bangla;
    return TextButton(
      onPressed: () {
        if (_armed) {
          widget.onConfirmed();
        } else {
          setState(() => _armed = true);
        }
      },
      style: TextButton.styleFrom(
        foregroundColor: menu.palette.closed,
        padding: const EdgeInsets.symmetric(horizontal: 8),
      ),
      child: Text(
        _armed
            ? (bangla ? 'নিশ্চিত? আবার ট্যাপ করুন' : 'Sure? Tap again to clear')
            : (bangla ? 'কার্ট খালি করুন' : 'Clear cart'),
        style: menu.text(13, weight: FontWeight.w700, color: menu.palette.closed),
      ),
    );
  }
}

class _CartFooter extends StatelessWidget {
  const _CartFooter({required this.session, required this.onCheckout});

  final OrderingSession session;
  final VoidCallback onCheckout;

  @override
  Widget build(BuildContext context) {
    final menu = context.menu;
    final bangla = menu.bangla;
    final cart = session.cart;
    final total = formatMoney(cart.estimate, currency: menu.currency, bangla: bangla);
    return Container(
      decoration: BoxDecoration(
        color: menu.palette.paper,
        border: Border(top: BorderSide(color: menu.palette.line)),
      ),
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 14),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Text(bangla ? 'আইটেম মোট' : 'Items total', style: menu.text(14, color: menu.palette.muted)),
                const Spacer(),
                Text(total, style: withTabularFigures(menu.text(17, weight: FontWeight.w800))),
              ],
            ),
            const SizedBox(height: 2),
            Text(
              bangla
                  ? 'ট্যাক্স, সার্ভিস চার্জ ও ডেলিভারি চেকআউটে যোগ হবে।'
                  : 'Tax, service charge and delivery are added at checkout.',
              style: menu.text(12, color: menu.palette.muted),
            ),
            const SizedBox(height: 12),
            SizedBox(
              height: 50,
              child: FilledButton(
                onPressed: onCheckout,
                style: FilledButton.styleFrom(
                  backgroundColor: menu.brand,
                  foregroundColor: menu.onBrand,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                ),
                child: Text(
                  bangla ? 'চেকআউটে যান' : 'Continue to checkout',
                  style: menu.text(15.5, weight: FontWeight.w800, color: menu.onBrand),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
