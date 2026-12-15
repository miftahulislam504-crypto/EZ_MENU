import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/logic/money.dart';
import '../../public_menu/widgets/menu_scope.dart';
import '../growth_models.dart';
import '../order_labels.dart';
import '../order_models.dart';

/// The savings part of checkout: a promo code box and, for a signed in
/// customer of a restaurant with points, a control to spend points. The
/// choices are held by the checkout; this widget only shows them and reports
/// changes. What a code or points are worth always comes from the quote.
class CheckoutSavings extends StatefulWidget {
  const CheckoutSavings({
    super.key,
    required this.quote,
    required this.appliedCode,
    required this.redeem,
    required this.onApplyCode,
    required this.onRemoveCode,
    required this.onRedeem,
    this.busy = false,
  });

  final OrderQuote? quote;

  /// The code the customer applied, null when none.
  final String? appliedCode;

  /// Points the customer chose to spend, 0 when none.
  final int redeem;
  final ValueChanged<String> onApplyCode;
  final VoidCallback onRemoveCode;
  final ValueChanged<int> onRedeem;
  final bool busy;

  @override
  State<CheckoutSavings> createState() => _CheckoutSavingsState();
}

class _CheckoutSavingsState extends State<CheckoutSavings> {
  final TextEditingController _code = TextEditingController();
  bool _open = false;

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  void _apply() {
    final value = _code.text.trim();
    if (value.isEmpty) return;
    FocusScope.of(context).unfocus();
    widget.onApplyCode(value);
  }

  @override
  Widget build(BuildContext context) {
    final menu = context.menu;
    final bangla = menu.bangla;
    final quote = widget.quote;
    final loyalty = quote?.loyalty ?? QuoteLoyalty.off;
    final showPoints = loyalty.enabled;
    final applied = widget.appliedCode;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (applied != null)
          _AppliedCode(
            code: applied,
            quote: quote,
            busy: widget.busy,
            onRemove: () {
              _code.clear();
              widget.onRemoveCode();
            },
          )
        else if (!_open)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: () => setState(() => _open = true),
              icon: Icon(Icons.confirmation_number_outlined, size: 18, color: menu.accent),
              label: Text(
                pick(bangla, 'Have a promo code?', 'প্রোমো কোড আছে?'),
                style: menu.text(14, weight: FontWeight.w800, color: menu.accent),
              ),
            ),
          )
        else
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: TextField(
                  controller: _code,
                  textCapitalization: TextCapitalization.characters,
                  textInputAction: TextInputAction.done,
                  autocorrect: false,
                  maxLength: 30,
                  inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[A-Za-z0-9_\-]'))],
                  onSubmitted: (_) => _apply(),
                  style: menu.text(15, weight: FontWeight.w700),
                  decoration: InputDecoration(
                    hintText: pick(bangla, 'Promo code', 'প্রোমো কোড'),
                    counterText: '',
                    filled: true,
                    fillColor: menu.palette.surface,
                    contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: BorderSide(color: menu.palette.line),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: BorderSide(color: menu.palette.line),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: BorderSide(color: menu.accent, width: 1.6),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              SizedBox(
                height: 50,
                child: FilledButton(
                  onPressed: widget.busy ? null : _apply,
                  style: FilledButton.styleFrom(
                    backgroundColor: menu.brand,
                    foregroundColor: menu.onBrand,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                  child: Text(pick(bangla, 'Apply', 'প্রয়োগ')),
                ),
              ),
            ],
          ),
        if (showPoints) ...[
          const SizedBox(height: 12),
          _PointsControl(
            loyalty: loyalty,
            redeem: widget.redeem,
            busy: widget.busy,
            onRedeem: widget.onRedeem,
          ),
        ],
      ],
    );
  }
}

class _AppliedCode extends StatelessWidget {
  const _AppliedCode({required this.code, required this.quote, required this.busy, required this.onRemove});

  final String code;
  final OrderQuote? quote;
  final bool busy;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final menu = context.menu;
    final bangla = menu.bangla;
    final q = quote;
    final status = q?.codeStatus;
    final waiting = q == null || (status == null && busy);
    final ok = q != null && q.codeApplied;
    final message = ok
        ? pick(
            bangla,
            'Code applied. You save ${formatMoney(q.promoDiscount, currency: menu.currency)}.',
            'কোড প্রয়োগ হয়েছে। আপনি ${formatMoney(q.promoDiscount, currency: menu.currency, bangla: true)} বাঁচাচ্ছেন।',
          )
        : (waiting
            ? pick(bangla, 'Checking the code...', 'কোড যাচাই হচ্ছে...')
            : promoStatusText(status, bangla: bangla, minOrder: q.minOrder, currency: menu.currency) ??
                pick(bangla, 'This code cannot be used on this order.', 'এই অর্ডারে কোডটি ব্যবহার করা যাবে না।'));
    final color = ok ? menu.palette.open : (waiting ? menu.palette.muted : menu.palette.caution);
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 10, 6, 10),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: color.withValues(alpha: 0.4)),
      ),
      child: Row(
        children: [
          Icon(
            ok ? Icons.check_circle_outline_rounded : Icons.info_outline_rounded,
            size: 20,
            color: color,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(code, style: menu.text(14.5, weight: FontWeight.w800).copyWith(letterSpacing: 1)),
                const SizedBox(height: 2),
                Text(message, style: menu.text(12.5, color: color, height: 1.35)),
              ],
            ),
          ),
          IconButton(
            tooltip: pick(bangla, 'Remove code', 'কোড সরান'),
            icon: Icon(Icons.close_rounded, size: 20, color: menu.palette.muted),
            onPressed: busy ? null : onRemove,
          ),
        ],
      ),
    );
  }
}

class _PointsControl extends StatelessWidget {
  const _PointsControl({required this.loyalty, required this.redeem, required this.busy, required this.onRedeem});

  final QuoteLoyalty loyalty;
  final int redeem;
  final bool busy;
  final ValueChanged<int> onRedeem;

  @override
  Widget build(BuildContext context) {
    final menu = context.menu;
    final bangla = menu.bangla;
    String n(num v) => formatAmount(v, bangla: bangla);

    if (!loyalty.signedIn) {
      return Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: menu.palette.surface,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: menu.palette.line),
        ),
        child: Row(
          children: [
            Icon(Icons.workspace_premium_outlined, size: 20, color: menu.accent),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                pick(
                  bangla,
                  'Sign in from the menu page to earn points on this order and spend them later.',
                  'এই অর্ডারে পয়েন্ট পেতে ও পরে খরচ করতে মেনু পেজ থেকে সাইন ইন করুন।',
                ),
                style: menu.text(13, color: menu.palette.muted, height: 1.4),
              ),
            ),
          ],
        ),
      );
    }

    final max = loyalty.usableMax;
    final min = loyalty.minPoints < 1 ? 1 : loyalty.minPoints;
    final canUse = loyalty.canRedeem && max >= min;
    final on = redeem > 0;
    final used = loyalty.pointsUsed;
    final hint = pointsStatusText(
      loyalty.status,
      bangla: bangla,
      minPoints: loyalty.minPoints,
      maxPoints: loyalty.maxPoints,
    );

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: menu.palette.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: on ? menu.accent : menu.palette.line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.workspace_premium_outlined, size: 20, color: menu.accent),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  pick(bangla, 'Your points: ${n(loyalty.balance)}', 'আপনার পয়েন্ট: ${n(loyalty.balance)}'),
                  style: menu.text(14.5, weight: FontWeight.w800),
                ),
              ),
              if (canUse)
                Switch(
                  value: on,
                  activeThumbColor: menu.accent,
                  onChanged: busy ? null : (v) => onRedeem(v ? max : 0),
                ),
            ],
          ),
          if (!canUse)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(
                hint ??
                    pick(
                      bangla,
                      'You can spend points once you have at least ${n(loyalty.minPoints)}.',
                      'কমপক্ষে ${n(loyalty.minPoints)} পয়েন্ট হলে খরচ করা যাবে।',
                    ),
                style: menu.text(12.5, color: menu.palette.muted, height: 1.4),
              ),
            ),
          if (canUse && on) ...[
            const SizedBox(height: 4),
            Text(
              used > 0
                  ? pick(
                      bangla,
                      'Using ${n(used)} points to save ${formatMoney(loyalty.discount, currency: menu.currency)}',
                      '${n(used)} পয়েন্ট খরচ করে ${formatMoney(loyalty.discount, currency: menu.currency, bangla: true)} বাঁচছে',
                    )
                  : pick(bangla, 'Working out your savings...', 'সাশ্রয় হিসাব হচ্ছে...'),
              style: menu.text(13, weight: FontWeight.w700, color: menu.palette.open),
            ),
            if (max > min)
              Slider(
                value: redeem.clamp(min, max).toDouble(),
                min: min.toDouble(),
                max: max.toDouble(),
                divisions: max - min > 200 ? 200 : max - min,
                activeColor: menu.accent,
                label: n(redeem),
                onChanged: busy ? null : (v) => onRedeem(v.round()),
              ),
            if (hint != null)
              Text(hint, style: menu.text(12.5, color: menu.palette.muted, height: 1.4)),
          ],
          if (loyalty.earnEstimate > 0 && !on)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                pick(
                  bangla,
                  'You will earn about ${n(loyalty.earnEstimate)} points on this order.',
                  'এই অর্ডারে আপনি প্রায় ${n(loyalty.earnEstimate)} পয়েন্ট পাবেন।',
                ),
                style: menu.text(12.5, color: menu.palette.muted, height: 1.4),
              ),
            ),
        ],
      ),
    );
  }
}
