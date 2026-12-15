import 'cart_controller.dart';
import 'order_models.dart';

/// What the customer menu needs to take orders: what the branch offers, the
/// cart, and where the customer is sitting (the table behind the QR code).
class OrderingSession {
  const OrderingSession({
    required this.branchId,
    required this.options,
    required this.cart,
    this.kind = 'menu',
    this.qrToken,
    this.tableName,
  });

  final String branchId;
  final OrderOptions options;
  final CartController cart;

  /// How the menu was opened: `menu` (a link), `takeaway` or `table`.
  final String kind;
  final String? qrToken;
  final String? tableName;

  bool get hasTable => kind == 'table' && qrToken != null && (tableName ?? '').trim().isNotEmpty;

  String get currency => options.currency;

  /// Order types the customer can pick here. Dine-in needs a table QR code.
  List<OrderType> get availableTypes => [
        for (final type in options.enabledTypes)
          if (type != OrderType.dineIn || hasTable) type,
      ];

  /// The type chosen first: the table's, the takeaway code's, else takeaway
  /// before delivery.
  OrderType? get defaultType {
    final types = availableTypes;
    if (types.isEmpty) return null;
    if (hasTable && types.contains(OrderType.dineIn)) return OrderType.dineIn;
    if (kind == 'takeaway' && types.contains(OrderType.takeaway)) return OrderType.takeaway;
    if (types.contains(OrderType.takeaway)) return OrderType.takeaway;
    return types.first;
  }

  /// Ordering is offered only when it is switched on and at least one type can
  /// be used from this entry point.
  bool get canOrder => options.enabled && availableTypes.isNotEmpty;
}
