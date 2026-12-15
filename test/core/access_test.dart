import 'package:ez_menu/core/logic/access.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('catalog', () {
    test('has the 16 keys of the database, once each', () {
      expect(Perm.all.length, equals(16));
      expect(Perm.all.toSet().length, equals(16));
    });

    test('every key has a label, a description and a place in the matrix', () {
      final grouped = [for (final g in Perm.groups) ...g.keys];
      expect(grouped.toSet(), equals(Perm.all.toSet()));
      expect(grouped.length, equals(16));
      for (final key in Perm.all) {
        expect(Perm.label(key), isNot(equals(key)));
        expect(Perm.description(key), isNotEmpty);
      }
    });

    test('clean keeps known keys in catalog order without repeats', () {
      expect(
        Perm.clean(['reports.view', 'nope', 'orders.operate', 'reports.view']),
        equals(['orders.operate', 'reports.view']),
      );
      expect(Perm.clean(const <String>[]), isEmpty);
    });
  });

  group('role defaults', () {
    test('owner and admin have everything', () {
      expect(roleDefaultPermissions('owner'), equals(Perm.all.toSet()));
      expect(roleDefaultPermissions('admin'), equals(Perm.all.toSet()));
    });

    test('manager has everything except business and staff', () {
      final expected = Perm.all.toSet()..remove(Perm.businessManage)..remove(Perm.staffManage);
      expect(roleDefaultPermissions('manager'), equals(expected));
    });

    test('cashier works orders, payments, tables and deliveries', () {
      expect(
        roleDefaultPermissions('cashier'),
        equals({
          Perm.ordersOperate,
          Perm.ordersCreate,
          Perm.ordersPayment,
          Perm.ordersCancel,
          Perm.tablesOperate,
          Perm.deliveryManage,
          Perm.customersContact,
        }),
      );
    });

    test('waiter takes orders and runs tables but takes no payments', () {
      final p = roleDefaultPermissions('waiter');
      expect(p.contains(Perm.ordersCreate), isTrue);
      expect(p.contains(Perm.tablesOperate), isTrue);
      expect(p.contains(Perm.ordersPayment), isFalse);
      expect(p.contains(Perm.kitchenOperate), isFalse);
    });

    test('kitchen works the kitchen display and the sold out switch only', () {
      expect(
        roleDefaultPermissions('kitchen'),
        equals({Perm.ordersOperate, Perm.kitchenOperate, Perm.menuAvailability}),
      );
    });

    test('an unknown role has nothing', () {
      expect(roleDefaultPermissions('guest'), isEmpty);
      expect(roleDefaultPermissions(null), isEmpty);
    });
  });

  group('AccessProfile', () {
    test('nobody known has no access', () {
      const p = AccessProfile.none;
      expect(p.active, isFalse);
      expect(p.has(Perm.ordersOperate), isFalse);
      expect(p.roleLabel, equals('Member'));
    });

    test('reads the answer of get_my_access', () {
      final p = AccessProfile.fromJson({
        'active': true,
        'role': 'waiter',
        'custom_role_id': 'r1',
        'role_name': 'Floor lead',
        'permissions': ['orders.operate', 'tables.operate', 'made.up'],
        'branch_ids': ['b1'],
        'is_owner': false,
        'pin_set': true,
      });
      expect(p.active, isTrue);
      expect(p.roleLabel, equals('Floor lead'));
      expect(p.has(Perm.tablesOperate), isTrue);
      expect(p.has(Perm.ordersPayment), isFalse);
      expect(p.permissions.length, equals(2));
      expect(p.pinSet, isTrue);
      expect(p.isBranchRestricted, isTrue);
      expect(p.allowsBranch('b1'), isTrue);
      expect(p.allowsBranch('b2'), isFalse);
    });

    test('an inactive or unreadable answer gives no access', () {
      expect(AccessProfile.fromJson({'active': false}).active, isFalse);
      expect(AccessProfile.fromJson(null).active, isFalse);
      expect(AccessProfile.fromJson('x').active, isFalse);
    });

    test('the owner can always do everything', () {
      final p = AccessProfile.fromJson({
        'active': true,
        'role': 'owner',
        'permissions': <String>[],
        'is_owner': true,
      });
      expect(p.has(Perm.staffManage), isTrue);
      expect(p.has(Perm.ordersRefund), isTrue);
      expect(p.allowsBranch('anything'), isTrue);
    });

    test('no branch list means every branch', () {
      final p = AccessProfile.forRole('cashier');
      expect(p.isBranchRestricted, isFalse);
      expect(p.allowsBranch('b9'), isTrue);
      expect(p.roleLabel, equals('Cashier'));
    });

    test('hasAny needs one of the keys', () {
      final p = AccessProfile.forRole('kitchen');
      expect(p.hasAny([Perm.ordersPayment, Perm.kitchenOperate]), isTrue);
      expect(p.hasAny([Perm.ordersPayment, Perm.ordersRefund]), isFalse);
    });
  });
}
