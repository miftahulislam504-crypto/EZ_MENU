import 'package:flutter/material.dart';

import '../../../core/widgets/widgets.dart';

/// Dots that fill as digits are typed.
class PinDots extends StatelessWidget {
  const PinDots({super.key, required this.length, this.max = 6, this.error = false});

  final int length;
  final int max;
  final bool error;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final scheme = context.colors;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 0; i < max; i++)
          AnimatedContainer(
            duration: const Duration(milliseconds: 120),
            margin: const EdgeInsets.symmetric(horizontal: 7),
            width: 14,
            height: 14,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: i < length ? (error ? palette.danger : scheme.primary) : Colors.transparent,
              border: Border.all(color: i < length ? (error ? palette.danger : scheme.primary) : palette.line, width: 1.5),
            ),
          ),
      ],
    );
  }
}

/// A phone style keypad: digits, a backspace and an optional action key.
class PinPad extends StatelessWidget {
  const PinPad({super.key, required this.onDigit, required this.onBackspace, this.enabled = true});

  final ValueChanged<String> onDigit;
  final VoidCallback onBackspace;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    Widget key(String digit) => _Key(label: digit, onTap: enabled ? () => onDigit(digit) : null);
    return SizedBox(
      width: 280,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final row in const [
            ['1', '2', '3'],
            ['4', '5', '6'],
            ['7', '8', '9'],
          ])
            Padding(
              padding: const EdgeInsets.only(bottom: Sp.md),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [for (final d in row) key(d)],
              ),
            ),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const SizedBox(width: 72, height: 64),
              key('0'),
              _Key(icon: Icons.backspace_outlined, tooltip: 'Delete', onTap: enabled ? onBackspace : null),
            ],
          ),
        ],
      ),
    );
  }
}

class _Key extends StatelessWidget {
  const _Key({this.label, this.icon, this.tooltip, required this.onTap});

  final String? label;
  final IconData? icon;
  final String? tooltip;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final child = Material(
      color: context.colors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(Rad.panel),
        side: BorderSide(color: palette.line),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: SizedBox(
          width: 72,
          height: 64,
          child: Center(
            child: label != null
                ? Text(label!, style: withTabularFigures(context.textStyles.headlineSmall!))
                : Icon(icon, color: palette.muted),
          ),
        ),
      ),
    );
    return tooltip == null ? child : Tooltip(message: tooltip!, child: child);
  }
}
