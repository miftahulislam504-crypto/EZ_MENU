import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';

import '../theme/app_theme.dart';

/// A frosted panel over a soft green and amber wash, for the summary at the top of a screen.
///
/// Import it directly (`../../core/widgets/glass_panel.dart`). It is not part of the widgets.dart
/// barrel on purpose, so nothing that already imports the barrel changes.
class GlassPanel extends StatelessWidget {
  const GlassPanel({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(Sp.lg),
  });

  final Widget child;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return ClipRRect(
      borderRadius: BorderRadius.circular(Rad.panel),
      child: Stack(
        children: [
          Positioned.fill(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [palette.successSoft, palette.warningSoft],
                ),
              ),
            ),
          ),
          Positioned(
            top: -36,
            right: -24,
            child: _Orb(size: 140, color: palette.success.withValues(alpha: 0.18)),
          ),
          Positioned(
            bottom: -48,
            left: -32,
            child: _Orb(size: 160, color: palette.warning.withValues(alpha: 0.14)),
          ),
          BackdropFilter(
            filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
            child: Container(
              width: double.infinity,
              padding: padding,
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.62),
                borderRadius: BorderRadius.circular(Rad.panel),
                border: Border.all(color: Colors.white.withValues(alpha: 0.85)),
              ),
              child: child,
            ),
          ),
        ],
      ),
    );
  }
}

class _Orb extends StatelessWidget {
  const _Orb({required this.size, required this.color});

  final double size;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(shape: BoxShape.circle, color: color),
    );
  }
}
