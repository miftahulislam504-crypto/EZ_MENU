import 'package:flutter/material.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/logic/money.dart';
import '../../public_menu/widgets/menu_scope.dart';
import '../cart_logic.dart';

/// Minus, number, plus. With [allowZero] the minus button becomes a bin at 1
/// and reports 0 (the caller removes the line).
class QuantityStepper extends StatelessWidget {
  const QuantityStepper({
    super.key,
    required this.value,
    required this.onChanged,
    this.allowZero = false,
    this.compact = false,
  });

  final int value;
  final ValueChanged<int> onChanged;
  final bool allowZero;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final menu = context.menu;
    final bangla = menu.bangla;
    final size = compact ? 34.0 : 40.0;
    final atMin = value <= 1;
    final canMinus = !atMin || allowZero;
    final canPlus = value < kMaxLineQuantity;
    final shown = bangla ? toBanglaDigits('$value') : '$value';

    Widget button({
      required IconData icon,
      required bool enabled,
      required VoidCallback onTap,
      required String label,
    }) {
      return Semantics(
        button: true,
        enabled: enabled,
        label: label,
        child: InkResponse(
          onTap: enabled ? onTap : null,
          radius: size / 2 + 4,
          child: SizedBox(
            width: size,
            height: size,
            child: Icon(icon, size: compact ? 18 : 20, color: enabled ? menu.palette.ink : menu.palette.line),
          ),
        ),
      );
    }

    return Container(
      decoration: BoxDecoration(
        color: menu.palette.surface,
        borderRadius: BorderRadius.circular(size / 2 + 2),
        border: Border.all(color: menu.palette.line),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          button(
            icon: atMin && allowZero ? Icons.delete_outline_rounded : Icons.remove_rounded,
            enabled: canMinus,
            onTap: () => onChanged(atMin ? 0 : value - 1),
            label: atMin && allowZero
                ? (bangla ? 'সরান' : 'Remove')
                : (bangla ? 'কমান' : 'Decrease quantity'),
          ),
          SizedBox(
            width: compact ? 26 : 32,
            child: Text(
              shown,
              textAlign: TextAlign.center,
              style: withTabularFigures(menu.text(compact ? 14.5 : 16, weight: FontWeight.w800)),
            ),
          ),
          button(
            icon: Icons.add_rounded,
            enabled: canPlus,
            onTap: () => onChanged(value + 1),
            label: bangla ? 'বাড়ান' : 'Increase quantity',
          ),
        ],
      ),
    );
  }
}
