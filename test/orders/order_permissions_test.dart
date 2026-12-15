import 'package:ez_menu/core/logic/access.dart';
import 'package:ez_menu/features/orders/order_permissions.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('nobody is known: nothing is offered', () {
    const p = OrderPermissions.none;
    expect(p.known, isFalse);
    expect(p.canOperate, isFalse);
    expect(p.canTakePayments, isFalse);
    expect(p.canCancel, isFalse);
    expect(p.canEditItems, isFalse);
    expect(p.canRefund, isFalse);
    expect(p.canContactCustomer, isFalse);
    expect(p.canManageSettings, isFalse);
    expect(p.canManageZones, isFalse);
  });

  test('unknown role gets nothing', () {
    const p = OrderPermissions('guest');
    expect(p.known, isTrue);
    expect(p.canOperate, isFalse);
  });

  test('every member can work orders', () {
    for (final role in MemberRole.all) {
      expect(OrderPermissions(role).canOperate, isTrue, reason: role);
    }
  });

  test('kitchen staff only move orders along', () {
    const p = OrderPermissions(MemberRole.kitchen);
    expect(p.canOperate, isTrue);
    expect(p.canTakePayments, isFalse);
    expect(p.canCancel, isFalse);
    expect(p.canEditItems, isFalse);
    expect(p.canRefund, isFalse);
    expect(p.canContactCustomer, isFalse);
  });

  test('waiters see customers but do not touch money or cancel', () {
    const p = OrderPermissions(MemberRole.waiter);
    expect(p.canContactCustomer, isTrue);
    expect(p.canTakePayments, isFalse);
    expect(p.canCancel, isFalse);
    expect(p.canRefund, isFalse);
  });

  test('cashiers take payments, edit and cancel, but cannot refund', () {
    const p = OrderPermissions(MemberRole.cashier);
    expect(p.canTakePayments, isTrue);
    expect(p.canEditItems, isTrue);
    expect(p.canCancel, isTrue);
    expect(p.canRefund, isFalse);
    expect(p.canManageSettings, isFalse);
    expect(p.canManageZones, isFalse);
  });

  test('managers refund and manage zones but not the rules', () {
    const p = OrderPermissions(MemberRole.manager);
    expect(p.canRefund, isTrue);
    expect(p.canManageZones, isTrue);
    expect(p.canManageSettings, isFalse);
  });

  test('owners and admins can do everything', () {
    for (final role in [MemberRole.owner, MemberRole.admin]) {
      final p = OrderPermissions(role);
      expect(p.canRefund, isTrue, reason: role);
      expect(p.canManageSettings, isTrue, reason: role);
      expect(p.canManageZones, isTrue, reason: role);
      expect(p.canCancel, isTrue, reason: role);
    }
  });

  test('only owners, admins and managers give discounts by default', () {
    for (final role in [MemberRole.owner, MemberRole.admin, MemberRole.manager]) {
      expect(OrderPermissions(role).canDiscount, isTrue, reason: role);
    }
    for (final role in [MemberRole.cashier, MemberRole.waiter, MemberRole.kitchen]) {
      expect(OrderPermissions(role).canDiscount, isFalse, reason: role);
    }
    expect(OrderPermissions.none.canDiscount, isFalse);
  });

  test('role labels', () {
    expect(MemberRole.label('owner'), 'Owner');
    expect(MemberRole.label('kitchen'), 'Kitchen staff');
    expect(MemberRole.label(null), 'Member');
    for (final role in MemberRole.all) {
      expect(MemberRole.label(role), isNot('Member'));
    }
  });

  permissionAwareTests();
}

void permissionAwareTests() {
  group('with the permissions of the database', () {
    OrderPermissions of(String role, {Iterable<String>? keys}) => OrderPermissions(
          role,
          access: keys == null
              ? AccessProfile.forRole(role)
              : AccessProfile(active: true, role: role, permissions: keys.toSet()),
        );

    test('a built-in role gives the same answers as before', () {
      final cashier = of('cashier');
      expect(cashier.canTakePayments, isTrue);
      expect(cashier.canRefund, isFalse);
      expect(cashier.canManageSettings, isFalse);
      expect(cashier.canSeeSales, isTrue);
      expect(of('waiter').canTakePayments, isFalse);
      expect(of('waiter').canContactCustomer, isTrue);
      expect(of('kitchen').canContactCustomer, isFalse);
      expect(of('manager').canManageZones, isTrue);
      expect(of('manager').canManageSettings, isFalse);
    });

    test('a custom role follows its own permissions', () {
      final lead = of('waiter', keys: [Perm.ordersOperate, Perm.ordersPayment, Perm.ordersRefund]);
      expect(lead.canTakePayments, isTrue);
      expect(lead.canRefund, isTrue);
      expect(lead.canCancel, isFalse);
      expect(lead.canRunTables, isFalse);
      expect(lead.canContactCustomer, isFalse);
    });

    test('phase 3 abilities come from the matching permission', () {
      final p = of('kitchen', keys: [Perm.kitchenOperate, Perm.menuAvailability, Perm.tablesOperate]);
      expect(p.canWorkKitchen, isTrue);
      expect(p.canSetAvailability, isTrue);
      expect(p.canRunTables, isTrue);
      expect(p.canManageDelivery, isFalse);
      expect(p.canManageStaff, isFalse);
      expect(p.canViewReports, isFalse);
      expect(p.canCreateOrders, isFalse);
    });

    test('sales are shown to people who may see reports or take payments', () {
      expect(of('waiter', keys: [Perm.reportsView]).canSeeSales, isTrue);
      expect(of('waiter', keys: [Perm.ordersPayment]).canSeeSales, isTrue);
      expect(of('waiter', keys: [Perm.ordersOperate]).canSeeSales, isFalse);
    });

    test('the discount permission can be given to or taken from any role', () {
      expect(of('cashier', keys: [Perm.ordersOperate, Perm.discountApprove]).canDiscount, isTrue);
      expect(of('manager', keys: [Perm.ordersOperate]).canDiscount, isFalse);
      expect(of('manager').canDiscount, isTrue);
      expect(of('cashier').canDiscount, isFalse);
    });

    test('the owner can do everything', () {
      final owner = OrderPermissions('owner', access: AccessProfile.forRole('owner'));
      expect(owner.canManageStaff, isTrue);
      expect(owner.canRefund, isTrue);
      expect(owner.canWorkKitchen, isTrue);
    });

    test('before the profile loads the built-in role decides', () {
      const p = OrderPermissions('waiter');
      expect(p.canRunTables, isTrue);
      expect(p.canWorkKitchen, isFalse);
      expect(p.canManageStaff, isFalse);
      expect(const OrderPermissions('kitchen').canSetAvailability, isTrue);
    });

    test('an inactive profile falls back to the role, then to nothing', () {
      const p = OrderPermissions(null, access: AccessProfile.none);
      expect(p.known, isFalse);
      expect(p.canOperate, isFalse);
      expect(p.canRunTables, isFalse);
    });
  });
}
