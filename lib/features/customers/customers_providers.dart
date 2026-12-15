import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/session/session_providers.dart';
import 'customer_models.dart';
import 'customers_repository.dart';

/// What the customer list is asked for: search words, order, consent filter and
/// how many rows to load (it grows when the person asks for more).
class CustomerQuery {
  const CustomerQuery({
    this.search = '',
    this.sort = 'recent',
    this.consentOnly = false,
    this.limit = 50,
  });

  final String search;
  final String sort;
  final bool consentOnly;
  final int limit;

  CustomerQuery copyWith({String? search, String? sort, bool? consentOnly, int? limit}) => CustomerQuery(
        search: search ?? this.search,
        sort: sort ?? this.sort,
        consentOnly: consentOnly ?? this.consentOnly,
        limit: limit ?? this.limit,
      );
}

class CustomerQueryNotifier extends AutoDisposeNotifier<CustomerQuery> {
  @override
  CustomerQuery build() => const CustomerQuery();

  void search(String text) => state = state.copyWith(search: text.trim(), limit: 50);

  void sortBy(String sort) => state = state.copyWith(sort: sort, limit: 50);

  void consentOnly(bool value) => state = state.copyWith(consentOnly: value, limit: 50);

  void more() => state = state.copyWith(limit: state.limit + 50);
}

final customerQueryProvider = NotifierProvider.autoDispose<CustomerQueryNotifier, CustomerQuery>(
  CustomerQueryNotifier.new,
);

final customersProvider = FutureProvider.autoDispose<CustomerPage>((ref) async {
  final businessId = ref.watch(currentBusinessIdProvider);
  final query = ref.watch(customerQueryProvider);
  if (businessId == null) return const CustomerPage();
  return ref.watch(customersRepositoryProvider).list(
        businessId,
        search: query.search.isEmpty ? null : query.search,
        sort: query.sort,
        consentOnly: query.consentOnly,
        limit: query.limit,
      );
});

final customerProfileProvider = FutureProvider.autoDispose.family<CustomerProfile, String>((ref, id) {
  return ref.watch(customersRepositoryProvider).profile(id);
});
