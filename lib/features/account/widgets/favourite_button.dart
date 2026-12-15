import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../ordering/order_labels.dart';
import '../../public_menu/widgets/menu_scope.dart';
import '../account_providers.dart';
import '../account_repository.dart';
import '../customer_token.dart';

/// A heart that saves a dish to the signed in customer's favourites. Shows
/// nothing when nobody is signed in.
class FavouriteButton extends ConsumerStatefulWidget {
  const FavouriteButton({super.key, required this.businessId, required this.itemId});

  final String businessId;
  final String itemId;

  @override
  ConsumerState<FavouriteButton> createState() => _FavouriteButtonState();
}

class _FavouriteButtonState extends ConsumerState<FavouriteButton> {
  bool _busy = false;

  Future<void> _toggle(String token) async {
    setState(() => _busy = true);
    try {
      await ref.read(accountRepositoryProvider).toggleFavourite(widget.businessId, token, widget.itemId);
      ref.invalidate(customerAccountProvider(widget.businessId));
      await ref.read(customerAccountProvider(widget.businessId).future);
    } catch (_) {
      // The heart simply keeps its old state.
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final token = ref.watch(customerTokenProvider(widget.businessId));
    if (token == null) return const SizedBox.shrink();
    final account = ref.watch(customerAccountProvider(widget.businessId)).valueOrNull;
    if (account == null) return const SizedBox.shrink();
    final saved = account.favourites.any((f) => f.itemId == widget.itemId);
    final menu = context.menu;
    final bangla = menu.bangla;
    return IconButton(
      tooltip: saved
          ? pick(bangla, 'Remove from favourites', 'প্রিয় থেকে সরান')
          : pick(bangla, 'Save as favourite', 'প্রিয় হিসেবে রাখুন'),
      onPressed: _busy ? null : () => _toggle(token),
      icon: Icon(
        saved ? Icons.favorite_rounded : Icons.favorite_border_rounded,
        color: saved ? menu.accent : menu.palette.muted,
      ),
    );
  }
}
