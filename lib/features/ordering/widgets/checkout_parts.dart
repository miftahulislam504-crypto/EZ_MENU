import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/theme/app_theme.dart';
import '../../public_menu/widgets/menu_scope.dart';

/// A titled block of the checkout form.
class CheckoutSection extends StatelessWidget {
  const CheckoutSection({super.key, required this.title, required this.child, this.hint});

  final String title;
  final String? hint;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final menu = context.menu;
    return Padding(
      padding: const EdgeInsets.only(top: 22),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: menu.text(15, weight: FontWeight.w800)),
          if (hint != null) ...[
            const SizedBox(height: 2),
            Text(hint!, style: menu.text(12.5, color: menu.palette.muted, height: 1.4)),
          ],
          const SizedBox(height: 10),
          child,
        ],
      ),
    );
  }
}

/// A big tappable option: order type, delivery area or payment choice.
class ChoiceTile extends StatelessWidget {
  const ChoiceTile({
    super.key,
    required this.selected,
    required this.onTap,
    required this.title,
    this.subtitle,
    this.trailing,
    this.icon,
  });

  final bool selected;
  final VoidCallback? onTap;
  final String title;
  final String? subtitle;
  final String? trailing;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final menu = context.menu;
    final enabled = onTap != null;
    return Semantics(
      button: true,
      selected: selected,
      enabled: enabled,
      label: title,
      child: Opacity(
        opacity: enabled ? 1 : 0.5,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          curve: Curves.easeOut,
          decoration: BoxDecoration(
            color: selected ? menu.brand.withValues(alpha: menu.palette.isDark ? 0.18 : 0.07) : menu.palette.paper,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: selected ? menu.brand : menu.palette.line,
              width: selected ? 1.6 : 1,
            ),
          ),
          child: Material(
            type: MaterialType.transparency,
            child: InkWell(
              borderRadius: BorderRadius.circular(14),
              onTap: onTap,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                child: Row(
                  children: [
                    if (icon != null) ...[
                      Icon(icon, size: 22, color: selected ? menu.accent : menu.palette.muted),
                      const SizedBox(width: 12),
                    ],
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(title, style: menu.text(14.5, weight: FontWeight.w700, height: 1.3)),
                          if (subtitle != null) ...[
                            const SizedBox(height: 2),
                            Text(subtitle!, style: menu.text(12.5, color: menu.palette.muted, height: 1.4)),
                          ],
                        ],
                      ),
                    ),
                    if (trailing != null) ...[
                      const SizedBox(width: 10),
                      Text(trailing!, style: menu.text(13, weight: FontWeight.w700, color: menu.palette.muted)),
                    ],
                    const SizedBox(width: 10),
                    Icon(
                      selected ? Icons.radio_button_checked_rounded : Icons.radio_button_unchecked_rounded,
                      size: 20,
                      color: selected ? menu.accent : menu.palette.line,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A small pill: a day or a time to pick.
class PickChip extends StatelessWidget {
  const PickChip({super.key, required this.label, required this.selected, required this.onTap});

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final menu = context.menu;
    return Semantics(
      button: true,
      selected: selected,
      label: label,
      child: Material(
        color: selected ? menu.brand : menu.palette.surface,
        borderRadius: BorderRadius.circular(20),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
            child: Text(
              label,
              style: menu.text(
                13.5,
                weight: FontWeight.w700,
                color: selected ? menu.onBrand : menu.palette.ink,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A text field in the look of the customer menu.
class CheckoutField extends StatelessWidget {
  const CheckoutField({
    super.key,
    required this.label,
    required this.controller,
    this.hint,
    this.error,
    this.optional = false,
    this.keyboardType,
    this.textInputAction = TextInputAction.next,
    this.maxLines = 1,
    this.maxLength,
    this.autofillHints,
    this.onChanged,
    this.inputFormatters,
  });

  final String label;
  final TextEditingController controller;
  final String? hint;
  final String? error;
  final bool optional;
  final TextInputType? keyboardType;
  final TextInputAction textInputAction;
  final int maxLines;
  final int? maxLength;
  final Iterable<String>? autofillHints;
  final ValueChanged<String>? onChanged;
  final List<TextInputFormatter>? inputFormatters;

  @override
  Widget build(BuildContext context) {
    final menu = context.menu;
    final bangla = menu.bangla;
    final border = OutlineInputBorder(
      borderRadius: BorderRadius.circular(12),
      borderSide: BorderSide(color: menu.palette.line),
    );
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Text.rich(
              TextSpan(
                text: label,
                style: menu.text(13, weight: FontWeight.w700),
                children: [
                  if (optional)
                    TextSpan(
                      text: bangla ? '  (ঐচ্ছিক)' : '  (optional)',
                      style: menu.text(12, color: menu.palette.muted),
                    ),
                ],
              ),
            ),
          ),
          TextField(
            controller: controller,
            keyboardType: keyboardType,
            textInputAction: textInputAction,
            minLines: 1,
            maxLines: maxLines,
            maxLength: maxLength,
            autofillHints: autofillHints,
            inputFormatters: inputFormatters,
            onChanged: onChanged,
            style: menu.text(15),
            cursorColor: menu.accent,
            decoration: InputDecoration(
              hintText: hint,
              hintStyle: menu.text(15, color: menu.palette.muted.withValues(alpha: 0.7)),
              counterText: '',
              isDense: true,
              filled: true,
              fillColor: menu.palette.paper,
              contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
              enabledBorder: border,
              border: border,
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: BorderSide(color: menu.accent, width: 1.6),
              ),
              errorText: error,
              errorStyle: menu.text(12, color: menu.palette.closed),
              errorBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: BorderSide(color: menu.palette.closed),
              ),
              focusedErrorBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: BorderSide(color: menu.palette.closed, width: 1.6),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// A row of the price summary: label on the left, amount on the right.
class SummaryRow extends StatelessWidget {
  const SummaryRow({
    super.key,
    required this.label,
    required this.value,
    this.strong = false,
    this.positive = false,
    this.muted = false,
  });

  final String label;
  final String value;
  final bool strong;
  final bool positive;
  final bool muted;

  @override
  Widget build(BuildContext context) {
    final menu = context.menu;
    final color = positive
        ? menu.palette.open
        : (muted ? menu.palette.muted : menu.palette.ink);
    final style = menu.text(strong ? 17 : 14, weight: strong ? FontWeight.w800 : FontWeight.w600, color: color);
    return Padding(
      padding: EdgeInsets.symmetric(vertical: strong ? 6 : 3),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(child: Text(label, style: style)),
          const SizedBox(width: 12),
          Text(value, style: withTabularFigures(style)),
        ],
      ),
    );
  }
}

/// A red or amber note in the checkout (a refused order, a closed kitchen).
class CheckoutNotice extends StatelessWidget {
  const CheckoutNotice({super.key, required this.messages, this.caution = false});

  final List<String> messages;
  final bool caution;

  @override
  Widget build(BuildContext context) {
    final menu = context.menu;
    final color = caution ? menu.palette.caution : menu.palette.closed;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color.withValues(alpha: 0.35)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final message in messages)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(top: 1),
                    child: Icon(
                      caution ? Icons.info_outline_rounded : Icons.error_outline_rounded,
                      size: 16,
                      color: color,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(child: Text(message, style: menu.text(13, weight: FontWeight.w600, color: color, height: 1.4))),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
