import 'package:ez_menu/core/logic/access.dart';
import 'package:ez_menu/features/shell/shell_tabs.dart';
import 'package:flutter_test/flutter_test.dart';

List<String> names(List<ShellTab> tabs) => [for (final t in tabs) t.name];

AccessProfile custom(List<String> keys) =>
    AccessProfile(active: true, role: 'waiter', permissions: keys.toSet());

void main() {
  group('visibleTabs', () {
    test('the Phase 2 tabs show until permissions are known', () {
      expect(
        names(visibleTabs(AccessProfile.none, wide: false)),
        equals(['home', 'orders', 'menu', 'qr', 'more']),
      );
    });

    test('a waiter sees orders and tables', () {
      expect(
        names(visibleTabs(AccessProfile.forRole('waiter'), wide: false)),
        equals(['home', 'orders', 'tables', 'more']),
      );
    });

    test('a cashier sees orders and tables', () {
      expect(
        names(visibleTabs(AccessProfile.forRole('cashier'), wide: false)),
        equals(['home', 'orders', 'tables', 'more']),
      );
    });

    test('a cook sees the kitchen, not tables or the menu editor', () {
      expect(
        names(visibleTabs(AccessProfile.forRole('kitchen'), wide: false)),
        equals(['home', 'orders', 'kitchen', 'more']),
      );
    });

    test('an owner on a phone gets five tabs: QR codes and Kitchen move to More', () {
      final tabs = visibleTabs(AccessProfile.forRole('owner'), wide: false);
      expect(names(tabs), equals(['home', 'orders', 'tables', 'menu', 'more']));
      expect(tabs.length, equals(maxCompactTabs));
    });

    test('an owner on a wide screen sees everything', () {
      expect(
        names(visibleTabs(AccessProfile.forRole('owner'), wide: true)),
        equals(['home', 'orders', 'kitchen', 'tables', 'menu', 'qr', 'more']),
      );
    });

    test('a custom role gets what it was given', () {
      expect(
        names(visibleTabs(custom([Perm.kitchenOperate, Perm.tablesOperate]), wide: false)),
        equals(['home', 'kitchen', 'tables', 'more']),
      );
      expect(names(visibleTabs(custom(const []), wide: false)), equals(['home', 'more']));
    });

    test('a phone drops QR codes, then Kitchen, then Menu', () {
      final all = custom(Perm.all);
      expect(names(visibleTabs(all, wide: false)), equals(['home', 'orders', 'tables', 'menu', 'more']));
      final noOps = custom([Perm.ordersOperate, Perm.kitchenOperate, Perm.tablesOperate]);
      expect(names(visibleTabs(noOps, wide: false)), equals(['home', 'orders', 'kitchen', 'tables', 'more']));
    });
  });

  group('router branches', () {
    test('Phase 2 branches keep their index', () {
      expect(ShellTab.home.branchIndex, equals(0));
      expect(ShellTab.orders.branchIndex, equals(1));
      expect(ShellTab.menu.branchIndex, equals(2));
      expect(ShellTab.qr.branchIndex, equals(3));
      expect(ShellTab.more.branchIndex, equals(4));
    });

    test('every tab has its own branch', () {
      final indexes = [for (final t in ShellTab.values) t.branchIndex];
      expect(indexes.toSet().length, equals(ShellTab.values.length));
      for (final t in ShellTab.values) {
        expect(ShellTab.fromBranchIndex(t.branchIndex), equals(t));
      }
      expect(ShellTab.fromBranchIndex(99), isNull);
    });
  });

  group('selectedTabPosition', () {
    test('finds the tab of the current branch', () {
      final tabs = visibleTabs(AccessProfile.forRole('owner'), wide: false);
      expect(selectedTabPosition(tabs, ShellTab.tables.branchIndex), equals(tabs.indexOf(ShellTab.tables)));
      expect(selectedTabPosition(tabs, 0), equals(0));
    });

    test('a branch without a tab highlights More', () {
      final tabs = visibleTabs(AccessProfile.forRole('owner'), wide: false);
      expect(selectedTabPosition(tabs, ShellTab.qr.branchIndex), equals(tabs.indexOf(ShellTab.more)));
      expect(selectedTabPosition(tabs, ShellTab.kitchen.branchIndex), equals(tabs.indexOf(ShellTab.more)));
    });
  });
}
