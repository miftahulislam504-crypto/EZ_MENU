import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/routes.dart';
import '../../core/logic/money.dart';
import '../../core/supabase/error_text.dart';
import '../../core/widgets/widgets.dart';
import '../ordering/order_labels.dart';
import '../orders/order_board_controller.dart';
import '../orders/order_stats.dart';
import '../orders/order_summary.dart';
import '../orders/orders_repository.dart';
import '../orders/widgets/order_bits.dart';
import 'menu_stats.dart';
import 'today_logic.dart';

/// Today's numbers and what is open right now, for one branch (or every
/// branch). Read again when the live board changes, so the panel follows the
/// restaurant without a pull to refresh.
final todayStatsProvider = FutureProvider.autoDispose.family<OrderStats, MenuStatsKey>((ref, key) async {
  ref.watch(orderBoardProvider.select((s) => boardSignature(s.orders)));
  final stats = await ref.watch(ordersRepositoryProvider).stats(key.businessId, branchId: key.branchId);
  if (stats == null) throw Exception('This business could not be found.');
  return stats;
});

/// The "Today" part of Home.
class TodayPanel extends ConsumerWidget {
  const TodayPanel({super.key, required this.statsKey, required this.currency});

  final MenuStatsKey statsKey;
  final String currency;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final role = ref.watch(memberRoleProvider);
    final permissions = ref.watch(orderPermissionsProvider);
    if (role.isLoading && !permissions.known) {
      return const Padding(
        padding: EdgeInsets.only(bottom: Sp.xl),
        child: SkeletonList(rows: 3),
      );
    }
    if (!permissions.canOperate) return const SizedBox.shrink();

    final stats = ref.watch(todayStatsProvider(statsKey));
    return stats.when(
      skipLoadingOnReload: true,
      loading: () => const Padding(
        padding: EdgeInsets.only(bottom: Sp.xl),
        child: SkeletonList(rows: 3),
      ),
      error: (error, _) => Padding(
        padding: const EdgeInsets.only(bottom: Sp.xl),
        child: ListGroup(
          title: 'Today',
          children: [
            ListRow(
              title: 'Could not load today\'s numbers',
              subtitle: friendlyError(error),
              leading: const IconBadge(Icons.cloud_off_rounded),
              trailing: TextButton(
                onPressed: () => ref.invalidate(todayStatsProvider(statsKey)),
                child: const Text('Retry'),
              ),
            ),
          ],
        ),
      ),
      data: (value) => _TodayBody(
        stats: value,
        currency: currency,
        showSales: permissions.canSeeSales,
      ),
    );
  }
}

class _TodayBody extends StatelessWidget {
  const _TodayBody({required this.stats, required this.currency, required this.showSales});

  final OrderStats stats;
  final String currency;
  final bool showSales;

  @override
  Widget build(BuildContext context) {
    final sellers = topSellers(stats);
    final shares = typeShares(stats.byType);
    final collected = stats.collected.nonZero;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (stats.waitingTooLong > 0) ...[
          _WaitingBanner(text: waitingText(stats.waitingTooLong)),
          const SizedBox(height: Sp.lg),
        ],
        if (stats.isQuiet)
          ListGroup(
            title: 'Today',
            children: [
              ListRow(
                title: ordersTodayText(0),
                subtitle: 'New orders appear here and on the Orders tab. '
                    'Place your QR code on tables so customers can order.',
                leading: const IconBadge(Icons.receipt_long_outlined),
                onTap: () => context.push(AppRoutes.qr),
              ),
            ],
          )
        else ...[
          SectionTitle('Right now'),
          _TileGrid(
            tiles: [
              for (final tile in liveTiles(stats))
                _Tile(
                  label: tile.label,
                  value: '${tile.count}',
                  hint: tile.hint,
                  highlight: tile.key == 'new' && tile.count > 0,
                  onTap: () => context.go(AppRoutes.orders),
                ),
            ],
          ),
          const SizedBox(height: Sp.xl),
          SectionTitle('Today', trailing: _Muted(ordersTodayText(stats.orders))),
          _TileGrid(
            tiles: [
              _Tile(label: 'Orders', value: '${stats.orders}'),
              if (showSales)
                _Tile(label: 'Sales', value: formatMoney(stats.sales, currency: currency)),
              if (showSales)
                _Tile(label: 'Average order', value: formatMoney(stats.averageOrder, currency: currency)),
              _Tile(label: 'Cancelled', value: '${stats.cancelled}'),
            ],
          ),
          const SizedBox(height: Sp.xl),
          if (shares.isNotEmpty)
            ListGroup(
              title: 'Orders by type',
              children: [for (final share in shares) _ShareRow(share: share)],
            ),
          if (showSales && collected.isNotEmpty)
            ListGroup(
              title: 'Collected today',
              children: [
                for (final entry in collected)
                  ListRow(
                    title: collectedMethodName(entry.key),
                    leading: IconBadge(_methodIcon(entry.key)),
                    trailing: Text(
                      formatMoney(entry.value, currency: currency),
                      style: context.textStyles.titleSmall,
                    ),
                  ),
                ListRow(
                  title: 'Total collected',
                  subtitle: 'After refunds',
                  titleColor: context.colors.primary,
                  leading: const IconBadge(Icons.payments_outlined),
                  trailing: Text(
                    formatMoney(stats.collected.total, currency: currency),
                    style: context.textStyles.titleMedium,
                  ),
                ),
              ],
            ),
          if (sellers.isNotEmpty)
            ListGroup(
              title: 'Best sellers today',
              children: [
                for (var i = 0; i < sellers.length; i++)
                  ListRow(
                    title: sellers[i].name,
                    subtitle: showSales ? formatMoney(sellers[i].revenue, currency: currency) : null,
                    leading: _Rank(i + 1),
                    trailing: Text(
                      '${sellers[i].quantity} sold',
                      style: context.textStyles.titleSmall,
                    ),
                  ),
              ],
            ),
          if (stats.recent.isNotEmpty)
            NowBuilder(
              builder: (context, now) => ListGroup(
                title: 'Latest orders',
                trailing: TextButton(
                  onPressed: () => context.go(AppRoutes.orders),
                  child: const Text('See all'),
                ),
                children: [
                  for (final order in stats.recent.take(5))
                    _RecentRow(order: order, now: now, showMoney: showSales),
                ],
              ),
            ),
        ],
      ],
    );
  }
}

IconData _methodIcon(String key) {
  switch (key) {
    case 'cash':
      return Icons.payments_outlined;
    case 'card':
      return Icons.credit_card_rounded;
    case 'mfs':
      return Icons.smartphone_rounded;
    case 'online':
      return Icons.language_rounded;
  }
  return Icons.account_balance_wallet_outlined;
}

class _Muted extends StatelessWidget {
  const _Muted(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Text(
        text,
        style: context.textStyles.bodySmall?.copyWith(color: context.palette.muted),
      );
}

class _WaitingBanner extends StatelessWidget {
  const _WaitingBanner({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Material(
      color: palette.warningSoft,
      borderRadius: BorderRadius.circular(Rad.panel),
      child: InkWell(
        borderRadius: BorderRadius.circular(Rad.panel),
        onTap: () => context.go(AppRoutes.orders),
        child: Padding(
          padding: const EdgeInsets.all(Sp.lg),
          child: Row(
            children: [
              Icon(Icons.timer_outlined, color: palette.warning),
              const SizedBox(width: Sp.md),
              Expanded(
                child: Text(
                  text,
                  style: context.textStyles.titleSmall?.copyWith(color: palette.warning),
                ),
              ),
              Icon(Icons.chevron_right_rounded, color: palette.warning),
            ],
          ),
        ),
      ),
    );
  }
}

class _Tile {
  const _Tile({required this.label, required this.value, this.hint, this.highlight = false, this.onTap});

  final String label;
  final String value;
  final String? hint;
  final bool highlight;
  final VoidCallback? onTap;
}

class _TileGrid extends StatelessWidget {
  const _TileGrid({required this.tiles});

  final List<_Tile> tiles;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final columns = constraints.maxWidth >= 560 ? 4 : 2;
        final gap = Sp.md;
        final width = (constraints.maxWidth - gap * (columns - 1)) / columns;
        return Wrap(
          spacing: gap,
          runSpacing: gap,
          children: [
            for (final tile in tiles) SizedBox(width: width, child: _TileCard(tile: tile)),
          ],
        );
      },
    );
  }
}

class _TileCard extends StatelessWidget {
  const _TileCard({required this.tile});

  final _Tile tile;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final accent = tile.highlight ? palette.warning : null;
    return Material(
      color: tile.highlight ? palette.warningSoft : context.colors.surface,
      borderRadius: BorderRadius.circular(Rad.panel),
      child: InkWell(
        borderRadius: BorderRadius.circular(Rad.panel),
        onTap: tile.onTap,
        child: Container(
          padding: const EdgeInsets.all(Sp.lg),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(Rad.panel),
            border: Border.all(color: tile.highlight ? palette.warning : palette.line),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                tile.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: context.textStyles.bodyMedium?.copyWith(color: accent ?? palette.muted),
              ),
              const SizedBox(height: 6),
              FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text(
                  tile.value,
                  maxLines: 1,
                  style: withTabularFigures(
                    (context.textStyles.headlineSmall ?? const TextStyle()).copyWith(
                      fontWeight: FontWeight.w700,
                      color: accent,
                    ),
                  ),
                ),
              ),
              if (tile.hint != null) ...[
                const SizedBox(height: 2),
                Text(
                  tile.hint!,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: context.textStyles.bodySmall?.copyWith(color: accent ?? palette.muted),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _ShareRow extends StatelessWidget {
  const _ShareRow({required this.share});

  final TypeShare share;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final percent = (share.fraction * 100).round();
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: Sp.lg, vertical: Sp.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(orderTypeIcon(share.type), size: 20, color: context.colors.primary),
              const SizedBox(width: Sp.md),
              Expanded(child: Text(share.label, style: context.textStyles.titleSmall)),
              Text(
                '${share.count}  -  $percent%',
                style: context.textStyles.bodyMedium?.copyWith(color: palette.muted),
              ),
            ],
          ),
          const SizedBox(height: Sp.sm),
          ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(
              value: share.fraction,
              minHeight: 6,
              backgroundColor: palette.line,
              color: context.colors.primary,
            ),
          ),
        ],
      ),
    );
  }
}

class _Rank extends StatelessWidget {
  const _Rank(this.rank);

  final int rank;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 40,
      height: 40,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: context.colors.primaryContainer,
        borderRadius: BorderRadius.circular(40 / 3.2),
      ),
      child: Text(
        '$rank',
        style: context.textStyles.titleSmall?.copyWith(color: context.colors.onPrimaryContainer),
      ),
    );
  }
}

class _RecentRow extends StatelessWidget {
  const _RecentRow({required this.order, required this.now, required this.showMoney});

  final OrderSummary order;
  final DateTime now;
  final bool showMoney;

  String get _who {
    final name = (order.customerName ?? '').trim();
    final table = (order.tableName ?? '').trim();
    if (order.orderType == 'dine_in' && table.isNotEmpty) return table;
    if (name.isNotEmpty) return name;
    return orderTypeLabel(order.orderType, bangla: false);
  }

  @override
  Widget build(BuildContext context) {
    final badge = statusBadge(order.status, order.orderType);
    final ago = order.placedAt == null ? null : formatAgo(order.placedAt!, now: now);
    return ListRow(
      title: '#${order.orderNo}  -  $_who',
      subtitle: ago,
      leading: IconBadge(orderTypeIcon(order.orderType)),
      trailing: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          StatusPill(badge.label, tone: badge.tone),
          if (showMoney) ...[
            const SizedBox(height: 4),
            Text(
              formatMoney(order.total, currency: order.currency),
              style: context.textStyles.bodySmall,
            ),
          ],
        ],
      ),
      onTap: () => context.push(AppRoutes.orderDetail(order.id)),
    );
  }
}
