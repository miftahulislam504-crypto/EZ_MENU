import 'package:flutter/material.dart';

import '../../core/widgets/widgets.dart';

/// A round mark for a brand: its logo, or its first letter on a tint of its colour.
class BrandAvatar extends StatelessWidget {
  const BrandAvatar({super.key, required this.name, this.logoUrl, this.colorHex, this.size = 40});

  final String name;
  final String? logoUrl;
  final String? colorHex;
  final double size;

  @override
  Widget build(BuildContext context) {
    final color = hexToColor(colorHex);
    final url = logoUrl;
    if (url != null && url.isNotEmpty) {
      return ClipOval(
        child: NetworkImageBox(
          url: url,
          width: size,
          height: size,
          radius: size / 2,
          placeholderIcon: Icons.storefront_outlined,
          cacheWidth: size.round(),
        ),
      );
    }
    final trimmed = name.trim();
    final letter = trimmed.isEmpty ? '?' : trimmed.substring(0, 1).toUpperCase();
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: color.withValues(alpha: 0.14),
        border: Border.all(color: color.withValues(alpha: 0.35)),
      ),
      child: Text(
        letter,
        style: context.textStyles.titleMedium?.copyWith(color: color, fontWeight: FontWeight.w700),
      ),
    );
  }
}

/// A small coloured dot that tells brands apart in lists and charts.
class BrandDot extends StatelessWidget {
  const BrandDot(this.colorHex, {super.key, this.size = 10});

  final String? colorHex;
  final double size;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(shape: BoxShape.circle, color: hexToColor(colorHex)),
    );
  }
}
