import '../../core/logic/money.dart';
import '../../core/utils/json_utils.dart';
import 'order_settings_models.dart' show FieldErrors;

/// A whole number from a text box, or null when empty or not a number.
int? _whole(String text) {
  final value = parseMoneyText(text);
  if (value == null || value != value.roundToDouble()) return null;
  return value.toInt();
}

/// Kitchen screen, scheduled order and table service switches of a branch
/// (the Operations settings screen). The screen keeps the number boxes as text;
/// this class checks them and turns them into the columns of `order_settings`.
class OperationsInput {
  const OperationsInput({
    this.itemTracking = false,
    this.partialReady = false,
    this.delayAfter = '0',
    this.scheduledLead = '60',
    this.slotCapacity = '0',
    this.customerCanReschedule = true,
    this.changeCutoff = '60',
    this.callWaiter = true,
    this.requestBill = true,
  });

  final bool itemTracking;
  final bool partialReady;
  final String delayAfter;
  final String scheduledLead;
  final String slotCapacity;
  final bool customerCanReschedule;
  final String changeCutoff;
  final bool callWaiter;
  final bool requestBill;

  static const String selectColumns = 'branch_id, kds_item_tracking, kds_partial_ready, '
      'kds_delay_after_min, kds_scheduled_lead_min, slot_capacity, customer_can_reschedule, '
      'scheduled_change_cutoff_min, call_waiter_enabled, request_bill_enabled';

  factory OperationsInput.fromRow(Map<String, dynamic> j) => OperationsInput(
        itemTracking: j.boolean('kds_item_tracking'),
        partialReady: j.boolean('kds_partial_ready'),
        delayAfter: '${j.integer('kds_delay_after_min')}',
        scheduledLead: '${j.intOrNull('kds_scheduled_lead_min') ?? 60}',
        slotCapacity: '${j.integer('slot_capacity')}',
        customerCanReschedule: j.boolean('customer_can_reschedule', fallback: true),
        changeCutoff: '${j.intOrNull('scheduled_change_cutoff_min') ?? 60}',
        callWaiter: j.boolean('call_waiter_enabled', fallback: true),
        requestBill: j.boolean('request_bill_enabled', fallback: true),
      );

  /// Errors by field key; empty means the form can be saved.
  FieldErrors validate() {
    final errors = <String, String>{};
    void range(String key, String text, int min, int max, String what) {
      final value = _whole(text);
      if (value == null || value < min || value > max) {
        errors[key] = 'Enter $what from $min to $max.';
      }
    }

    range('delayAfter', delayAfter, 0, 240, 'minutes');
    range('scheduledLead', scheduledLead, 0, 720, 'minutes');
    range('slotCapacity', slotCapacity, 0, 200, 'a number of orders');
    range('changeCutoff', changeCutoff, 0, 1440, 'minutes');
    return errors;
  }

  /// Things worth knowing that do not stop saving.
  List<String> warnings() {
    final notes = <String>[];
    if (partialReady && !itemTracking) {
      notes.add('Partial ready only works while the kitchen marks dishes one by one. Turn on dish tracking too.');
    }
    if (!callWaiter && !requestBill) {
      notes.add('Guests at a table will not see the table service buttons.');
    }
    return notes;
  }

  Map<String, dynamic> toUpdate() => {
        'kds_item_tracking': itemTracking,
        'kds_partial_ready': itemTracking && partialReady,
        'kds_delay_after_min': _whole(delayAfter) ?? 0,
        'kds_scheduled_lead_min': _whole(scheduledLead) ?? 60,
        'slot_capacity': _whole(slotCapacity) ?? 0,
        'customer_can_reschedule': customerCanReschedule,
        'scheduled_change_cutoff_min': _whole(changeCutoff) ?? 60,
        'call_waiter_enabled': callWaiter,
        'request_bill_enabled': requestBill,
      };
}
