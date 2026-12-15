/// Who may do what, in the way the database decides it.
///
/// This mirrors `permission_catalog()`, `role_default_permissions()` and
/// `get_my_access()`. The database enforces every rule; the app only uses this
/// to hide buttons and screens that would be refused. Pure Dart, unit tested.
library;

/// The 16 permission keys. The strings are the ones stored in the database.
class Perm {
  const Perm._();

  static const String ordersOperate = 'orders.operate';
  static const String ordersCreate = 'orders.create';
  static const String ordersPayment = 'orders.payment';
  static const String ordersCancel = 'orders.cancel';
  static const String ordersRefund = 'orders.refund';
  static const String tablesOperate = 'tables.operate';
  static const String kitchenOperate = 'kitchen.operate';
  static const String deliveryManage = 'delivery.manage';
  static const String menuAvailability = 'menu.availability';
  static const String menuPriceEdit = 'menu.price_edit';
  static const String operationsManage = 'operations.manage';
  static const String businessManage = 'business.manage';
  static const String staffManage = 'staff.manage';
  static const String reportsView = 'reports.view';
  static const String customersContact = 'customers.contact';
  static const String discountApprove = 'discount.approve';

  /// Every key, in the order the database lists them.
  static const List<String> all = [
    ordersOperate,
    ordersCreate,
    ordersPayment,
    ordersCancel,
    ordersRefund,
    tablesOperate,
    kitchenOperate,
    deliveryManage,
    menuAvailability,
    menuPriceEdit,
    operationsManage,
    businessManage,
    staffManage,
    reportsView,
    customersContact,
    discountApprove,
  ];

  /// A short name for lists and the permission matrix.
  static String label(String key) {
    switch (key) {
      case ordersOperate:
        return 'Work orders';
      case ordersCreate:
        return 'Take orders';
      case ordersPayment:
        return 'Take payments';
      case ordersCancel:
        return 'Cancel orders';
      case ordersRefund:
        return 'Give refunds';
      case tablesOperate:
        return 'Run tables';
      case kitchenOperate:
        return 'Work the kitchen display';
      case deliveryManage:
        return 'Manage deliveries';
      case menuAvailability:
        return 'Mark dishes sold out';
      case menuPriceEdit:
        return 'Change prices';
      case operationsManage:
        return 'Manage menu and floor';
      case businessManage:
        return 'Manage the business';
      case staffManage:
        return 'Manage staff';
      case reportsView:
        return 'See reports';
      case customersContact:
        return 'See customer contacts';
      case discountApprove:
        return 'Approve discounts';
    }
    return key;
  }

  /// One line that says what the permission lets a person do.
  static String description(String key) {
    switch (key) {
      case ordersOperate:
        return 'Accept orders and move them through preparing, ready and served.';
      case ordersCreate:
        return 'Take orders for guests at a table, at the counter or by phone.';
      case ordersPayment:
        return 'Collect payments and correct the items of an order.';
      case ordersCancel:
        return 'Decline or cancel orders.';
      case ordersRefund:
        return 'Give money back to a customer.';
      case tablesOperate:
        return 'Seat guests, move or merge tables, split bills and clear tables.';
      case kitchenOperate:
        return 'Use the kitchen display and set the status of each dish.';
      case deliveryManage:
        return 'Choose riders and send delivery orders out.';
      case menuAvailability:
        return 'Switch dishes between available and sold out.';
      case menuPriceEdit:
        return 'Change the price of dishes and options.';
      case operationsManage:
        return 'Menu, opening hours, floors, tables and QR codes.';
      case businessManage:
        return 'Restaurant profile, branches, branding and order settings.';
      case staffManage:
        return 'Invite staff and set their roles and permissions.';
      case reportsView:
        return 'Sales numbers, reports and staff performance.';
      case customersContact:
        return 'See customer phone numbers and delivery addresses.';
      case discountApprove:
        return 'Approve discounts when promotions are used.';
    }
    return '';
  }

  /// The matrix groups, in the order a person thinks about them.
  static const List<PermissionGroup> groups = [
    PermissionGroup('Orders', [
      ordersOperate,
      ordersCreate,
      ordersPayment,
      ordersCancel,
      ordersRefund,
      discountApprove,
    ]),
    PermissionGroup('Floor and kitchen', [
      tablesOperate,
      kitchenOperate,
      deliveryManage,
      menuAvailability,
    ]),
    PermissionGroup('Menu and business', [
      menuPriceEdit,
      operationsManage,
      businessManage,
    ]),
    PermissionGroup('People and data', [
      staffManage,
      reportsView,
      customersContact,
    ]),
  ];

  static bool isKnown(String key) => all.contains(key);

  /// Keeps only known keys, in catalog order, without repeats.
  static List<String> clean(Iterable<String> keys) {
    final wanted = keys.toSet();
    return [
      for (final key in all)
        if (wanted.contains(key)) key,
    ];
  }
}

class PermissionGroup {
  const PermissionGroup(this.title, this.keys);
  final String title;
  final List<String> keys;
}

/// What each built-in role may do (`role_default_permissions`). The owner can
/// always do everything.
Set<String> roleDefaultPermissions(String? role) {
  switch (role) {
    case 'owner':
    case 'admin':
      return Perm.all.toSet();
    case 'manager':
      return {
        Perm.ordersOperate,
        Perm.ordersCreate,
        Perm.ordersPayment,
        Perm.ordersCancel,
        Perm.ordersRefund,
        Perm.tablesOperate,
        Perm.kitchenOperate,
        Perm.deliveryManage,
        Perm.menuAvailability,
        Perm.menuPriceEdit,
        Perm.operationsManage,
        Perm.reportsView,
        Perm.customersContact,
        Perm.discountApprove,
      };
    case 'cashier':
      return {
        Perm.ordersOperate,
        Perm.ordersCreate,
        Perm.ordersPayment,
        Perm.ordersCancel,
        Perm.tablesOperate,
        Perm.deliveryManage,
        Perm.customersContact,
      };
    case 'waiter':
      return {
        Perm.ordersOperate,
        Perm.ordersCreate,
        Perm.tablesOperate,
        Perm.customersContact,
      };
    case 'kitchen':
      return {Perm.ordersOperate, Perm.kitchenOperate, Perm.menuAvailability};
  }
  return <String>{};
}

/// The signed-in person's access to one business (`get_my_access`).
class AccessProfile {
  const AccessProfile({
    this.active = false,
    this.role,
    this.customRoleId,
    this.roleName,
    this.permissions = const <String>{},
    this.branchIds = const <String>[],
    this.isOwner = false,
    this.pinSet = false,
  });

  /// Nobody is known yet, or the person is not an active member.
  static const AccessProfile none = AccessProfile();

  final bool active;

  /// The built-in role: owner, admin, manager, cashier, waiter or kitchen.
  final String? role;
  final String? customRoleId;

  /// The name of the custom role, when the person has one.
  final String? roleName;
  final Set<String> permissions;

  /// The branches the person may work in. Empty means every branch.
  final List<String> branchIds;
  final bool isOwner;
  final bool pinSet;

  /// A profile from the built-in role alone (used before the database answers
  /// and in tests).
  factory AccessProfile.forRole(String role, {List<String> branchIds = const []}) {
    return AccessProfile(
      active: true,
      role: role,
      permissions: role == 'owner' ? Perm.all.toSet() : roleDefaultPermissions(role),
      branchIds: branchIds,
      isOwner: role == 'owner',
    );
  }

  factory AccessProfile.fromJson(Object? data) {
    if (data is! Map) return none;
    final map = Map<String, dynamic>.from(data);
    if (map['active'] != true) return none;
    final perms = map['permissions'];
    final branches = map['branch_ids'];
    return AccessProfile(
      active: true,
      role: map['role'] is String ? map['role'] as String : null,
      customRoleId: map['custom_role_id'] is String ? map['custom_role_id'] as String : null,
      roleName: map['role_name'] is String ? map['role_name'] as String : null,
      permissions: perms is List
          ? {for (final p in perms) if (p is String && Perm.isKnown(p)) p}
          : const <String>{},
      branchIds: branches is List
          ? [for (final b in branches) if (b is String) b]
          : const <String>[],
      isOwner: map['is_owner'] == true,
      pinSet: map['pin_set'] == true,
    );
  }

  bool has(String permission) => active && (isOwner || permissions.contains(permission));

  bool hasAny(Iterable<String> keys) => keys.any(has);

  /// True when the person is limited to some branches.
  bool get isBranchRestricted => branchIds.isNotEmpty;

  /// An empty list means every branch.
  bool allowsBranch(String branchId) => branchIds.isEmpty || branchIds.contains(branchId);

  /// What to show next to the person's name: the custom role, else the built-in one.
  String get roleLabel {
    final name = roleName;
    if (name != null && name.isNotEmpty) return name;
    switch (role) {
      case 'owner':
        return 'Owner';
      case 'admin':
        return 'Admin';
      case 'manager':
        return 'Manager';
      case 'cashier':
        return 'Cashier';
      case 'waiter':
        return 'Waiter';
      case 'kitchen':
        return 'Kitchen staff';
    }
    return 'Member';
  }
}
