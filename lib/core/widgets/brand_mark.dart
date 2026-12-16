import 'package:flutter/material.dart';

/// The EZ Menu logo: the chef hat, the M with the fork and the swoosh.
///
/// [size] is the height of the logo; the width follows the artwork. With
/// [inverted] the logo sits on a white tile so it stays readable on the green
/// brand panel.
class BrandMark extends StatelessWidget {
  const BrandMark({super.key, this.size = 36, this.inverted = false});

  /// Path of the logo in the app bundle (declared in `pubspec.yaml`).
  static const String asset = 'assets/brand/ez_logo.png';

  /// Width of the artwork divided by its height.
  static const double aspect = 640 / 472;

  final double size;

  /// White tile behind the logo, for use on the green brand panel.
  final bool inverted;

  @override
  Widget build(BuildContext context) {
    final logo = Image.asset(
      asset,
      height: size,
      width: size * aspect,
      fit: BoxFit.contain,
      filterQuality: FilterQuality.high,
      semanticLabel: 'EZ Menu',
      errorBuilder: (context, error, stackTrace) =>
          SizedBox(width: size * aspect, height: size),
    );
    if (!inverted) return logo;
    return Container(
      padding: EdgeInsets.all(size * 0.18),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(size * 0.32),
      ),
      child: logo,
    );
  }
}
