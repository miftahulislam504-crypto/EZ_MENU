import '../../core/logic/access.dart';

/// Who may do what with orders and order settings.
///
/// This mirrors the database helpers (`can_operate_orders`,
/// `can_take_payments`, `can_cancel_orders`, `can_refund_orders`,
/// `can_manage_operations`, `can_manage_business`). The database is what
/// enforces them; the app uses this only to hide buttons that would be refused.
///
/// With an [AccessProfile] (Phase 3) the answers follow the person's
/// permissions, so a custom role changes what the app offers. With only a role
/// (the profile has not loaded yet) the built-in defaults apply.
class MemberRole {
  const MemberRole._();

  static const String owner = 'owner';
  static const String admin = 'admin';
  static const String manager = 'manager';
  static const String cashier = 'cashier';
  static const String waiter = 'waiter';
  static const String kitchen = 'kitchen';

  static const List<String> all = [owner, admin, manager, cashier, waiter, kitchen];

  static String label(String? role) {
    switch (role) {
      case owner:
        return 'Owner';
      case admin:
        return 'Admin';
      case manager:
        return 'Manager';
      case cashier:
        return 'Cashier';
      case waiter:
        return 'Waiter';
      case kitchen:
        return 'Kitchen staff';
    }
    return 'Member';
  }
}

class OrderPermissions {
  const OrderPermissions(this.role, {this.access});

  /// Nobody is known yet (still loading, or not a member): nothing is offered.
  static const OrderPermissions none = OrderPermissions(null);

  final String? role;

  /// The person's permissions from the database, when they are known.
  final AccessProfile? access;

  bool _in(List<String> roles) => role != null && roles.contains(role);

  /// A permission when the profile is known, otherwise the built-in roles that
  /// have it by default.
  bool _can(String permission, List<String> defaultRoles) {
    final profile = access;
    if (profile != null && profile.active) return profile.has(permission);
    return _in(defaultRoles);
  }

  bool get known => role != null || (access?.active ?? false);

  /// See orders and move them along (accept, prepare, ready, served).
  bool get canOperate => _can(Perm.ordersOperate, MemberRole.all);

  /// Collect a payment and correct the items of an order.
  bool get canTakePayments => _can(
        Perm.ordersPayment,
        const [MemberRole.owner, MemberRole.admin, MemberRole.manager, MemberRole.cashier],
      );

  /// Decline or cancel an order.
  bool get canCancel => _can(
        Perm.ordersCancel,
        const [MemberRole.owner, MemberRole.admin, MemberRole.manager, MemberRole.cashier],
      );

  bool get canEditItems => canTakePayments;

  /// Take an order for a guest (table, counter or phone).
  bool get canCreateOrders => _can(
        Perm.ordersCreate,
        const [
          MemberRole.owner,
          MemberRole.admin,
          MemberRole.manager,
          MemberRole.cashier,
          MemberRole.waiter,
        ],
      );

  /// Sales, average order and money collected on Home. Waiters and kitchen
  /// staff see the work (counts, best sellers, latest orders) but not takings.
  /// This only decides what the app shows; the database lets every member read
  /// the orders of their business.
  bool get canSeeSales {
    final profile = access;
    if (profile != null && profile.active) {
      return profile.has(Perm.reportsView) || profile.has(Perm.ordersPayment);
    }
    return canTakePayments;
  }

  /// Give money back.
  bool get canRefund => _can(
        Perm.ordersRefund,
        const [MemberRole.owner, MemberRole.admin, MemberRole.manager],
      );

  /// Phone numbers and addresses of customers.
  bool get canContactCustomer => _can(
        Perm.customersContact,
        const [
          MemberRole.owner,
          MemberRole.admin,
          MemberRole.manager,
          MemberRole.cashier,
          MemberRole.waiter,
        ],
      );

  /// Order rules, payment methods, the payment gateway and delivery rules
  /// (they live in `order_settings`, which only owners and admins may change).
  bool get canManageSettings =>
      _can(Perm.businessManage, const [MemberRole.owner, MemberRole.admin]);

  /// Delivery zones (menu, tables and zones are for managers and above).
  bool get canManageZones => _can(
        Perm.operationsManage,
        const [MemberRole.owner, MemberRole.admin, MemberRole.manager],
      );

  // ---- Phase 3 ------------------------------------------------------------------------------

  /// Seat guests, move or merge tables, split bills and clear tables.
  bool get canRunTables => _can(
        Perm.tablesOperate,
        const [
          MemberRole.owner,
          MemberRole.admin,
          MemberRole.manager,
          MemberRole.cashier,
          MemberRole.waiter,
        ],
      );

  /// Work the kitchen display and set the status of each dish.
  bool get canWorkKitchen => _can(
        Perm.kitchenOperate,
        const [MemberRole.owner, MemberRole.admin, MemberRole.manager, MemberRole.kitchen],
      );

  /// Choose riders and send delivery orders out.
  bool get canManageDelivery => _can(
        Perm.deliveryManage,
        const [MemberRole.owner, MemberRole.admin, MemberRole.manager, MemberRole.cashier],
      );

  /// Mark dishes sold out or available.
  bool get canSetAvailability => _can(
        Perm.menuAvailability,
        const [MemberRole.owner, MemberRole.admin, MemberRole.manager, MemberRole.kitchen],
      );

  /// Change prices.
  bool get canEditPrices => _can(
        Perm.menuPriceEdit,
        const [MemberRole.owner, MemberRole.admin, MemberRole.manager],
      );

  /// Invite staff and set roles and permissions.
  bool get canManageStaff =>
      _can(Perm.staffManage, const [MemberRole.owner, MemberRole.admin]);

  /// Sales numbers, reports and staff performance.
  bool get canViewReports => _can(
        Perm.reportsView,
        const [MemberRole.owner, MemberRole.admin, MemberRole.manager],
      );

  // ---- Phase 4 ------------------------------------------------------------------------------

  /// Give a discount of the restaurant's own on an order, and adjust a
  /// customer's points (the database checks `discount.approve`).
  bool get canDiscount => _can(
        Perm.discountApprove,
        const [MemberRole.owner, MemberRole.admin, MemberRole.manager],
      );
}
