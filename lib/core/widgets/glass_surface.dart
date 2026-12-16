import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';

import '../theme/app_colors.dart';
import '../theme/app_theme.dart';

/// A frosted pill or bar: white glass with a blurred backdrop, a fine white edge
/// and a soft shadow. Used for the navigation of the dashboard.
///
/// Import it directly (`../../core/widgets/glass_surface.dart`). It is not part
/// of the widgets.dart barrel, like [GlassPanel].
class GlassSurface extends StatelessWidget {
  const GlassSurface({
    super.key,
    required this.child,
    this.radius = 999,
    this.padding = EdgeInsets.zero,
    this.opacity = 0.78,
    this.blur = 22,
    this.shadow = Elevations.floating,
  });

  final Widget child;

  /// Corner radius. The default makes a pill.
  final double radius;
  final EdgeInsetsGeometry padding;

  /// How white the glass is, 0 to 1.
  final double opacity;
  final double blur;
  final List<BoxShadow> shadow;

  @override
  Widget build(BuildContext context) {
    final shape = BorderRadius.circular(radius);
    return DecoratedBox(
      decoration: BoxDecoration(borderRadius: shape, boxShadow: shadow),
      child: ClipRRect(
        borderRadius: shape,
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: blur, sigmaY: blur),
          child: Container(
            padding: padding,
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: opacity),
              borderRadius: shape,
              border: Border.all(color: Colors.white.withValues(alpha: 0.9)),
            ),
            child: child,
          ),
        ),
      ),
    );
  }
}

/// The calm backdrop behind the dashboard: the paper colour with a few soft
/// green and turmeric glows, so the glass has something to blur.
class GlassCanvas extends StatelessWidget {
  const GlassCanvas({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        const Positioned.fill(child: ColoredBox(color: AppColors.paper)),
        Positioned(
          top: -170,
          left: -130,
          width: 540,
          height: 540,
          child: _Glow(color: AppColors.leaf.withValues(alpha: 0.14)),
        ),
        Positioned(
          top: 140,
          right: -200,
          width: 460,
          height: 460,
          child: _Glow(color: AppColors.leaf.withValues(alpha: 0.07)),
        ),
        Positioned(
          bottom: -220,
          right: -150,
          width: 640,
          height: 640,
          child: _Glow(color: AppColors.haldi.withValues(alpha: 0.15)),
        ),
        Positioned.fill(child: child),
      ],
    );
  }
}

class _Glow extends StatelessWidget {
  const _Glow({required this.color});

  final Color color;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: RadialGradient(colors: [color, color.withValues(alpha: 0)]),
      ),
    );
  }
}
