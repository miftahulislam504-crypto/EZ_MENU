import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../../app/routes.dart';
import '../../../core/logic/money.dart';
import '../../../core/theme/app_theme.dart';
import '../../public_menu/widgets/menu_scope.dart';
import '../cart_logic.dart';
import '../order_labels.dart';
import '../order_memory.dart';

/// Orders placed from this device in the last few days, so a customer who
/// closed the page can open the live status again. Hidden when there are none.
class RecentOrdersStrip extends StatefulWidget {
  const RecentOrdersStrip({super.key, required this.branchId});

  final String branchId;

  @override
  State<RecentOrdersStrip> createState() => _RecentOrdersStripState();
}

class _RecentOrdersStripState extends State<RecentOrdersStrip> {
  List<RecentOrder> _orders = const <RecentOrder>[];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final all = await OrderMemory.loadRecent();
    if (!mounted) return;
    setState(() {
      _orders = [
        for (final order in all)
          if (order.branchId == null || order.branchId == widget.branchId) order,
      ];
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_orders.isEmpty) return const SizedBox.shrink();
    final menu = context.menu;
    final bangla = menu.bangla;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            pick(bangla, 'Your recent orders', 'আপনার সাম্প্রতিক অর্ডার'),
            style: menu.text(13, weight: FontWeight.w800, color: menu.palette.muted),
          ),
          const SizedBox(height: 8),
          SizedBox(
            height: 58,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: _orders.length,
              separatorBuilder: (_, __) => const SizedBox(width: 10),
              itemBuilder: (context, i) {
                final order = _orders[i];
                final no = bangla ? toBanglaDigits(order.orderNo) : order.orderNo;
                return Semantics(
                  button: true,
                  label: pick(bangla, 'Open order $no', 'অর্ডার $no খুলুন'),
                  child: Material(
                    color: menu.palette.surface,
                    borderRadius: BorderRadius.circular(14),
                    clipBehavior: Clip.antiAlias,
                    child: InkWell(
                      onTap: () => context.go(AppRoutes.publicOrder(order.token)),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('#$no', style: menu.text(14, weight: FontWeight.w800)),
                            Text(
                              '${formatAgo(order.placedAt, bangla: bangla)}  -  ${formatMoney(order.total, currency: order.currency, bangla: bangla)}',
                              style: withTabularFigures(menu.text(12, color: menu.palette.muted)),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}
