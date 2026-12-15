import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../public_menu/public_menu_models.dart';
import 'cart_controller.dart';
import 'ordering_repository.dart';
import 'ordering_session.dart';

/// Gives the customer menu what it needs to take orders: the cart of this
/// branch (saved on the device) and what the branch offers. The menu is shown
/// at once; ordering appears when the options have loaded and are switched on.
/// If they cannot be loaded the menu simply stays view-only.
class OrderingHost extends ConsumerStatefulWidget {
  const OrderingHost({super.key, required this.data, required this.builder});

  final PublicMenuData data;
  final Widget Function(BuildContext context, OrderingSession? session) builder;

  @override
  ConsumerState<OrderingHost> createState() => _OrderingHostState();
}

class _OrderingHostState extends ConsumerState<OrderingHost> {
  late CartController _cart = _newCart();

  CartController _newCart() => CartController(widget.data.branch.id)..load();

  @override
  void didUpdateWidget(OrderingHost oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.data.branch.id != widget.data.branch.id) {
      _cart.dispose();
      _cart = _newCart();
    }
  }

  @override
  void dispose() {
    _cart.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final branchId = widget.data.branch.id;
    final options = ref.watch(orderOptionsProvider(branchId)).valueOrNull;
    final menuContext = widget.data.context;
    final session = options == null || !options.enabled
        ? null
        : OrderingSession(
            branchId: branchId,
            options: options,
            cart: _cart,
            kind: menuContext.kind,
            qrToken: menuContext.qrToken,
            tableName: menuContext.tableName,
          );
    return widget.builder(context, session);
  }
}
