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

  group('visibleShortcuts', () {
    List<String> shortcutNames(AccessProfile access) => [for (final s in visibleShortcuts(access)) s.name];

    test('nothing shows until the permissions are known', () {
      expect(visibleShortcuts(AccessProfile.none), isEmpty);
    });

    test('an owner sees every shortcut', () {
      expect(
        shortcutNames(AccessProfile.forRole('owner')),
        equals(['newOrder', 'deliveries', 'reservations', 'customers', 'offers', 'reports', 'team']),
      );
    });

    test('a waiter sees only what the role allows', () {
      final names = shortcutNames(AccessProfile.forRole('waiter'));
      expect(names, contains('newOrder'));
      expect(names, contains('reservations'));
      expect(names, isNot(contains('reports')));
      expect(names, isNot(contains('team')));
      expect(names, isNot(contains('offers')));
    });

    test('a custom role gets exactly the shortcuts of its keys', () {
      expect(shortcutNames(custom([Perm.reportsView])), equals(['reports']));
      expect(shortcutNames(custom([Perm.staffManage, Perm.discountApprove])), equals(['offers', 'team']));
    });

    test('every shortcut has a label and a path that starts with a slash', () {
      for (final s in ShellShortcut.values) {
        expect(s.label, isNotEmpty);
        expect(s.path.startsWith('/'), isTrue);
      }
    });
  });

  group('railAccess', () {
    test('uses the role when the access lookup failed', () {
      final access = railAccess(AccessProfile.none, failed: true, role: 'owner');
      expect(visibleShortcuts(access), equals(ShellShortcut.values));
    });

    test('stays empty while loading, or when the role is unknown', () {
      expect(visibleShortcuts(railAccess(AccessProfile.none, failed: false, role: 'owner')), isEmpty);
      expect(visibleShortcuts(railAccess(AccessProfile.none, failed: true)), isEmpty);
    });

    test('never replaces a profile the database returned', () {
      final known = custom([Perm.reportsView]);
      expect(railAccess(known, failed: true, role: 'owner'), same(known));
    });
  });

  group('activeShortcut', () {
    test('matches the page and the pages under it', () {
      expect(activeShortcut('/orders/new'), equals(ShellShortcut.newOrder));
      expect(activeShortcut('/orders/new?type=takeaway'), equals(ShellShortcut.newOrder));
      expect(activeShortcut('/orders/delivery'), equals(ShellShortcut.deliveries));
      expect(activeShortcut('/orders/delivery/riders'), equals(ShellShortcut.deliveries));
      expect(activeShortcut('/more/offers/new'), equals(ShellShortcut.offers));
      expect(activeShortcut('/more/reports/sales'), equals(ShellShortcut.reports));
      expect(activeShortcut('/tables/reservations/abc'), equals(ShellShortcut.reservations));
      expect(activeShortcut('/more/staff/invite'), equals(ShellShortcut.team));
    });

    test('is null on the plain tabs and on look-alike paths', () {
      expect(activeShortcut('/home'), isNull);
      expect(activeShortcut('/orders'), isNull);
      expect(activeShortcut('/orders/123'), isNull);
      expect(activeShortcut('/more/offers-archive'), isNull);
    });
  });

  group('initialsOf', () {
    test('uses the first letters of the first two words', () {
      expect(initialsOf('Rahim Uddin Ahmed', 'a@b.com'), equals('RU'));
      expect(initialsOf('  karim  ', null), equals('K'));
    });

    test('falls back to the email, then to a question mark', () {
      expect(initialsOf(null, 'owner@cafe.com'), equals('O'));
      expect(initialsOf('   ', ''), equals('?'));
      expect(initialsOf(null, null), equals('?'));
    });
  });
}
