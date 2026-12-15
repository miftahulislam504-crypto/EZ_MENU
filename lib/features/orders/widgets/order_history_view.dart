import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../app/routes.dart';
import '../../../core/logic/money.dart';
import '../../../core/supabase/error_text.dart';
import '../../../core/widgets/widgets.dart';
import '../../ordering/order_labels.dart';
import '../order_summary.dart';
import '../orders_repository.dart';
import 'order_bits.dart';
import 'order_filter_bar.dart';

/// Finished orders (completed, cancelled, declined) of one branch, newest
/// first, with a date range, a search and paging.
class OrderHistoryView extends ConsumerStatefulWidget {
  const OrderHistoryView({super.key, required this.branchId, this.reloadToken = 0});

  final String branchId;

  /// Changing it reads the list again (the refresh button).
  final int reloadToken;

  @override
  ConsumerState<OrderHistoryView> createState() => _OrderHistoryViewState();
}

class _OrderHistoryViewState extends ConsumerState<OrderHistoryView> {
  static const int _page = 50;

  HistoryRange _range = HistoryRange.today;
  OrderFilter _filter = const OrderFilter();
  List<OrderSummary> _orders = const <OrderSummary>[];
  bool _loading = true;
  bool _loadingMore = false;
  bool _hasMore = false;
  Object? _error;
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant OrderHistoryView old) {
    super.didUpdateWidget(old);
    if (old.branchId != widget.branchId || old.reloadToken != widget.reloadToken) _load();
  }

  Future<void> _load() async {
    final generation = ++_generation;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final bounds = historyBounds(_range, DateTime.now());
      final rows = await ref.read(ordersRepositoryProvider).history(
            branchId: widget.branchId,
            from: bounds.from,
            to: bounds.to,
            search: _filter.query,
            limit: _page,
          );
      if (!mounted || generation != _generation) return;
      setState(() {
        _orders = rows;
        _hasMore = rows.length >= _page;
        _loading = false;
      });
    } catch (e) {
      if (!mounted || generation != _generation) return;
      setState(() {
        _error = e;
        _loading = false;
      });
    }
  }

  Future<void> _more() async {
    if (_loadingMore || !_hasMore) return;
    final generation = _generation;
    setState(() => _loadingMore = true);
    try {
      final bounds = historyBounds(_range, DateTime.now());
      final rows = await ref.read(ordersRepositoryProvider).history(
            branchId: widget.branchId,
            from: bounds.from,
            to: bounds.to,
            search: _filter.query,
            offset: _orders.length,
            limit: _page,
          );
      if (!mounted || generation != _generation) return;
      final known = _orders.map((o) => o.id).toSet();
      setState(() {
        _orders = [..._orders, for (final r in rows) if (!known.contains(r.id)) r];
        _hasMore = rows.length >= _page;
        _loadingMore = false;
      });
    } catch (e) {
      if (!mounted || generation != _generation) return;
      setState(() => _loadingMore = false);
      showToast(context, friendlyError(e), isError: true);
    }
  }

  void _changeFilter(OrderFilter next) {
    final queryChanged = next.query.trim() != _filter.query.trim();
    setState(() => _filter = next);
    if (queryChanged) _load();
  }

  @override
  Widget build(BuildContext context) {
    final shown = applyFilter(_orders, OrderFilter(type: _filter.type));
    final completed = shown.where((o) => o.status == 'completed').toList();
    final sales = completed.fold<double>(0, (sum, o) => sum + o.total);

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(Sp.lg, Sp.sm, Sp.lg, Sp.sm),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    for (final range in HistoryRange.values) ...[
                      ChoiceChip(
                        label: Text(historyRangeLabel(range)),
                        selected: _range == range,
                        onSelected: (_) {
                          if (_range == range) return;
                          setState(() => _range = range);
                          _load();
                        },
                      ),
                      const SizedBox(width: 8),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: Sp.sm),
              OrderFilterBar(
                filter: _filter,
                onChanged: _changeFilter,
                showUnpaid: false,
                hint: 'Search order number, name, phone or table',
              ),
            ],
          ),
        ),
        Expanded(child: _body(shown, completed.length, sales)),
      ],
    );
  }

  Widget _body(List<OrderSummary> shown, int completedCount, double sales) {
    if (_loading && _orders.isEmpty) return const SkeletonList();
    if (_error != null && _orders.isEmpty) {
      return ErrorState(message: friendlyError(_error!), onRetry: _load);
    }
    if (shown.isEmpty) {
      final searching = _filter.isActive;
      return RefreshIndicator(
        onRefresh: _load,
        child: LayoutBuilder(
          builder: (context, box) => SingleChildScrollView(
            physics: const AlwaysScrollableScrollPhysics(),
            child: SizedBox(
              height: box.maxHeight,
              child: EmptyState(
                icon: searching ? Icons.search_off_rounded : Icons.history_rounded,
                title: searching ? 'No orders match' : 'No finished orders in this period',
                message: searching
                    ? 'Try another search or a longer period.'
                    : 'Completed, cancelled and declined orders are listed here.',
              ),
            ),
          ),
        ),
      );
    }
    final currency = shown.first.currency;
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView.builder(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(Sp.lg, 0, Sp.lg, Sp.xxl),
        itemCount: shown.length + 2,
        itemBuilder: (context, i) {
          if (i == 0) {
            return Padding(
              padding: const EdgeInsets.only(bottom: Sp.md),
              child: Text(
                '${shown.length} ${shown.length == 1 ? 'order' : 'orders'}'
                '${completedCount > 0 ? ', ${formatMoney(sales, currency: currency)} from $completedCount completed' : ''}',
                style: context.textStyles.bodyMedium?.copyWith(color: context.palette.muted),
              ),
            );
          }
          if (i == shown.length + 1) {
            if (!_hasMore) return const SizedBox.shrink();
            return Padding(
              padding: const EdgeInsets.only(top: Sp.md),
              child: AppButton(
                label: 'Load more',
                kind: AppButtonKind.secondary,
                loading: _loadingMore,
                onPressed: _more,
              ),
            );
          }
          final order = shown[i - 1];
          return Padding(
            padding: const EdgeInsets.only(bottom: Sp.sm),
            child: _HistoryTile(order: order),
          );
        },
      ),
    );
  }
}

class _HistoryTile extends StatelessWidget {
  const _HistoryTile({required this.order});

  final OrderSummary order;

  String _who() {
    final name = (order.customerName ?? '').trim();
    final table = (order.tableName ?? '').trim();
    final parts = [
      if (order.orderType == 'dine_in' && table.isNotEmpty) table,
      if (name.isNotEmpty) name,
      if (order.orderType == 'delivery' && (order.deliveryArea ?? '').trim().isNotEmpty)
        order.deliveryArea!.trim(),
    ];
    return parts.isEmpty ? orderTypeLabel(order.orderType, bangla: false) : parts.join(', ');
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final scheme = context.colors;
    final status = statusBadge(order.status, order.orderType);
    final pay = paymentBadge(
      status: order.paymentStatus,
      orderStatus: order.status,
      amountDue: order.amountDue,
    );
    final cancelled = order.status == 'cancelled' || order.status == 'rejected';
    return Material(
      color: scheme.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(Rad.panel),
        side: BorderSide(color: palette.line),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => context.push(AppRoutes.orderDetail(order.id)),
        child: Padding(
          padding: const EdgeInsets.all(Sp.md + 2),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Text('#${order.orderNo}', style: context.textStyles.titleSmall),
                  const SizedBox(width: Sp.sm),
                  OrderTypePill(order.orderType),
                  const Spacer(),
                  StatusPill(status.label, tone: status.tone),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                _who(),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: context.textStyles.bodyMedium,
              ),
              if (cancelled && (order.cancelReason ?? '').trim().isNotEmpty) ...[
                const SizedBox(height: 2),
                Text(
                  order.cancelReason!.trim(),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: context.textStyles.bodySmall?.copyWith(color: palette.muted),
                ),
              ],
              const SizedBox(height: Sp.sm),
              Row(
                children: [
                  if (order.placedAt != null)
                    Text(
                      formatWhen(order.placedAt!),
                      style: context.textStyles.bodySmall?.copyWith(color: palette.muted),
                    ),
                  const Spacer(),
                  if (!cancelled) ...[
                    StatusPill(pay.label, tone: pay.tone),
                    const SizedBox(width: Sp.sm),
                  ],
                  Text(
                    formatMoney(order.total, currency: order.currency),
                    style: context.textStyles.titleSmall?.copyWith(
                      decoration: cancelled ? TextDecoration.lineThrough : null,
                      color: cancelled ? palette.muted : null,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
