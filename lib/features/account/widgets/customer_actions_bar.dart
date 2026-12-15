import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../booking/booking_repository.dart';
import '../../ordering/growth_repository.dart';
import '../../ordering/order_labels.dart';
import '../../public_menu/public_menu_models.dart';
import '../../public_menu/widgets/menu_scope.dart';
import '../account_providers.dart';
import '../customer_token.dart';

/// Two quick actions under the restaurant header: reserve a table (when the
/// branch takes reservations) and sign in or open the account (when the
/// restaurant has accounts switched on). Shows nothing when neither applies.
///
/// Watching the saved sign in here is also what restores a customer who
/// signed in on an earlier visit, so the cart and checkout know them.
class CustomerActionsBar extends ConsumerWidget {
  const CustomerActionsBar({
    super.key,
    required this.data,
    required this.onReserve,
    required this.onAccount,
  });

  final PublicMenuData data;
  final VoidCallback onReserve;
  final VoidCallback onAccount;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final businessId = data.business.id;
    final branchId = data.branch.id;
    ref.watch(customerSessionProvider(businessId));
    final token = ref.watch(customerTokenProvider(businessId));
    final canBook = ref.watch(bookingInfoProvider(branchId)).valueOrNull?.enabled ?? false;
    final options = ref.watch(growthOptionsProvider(branchId)).valueOrNull;
    final accounts = options?.accountsEnabled ?? false;
    if (!canBook && !accounts) return const SizedBox.shrink();

    final menu = context.menu;
    final bangla = menu.bangla;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
      child: Wrap(
        spacing: 10,
        runSpacing: 10,
        children: [
          if (canBook)
            _ActionChip(
              icon: Icons.event_seat_outlined,
              label: pick(bangla, 'Reserve a table', 'টেবিল বুক করুন'),
              onTap: onReserve,
            ),
          if (accounts)
            _ActionChip(
              icon: token == null ? Icons.login_rounded : Icons.person_outline_rounded,
              label: token == null
                  ? pick(bangla, 'Sign in', 'সাইন ইন')
                  : pick(bangla, 'My account', 'আমার অ্যাকাউন্ট'),
              onTap: onAccount,
            ),
        ],
      ),
    );
  }
}

class _ActionChip extends StatelessWidget {
  const _ActionChip({required this.icon, required this.label, required this.onTap});

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final menu = context.menu;
    return Semantics(
      button: true,
      label: label,
      child: Material(
        color: menu.palette.surface,
        borderRadius: BorderRadius.circular(999),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(999),
              border: Border.all(color: menu.palette.line),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 18, color: menu.accent),
                const SizedBox(width: 8),
                Text(label, style: menu.text(13.5, weight: FontWeight.w800)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
