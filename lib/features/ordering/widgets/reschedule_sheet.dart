import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../public_menu/widgets/menu_scope.dart';
import '../order_labels.dart';
import '../ordering_repository.dart';
import 'checkout_parts.dart';

/// Lets the customer pick another time for a scheduled order from the times the
/// restaurant offers. Returns the chosen time, or null when dismissed.
Future<DateTime?> showCustomerRescheduleSheet(
  BuildContext context, {
  required MenuLook menu,
  required String branchId,
  required DateTime current,
}) {
  return showModalBottomSheet<DateTime>(
    context: context,
    isScrollControlled: true,
    backgroundColor: menu.palette.paper,
    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
    builder: (sheetContext) => MenuScope(
      style: menu,
      child: _RescheduleBody(branchId: branchId, current: current),
    ),
  );
}

class _RescheduleBody extends ConsumerStatefulWidget {
  const _RescheduleBody({required this.branchId, required this.current});

  final String branchId;
  final DateTime current;

  @override
  ConsumerState<_RescheduleBody> createState() => _RescheduleBodyState();
}

class _RescheduleBodyState extends ConsumerState<_RescheduleBody> {
  List<DateTime>? _slots;
  bool _failed = false;
  int _day = 0;
  DateTime? _pick;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _failed = false);
    try {
      final slots = await ref.read(orderingRepositoryProvider).slots(widget.branchId);
      if (mounted) setState(() => _slots = slots);
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final menu = context.menu;
    final bangla = menu.bangla;
    final slots = _slots;
    final days = <DateTime>[];
    for (final slot in slots ?? const <DateTime>[]) {
      if (!days.any((d) => d.year == slot.year && d.month == slot.month && d.day == slot.day)) days.add(slot);
    }
    final dayIndex = _day.clamp(0, days.isEmpty ? 0 : days.length - 1);
    final daySlots = days.isEmpty
        ? const <DateTime>[]
        : [
            for (final slot in slots!)
              if (slot.year == days[dayIndex].year && slot.month == days[dayIndex].month && slot.day == days[dayIndex].day)
                slot,
          ];

    Widget body;
    if (_failed) {
      body = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(pick(bangla, 'The times could not be loaded.', 'সময়গুলো লোড করা যায়নি।'),
              style: menu.text(14, color: menu.palette.muted)),
          const SizedBox(height: 10),
          PickChip(label: pick(bangla, 'Try again', 'আবার চেষ্টা করুন'), selected: false, onTap: _load),
        ],
      );
    } else if (slots == null) {
      body = const Padding(
        padding: EdgeInsets.symmetric(vertical: 28),
        child: Center(child: CircularProgressIndicator()),
      );
    } else if (slots.isEmpty) {
      body = Text(pick(bangla, 'No time slots are available right now.', 'এখন কোনো সময় পাওয়া যাচ্ছে না।'),
          style: menu.text(14, color: menu.palette.muted));
    } else {
      body = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            height: 38,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: days.length,
              separatorBuilder: (context, index) => const SizedBox(width: 8),
              itemBuilder: (context, i) => PickChip(
                label: i == 0 ? pick(bangla, 'Today', 'আজ') : formatDay(days[i], bangla: bangla),
                selected: i == dayIndex,
                onTap: () => setState(() => _day = i),
              ),
            ),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final slot in daySlots)
                PickChip(
                  label: formatClock(slot, bangla: bangla),
                  selected: _pick != null && _pick!.isAtSameMomentAs(slot),
                  onTap: () => setState(() => _pick = slot),
                ),
            ],
          ),
        ],
      );
    }

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 18, 20, 20),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(pick(bangla, 'Change the time', 'সময় বদলান'), style: menu.text(19, weight: FontWeight.w800)),
              const SizedBox(height: 4),
              Text(
                pick(bangla, 'Now set for ${formatWhen(widget.current, bangla: false)}.',
                    'এখন নির্ধারিত: ${formatWhen(widget.current, bangla: true)}।'),
                style: menu.text(13.5, color: menu.palette.muted),
              ),
              const SizedBox(height: 16),
              body,
              const SizedBox(height: 18),
              SizedBox(
                height: 48,
                child: FilledButton(
                  onPressed: _pick == null ? null : () => Navigator.of(context).pop(_pick),
                  style: FilledButton.styleFrom(
                    backgroundColor: menu.brand,
                    foregroundColor: menu.onBrand,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                  ),
                  child: Text(pick(bangla, 'Save the new time', 'নতুন সময় সংরক্ষণ করুন'),
                      style: menu.text(15, weight: FontWeight.w800, color: menu.onBrand)),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
