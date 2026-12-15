import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/routes.dart';
import '../../core/logic/access.dart';
import '../../core/logic/money.dart';
import '../../core/session/session_providers.dart';
import '../../core/widgets/widgets.dart';
import '../growth/growth_format.dart';
import '../growth/growth_providers.dart';
import 'customer_models.dart';
import 'customers_providers.dart';

/// Everyone who signed in to order, with search, sorting and the totals the
/// restaurant needs to know its regulars.
class CustomersScreen extends ConsumerStatefulWidget {
  const CustomersScreen({super.key});

  @override
  ConsumerState<CustomersScreen> createState() => _CustomersScreenState();
}

class _CustomersScreenState extends ConsumerState<CustomersScreen> {
  final TextEditingController _search = TextEditingController();
  Timer? _debounce;

  @override
  void dispose() {
    _debounce?.cancel();
    _search.dispose();
    super.dispose();
  }

  void _onSearch(String text) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 350), () {
      if (mounted) ref.read(customerQueryProvider.notifier).search(text);
    });
  }

  Future<void> _reload() async {
    ref.invalidate(customersProvider);
    try {
      await ref.read(customersProvider.future);
    } catch (_) {
      // The list shows the error.
    }
  }

  @override
  Widget build(BuildContext context) {
    final access = ref.watch(accessProfileProvider);
    if (!access.has(Perm.customersContact)) {
      return const AppPage(
        title: 'Customers',
        body: EmptyState(
          icon: Icons.lock_outline_rounded,
          title: 'No access to customers',
          message: 'Ask the owner to give your role the customers permission.',
        ),
      );
    }
    final query = ref.watch(customerQueryProvider);
    final async = ref.watch(customersProvider);
    final currency = ref.watch(businessCurrencyProvider);
    final notifier = ref.read(customerQueryProvider.notifier);

    return AppPage(
      title: 'Customers',
      subtitle: 'Guests who signed in with their phone number',
      onRefresh: _reload,
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AppTextField(
            label: 'Search',
            hint: 'Name or phone number',
            controller: _search,
            prefixIcon: Icons.search_rounded,
            onChanged: _onSearch,
            textInputAction: TextInputAction.search,
          ),
          const SizedBox(height: Sp.md),
          SegmentedChoice<String>(
            label: 'Sort by',
            value: query.sort,
            onChanged: notifier.sortBy,
            options: const [
              ChoiceOption(value: 'recent', label: 'Recent'),
              ChoiceOption(value: 'spent', label: 'Spent'),
              ChoiceOption(value: 'orders', label: 'Orders'),
              ChoiceOption(value: 'points', label: 'Points'),
              ChoiceOption(value: 'name', label: 'Name'),
            ],
          ),
          const SizedBox(height: Sp.sm),
          SwitchRow(
            title: 'Agreed to offers',
            subtitle: 'Only guests who agreed to receive offers',
            value: query.consentOnly,
            onChanged: notifier.consentOnly,
          ),
          const SizedBox(height: Sp.lg),
          AsyncValueView<CustomerPage>(
            value: async,
            onRetry: _reload,
            loading: const SkeletonList(rows: 5),
            data: (page) {
              if (page.customers.isEmpty) {
                final searching = query.search.isNotEmpty || query.consentOnly;
                return EmptyState(
                  icon: Icons.groups_outlined,
                  title: searching ? 'No guests match' : 'No customers yet',
                  message: searching
                      ? 'Try a different name or number, or clear the filter.'
                      : 'Guests appear here after they sign in on your menu and order. '
                          'Turn customer accounts on in Loyalty and points.',
                );
              }
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(bottom: Sp.sm),
                    child: Text(
                      plural(page.total, 'customer'),
                      style: context.textStyles.labelLarge?.copyWith(color: context.palette.muted),
                    ),
                  ),
                  ListGroup(
                    children: [
                      for (final c in page.customers)
                        ListRow(
                          title: c.displayName,
                          subtitle: _subtitle(c, currency),
                          leading: const IconBadge(Icons.person_outline_rounded),
                          trailing: c.tier == null ? null : StatusPill(c.tier!, tone: PillTone.info),
                          showChevron: true,
                          onTap: () => context.push(AppRoutes.customerDetail(c.id)),
                        ),
                    ],
                  ),
                  if (page.customers.length < page.total) ...[
                    const SizedBox(height: Sp.lg),
                    AppButton(
                      label: 'Show more',
                      kind: AppButtonKind.secondary,
                      onPressed: notifier.more,
                    ),
                  ],
                ],
              );
            },
          ),
        ],
      ),
    );
  }

  String _subtitle(CustomerRow c, String currency) {
    final parts = <String>[
      if ((c.phone ?? '').isNotEmpty && (c.name ?? '').isNotEmpty) c.phone!,
      plural(c.orders, 'order'),
      '${formatMoney(c.spent, currency: currency)} spent',
      if (c.points > 0) '${c.points} points',
      if (c.lastOrderAt != null) 'last ${shortDate(c.lastOrderAt!)}',
    ];
    return parts.join(', ');
  }
}
