import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/routes.dart';
import '../../core/session/session_providers.dart';
import '../../core/widgets/widgets.dart';
import '../kitchen/kitchen_providers.dart';
import '../orders/order_board_controller.dart';
import '../printing/print_agent.dart';
import '../tables/tables_providers.dart';
import 'branch_switcher.dart';
import 'shell_tabs.dart';

class _TabLook {
  const _TabLook(this.icon, this.selectedIcon);
  final IconData icon;
  final IconData selectedIcon;
}

const Map<ShellTab, _TabLook> _looks = {
  ShellTab.home: _TabLook(Icons.home_outlined, Icons.home_rounded),
  ShellTab.orders: _TabLook(Icons.receipt_long_outlined, Icons.receipt_long_rounded),
  ShellTab.kitchen: _TabLook(Icons.soup_kitchen_outlined, Icons.soup_kitchen_rounded),
  ShellTab.tables: _TabLook(Icons.table_restaurant_outlined, Icons.table_restaurant_rounded),
  ShellTab.menu: _TabLook(Icons.restaurant_menu_outlined, Icons.restaurant_menu_rounded),
  ShellTab.qr: _TabLook(Icons.qr_code_2_outlined, Icons.qr_code_2_rounded),
  ShellTab.more: _TabLook(Icons.grid_view_outlined, Icons.grid_view_rounded),
};

/// Router branch of the Orders tab, which carries the new-order badge.
const int _ordersTab = 1;

/// Navigation frame for the signed-in dashboard.
///
/// Phones get a bottom bar (hidden on nested screens so forms have room);
/// tablets and desktop get a side rail that stays visible.
///
/// The shell also keeps the live order board running, so the new-order sound
/// and the badge on the Orders tab work from every screen of the dashboard.
class AppShell extends ConsumerWidget {
  const AppShell({
    super.key,
    required this.navigationShell,
    required this.location,
  });

  final StatefulNavigationShell navigationShell;

  /// Current path, used to hide the bottom bar on nested screens.
  final String location;

  /// Opens the tab at [position] of the bar. The bar only lists the tabs this
  /// person may use, so the position is turned into a router branch first.
  void _select(List<ShellTab> tabs, int position) {
    final branch = tabs[position].branchIndex;
    navigationShell.goBranch(
      branch,
      initialLocation: branch == navigationShell.currentIndex,
    );
  }

  /// A tab icon. Orders shows the orders waiting to be accepted, Kitchen the
  /// dishes in the queue and Tables the guests who are waiting for someone.
  Widget _icon(ShellTab tab, bool selected, _Badges badges) {
    final look = _looks[tab]!;
    final icon = Icon(selected ? look.selectedIcon : look.icon);
    final count = badges.of(tab);
    if (count <= 0) return icon;
    return Badge(label: Text(count > 99 ? '99+' : '$count'), child: icon);
  }

  void _announce(BuildContext context, WidgetRef ref) {
    final board = ref.read(orderBoardProvider);
    final arrivals = board.lastArrivals;
    if (arrivals.isEmpty) return;
    // The board is already in front of the person.
    if (navigationShell.currentIndex == _ordersTab && location == AppRoutes.orders) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (messenger == null) return;
    final single = arrivals.length == 1 ? arrivals.first : null;
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          duration: const Duration(seconds: 8),
          content: Text(
            single == null ? '${arrivals.length} new orders' : 'New order #${single.orderNo}',
          ),
          action: SnackBarAction(
            label: 'View',
            onPressed: () {
              if (single != null) {
                context.push(AppRoutes.orderDetail(single.id));
              } else {
                navigationShell.goBranch(_ordersTab);
              }
            },
          ),
        ),
      );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final access = ref.watch(accessProfileProvider);
    // Keeps the print agent of this device running while the app is open.
    ref.watch(printAgentRunnerProvider);
    ref.listen<int>(orderBoardProvider.select((s) => s.arrivalSeq), (previous, next) {
      if (next > 0 && next != previous) _announce(context, ref);
    });
    final wide = !context.isCompact;
    final tabs = visibleTabs(access, wide: wide);
    // The kitchen and table counts are only worked out for people who have the
    // tab, so a cashier does not keep a table board open for nothing.
    final badges = _Badges(
      orders: ref.watch(orderBadgeProvider),
      kitchen: tabs.contains(ShellTab.kitchen) ? ref.watch(kitchenBadgeProvider) : 0,
      tables: tabs.contains(ShellTab.tables) ? ref.watch(tablesBadgeProvider) : 0,
    );
    final selected = selectedTabPosition(tabs, navigationShell.currentIndex);
    if (wide) return _wideLayout(context, tabs, selected, badges);
    return _compactLayout(context, tabs, selected, badges);
  }

  Widget _compactLayout(BuildContext context, List<ShellTab> tabs, int selected, _Badges badges) {
    final depth = Uri.tryParse(location)?.pathSegments.length ?? 1;
    final showBar = depth <= 1;
    return Scaffold(
      body: navigationShell,
      bottomNavigationBar: showBar
          ? NavigationBar(
              selectedIndex: selected,
              onDestinationSelected: (i) => _select(tabs, i),
              height: 68,
              labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
              destinations: [
                for (final tab in tabs)
                  NavigationDestination(
                    icon: _icon(tab, false, badges),
                    selectedIcon: _icon(tab, true, badges),
                    label: tab.label,
                  ),
              ],
            )
          : null,
    );
  }

  Widget _wideLayout(BuildContext context, List<ShellTab> tabs, int selected, _Badges badges) {
    final extended = context.isWide;
    return Scaffold(
      body: Row(
        children: [
          NavigationRail(
            extended: extended,
            minExtendedWidth: 232,
            selectedIndex: selected,
            onDestinationSelected: (i) => _select(tabs, i),
            backgroundColor: context.colors.surface,
            leading: Padding(
              padding: const EdgeInsets.fromLTRB(Sp.sm, Sp.lg, Sp.sm, Sp.lg),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const BrandMark(size: 36),
                      if (extended) ...[
                        const SizedBox(width: Sp.md),
                        Text('EZ Menu', style: context.textStyles.titleLarge),
                      ],
                    ],
                  ),
                  if (extended) ...[
                    const SizedBox(height: Sp.lg),
                    const SizedBox(
                      width: 200,
                      child: BranchSwitcher(expand: true),
                    ),
                  ],
                ],
              ),
            ),
            destinations: [
              for (final tab in tabs)
                NavigationRailDestination(
                  icon: _icon(tab, false, badges),
                  selectedIcon: _icon(tab, true, badges),
                  label: Text(tab.label),
                  padding: const EdgeInsets.symmetric(vertical: 2),
                ),
            ],
          ),
          VerticalDivider(width: 1, color: context.palette.line),
          Expanded(child: navigationShell),
        ],
      ),
    );
  }
}

/// The counts shown on the tabs.
class _Badges {
  const _Badges({required this.orders, required this.kitchen, required this.tables});

  final int orders;
  final int kitchen;
  final int tables;

  int of(ShellTab tab) {
    switch (tab) {
      case ShellTab.orders:
        return orders;
      case ShellTab.kitchen:
        return kitchen;
      case ShellTab.tables:
        return tables;
      case ShellTab.home:
      case ShellTab.menu:
      case ShellTab.qr:
      case ShellTab.more:
        return 0;
    }
  }
}
