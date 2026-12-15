import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/supabase/error_text.dart';
import '../../../core/widgets/widgets.dart';
import '../../ordering/order_labels.dart';
import '../../orders/staff_order_repository.dart';
import '../scheduled_logic.dart';
import '../scheduled_providers.dart';
import 'when_picker.dart';

/// Moves the time of a scheduled order. Returns true when the time was saved.
Future<bool> showRescheduleSheet(
  BuildContext context, {
  required String orderId,
  required String orderNo,
  required DateTime current,
}) async {
  final saved = await showAppSheet<bool>(
    context,
    title: 'Change the time',
    builder: (sheetContext) => _RescheduleBody(orderId: orderId, orderNo: orderNo, current: current),
  );
  return saved == true;
}

class _RescheduleBody extends ConsumerStatefulWidget {
  const _RescheduleBody({required this.orderId, required this.orderNo, required this.current});

  final String orderId;
  final String orderNo;
  final DateTime current;

  @override
  ConsumerState<_RescheduleBody> createState() => _RescheduleBodyState();
}

class _RescheduleBodyState extends ConsumerState<_RescheduleBody> {
  final TextEditingController _reason = TextEditingController();
  DateTime? _time;
  String? _error;
  bool _saving = false;

  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
  }

  Future<void> _pick() async {
    final picked = await pickWhen(
      context,
      initial: _time ?? widget.current,
      helpText: 'Move order ${widget.orderNo} to',
    );
    if (picked != null) setState(() => _time = picked);
  }

  Future<void> _save() async {
    final problem = rescheduleProblem(_time, DateTime.now(), current: widget.current);
    if (problem != null) {
      setState(() => _error = problem);
      return;
    }
    setState(() {
      _error = null;
      _saving = true;
    });
    try {
      await ref.read(staffOrderRepositoryProvider).reschedule(widget.orderId, _time!, reason: _reason.text);
      ref.invalidate(scheduledBoardProvider);
      if (mounted) Navigator.of(context).pop(true);
    } catch (error) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = friendlyError(error);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final board = ref.watch(scheduledBoardProvider).valueOrNull;
    final time = _time;
    Widget? load;
    if (time != null && board != null) {
      final count = slotCount(board, time, excludeOrderId: widget.orderId);
      final state = slotState(count, board.capacity);
      final text = count == 0
          ? 'Nothing else is booked at that time.'
          : '${slotStateText(count, board.capacity)} at that time.';
      load = Row(
        children: [
          Icon(
            state == SlotState.free ? Icons.event_available_rounded : Icons.event_busy_rounded,
            size: 18,
            color: state == SlotState.free ? palette.success : palette.warning,
          ),
          const SizedBox(width: Sp.sm),
          Expanded(
            child: Text(
              state == SlotState.full ? '$text You can still book it as staff.' : text,
              style: context.textStyles.bodySmall?.copyWith(
                color: state == SlotState.free ? palette.muted : palette.warning,
              ),
            ),
          ),
        ],
      );
    }

    return Padding(
      padding: EdgeInsets.fromLTRB(Sp.lg, 0, Sp.lg, Sp.xl + MediaQuery.viewInsetsOf(context).bottom),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Order #${widget.orderNo} is now set for ${formatWhen(widget.current)}.',
            style: context.textStyles.bodyMedium?.copyWith(color: palette.muted),
          ),
          const SizedBox(height: Sp.lg),
          Material(
            color: context.colors.surface,
            borderRadius: BorderRadius.circular(Rad.control),
            child: InkWell(
              borderRadius: BorderRadius.circular(Rad.control),
              onTap: _pick,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: Sp.lg, vertical: Sp.md),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(Rad.control),
                  border: Border.all(color: palette.line),
                ),
                child: Row(
                  children: [
                    Icon(Icons.schedule_rounded, color: palette.muted),
                    const SizedBox(width: Sp.md),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('New time', style: context.textStyles.bodySmall?.copyWith(color: palette.muted)),
                          Text(
                            time == null ? 'Choose a day and time' : formatWhen(time),
                            style: context.textStyles.bodyLarge?.copyWith(color: time == null ? palette.muted : null),
                          ),
                        ],
                      ),
                    ),
                    Icon(Icons.chevron_right_rounded, color: palette.muted),
                  ],
                ),
              ),
            ),
          ),
          if (load != null) ...[
            const SizedBox(height: Sp.sm),
            load,
          ],
          const SizedBox(height: Sp.lg),
          AppTextField(
            label: 'Reason',
            optional: true,
            controller: _reason,
            maxLength: 200,
            textCapitalization: TextCapitalization.sentences,
            hint: 'For example: the guest asked for a later time',
          ),
          if (_error != null) ...[
            const SizedBox(height: Sp.sm),
            Text(_error!, style: context.textStyles.bodySmall?.copyWith(color: palette.danger)),
          ],
          const SizedBox(height: Sp.lg),
          AppButton(
            label: 'Save the new time',
            icon: Icons.check_rounded,
            expand: true,
            loading: _saving,
            onPressed: _save,
          ),
          const SizedBox(height: Sp.sm),
          Text(
            'If the order has a mobile number and messages are switched on, the guest is told about the new time.',
            style: context.textStyles.bodySmall?.copyWith(color: palette.muted),
          ),
        ],
      ),
    );
  }
}
