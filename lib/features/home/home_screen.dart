import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:share_plus/share_plus.dart';

import '../../app/routes.dart';
import '../../core/logic/money.dart';
import '../../core/session/branch_status.dart';
import '../../core/session/models.dart';
import '../../core/session/session_providers.dart';
import '../../core/supabase/error_text.dart';
import '../../core/utils/public_links.dart';
import '../../core/widgets/widgets.dart';
import '../brands/brand_providers.dart';
import '../brands/brand_switcher.dart';
import '../insights/widgets/insight_widgets.dart';
import '../orders/order_board_controller.dart';
import 'menu_stats.dart';
import 'sales_trend_card.dart';
import 'today_panel.dart';

/// The landing screen after sign in: branch status, shortcuts, the "Today"
/// panel (orders open right now, today's sales and best sellers), menu numbers
/// and the setup checklist.
class HomeScreen extends ConsumerWidget {
  const HomeScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final business = ref.watch(currentBusinessProvider).valueOrNull;
    final branch = ref.watch(selectedBranchProvider);
    if (business == null) {
      return const AppPage(title: 'Home', scroll: false, body: LoadingView());
    }

    final key = (businessId: business.id, branchId: branch?.id);
    final stats = ref.watch(menuStatsProvider(key));
    final canTakeOrders = branch != null && ref.watch(orderPermissionsProvider).canCreateOrders;

    Future<void> refresh() async {
      ref.invalidate(menuStatsProvider(key));
      ref.invalidate(todayStatsProvider(key));
      if (branch != null) ref.invalidate(branchStatusProvider(branch.id));
      ref.refreshBusiness();
      await ref
          .read(menuStatsProvider(key).future)
          .catchError((_) => const MenuStats());
    }

    final statsSection = stats.when(
      skipLoadingOnReload: true,
      loading: () => const SkeletonList(rows: 4),
      error: (error, _) => ErrorState(
        title: 'Could not load menu numbers',
        message: friendlyError(error),
        onRetry: () => ref.invalidate(menuStatsProvider(key)),
      ),
      data: (value) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _SetupChecklist(stats: value),
          _StatsGroup(stats: value),
        ],
      ),
    );

    // The main column: today's figures. The side column: the branch, shortcuts,
    // the menu and sharing. Wide screens put them side by side, like a
    // dashboard; phones stack them.
    final mainColumn = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TodayPanel(statsKey: key, currency: business.currency),
        SalesTrendCard(currency: business.currency),
        // Hides itself without the reports permission or enough data.
        InsightsStrip(onOpenAll: () => context.push(AppRoutes.insights)),
      ],
    );
    final sideColumn = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (branch != null) ...[
          _BranchStatusCard(branch: branch),
          const SizedBox(height: Sp.lg),
        ],
        _QuickActions(branch: branch),
        const SizedBox(height: Sp.xl),
        statsSection,
        const SizedBox(height: Sp.xl),
        _ShareCard(business: business, branch: branch),
      ],
    );
    final hero = _HeroCard(
      business: business,
      branch: branch,
      statsKey: key,
      canTakeOrders: canTakeOrders,
    );

    return AppPage(
      title: business.name,
      subtitle: branch == null ? null : branch.name,
      maxWidth: 1280,
      onRefresh: refresh,
      body: LayoutBuilder(
        builder: (context, constraints) {
          final twoColumns = constraints.maxWidth >= 980;
          if (!twoColumns) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const _BrandRow(),
                hero,
                const SizedBox(height: Sp.lg),
                if (branch != null) ...[
                  _BranchStatusCard(branch: branch),
                  const SizedBox(height: Sp.lg),
                ],
                _QuickActions(branch: branch),
                const SizedBox(height: Sp.xl),
                mainColumn,
                statsSection,
                const SizedBox(height: Sp.xl),
                _ShareCard(business: business, branch: branch),
              ],
            );
          }
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    hero,
                    const SizedBox(height: Sp.xl),
                    mainColumn,
                  ],
                ),
              ),
              const SizedBox(width: Sp.xl),
              SizedBox(width: 400, child: sideColumn),
            ],
          );
        },
      ),
    );
  }
}

/// The brand switcher above the hero on narrow screens. It takes no room for a
/// person who belongs to one business.
class _BrandRow extends ConsumerWidget {
  const _BrandRow();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final count = ref.watch(myBusinessesProvider).valueOrNull?.businesses.length ?? 0;
    if (count < 2) return const SizedBox.shrink();
    return const Padding(
      padding: EdgeInsets.only(bottom: Sp.lg),
      child: Align(alignment: Alignment.centerLeft, child: BrandSwitcherChip()),
    );
  }
}

/// The big green card at the top of Home: today's sales, the orders in
/// progress and the way to take a new order.
class _HeroCard extends ConsumerWidget {
  const _HeroCard({
    required this.business,
    required this.branch,
    required this.statsKey,
    required this.canTakeOrders,
  });

  final Business business;
  final Branch? branch;
  final MenuStatsKey statsKey;
  final bool canTakeOrders;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final permissions = ref.watch(orderPermissionsProvider);
    final stats = permissions.canOperate ? ref.watch(todayStatsProvider(statsKey)).valueOrNull : null;
    final status = branch == null ? null : ref.watch(branchStatusProvider(branch!.id)).valueOrNull;
    final showSales = permissions.canSeeSales;
    final text = context.textStyles;
    final soft = Colors.white.withValues(alpha: 0.74);

    final bigNumber = stats == null
        ? '-'
        : (showSales ? formatMoney(stats.sales, currency: business.currency) : '${stats.orders}');
    final bigLabel = stats == null
        ? 'Today'
        : (showSales ? 'sales today' : (stats.orders == 1 ? 'order today' : 'orders today'));

    final figures = <({String label, String value})>[
      if (stats != null && showSales) (label: 'Orders today', value: '${stats.orders}'),
      if (stats != null) (label: 'Open now', value: '${stats.live.total}'),
      if (stats != null && showSales)
        (label: 'Average order', value: formatMoney(stats.averageOrder, currency: business.currency)),
    ];

    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(Rad.panel + 6),
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF17963C), AppColors.leaf, AppColors.leafDeep],
          stops: [0, 0.5, 1],
        ),
        boxShadow: [
          BoxShadow(
            color: AppColors.leaf.withValues(alpha: 0.30),
            blurRadius: 40,
            offset: const Offset(0, 18),
          ),
        ],
      ),
      child: Stack(
        children: [
          Positioned(
            top: -90,
            right: -60,
            child: _HeroOrb(size: 280, color: Colors.white.withValues(alpha: 0.10)),
          ),
          Positioned(
            bottom: -120,
            right: 120,
            child: _HeroOrb(size: 260, color: AppColors.haldi.withValues(alpha: 0.16)),
          ),
          Padding(
            padding: const EdgeInsets.all(Sp.xl + 4),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: _HeroChip(
                        icon: Icons.storefront_outlined,
                        label: [
                          if (branch != null) branch!.name else business.name,
                          if (status != null) (status.isOpen ? 'Open now' : (status.isTemporarilyClosed ? 'Paused' : 'Closed')),
                        ].join('  -  '),
                      ),
                    ),
                    const Spacer(),
                    Text(
                      DateFormat('EEE, d MMM').format(DateTime.now()),
                      style: text.bodyMedium?.copyWith(color: soft),
                    ),
                  ],
                ),
                const SizedBox(height: Sp.xl),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Flexible(
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerLeft,
                        child: Text(
                          bigNumber,
                          style: withTabularFigures(
                            (text.displaySmall ?? const TextStyle()).copyWith(
                              color: Colors.white,
                              fontSize: 52,
                              fontWeight: FontWeight.w700,
                              letterSpacing: -1.2,
                              height: 1.05,
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: Sp.sm),
                    Padding(
                      padding: const EdgeInsets.only(bottom: 9),
                      child: Text(bigLabel, style: text.titleSmall?.copyWith(color: soft)),
                    ),
                  ],
                ),
                if (figures.isNotEmpty) ...[
                  const SizedBox(height: Sp.lg),
                  Wrap(
                    spacing: Sp.xl,
                    runSpacing: Sp.md,
                    children: [
                      for (final figure in figures)
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              figure.value,
                              style: withTabularFigures(
                                text.titleLarge?.copyWith(color: Colors.white, fontSize: 20) ?? const TextStyle(),
                              ),
                            ),
                            Text(figure.label, style: text.bodySmall?.copyWith(color: soft)),
                          ],
                        ),
                    ],
                  ),
                ],
                const SizedBox(height: Sp.xl),
                Wrap(
                  spacing: Sp.md,
                  runSpacing: Sp.sm,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    if (canTakeOrders)
                      FilledButton.icon(
                        style: FilledButton.styleFrom(
                          backgroundColor: Colors.white,
                          foregroundColor: AppColors.leafDeep,
                        ),
                        onPressed: () => context.push(AppRoutes.orderNew),
                        icon: const Icon(Icons.add_rounded),
                        label: const Text('New order'),
                      ),
                    if (stats != null && stats.live.fresh > 0)
                      Text(
                        stats.live.fresh == 1
                            ? '1 order is waiting to be accepted'
                            : '${stats.live.fresh} orders are waiting to be accepted',
                        style: text.bodyMedium?.copyWith(color: Colors.white),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _HeroOrb extends StatelessWidget {
  const _HeroOrb({required this.size, required this.color});

  final double size;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(shape: BoxShape.circle, color: color),
    );
  }
}

class _HeroChip extends StatelessWidget {
  const _HeroChip({required this.icon, required this.label});

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.16),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: Colors.white.withValues(alpha: 0.22)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 16, color: Colors.white),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: context.textStyles.labelMedium?.copyWith(color: Colors.white),
            ),
          ),
        ],
      ),
    );
  }
}

class _BranchStatusCard extends ConsumerWidget {
  const _BranchStatusCard({required this.branch});

  final Branch branch;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final status = ref.watch(branchStatusProvider(branch.id));
    return ListGroup(
      children: [
        ListRow(
          title: status.when(
            skipLoadingOnReload: true,
            loading: () => 'Checking opening hours',
            error: (_, __) => 'Opening status unavailable',
            data: (s) => s.summary,
          ),
          subtitle: 'Based on the hours you set for ${branch.name}',
          leading: const IconBadge(Icons.schedule_rounded),
          trailing: status.maybeWhen(
            data: (s) => StatusPill(
              s.isOpen ? 'Open' : (s.isTemporarilyClosed ? 'Paused' : 'Closed'),
              tone: s.isOpen ? PillTone.success : PillTone.warning,
            ),
            orElse: () => null,
          ),
          onTap: () => context.push(AppRoutes.branchHours(branch.id)),
        ),
      ],
    );
  }
}

class _QuickActions extends StatelessWidget {
  const _QuickActions({required this.branch});

  final Branch? branch;

  @override
  Widget build(BuildContext context) {
    final actions = <({IconData icon, String label, String path})>[
      (icon: Icons.add_rounded, label: 'Add dish', path: AppRoutes.itemNew),
      (icon: Icons.qr_code_2_rounded, label: 'View QR', path: AppRoutes.qr),
      (
        icon: Icons.block_rounded,
        label: 'Mark sold out',
        path: AppRoutes.availability,
      ),
      (
        icon: Icons.visibility_outlined,
        label: 'Preview menu',
        path: AppRoutes.preview,
      ),
    ];
    return LayoutBuilder(
      builder: (context, constraints) {
        final columns = constraints.maxWidth >= 560 ? 4 : 2;
        final gap = Sp.md;
        final width = (constraints.maxWidth - gap * (columns - 1)) / columns;
        return Wrap(
          spacing: gap,
          runSpacing: gap,
          children: [
            for (final action in actions)
              SizedBox(
                width: width,
                child: _ActionTile(
                  icon: action.icon,
                  label: action.label,
                  onTap: () => context.push(action.path),
                ),
              ),
          ],
        );
      },
    );
  }
}

class _ActionTile extends StatelessWidget {
  const _ActionTile({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Material(
      color: context.colors.surface,
      borderRadius: BorderRadius.circular(Rad.panel),
      child: InkWell(
        borderRadius: BorderRadius.circular(Rad.panel),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(
            vertical: Sp.lg,
            horizontal: Sp.lg,
          ),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(Rad.panel),
            border: Border.all(color: palette.line),
          ),
          child: Row(
            children: [
              Icon(icon, color: context.colors.primary),
              const SizedBox(width: Sp.md),
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: context.textStyles.titleSmall,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SetupChecklist extends StatelessWidget {
  const _SetupChecklist({required this.stats});

  final MenuStats stats;

  @override
  Widget build(BuildContext context) {
    final steps = <({bool done, String title, String subtitle, String path})>[
      (
        done: stats.hasMenu,
        title: 'Add your dishes',
        subtitle: 'Create categories and add the dishes you serve.',
        path: AppRoutes.items,
      ),
      (
        done: stats.hasMenu && stats.itemsWithoutImage == 0,
        title: 'Add photos to dishes',
        subtitle: stats.itemsWithoutImage == 0
            ? 'Every dish has a photo.'
            : '${stats.itemsWithoutImage} dishes have no photo yet.',
        path: AppRoutes.items,
      ),
      (
        done: stats.qrScans > 0,
        title: 'Print or share your QR code',
        subtitle: 'Place it on tables or share the link with customers.',
        path: AppRoutes.qr,
      ),
    ];
    if (steps.every((s) => s.done)) return const SizedBox.shrink();
    final finished = steps.where((s) => s.done).length;
    return Padding(
      padding: const EdgeInsets.only(bottom: Sp.xl),
      child: ListGroup(
        title: 'Finish setting up ($finished of ${steps.length} done)',
        children: [
          for (final step in steps)
            ListRow(
              title: step.title,
              subtitle: step.subtitle,
              leading: IconBadge(
                step.done
                    ? Icons.check_circle_rounded
                    : Icons.radio_button_unchecked_rounded,
                color: step.done ? context.palette.success : null,
              ),
              onTap: step.done ? null : () => context.push(step.path),
            ),
        ],
      ),
    );
  }
}

class _StatsGroup extends StatelessWidget {
  const _StatsGroup({required this.stats});

  final MenuStats stats;

  @override
  Widget build(BuildContext context) {
    return ListGroup(
      title: 'Your menu',
      children: [
        ListRow(
          title: 'Dishes',
          subtitle: '${stats.visibleItems} visible to customers',
          leading: const IconBadge(Icons.restaurant_menu_rounded),
          trailing: Text(
            '${stats.items}',
            style: context.textStyles.titleMedium,
          ),
          onTap: () => context.push(AppRoutes.items),
        ),
        ListRow(
          title: 'Categories',
          leading: const IconBadge(Icons.category_outlined),
          trailing: Text(
            '${stats.categories}',
            style: context.textStyles.titleMedium,
          ),
          onTap: () => context.push(AppRoutes.categories),
        ),
        ListRow(
          title: 'Sold out now',
          leading: const IconBadge(Icons.block_rounded),
          trailing: Text(
            '${stats.soldOutItems}',
            style: context.textStyles.titleMedium,
          ),
          onTap: () => context.push(AppRoutes.availability),
        ),
        ListRow(
          title: 'Tables',
          leading: const IconBadge(Icons.table_restaurant_outlined),
          trailing: Text(
            '${stats.tables}',
            style: context.textStyles.titleMedium,
          ),
          onTap: () => context.go(AppRoutes.qr),
        ),
        ListRow(
          title: 'QR code scans',
          subtitle: 'Total menu opens from QR codes',
          leading: const IconBadge(Icons.qr_code_scanner_rounded),
          trailing: Text(
            '${stats.qrScans}',
            style: context.textStyles.titleMedium,
          ),
        ),
      ],
    );
  }
}

class _ShareCard extends StatelessWidget {
  const _ShareCard({required this.business, required this.branch});

  final Business business;
  final Branch? branch;

  @override
  Widget build(BuildContext context) {
    final link = branch == null
        ? PublicLinks.businessMenu(business.slug)
        : PublicLinks.branchMenu(business.slug, branch!.slug);
    return ListGroup(
      title: 'Share your menu',
      children: [
        ListRow(
          title: link,
          subtitle: business.menuPublished
              ? 'Anyone with this link can see your menu'
              : 'Your menu is unpublished and hidden from customers',
          leading: const IconBadge(Icons.link_rounded),
          onTap: () => context.push(AppRoutes.publicLink),
        ),
        Padding(
          padding: const EdgeInsets.all(Sp.lg),
          child: Row(
            children: [
              Expanded(
                child: AppButton(
                  label: 'Copy link',
                  icon: Icons.copy_rounded,
                  kind: AppButtonKind.secondary,
                  onPressed: () async {
                    await Clipboard.setData(ClipboardData(text: link));
                    if (context.mounted) showToast(context, 'Link copied');
                  },
                ),
              ),
              const SizedBox(width: Sp.md),
              Expanded(
                child: AppButton(
                  label: 'Share',
                  icon: Icons.ios_share_rounded,
                  kind: AppButtonKind.secondary,
                  onPressed: () => Share.share(link),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
