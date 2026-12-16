import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/routes.dart';
import '../../core/logic/access.dart';
import '../../core/session/session_providers.dart';
import '../../core/widgets/glass_surface.dart';
import '../../core/widgets/widgets.dart';
import '../kitchen/kitchen_providers.dart';
import '../orders/order_board_controller.dart';
import '../printing/print_agent.dart';
import '../tables/tables_providers.dart';
import 'shell_chrome.dart';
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
/// Phones get a floating bar at the bottom (hidden on nested screens so forms
/// have room). Tablets and desktop get glass pills at the top (logo, tabs,
/// branch and alerts, profile) and a slim rail of quick links on the left; the
/// pages sit on a soft canvas between them.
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

  /// What the navigation shows for each tab. Orders shows the orders waiting to
  /// be accepted, Kitchen the dishes in the queue and Tables the guests who are
  /// waiting for someone.
  List<ShellNavEntry> _entries(List<ShellTab> tabs, _Badges badges) => [
        for (final tab in tabs)
          ShellNavEntry(
            label: tab.label,
            icon: _looks[tab]!.icon,
            selectedIcon: _looks[tab]!.selectedIcon,
            count: badges.of(tab),
          ),
      ];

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
    if (wide) {
      final failed = ref.watch(accessProvider).hasError;
      final rail = railAccess(
        access,
        failed: failed,
        role: failed ? ref.watch(memberRoleProvider).valueOrNull : null,
      );
      return _wideLayout(context, tabs, selected, badges, rail);
    }
    return _compactLayout(context, tabs, selected, badges);
  }

  Widget _compactLayout(BuildContext context, List<ShellTab> tabs, int selected, _Badges badges) {
    final depth = Uri.tryParse(location)?.pathSegments.length ?? 1;
    final showBar = depth <= 1;
    return Scaffold(
      body: navigationShell,
      bottomNavigationBar: showBar
          ? ShellFloatingBar(
              entries: _entries(tabs, badges),
              selected: selected,
              onSelect: (i) => _select(tabs, i),
            )
          : null,
    );
  }

  Widget _wideLayout(
    BuildContext context,
    List<ShellTab> tabs,
    int selected,
    _Badges badges,
    AccessProfile access,
  ) {
    // From 1100 px the dashboard sits in a rounded frame, like a window.
    final framed = context.isWide;
    return Scaffold(
      backgroundColor: framed ? const Color(0xFFE4E9E2) : AppColors.paper,
      body: Padding(
        padding: EdgeInsets.all(framed ? 14 : 0),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(framed ? 36 : 0),
          child: GlassCanvas(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
              child: Column(
                children: [
                  ShellTopBar(
                    entries: _entries(tabs, badges),
                    selected: selected,
                    onSelect: (i) => _select(tabs, i),
                    ordersCount: badges.orders,
                    onOpenOrders: () => navigationShell.goBranch(
                      tabs.contains(ShellTab.orders) ? _ordersTab : ShellTab.home.branchIndex,
                    ),
                  ),
                  const SizedBox(height: Sp.lg),
                  Expanded(
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        ShellRail(shortcuts: visibleShortcuts(access), location: location),
                        const SizedBox(width: Sp.sm),
                        Expanded(child: _ShellContent(child: navigationShell)),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Pages that go instantly. Pages in the wide frame are see-through (the canvas
/// shows behind them), so a slide or fade would show two pages at once.
class _InstantTransitions extends PageTransitionsBuilder {
  const _InstantTransitions();

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) => child;
}

PageTransitionsTheme _instantPages() => const PageTransitionsTheme(
  builders: <TargetPlatform, PageTransitionsBuilder>{
    TargetPlatform.android: _InstantTransitions(),
    TargetPlatform.iOS: _InstantTransitions(),
    TargetPlatform.macOS: _InstantTransitions(),
    TargetPlatform.windows: _InstantTransitions(),
    TargetPlatform.linux: _InstantTransitions(),
    TargetPlatform.fuchsia: _InstantTransitions(),
  },
);

/// The theme the pages see inside the wide frame: see-through page and header
/// backgrounds, and a large page heading (the title of the page bar).
class _ShellContent extends StatelessWidget {
  const _ShellContent({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final base = Theme.of(context);
    final heading = (base.textTheme.headlineMedium ?? const TextStyle()).copyWith(
      fontSize: 32,
      fontWeight: FontWeight.w700,
      letterSpacing: -0.9,
      height: 1.1,
      color: AppColors.ink,
    );
    return Theme(
      data: base.copyWith(
        scaffoldBackgroundColor: Colors.transparent,
        pageTransitionsTheme: _instantPages(),
        appBarTheme: base.appBarTheme.copyWith(
          backgroundColor: Colors.transparent,
          toolbarHeight: 96,
          titleTextStyle: heading,
        ),
      ),
      child: child,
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
