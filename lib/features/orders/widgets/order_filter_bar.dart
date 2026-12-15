import 'dart:async';

import 'package:flutter/material.dart';

import '../../../core/theme/app_theme.dart';
import '../order_summary.dart';

/// Search box plus quick filters for the live board.
class OrderFilterBar extends StatefulWidget {
  const OrderFilterBar({
    super.key,
    required this.filter,
    required this.onChanged,
    this.showUnpaid = true,
    this.hint = 'Search order number, name, phone or table',
  });

  final OrderFilter filter;
  final ValueChanged<OrderFilter> onChanged;
  final bool showUnpaid;
  final String hint;

  @override
  State<OrderFilterBar> createState() => _OrderFilterBarState();
}

class _OrderFilterBarState extends State<OrderFilterBar> {
  late final TextEditingController _controller =
      TextEditingController(text: widget.filter.query);
  Timer? _debounce;

  @override
  void dispose() {
    _debounce?.cancel();
    _controller.dispose();
    super.dispose();
  }

  void _typed(String text) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 250), () {
      widget.onChanged(widget.filter.copyWith(query: text));
    });
    setState(() {});
  }

  void _clear() {
    _controller.clear();
    _debounce?.cancel();
    widget.onChanged(widget.filter.copyWith(query: ''));
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final filter = widget.filter;
    Widget typeChip(String label, String? type, IconData icon) {
      final selected = filter.type == type;
      return ChoiceChip(
        avatar: Icon(icon, size: 17),
        label: Text(label),
        selected: selected,
        onSelected: (_) => widget.onChanged(filter.copyWith(type: type)),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        TextField(
          controller: _controller,
          onChanged: _typed,
          textInputAction: TextInputAction.search,
          decoration: InputDecoration(
            hintText: widget.hint,
            prefixIcon: Icon(Icons.search_rounded, color: palette.muted),
            suffixIcon: _controller.text.isEmpty
                ? null
                : IconButton(
                    tooltip: 'Clear search',
                    icon: const Icon(Icons.close_rounded),
                    onPressed: _clear,
                  ),
          ),
        ),
        const SizedBox(height: Sp.sm),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              typeChip('All types', null, Icons.apps_rounded),
              const SizedBox(width: 8),
              typeChip('Dine-in', 'dine_in', Icons.table_restaurant_outlined),
              const SizedBox(width: 8),
              typeChip('Takeaway', 'takeaway', Icons.shopping_bag_outlined),
              const SizedBox(width: 8),
              typeChip('Delivery', 'delivery', Icons.delivery_dining_outlined),
              if (widget.showUnpaid) ...[
                const SizedBox(width: 8),
                FilterChip(
                  avatar: const Icon(Icons.payments_outlined, size: 17),
                  label: const Text('Unpaid only'),
                  selected: filter.unpaidOnly,
                  onSelected: (on) => widget.onChanged(filter.copyWith(unpaidOnly: on)),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}
