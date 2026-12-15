import 'package:ez_menu/features/order_settings/operations_models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('OperationsInput.fromRow', () {
    test('reads the columns of order_settings', () {
      final input = OperationsInput.fromRow({
        'kds_item_tracking': true,
        'kds_partial_ready': true,
        'kds_delay_after_min': 12,
        'kds_scheduled_lead_min': 45,
        'slot_capacity': 8,
        'customer_can_reschedule': false,
        'scheduled_change_cutoff_min': 90,
        'call_waiter_enabled': false,
        'request_bill_enabled': true,
      });
      expect(input.itemTracking, isTrue);
      expect(input.partialReady, isTrue);
      expect(input.delayAfter, '12');
      expect(input.scheduledLead, '45');
      expect(input.slotCapacity, '8');
      expect(input.customerCanReschedule, isFalse);
      expect(input.changeCutoff, '90');
      expect(input.callWaiter, isFalse);
      expect(input.requestBill, isTrue);
    });

    test('a row without the new columns gets the defaults of the database', () {
      final input = OperationsInput.fromRow(const <String, dynamic>{});
      expect(input.itemTracking, isFalse);
      expect(input.partialReady, isFalse);
      expect(input.delayAfter, '0');
      expect(input.scheduledLead, '60');
      expect(input.slotCapacity, '0');
      expect(input.customerCanReschedule, isTrue);
      expect(input.changeCutoff, '60');
      expect(input.callWaiter, isTrue);
      expect(input.requestBill, isTrue);
    });

    test('the select list names every column that is read', () {
      for (final column in [
        'kds_item_tracking',
        'kds_partial_ready',
        'kds_delay_after_min',
        'kds_scheduled_lead_min',
        'slot_capacity',
        'customer_can_reschedule',
        'scheduled_change_cutoff_min',
        'call_waiter_enabled',
        'request_bill_enabled',
      ]) {
        expect(OperationsInput.selectColumns.contains(column), isTrue, reason: column);
      }
    });
  });

  group('validate', () {
    test('the defaults are fine', () {
      expect(const OperationsInput().validate(), isEmpty);
    });

    test('numbers must be whole and inside their range', () {
      final errors = const OperationsInput(
        delayAfter: '241',
        scheduledLead: '-1',
        slotCapacity: '2.5',
        changeCutoff: 'abc',
      ).validate();
      expect(errors.keys.toSet(), {'delayAfter', 'scheduledLead', 'slotCapacity', 'changeCutoff'});
      expect(errors['delayAfter'], 'Enter minutes from 0 to 240.');
      expect(errors['slotCapacity'], 'Enter a number of orders from 0 to 200.');
    });

    test('the limits themselves are accepted', () {
      final errors = const OperationsInput(
        delayAfter: '240',
        scheduledLead: '720',
        slotCapacity: '200',
        changeCutoff: '1440',
      ).validate();
      expect(errors, isEmpty);
      expect(
        const OperationsInput(delayAfter: '0', scheduledLead: '0', slotCapacity: '0', changeCutoff: '0').validate(),
        isEmpty,
      );
    });

    test('an empty box is an error', () {
      expect(const OperationsInput(slotCapacity: '').validate().containsKey('slotCapacity'), isTrue);
    });
  });

  group('warnings', () {
    test('partial ready needs dish tracking', () {
      final notes = const OperationsInput(partialReady: true).warnings();
      expect(notes, hasLength(1));
      expect(notes.single.startsWith('Partial ready only works'), isTrue);
      expect(const OperationsInput(partialReady: true, itemTracking: true).warnings(), isEmpty);
    });

    test('both table service buttons off is worth a note', () {
      final notes = const OperationsInput(callWaiter: false, requestBill: false).warnings();
      expect(notes, hasLength(1));
      expect(const OperationsInput(callWaiter: false).warnings(), isEmpty);
    });
  });

  group('toUpdate', () {
    test('turns the boxes into numbers', () {
      final update = const OperationsInput(
        itemTracking: true,
        partialReady: true,
        delayAfter: '15',
        scheduledLead: '30',
        slotCapacity: '6',
        changeCutoff: '120',
        customerCanReschedule: false,
        callWaiter: false,
      ).toUpdate();
      expect(update['kds_item_tracking'], true);
      expect(update['kds_partial_ready'], true);
      expect(update['kds_delay_after_min'], 15);
      expect(update['kds_scheduled_lead_min'], 30);
      expect(update['slot_capacity'], 6);
      expect(update['scheduled_change_cutoff_min'], 120);
      expect(update['customer_can_reschedule'], false);
      expect(update['call_waiter_enabled'], false);
      expect(update['request_bill_enabled'], true);
    });

    test('partial ready is never saved without dish tracking', () {
      expect(const OperationsInput(partialReady: true).toUpdate()['kds_partial_ready'], false);
    });

    test('unreadable numbers fall back to the safe defaults', () {
      final update = const OperationsInput(delayAfter: 'x', scheduledLead: '', slotCapacity: '?', changeCutoff: '')
          .toUpdate();
      expect(update['kds_delay_after_min'], 0);
      expect(update['kds_scheduled_lead_min'], 60);
      expect(update['slot_capacity'], 0);
      expect(update['scheduled_change_cutoff_min'], 60);
    });
  });
}
