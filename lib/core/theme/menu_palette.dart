import 'package:flutter/material.dart';

import 'app_colors.dart';

/// Colours of the customer menu for each `menu_theme` a restaurant can pick:
/// light or warm. A menu saved with the old `dark` theme is shown as light.
/// Shared by the customer menu and the live preview in branding settings.
class MenuPalette {
  const MenuPalette({
    required this.paper,
    required this.surface,
    required this.ink,
    required this.muted,
    required this.line,
  });

  final Color paper;
  final Color surface;
  final Color ink;
  final Color muted;
  final Color line;

  static const MenuPalette light = MenuPalette(
    paper: Color(0xFFFFFFFF),
    surface: Color(0xFFF6F7F5),
    ink: Color(0xFF16201B),
    muted: Color(0xFF68766E),
    line: Color(0xFFE3E8E4),
  );

  static const MenuPalette warm = MenuPalette(
    paper: Color(0xFFFBF5EA),
    surface: Color(0xFFF4EBDA),
    ink: Color(0xFF2A2118),
    muted: Color(0xFF7A6A55),
    line: Color(0xFFE6D9C2),
  );

  /// The palette for a saved `menu_theme`. Anything that is not `warm`
  /// (including the retired `dark`) is the light palette.
  static MenuPalette of(String? theme) => theme == 'warm' ? warm : light;

  /// The theme name to keep in a form: `warm` or `light`.
  static String normalizeName(String? theme) => theme == 'warm' ? 'warm' : 'light';

  /// Status colours for the customer menu: open, closed and a caution tone.
  Color get open => const Color(0xFF15803D);
  Color get closed => const Color(0xFFB91C1C);
  Color get caution => const Color(0xFFB45309);

  /// Readable colour for content on a filled brand-colour surface.
  static Color onBrand(Color brand) => onColor(brand);
}
