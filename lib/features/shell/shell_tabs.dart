import '../../core/logic/access.dart';

/// The places the navigation bar can lead to. Pure Dart so the rules are
/// tested without a device.
enum ShellTab {
  home('Home'),
  orders('Orders'),
  kitchen('Kitchen'),
  tables('Tables'),
  menu('Menu'),
  qr('QR codes'),
  more('More');

  const ShellTab(this.label);
  final String label;

  /// The index of the matching branch in the router's `StatefulShellRoute`.
  /// Phase 1 and 2 branches keep their indexes; Phase 3 adds kitchen and tables
  /// at the end so nothing moves.
  int get branchIndex {
    switch (this) {
      case ShellTab.home:
        return 0;
      case ShellTab.orders:
        return 1;
      case ShellTab.menu:
        return 2;
      case ShellTab.qr:
        return 3;
      case ShellTab.more:
        return 4;
      case ShellTab.kitchen:
        return 5;
      case ShellTab.tables:
        return 6;
    }
  }

  static ShellTab? fromBranchIndex(int index) {
    for (final tab in ShellTab.values) {
      if (tab.branchIndex == index) return tab;
    }
    return null;
  }
}

/// The most tabs a phone shows at the bottom.
const int maxCompactTabs = 5;

/// The tabs this person sees, in display order.
///
/// Home and More are always there. The rest follow permissions, so a waiter
/// sees Tables, a cook sees Kitchen, and a custom role gets what it was given.
/// On a phone only [maxCompactTabs] fit: QR codes go first, then Kitchen, then
/// Menu (all three stay reachable from More). Wide screens show every tab.
///
/// Until the person's permissions are known the Phase 2 tabs are shown, so the
/// bar does not jump when the answer arrives.
List<ShellTab> visibleTabs(AccessProfile access, {required bool wide}) {
  if (!access.active) {
    return const [ShellTab.home, ShellTab.orders, ShellTab.menu, ShellTab.qr, ShellTab.more];
  }
  final tabs = <ShellTab>[
    ShellTab.home,
    if (access.hasAny(const [Perm.ordersOperate, Perm.ordersCreate])) ShellTab.orders,
    if (access.has(Perm.kitchenOperate)) ShellTab.kitchen,
    if (access.has(Perm.tablesOperate)) ShellTab.tables,
    if (access.has(Perm.operationsManage)) ShellTab.menu,
    if (access.has(Perm.operationsManage)) ShellTab.qr,
    ShellTab.more,
  ];
  if (wide) return tabs;
  for (final drop in const [ShellTab.qr, ShellTab.kitchen, ShellTab.menu]) {
    if (tabs.length <= maxCompactTabs) break;
    tabs.remove(drop);
  }
  return tabs;
}

/// Which tab to highlight for the current router branch. A branch that has no
/// tab on this device (QR codes on a phone) highlights More, where it is found.
int selectedTabPosition(List<ShellTab> tabs, int currentBranchIndex) {
  final current = ShellTab.fromBranchIndex(currentBranchIndex);
  final position = current == null ? -1 : tabs.indexOf(current);
  if (position >= 0) return position;
  final more = tabs.indexOf(ShellTab.more);
  return more >= 0 ? more : 0;
}
