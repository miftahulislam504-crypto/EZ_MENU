import '../../app/routes.dart';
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

/// Quick links in the slim rail beside the content on wide screens. They go to
/// places that are used often but are not a tab of their own.
enum ShellShortcut {
  newOrder('New order', AppRoutes.orderNew),
  deliveries('Deliveries', AppRoutes.delivery),
  reservations('Reservations', AppRoutes.reservations),
  customers('Customers', AppRoutes.customers),
  offers('Offers', AppRoutes.offers),
  reports('Reports', AppRoutes.reports),
  team('Team', AppRoutes.staff);

  const ShellShortcut(this.label, this.path);
  final String label;
  final String path;
}

/// The shortcuts this person may use, in rail order. Nothing is shown until the
/// permissions are known, so the rail does not flash links that then vanish.
List<ShellShortcut> visibleShortcuts(AccessProfile access) {
  if (!access.active) return const <ShellShortcut>[];
  return [
    if (access.has(Perm.ordersCreate)) ShellShortcut.newOrder,
    if (access.hasAny(const [Perm.deliveryManage, Perm.ordersOperate])) ShellShortcut.deliveries,
    if (access.has(Perm.tablesOperate)) ShellShortcut.reservations,
    if (access.has(Perm.customersContact)) ShellShortcut.customers,
    if (access.has(Perm.discountApprove)) ShellShortcut.offers,
    if (access.has(Perm.reportsView)) ShellShortcut.reports,
    if (access.has(Perm.staffManage)) ShellShortcut.team,
  ];
}

/// The access the rail is built from. When `get_my_access` fails (for example
/// a database that is missing a migration) the built-in role stands in, as it
/// already does for the order buttons, so the rail does not end up empty.
AccessProfile railAccess(AccessProfile access, {required bool failed, String? role}) {
  if (access.active || !failed || role == null) return access;
  return AccessProfile.forRole(role);
}

/// The shortcut whose page [location] is on or under, if any. The longest
/// matching path wins.
ShellShortcut? activeShortcut(String location) {
  final path = Uri.tryParse(location)?.path ?? location;
  ShellShortcut? best;
  for (final shortcut in ShellShortcut.values) {
    final matches = path == shortcut.path || path.startsWith('${shortcut.path}/');
    if (matches && (best == null || shortcut.path.length > best.path.length)) best = shortcut;
  }
  return best;
}

/// Up to two capital letters for the avatar: the first letters of the first two
/// words of the name, else the first letter of the email, else `?`.
String initialsOf(String? name, String? email) {
  final words = (name ?? '').trim().split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
  if (words.isNotEmpty) {
    final first = String.fromCharCode(words.first.runes.first);
    final second = words.length > 1 ? String.fromCharCode(words[1].runes.first) : '';
    return (first + second).toUpperCase();
  }
  final mail = (email ?? '').trim();
  if (mail.isNotEmpty) return String.fromCharCode(mail.runes.first).toUpperCase();
  return '?';
}
