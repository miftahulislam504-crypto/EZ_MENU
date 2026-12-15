import 'package:flutter/material.dart';

import '../../../core/logic/money.dart';
import '../../../core/theme/app_theme.dart';
import '../../public_menu/widgets/menu_scope.dart';
import '../ordering_session.dart';

/// The pill that floats at the bottom of the menu once something is in the
/// cart: how many dishes and the running total. Tapping it opens the cart.
class CartBar extends StatelessWidget {
  const CartBar({super.key, required this.session, required this.onOpen});

  final OrderingSession session;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final menu = context.menu;
    final bangla = menu.bangla;
    return ListenableBuilder(
      listenable: session.cart,
      builder: (context, _) {
        final cart = session.cart;
        final visible = !cart.isEmpty;
        final count = bangla ? toBanglaDigits('${cart.count}') : '${cart.count}';
        final total = formatMoney(cart.estimate, currency: menu.currency, bangla: bangla);
        return IgnorePointer(
          ignoring: !visible,
          child: AnimatedSlide(
            duration: const Duration(milliseconds: 260),
            curve: Curves.easeOutCubic,
            offset: visible ? Offset.zero : const Offset(0, 1.6),
            child: AnimatedOpacity(
              duration: const Duration(milliseconds: 200),
              opacity: visible ? 1 : 0,
              child: Semantics(
                button: true,
                label: bangla ? 'কার্ট দেখুন, $count টি আইটেম' : 'View cart, $count items',
                child: Material(
                  color: menu.brand,
                  elevation: 6,
                  shadowColor: Colors.black.withValues(alpha: 0.28),
                  borderRadius: BorderRadius.circular(18),
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    onTap: onOpen,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                      child: Row(
                        children: [
                          Container(
                            constraints: const BoxConstraints(minWidth: 30),
                            height: 30,
                            padding: const EdgeInsets.symmetric(horizontal: 8),
                            decoration: BoxDecoration(
                              color: menu.onBrand.withValues(alpha: 0.18),
                              borderRadius: BorderRadius.circular(15),
                            ),
                            alignment: Alignment.center,
                            child: Text(
                              count,
                              style: withTabularFigures(menu.text(14, weight: FontWeight.w800, color: menu.onBrand)),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Text(
                              bangla ? 'কার্ট দেখুন' : 'View cart',
                              style: menu.text(15.5, weight: FontWeight.w800, color: menu.onBrand),
                            ),
                          ),
                          Text(
                            total,
                            style: withTabularFigures(menu.text(15.5, weight: FontWeight.w800, color: menu.onBrand)),
                          ),
                          const SizedBox(width: 4),
                          Icon(Icons.chevron_right_rounded, color: menu.onBrand),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
