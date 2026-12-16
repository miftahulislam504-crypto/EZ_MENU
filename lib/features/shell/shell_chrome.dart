import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/routes.dart';
import '../../core/session/session_providers.dart';
import '../../core/supabase/supabase_providers.dart';
import '../../core/widgets/glass_surface.dart';
import '../../core/widgets/widgets.dart';
import '../auth/auth_repository.dart';
import '../brands/brand_providers.dart';
import '../brands/brand_switcher.dart';
import 'branch_switcher.dart';
import 'shell_tabs.dart';

/// The pieces the dashboard frame is built from: a pill navigation bar at the
/// top, a slim rail of quick links on the left and a floating bar for phones.
/// The frame itself (which one to show, badges, live alerts) is `app_shell.dart`.

/// What the navigation shows for one tab.
class ShellNavEntry {
  const ShellNavEntry({
    required this.label,
    required this.icon,
    required this.selectedIcon,
    this.count = 0,
  });

  final String label;
  final IconData icon;
  final IconData selectedIcon;

  /// A number shown next to the tab (orders waiting, dishes in the queue).
  final int count;
}

/// How a navigation item is drawn: its name only, or an icon that shows its
/// name while it is the selected one.
enum ShellNavMode { text, icons }

String _countText(int count) => count > 99 ? '99+' : '$count';

/// Signs the person out after asking.
Future<void> signOutWithConfirm(BuildContext context, WidgetRef ref) async {
  final ok = await confirmAction(
    context,
    title: 'Sign out',
    message: 'You will need to sign in again to manage your menu.',
    confirmLabel: 'Sign out',
  );
  if (!ok) return;
  await ref.read(authRepositoryProvider).signOut();
}

// ---------------------------------------------------------------------------
// Navigation items

class ShellNavItem extends StatelessWidget {
  const ShellNavItem({
    super.key,
    required this.entry,
    required this.selected,
    required this.onTap,
    required this.mode,
  });

  final ShellNavEntry entry;
  final bool selected;
  final VoidCallback onTap;
  final ShellNavMode mode;

  @override
  Widget build(BuildContext context) {
    final labelStyle = context.textStyles.labelLarge;
    final fg = selected ? Colors.white : AppColors.ink.withValues(alpha: 0.74);
    final Widget content;
    if (mode == ShellNavMode.text) {
      content = Padding(
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              entry.label,
              style: labelStyle?.copyWith(
                color: fg,
                fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
              ),
            ),
            if (entry.count > 0) ...[
              const SizedBox(width: 8),
              _CountDot(entry.count, onDark: selected),
            ],
          ],
        ),
      );
    } else {
      final icon = Icon(selected ? entry.selectedIcon : entry.icon, size: 22, color: fg);
      content = AnimatedSize(
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOutCubic,
        alignment: Alignment.centerLeft,
        child: Padding(
          padding: EdgeInsets.symmetric(horizontal: selected ? 16 : 12, vertical: 11),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Badge(
                isLabelVisible: entry.count > 0,
                label: Text(_countText(entry.count)),
                child: icon,
              ),
              if (selected) ...[
                const SizedBox(width: 8),
                Text(
                  entry.label,
                  style: labelStyle?.copyWith(color: fg, fontWeight: FontWeight.w700),
                ),
              ],
            ],
          ),
        ),
      );
    }

    final item = Material(
      color: selected ? AppColors.ink : Colors.transparent,
      shape: const StadiumBorder(),
      clipBehavior: Clip.antiAlias,
      animationDuration: const Duration(milliseconds: 220),
      child: InkWell(
        onTap: onTap,
        customBorder: const StadiumBorder(),
        child: content,
      ),
    );
    return Semantics(
      button: true,
      selected: selected,
      label: entry.label,
      onTap: onTap,
      excludeSemantics: true,
      child: mode == ShellNavMode.icons && !selected
          ? Tooltip(message: entry.label, child: item)
          : item,
    );
  }
}

class _CountDot extends StatelessWidget {
  const _CountDot(this.count, {required this.onDark});

  final int count;
  final bool onDark;

  @override
  Widget build(BuildContext context) {
    return Container(
      constraints: const BoxConstraints(minWidth: 18, minHeight: 18),
      padding: const EdgeInsets.symmetric(horizontal: 5),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: onDark ? AppColors.haldi : AppColors.chili,
        borderRadius: BorderRadius.circular(9),
      ),
      child: Text(
        _countText(count),
        style: TextStyle(
          fontSize: 11,
          height: 1,
          fontWeight: FontWeight.w800,
          color: onDark ? AppColors.ink : Colors.white,
        ),
      ),
    );
  }
}

/// The row of navigation items inside a glass pill.
class ShellNavPill extends StatelessWidget {
  const ShellNavPill({
    super.key,
    required this.entries,
    required this.selected,
    required this.onSelect,
    required this.mode,
  });

  final List<ShellNavEntry> entries;
  final int selected;
  final ValueChanged<int> onSelect;
  final ShellNavMode mode;

  @override
  Widget build(BuildContext context) {
    return GlassSurface(
      padding: const EdgeInsets.all(6),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var i = 0; i < entries.length; i++)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 1),
              child: ShellNavItem(
                entry: entries[i],
                selected: i == selected,
                onTap: () => onSelect(i),
                mode: mode,
              ),
            ),
        ],
      ),
    );
  }
}

/// The floating bar at the bottom of a phone.
class ShellFloatingBar extends StatelessWidget {
  const ShellFloatingBar({
    super.key,
    required this.entries,
    required this.selected,
    required this.onSelect,
  });

  final List<ShellNavEntry> entries;
  final int selected;
  final ValueChanged<int> onSelect;

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 6, 14, 10),
        child: GlassSurface(
          padding: const EdgeInsets.all(6),
          opacity: 0.92,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              for (var i = 0; i < entries.length; i++)
                ShellNavItem(
                  entry: entries[i],
                  selected: i == selected,
                  onTap: () => onSelect(i),
                  mode: ShellNavMode.icons,
                ),
            ],
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Top bar

/// Logo, navigation, branch and alerts, profile: one row of glass pills.
class ShellTopBar extends StatelessWidget {
  const ShellTopBar({
    super.key,
    required this.entries,
    required this.selected,
    required this.onSelect,
    required this.ordersCount,
    required this.onOpenOrders,
  });

  final List<ShellNavEntry> entries;
  final int selected;
  final ValueChanged<int> onSelect;

  /// Orders waiting to be accepted, shown on the bell.
  final int ordersCount;
  final VoidCallback onOpenOrders;

  @override
  Widget build(BuildContext context) {
    final width = context.screenWidth;
    // Names next to every tab need room; below that the tabs are icons and the
    // selected one shows its name.
    final textNav = width >= 1500;
    final showNames = width >= 1180;
    final fullSwitchers = width >= 1280;
    return Row(
      children: [
        _LogoPill(showName: showNames),
        const SizedBox(width: Sp.md),
        Expanded(
          child: Center(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: ShellNavPill(
                entries: entries,
                selected: selected,
                onSelect: onSelect,
                mode: textNav ? ShellNavMode.text : ShellNavMode.icons,
              ),
            ),
          ),
        ),
        const SizedBox(width: Sp.md),
        _ActionsPill(
          fullSwitchers: fullSwitchers,
          ordersCount: ordersCount,
          onOpenOrders: onOpenOrders,
        ),
        const SizedBox(width: Sp.md),
        _ProfilePill(showText: showNames),
      ],
    );
  }
}

class _LogoPill extends StatelessWidget {
  const _LogoPill({required this.showName});

  final bool showName;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: 'Home',
      child: GlassSurface(
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            customBorder: const StadiumBorder(),
            onTap: () => context.go(AppRoutes.home),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const BrandMark(size: 38),
                  if (showName) ...[
                    const SizedBox(width: 10),
                    Text(
                      'EZ Menu',
                      style: context.textStyles.titleMedium?.copyWith(
                        fontWeight: FontWeight.w800,
                        letterSpacing: -0.3,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ActionsPill extends StatelessWidget {
  const _ActionsPill({
    required this.fullSwitchers,
    required this.ordersCount,
    required this.onOpenOrders,
  });

  final bool fullSwitchers;
  final int ordersCount;
  final VoidCallback onOpenOrders;

  @override
  Widget build(BuildContext context) {
    return GlassSurface(
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: SizedBox(
        height: 56,
        child: Material(
          type: MaterialType.transparency,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (fullSwitchers) const BrandSwitcherChip(),
              if (fullSwitchers) const SizedBox(width: 6),
              BranchSwitcher(compact: !fullSwitchers),
              const SizedBox(width: 2),
              IconButton(
                tooltip: ordersCount > 0
                    ? (ordersCount == 1 ? '1 order is waiting' : '$ordersCount orders are waiting')
                    : 'Orders',
                onPressed: onOpenOrders,
                icon: Badge(
                  isLabelVisible: ordersCount > 0,
                  label: Text(_countText(ordersCount)),
                  child: const Icon(Icons.notifications_none_rounded),
                ),
              ),
              IconButton(
                tooltip: 'Help',
                onPressed: () => context.go(AppRoutes.help),
                icon: const Icon(Icons.help_outline_rounded),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ProfilePill extends ConsumerWidget {
  const _ProfilePill({required this.showText});

  final bool showText;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final user = ref.watch(currentSessionProvider)?.user;
    final meta = user?.userMetadata;
    final fullName = meta == null ? null : meta['full_name'];
    final name = fullName is String && fullName.trim().isNotEmpty ? fullName.trim() : null;
    final email = user?.email;
    final business = ref.watch(currentBusinessProvider).valueOrNull;
    final access = ref.watch(accessProfileProvider);
    final businessCount = ref.watch(myBusinessesProvider).valueOrNull?.businesses.length ?? 0;
    final title = name ?? business?.name ?? email ?? 'Account';
    final subtitle = email ?? access.roleLabel;
    final palette = context.palette;

    return GlassSurface(
      child: Material(
        type: MaterialType.transparency,
        child: PopupMenuButton<String>(
          tooltip: 'Account',
          position: PopupMenuPosition.under,
          offset: const Offset(0, 8),
          color: Colors.white,
          surfaceTintColor: Colors.transparent,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(Rad.panel)),
          onSelected: (value) {
            switch (value) {
              case 'account':
                context.go(AppRoutes.account);
              case 'profile':
                context.go(AppRoutes.profile);
              case 'brands':
                showBrandSwitcher(context);
              case 'help':
                context.go(AppRoutes.help);
              case 'signout':
                signOutWithConfirm(context, ref);
            }
          },
          itemBuilder: (menuContext) => [
            PopupMenuItem<String>(
              enabled: false,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(title, style: menuContext.textStyles.titleSmall),
                  const SizedBox(height: 2),
                  Text(
                    [if (email != null) email, access.roleLabel].join('  -  '),
                    style: menuContext.textStyles.bodySmall?.copyWith(color: palette.muted),
                  ),
                ],
              ),
            ),
            const PopupMenuDivider(),
            const PopupMenuItem<String>(value: 'account', child: _MenuRow(Icons.person_outline_rounded, 'Account')),
            const PopupMenuItem<String>(
              value: 'profile',
              child: _MenuRow(Icons.storefront_outlined, 'Restaurant profile'),
            ),
            if (businessCount >= 2)
              const PopupMenuItem<String>(value: 'brands', child: _MenuRow(Icons.workspaces_outlined, 'Switch brand')),
            const PopupMenuItem<String>(value: 'help', child: _MenuRow(Icons.help_outline_rounded, 'Help')),
            const PopupMenuDivider(),
            PopupMenuItem<String>(
              value: 'signout',
              child: _MenuRow(Icons.logout_rounded, 'Sign out', color: menuContext.colors.error),
            ),
          ],
          child: Padding(
            padding: EdgeInsets.fromLTRB(8, 8, showText ? 14 : 8, 8),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                CircleAvatar(
                  radius: 20,
                  backgroundColor: AppColors.leaf,
                  child: Text(
                    initialsOf(name ?? business?.name, email),
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 14,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
                if (showText) ...[
                  const SizedBox(width: 10),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 170),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: context.textStyles.titleSmall,
                        ),
                        Text(
                          subtitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: context.textStyles.bodySmall?.copyWith(color: palette.muted, fontSize: 11.5),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 6),
                  Icon(Icons.keyboard_arrow_down_rounded, size: 20, color: palette.muted),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _MenuRow extends StatelessWidget {
  const _MenuRow(this.icon, this.label, {this.color});

  final IconData icon;
  final String label;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final tone = color ?? context.colors.onSurface;
    return Row(
      children: [
        Icon(icon, size: 20, color: color ?? context.palette.muted),
        const SizedBox(width: 12),
        Text(label, style: context.textStyles.bodyMedium?.copyWith(color: tone)),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// Left rail

const Map<ShellShortcut, IconData> _shortcutIcons = {
  ShellShortcut.newOrder: Icons.add_rounded,
  ShellShortcut.deliveries: Icons.delivery_dining_outlined,
  ShellShortcut.reservations: Icons.event_seat_outlined,
  ShellShortcut.customers: Icons.people_alt_outlined,
  ShellShortcut.offers: Icons.local_offer_outlined,
  ShellShortcut.reports: Icons.insert_chart_outlined_rounded,
  ShellShortcut.team: Icons.badge_outlined,
};

/// The slim rail of quick links on the left of the content: a main action on
/// top, the shortcuts in the middle, help and sign out at the bottom.
class ShellRail extends ConsumerWidget {
  const ShellRail({super.key, required this.shortcuts, required this.location});

  final List<ShellShortcut> shortcuts;

  /// Current path, to mark the shortcut that is open.
  final String location;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final active = activeShortcut(location);
    final hasNewOrder = shortcuts.contains(ShellShortcut.newOrder);
    final rest = [
      for (final s in shortcuts)
        if (s != ShellShortcut.newOrder) s,
    ];
    return SizedBox(
      width: 64,
      child: Padding(
        padding: const EdgeInsets.only(bottom: 14),
        child: Column(
          children: [
            Expanded(
              child: SingleChildScrollView(
                child: Column(
                  children: [
                    if (hasNewOrder) ...[
                      _RailPill(
                        children: [
                          _RailButton(
                            icon: _shortcutIcons[ShellShortcut.newOrder]!,
                            label: ShellShortcut.newOrder.label,
                            filled: true,
                            selected: active == ShellShortcut.newOrder,
                            onTap: () => context.go(ShellShortcut.newOrder.path),
                          ),
                        ],
                      ),
                      const SizedBox(height: Sp.md),
                    ],
                    if (rest.isNotEmpty)
                      _RailPill(
                        children: [
                          for (final shortcut in rest)
                            _RailButton(
                              icon: _shortcutIcons[shortcut]!,
                              label: shortcut.label,
                              selected: active == shortcut,
                              onTap: () => context.go(shortcut.path),
                            ),
                        ],
                      ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: Sp.md),
            _RailPill(
              children: [
                _RailButton(
                  icon: Icons.help_outline_rounded,
                  label: 'Help',
                  selected: location == AppRoutes.help,
                  onTap: () => context.go(AppRoutes.help),
                ),
                _RailButton(
                  icon: Icons.logout_rounded,
                  label: 'Sign out',
                  onTap: () => signOutWithConfirm(context, ref),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _RailPill extends StatelessWidget {
  const _RailPill({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return GlassSurface(
      radius: 32,
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
      child: Material(
        type: MaterialType.transparency,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (var i = 0; i < children.length; i++) ...[
              if (i > 0) const SizedBox(height: 4),
              children[i],
            ],
          ],
        ),
      ),
    );
  }
}

class _RailButton extends StatelessWidget {
  const _RailButton({
    required this.icon,
    required this.label,
    required this.onTap,
    this.selected = false,
    this.filled = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool selected;

  /// The main action: a solid green button.
  final bool filled;

  @override
  Widget build(BuildContext context) {
    final solid = filled || selected;
    return Semantics(
      button: true,
      selected: selected,
      label: label,
      onTap: onTap,
      excludeSemantics: true,
      child: Tooltip(
        message: label,
        preferBelow: false,
        child: Material(
          color: filled ? AppColors.leaf : (selected ? AppColors.ink : Colors.transparent),
          shape: const CircleBorder(),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            customBorder: const CircleBorder(),
            child: SizedBox(
              width: 46,
              height: 46,
              child: Icon(
                icon,
                size: filled ? 24 : 21,
                color: solid ? Colors.white : AppColors.ink.withValues(alpha: 0.72),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
