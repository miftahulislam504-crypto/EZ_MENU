import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../app/routes.dart';
import '../../../core/logic/money.dart';
import '../../../core/theme/app_theme.dart';
import '../../ordering/growth_models.dart';
import '../../ordering/growth_repository.dart';
import '../../ordering/order_labels.dart';
import '../../ordering/ordering_session.dart';
import '../../ordering/widgets/checkout_parts.dart';
import '../../public_menu/public_menu_models.dart';
import '../../public_menu/widgets/menu_scope.dart';
import '../account_logic.dart';
import '../account_models.dart';
import '../account_providers.dart';
import '../account_repository.dart';
import 'saved_views.dart';

enum AccountTab { overview, orders, saved, profile }

/// The signed in part of the account sheet: a greeting, four tabs and their
/// content.
class SignedInView extends ConsumerWidget {
  const SignedInView({
    super.key,
    required this.data,
    required this.token,
    required this.tab,
    required this.onTab,
    required this.onSignOut,
    required this.onReordered,
    required this.onOpenItem,
    this.ordering,
  });

  final PublicMenuData data;
  final String token;
  final OrderingSession? ordering;
  final AccountTab tab;
  final ValueChanged<AccountTab> onTab;
  final VoidCallback onSignOut;
  final VoidCallback onReordered;
  final ValueChanged<PublicItem> onOpenItem;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final menu = context.menu;
    final bangla = menu.bangla;
    final businessId = data.business.id;
    final async = ref.watch(customerAccountProvider(businessId));

    return async.when(
      loading: () => const Padding(
        padding: EdgeInsets.symmetric(vertical: 60),
        child: Center(child: CircularProgressIndicator()),
      ),
      error: (_, __) => Column(
        children: [
          const SizedBox(height: 24),
          CheckoutNotice(messages: [accountErrorText(null, bangla: bangla)], caution: true),
          const SizedBox(height: 12),
          OutlinedButton(
            onPressed: () => ref.invalidate(customerAccountProvider(businessId)),
            child: Text(pick(bangla, 'Try again', 'আবার চেষ্টা করুন')),
          ),
        ],
      ),
      data: (account) {
        if (account == null) {
          return Column(
            children: [
              const SizedBox(height: 24),
              CheckoutNotice(messages: [accountErrorText('not_signed_in', bangla: bangla)], caution: true),
              const SizedBox(height: 12),
              FilledButton(
                onPressed: onSignOut,
                style: FilledButton.styleFrom(backgroundColor: menu.brand, foregroundColor: menu.onBrand),
                child: Text(pick(bangla, 'Sign in again', 'আবার সাইন ইন করুন')),
              ),
            ],
          );
        }
        final first = account.customer.firstName;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              first == null
                  ? pick(bangla, 'Welcome back', 'আবার স্বাগতম')
                  : pick(bangla, 'Hello, $first', 'হ্যালো, $first'),
              style: menu.text(22, weight: FontWeight.w800, height: 1.25),
            ),
            if ((account.customer.phone ?? '').isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Text(
                  bangla ? toBanglaDigits(account.customer.phone!) : account.customer.phone!,
                  style: menu.text(13.5, color: menu.palette.muted),
                ),
              ),
            const SizedBox(height: 14),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final t in AccountTab.values)
                  PickChip(label: _tabLabel(t, bangla), selected: t == tab, onTap: () => onTab(t)),
              ],
            ),
            const SizedBox(height: 16),
            switch (tab) {
              AccountTab.overview => OverviewTab(data: data, account: account, onSignOut: onSignOut),
              AccountTab.orders => OrdersTab(
                  data: data,
                  token: token,
                  ordering: ordering,
                  onReordered: onReordered,
                ),
              AccountTab.saved => SavedTab(
                  data: data,
                  token: token,
                  account: account,
                  onOpenItem: onOpenItem,
                ),
              AccountTab.profile => ProfileTab(data: data, token: token, customer: account.customer),
            },
          ],
        );
      },
    );
  }
}

String _tabLabel(AccountTab tab, bool bangla) {
  switch (tab) {
    case AccountTab.overview:
      return pick(bangla, 'Overview', 'সারসংক্ষেপ');
    case AccountTab.orders:
      return pick(bangla, 'Orders', 'অর্ডার');
    case AccountTab.saved:
      return pick(bangla, 'Saved', 'সংরক্ষিত');
    case AccountTab.profile:
      return pick(bangla, 'Profile', 'প্রোফাইল');
  }
}

/// A rounded panel used across the account tabs.
class AccountCard extends StatelessWidget {
  const AccountCard({super.key, required this.child, this.padding = const EdgeInsets.all(14)});

  final Widget child;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final menu = context.menu;
    return Container(
      width: double.infinity,
      padding: padding,
      decoration: BoxDecoration(
        color: menu.palette.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: menu.palette.line),
      ),
      child: child,
    );
  }
}

// ---- overview -------------------------------------------------------------------------------

class OverviewTab extends ConsumerWidget {
  const OverviewTab({super.key, required this.data, required this.account, required this.onSignOut});

  final PublicMenuData data;
  final CustomerAccount account;
  final VoidCallback onSignOut;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final menu = context.menu;
    final bangla = menu.bangla;
    final loyalty = account.loyalty;
    final rules = ref.watch(growthOptionsProvider(data.branch.id)).valueOrNull?.loyalty;
    final worth = rules == null ? 0.0 : pointsValue(loyalty.balance, rules.redeemValue);
    final tier = loyalty.tierName(bangla: bangla);
    final progress = tierProgressText(loyalty, bangla: bangla);
    final birthday = birthdayText(account.customer, bangla: bangla);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (loyalty.enabled) ...[
          Container(
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(
              color: menu.brand,
              borderRadius: BorderRadius.circular(20),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  pick(bangla, 'Your points', 'আপনার পয়েন্ট'),
                  style: menu.text(13, weight: FontWeight.w700, color: menu.onBrand.withValues(alpha: 0.8)),
                ),
                const SizedBox(height: 4),
                Text(
                  formatAmount(loyalty.balance, bangla: bangla),
                  style: withTabularFigures(menu.text(36, weight: FontWeight.w800, color: menu.onBrand, height: 1.1)),
                ),
                if (worth > 0.004)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(
                      pick(
                        bangla,
                        'Worth ${formatMoney(worth, currency: menu.currency)}',
                        '${formatMoney(worth, currency: menu.currency, bangla: true)} মূল্যের',
                      ),
                      style: menu.text(13.5, color: menu.onBrand.withValues(alpha: 0.9)),
                    ),
                  ),
                if (tier != null) ...[
                  const SizedBox(height: 14),
                  Row(
                    children: [
                      Icon(Icons.workspace_premium_outlined, size: 18, color: menu.onBrand),
                      const SizedBox(width: 6),
                      Text(tier, style: menu.text(14.5, weight: FontWeight.w800, color: menu.onBrand)),
                    ],
                  ),
                ],
                if (progress.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(999),
                    child: LinearProgressIndicator(
                      value: tierProgress(loyalty),
                      minHeight: 6,
                      backgroundColor: menu.onBrand.withValues(alpha: 0.25),
                      valueColor: AlwaysStoppedAnimation<Color>(menu.onBrand),
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(progress, style: menu.text(12.5, color: menu.onBrand.withValues(alpha: 0.9))),
                ],
              ],
            ),
          ),
          if (rules != null && rules.enabled) ...[
            const SizedBox(height: 10),
            Text(
              rules.earnText(bangla: bangla, currency: menu.currency),
              style: menu.text(12.5, color: menu.palette.muted, height: 1.4),
            ),
          ],
          const SizedBox(height: 18),
          Text(pick(bangla, 'Points history', 'পয়েন্টের হিসাব'), style: menu.text(15, weight: FontWeight.w800)),
          const SizedBox(height: 8),
          if (loyalty.transactions.isEmpty)
            AccountCard(
              child: Text(
                pick(bangla, 'No points yet. Order to start earning.', 'এখনো পয়েন্ট নেই। অর্ডার করে জমানো শুরু করুন।'),
                style: menu.text(13.5, color: menu.palette.muted),
              ),
            )
          else
            AccountCard(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
              child: Column(
                children: [
                  for (final t in loyalty.transactions.take(10)) _TransactionRow(transaction: t),
                ],
              ),
            ),
        ] else
          AccountCard(
            child: Text(
              pick(
                bangla,
                'You are signed in. Your orders, saved dishes and addresses are on the other tabs.',
                'আপনি সাইন ইন করেছেন। অর্ডার, প্রিয় খাবার ও ঠিকানা অন্য ট্যাবে আছে।',
              ),
              style: menu.text(13.5, color: menu.palette.muted, height: 1.45),
            ),
          ),
        if (birthday.isNotEmpty) ...[
          const SizedBox(height: 14),
          AccountCard(
            child: Row(
              children: [
                Icon(Icons.cake_outlined, size: 20, color: menu.accent),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    pick(bangla, 'Birthday: $birthday', 'জন্মদিন: $birthday'),
                    style: menu.text(13.5, weight: FontWeight.w700),
                  ),
                ),
              ],
            ),
          ),
        ],
        const SizedBox(height: 22),
        OutlinedButton.icon(
          onPressed: onSignOut,
          icon: const Icon(Icons.logout_rounded, size: 18),
          label: Text(pick(bangla, 'Sign out', 'সাইন আউট')),
          style: OutlinedButton.styleFrom(
            foregroundColor: menu.palette.muted,
            side: BorderSide(color: menu.palette.line),
            minimumSize: const Size.fromHeight(46),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
          ),
        ),
      ],
    );
  }
}

class _TransactionRow extends StatelessWidget {
  const _TransactionRow({required this.transaction});

  final LoyaltyTransaction transaction;

  @override
  Widget build(BuildContext context) {
    final menu = context.menu;
    final bangla = menu.bangla;
    final t = transaction;
    final sign = t.isGain ? '+' : '-';
    final amount = '$sign${formatAmount(t.points.abs(), bangla: bangla)}';
    final when = t.createdAt == null ? '' : formatWhen(t.createdAt!.toLocal(), bangla: bangla);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(loyaltyKindLabel(t.kind, bangla: bangla), style: menu.text(14, weight: FontWeight.w700)),
                if (when.isNotEmpty) Text(when, style: menu.text(12, color: menu.palette.muted)),
              ],
            ),
          ),
          Text(
            amount,
            style: withTabularFigures(
              menu.text(15, weight: FontWeight.w800, color: t.isGain ? menu.palette.open : menu.palette.muted),
            ),
          ),
        ],
      ),
    );
  }
}

// ---- orders ---------------------------------------------------------------------------------

class OrdersTab extends ConsumerStatefulWidget {
  const OrdersTab({
    super.key,
    required this.data,
    required this.token,
    required this.onReordered,
    this.ordering,
  });

  final PublicMenuData data;
  final String token;
  final OrderingSession? ordering;
  final VoidCallback onReordered;

  @override
  ConsumerState<OrdersTab> createState() => _OrdersTabState();
}

class _OrdersTabState extends ConsumerState<OrdersTab> {
  String? _busy;
  String? _notice;
  bool _canOpenCart = false;

  String get _businessId => widget.data.business.id;

  Future<void> _again(CustomerOrderSummary order) async {
    final bangla = context.menu.bangla;
    final ordering = widget.ordering;
    if (ordering == null || !ordering.canOrder) {
      setState(() {
        _notice = pick(bangla, 'Ordering is not available right now.', 'এখন অর্ডার নেওয়া হচ্ছে না।');
        _canOpenCart = false;
      });
      return;
    }
    setState(() {
      _busy = order.publicToken;
      _notice = null;
    });
    try {
      final plan = await ref.read(accountRepositoryProvider).reorder(_businessId, widget.token, order.publicToken);
      if (!mounted) return;
      if (plan == null) {
        setState(() {
          _busy = null;
          _notice = accountErrorText('not_found', bangla: bangla);
        });
        return;
      }
      var combos = const <PublicCombo>[];
      if (plan.lines.any((l) => l.isCombo)) {
        try {
          combos = await ref.read(publicCombosProvider(widget.data.branch.id).future);
        } catch (_) {
          combos = const <PublicCombo>[];
        }
      }
      if (!mounted) return;
      final outcome = buildReorder(plan, widget.data, combos, bangla: bangla);
      for (final line in outcome.lines) {
        ordering.cart.add(line);
      }
      if (outcome.isEmpty) {
        setState(() {
          _busy = null;
          _canOpenCart = false;
          _notice = pick(
            bangla,
            'None of these dishes can be ordered again right now.',
            'এই খাবারগুলোর কোনোটিই এখন আবার অর্ডার করা যাচ্ছে না।',
          );
        });
        return;
      }
      if (!outcome.hasSkipped) {
        widget.onReordered();
        return;
      }
      setState(() {
        _busy = null;
        _canOpenCart = true;
        _notice = pick(
          bangla,
          'Added to your cart. Left out because they are not available now: ${outcome.skipped.join(', ')}.',
          'কার্টে যোগ হয়েছে। এখন পাওয়া যাচ্ছে না বলে বাদ গেছে: ${outcome.skipped.join(', ')}।',
        );
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _busy = null;
        _notice = accountErrorText(null, bangla: bangla);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final menu = context.menu;
    final bangla = menu.bangla;
    final async = ref.watch(customerOrdersProvider(_businessId));
    return async.when(
      loading: () => const Padding(
        padding: EdgeInsets.symmetric(vertical: 40),
        child: Center(child: CircularProgressIndicator()),
      ),
      error: (_, __) => CheckoutNotice(messages: [accountErrorText(null, bangla: bangla)], caution: true),
      data: (orders) {
        if (orders.isEmpty) {
          return AccountCard(
            child: Text(
              pick(bangla, 'You have not placed an order here yet.', 'এখানে আপনি এখনো কোনো অর্ডার করেননি।'),
              style: menu.text(13.5, color: menu.palette.muted),
            ),
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (_notice != null) ...[
              CheckoutNotice(messages: [_notice!], caution: !_canOpenCart),
              if (_canOpenCart)
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton(
                    onPressed: widget.onReordered,
                    child: Text(
                      pick(bangla, 'Open cart', 'কার্ট খুলুন'),
                      style: menu.text(14, weight: FontWeight.w800, color: menu.accent),
                    ),
                  ),
                ),
              const SizedBox(height: 8),
            ],
            for (final order in orders)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: _OrderCard(
                  order: order,
                  busy: _busy == order.publicToken,
                  onAgain: widget.ordering == null ? null : () => _again(order),
                ),
              ),
          ],
        );
      },
    );
  }
}

class _OrderCard extends StatelessWidget {
  const _OrderCard({required this.order, required this.busy, required this.onAgain});

  final CustomerOrderSummary order;
  final bool busy;
  final VoidCallback? onAgain;

  @override
  Widget build(BuildContext context) {
    final menu = context.menu;
    final bangla = menu.bangla;
    final no = bangla ? toBanglaDigits(order.orderNo) : order.orderNo;
    final when = order.placedAt == null ? '' : formatWhen(order.placedAt!.toLocal(), bangla: bangla);
    final summary = order.itemsSummary(bangla: bangla);
    return AccountCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(pick(bangla, 'Order $no', 'অর্ডার $no'), style: menu.text(15, weight: FontWeight.w800)),
              ),
              Text(
                formatMoney(order.total, currency: order.currency, bangla: bangla),
                style: withTabularFigures(menu.text(15, weight: FontWeight.w800)),
              ),
            ],
          ),
          const SizedBox(height: 2),
          Text(
            [
              if (when.isNotEmpty) when,
              statusLabel(order.status, bangla: bangla, orderType: order.orderType),
              if (order.orderType != null) orderTypeLabel(order.orderType, bangla: bangla),
            ].join('  |  '),
            style: menu.text(12.5, color: menu.palette.muted),
          ),
          if (summary.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(summary, style: menu.text(13.5, height: 1.4)),
          ],
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  onPressed: () => context.go(AppRoutes.publicOrder(order.publicToken)),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: menu.accent,
                    side: BorderSide(color: menu.palette.line),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                  child: Text(
                    order.isDone && !order.reviewed
                        ? pick(bangla, 'Details and review', 'বিস্তারিত ও রিভিউ')
                        : pick(bangla, 'Track', 'দেখুন'),
                  ),
                ),
              ),
              if (onAgain != null) ...[
                const SizedBox(width: 10),
                Expanded(
                  child: FilledButton(
                    onPressed: busy ? null : onAgain,
                    style: FilledButton.styleFrom(
                      backgroundColor: menu.brand,
                      foregroundColor: menu.onBrand,
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                    ),
                    child: busy
                        ? SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2.2, color: menu.onBrand),
                          )
                        : Text(pick(bangla, 'Order again', 'আবার অর্ডার')),
                  ),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }
}
