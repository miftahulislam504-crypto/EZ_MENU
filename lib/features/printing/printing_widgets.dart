import 'package:flutter/material.dart';

import '../../core/widgets/widgets.dart';

/// Small pieces the printing screens share.

/// The pill tone for a tone name from `printing_logic.dart` (neutral, info,
/// success, warning or danger).
PillTone pillToneOf(String tone) {
  switch (tone) {
    case 'success':
      return PillTone.success;
    case 'warning':
      return PillTone.warning;
    case 'danger':
      return PillTone.danger;
    case 'info':
      return PillTone.info;
  }
  return PillTone.neutral;
}

/// The icon of a printer kind.
IconData printerKindIcon(String kind) {
  switch (kind) {
    case 'receipt':
      return Icons.receipt_long_outlined;
    case 'kitchen':
      return Icons.soup_kitchen_outlined;
    case 'bar':
      return Icons.local_bar_outlined;
    case 'label':
      return Icons.label_outline_rounded;
  }
  return Icons.print_outlined;
}

/// A short message in a soft box. [warning] uses the warm colour for limits
/// the person should read before going on.
class PrintNotice extends StatelessWidget {
  const PrintNotice(this.text, {super.key, this.warning = false, this.icon});

  final String text;
  final bool warning;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Container(
      padding: const EdgeInsets.all(Sp.md),
      decoration: BoxDecoration(
        color: warning ? palette.warningSoft : palette.accentSoft,
        borderRadius: BorderRadius.circular(Rad.control),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 20, color: warning ? palette.warning : palette.accent),
            const SizedBox(width: Sp.sm),
          ],
          Expanded(child: Text(text, style: context.textStyles.bodyMedium)),
        ],
      ),
    );
  }
}
