import 'package:ez_menu/features/orders/order_actions.dart';
import 'package:ez_menu/features/orders/order_permissions.dart';
import 'package:flutter_test/flutter_test.dart';

const kitchen = OrderPermissions(MemberRole.kitchen);
const waiter = OrderPermissions(MemberRole.waiter);
const cashier = OrderPermissions(MemberRole.cashier);
const manager = OrderPermissions(MemberRole.manager);

void main() {
  group('nextStep follows the database rules', () {
    test('new to confirmed', () {
      final s = nextStep('new', 'dine_in')!;
      expect(s.toStatus, 'confirmed');
      expect(s.label, 'Accept order');
    });

    test('confirmed to preparing, preparing to ready', () {
      expect(nextStep('confirmed', 'takeaway')!.toStatus, 'preparing');
      expect(nextStep('preparing', 'takeaway')!.toStatus, 'ready');
    });

    test('ready depends on the order type', () {
      expect(nextStep('ready', 'dine_in')!.toStatus, 'served');
      expect(nextStep('ready', 'dine_in')!.label, 'Mark served');
      expect(nextStep('ready', 'takeaway')!.toStatus, 'served');
      expect(nextStep('ready', 'takeaway')!.label, 'Mark handed over');
      expect(nextStep('ready', 'delivery')!.toStatus, 'out_for_delivery');
    });

    test('out for delivery to served (delivered)', () {
      final s = nextStep('out_for_delivery', 'delivery')!;
      expect(s.toStatus, 'served');
      expect(s.label, 'Mark delivered');
    });

    test('served to completed', () {
      expect(nextStep('served', 'dine_in')!.toStatus, 'completed');
    });

    test('nothing after the end, nothing while waiting for the gateway', () {
      for (final s in ['completed', 'cancelled', 'rejected', 'pending_payment']) {
        expect(nextStep(s, 'dine_in'), isNull, reason: s);
      }
    });

    test('every step has wording', () {
      for (final status in ['new', 'confirmed', 'preparing', 'ready', 'out_for_delivery', 'served']) {
        for (final type in ['dine_in', 'takeaway', 'delivery']) {
          final step = nextStep(status, type);
          if (status == 'out_for_delivery' && type != 'delivery') {
            // The status exists only for delivery, but the rule does not care.
          }
          expect(step!.label, isNotEmpty);
          expect(step.doneText, isNotEmpty);
        }
      }
    });
  });

  group('cancel and decline', () {
    test('which statuses can be cancelled', () {
      for (final s in ['pending_payment', 'new', 'confirmed', 'preparing', 'ready', 'out_for_delivery']) {
        expect(canCancelStatus(s), isTrue, reason: s);
      }
      for (final s in ['served', 'completed', 'cancelled', 'rejected']) {
        expect(canCancelStatus(s), isFalse, reason: s);
      }
    });

    test('a new order is declined, others are cancelled', () {
      expect(isDecline('new'), isTrue);
      expect(cancelTarget('new'), 'rejected');
      expect(cancelButtonLabel('new'), 'Decline order');
      expect(cancelTarget('preparing'), 'cancelled');
      expect(cancelTarget('pending_payment'), 'cancelled');
      expect(cancelButtonLabel('preparing'), 'Cancel order');
    });
  });

  group('primary action', () {
    PrimaryAction? primary(String status, OrderPermissions can, {String type = 'dine_in', double due = 0}) =>
        primaryActionFor(status: status, orderType: type, amountDue: due, can: can);

    test('the kitchen can accept and cook', () {
      expect(primary('new', kitchen)!.text, 'Accept order');
      expect(primary('preparing', kitchen)!.text, 'Mark ready');
    });

    test('nobody without a role gets a button', () {
      expect(primary('new', OrderPermissions.none), isNull);
    });

    test('a served order with money due asks for payment', () {
      final a = primary('served', cashier, due: 250)!;
      expect(a.kind, PrimaryKind.collectPayment);
      expect(a.text, 'Collect payment');
    });

    test('a waiter cannot collect, so there is no button', () {
      expect(primary('served', waiter, due: 250), isNull);
      expect(waitingNote(status: 'served', amountDue: 250, can: waiter), isNotNull);
    });

    test('a settled served order can be completed', () {
      final a = primary('served', waiter)!;
      expect(a.kind, PrimaryKind.advance);
      expect(a.step!.toStatus, 'completed');
    });

    test('waiting for the gateway has no button but a note', () {
      expect(primary('pending_payment', manager), isNull);
      expect(waitingNote(status: 'pending_payment', amountDue: 100, can: manager), contains('online'));
    });

    test('finished orders have nothing to do', () {
      expect(primary('completed', manager), isNull);
      expect(primary('cancelled', manager), isNull);
    });

    test('no note when nothing is blocking', () {
      expect(waitingNote(status: 'preparing', amountDue: 0, can: kitchen), isNull);
      expect(waitingNote(status: 'served', amountDue: 100, can: cashier), isNull);
    });
  });

  group('secondary actions', () {
    List<SecondaryAction> secondary(
      String status,
      OrderPermissions can, {
      double due = 0,
      double refundable = 0,
      bool collectIsPrimary = false,
    }) =>
        secondaryActionsFor(
          status: status,
          amountDue: due,
          refundable: refundable,
          can: can,
          primaryIsCollect: collectIsPrimary,
        );

    test('kitchen staff only get the receipt', () {
      expect(secondary('preparing', kitchen, due: 100), [SecondaryAction.receipt]);
    });

    test('cashier on a running unpaid order', () {
      expect(secondary('preparing', cashier, due: 100), [
        SecondaryAction.collectPayment,
        SecondaryAction.editItems,
        SecondaryAction.receipt,
        SecondaryAction.cancel,
      ]);
    });

    test('collect is not repeated when it is the primary action', () {
      expect(
        secondary('served', cashier, due: 100, collectIsPrimary: true).contains(SecondaryAction.collectPayment),
        isFalse,
      );
    });

    test('editing stops once the order is ready', () {
      expect(secondary('ready', manager).contains(SecondaryAction.editItems), isFalse);
      expect(secondary('confirmed', manager).contains(SecondaryAction.editItems), isTrue);
    });

    test('refund needs money to give back and permission', () {
      expect(secondary('completed', manager, refundable: 300).contains(SecondaryAction.refund), isTrue);
      expect(secondary('completed', cashier, refundable: 300).contains(SecondaryAction.refund), isFalse);
      expect(secondary('completed', manager).contains(SecondaryAction.refund), isFalse);
    });

    test('a cancelled order can still be refunded and printed', () {
      final list = secondary('cancelled', manager, refundable: 300);
      expect(list, [SecondaryAction.refund, SecondaryAction.receipt]);
    });

    test('a discount needs the permission and an open order', () {
      expect(secondary('preparing', manager).contains(SecondaryAction.discount), isTrue);
      expect(secondary('served', manager, due: 100).contains(SecondaryAction.discount), isTrue);
      expect(secondary('preparing', cashier, due: 100).contains(SecondaryAction.discount), isFalse);
      expect(secondary('preparing', kitchen).contains(SecondaryAction.discount), isFalse);
    });

    test('the discount button sits after editing and before the refund', () {
      final list = secondary('served', manager, due: 100, refundable: 50);
      expect(list.indexOf(SecondaryAction.discount), greaterThan(list.indexOf(SecondaryAction.editItems)));
      expect(list.indexOf(SecondaryAction.discount), lessThan(list.indexOf(SecondaryAction.refund)));
    });

    test('no discount on finished orders or while the gateway is awaited', () {
      for (final status in ['completed', 'cancelled', 'rejected', 'pending_payment']) {
        expect(statusAllowsDiscount(status), isFalse, reason: status);
        expect(secondary(status, manager).contains(SecondaryAction.discount), isFalse, reason: status);
      }
      for (final status in ['new', 'confirmed', 'preparing', 'ready', 'out_for_delivery', 'served']) {
        expect(statusAllowsDiscount(status), isTrue, reason: status);
      }
    });

    test('no payment on a cancelled or online-pending order', () {
      expect(statusAllowsPayment('cancelled'), isFalse);
      expect(statusAllowsPayment('pending_payment'), isFalse);
      expect(statusAllowsPayment('completed'), isFalse);
      expect(statusAllowsPayment('served'), isTrue);
    });

    test('item edits only before ready', () {
      expect(statusAllowsItemEdit('new'), isTrue);
      expect(statusAllowsItemEdit('preparing'), isTrue);
      expect(statusAllowsItemEdit('ready'), isFalse);
      expect(statusAllowsItemEdit('pending_payment'), isFalse);
    });
  });

  group('reasons', () {
    test('lists end with Other and fit the order type', () {
      expect(cancelReasonsFor('new', 'dine_in').last, otherReason);
      expect(cancelReasonsFor('preparing', 'dine_in').last, otherReason);
      expect(cancelReasonsFor('new', 'delivery').contains('We do not deliver to that address'), isTrue);
      expect(cancelReasonsFor('new', 'dine_in').contains('We do not deliver to that address'), isFalse);
    });

    test('nothing chosen is an error', () {
      expect(checkReason().ok, isFalse);
      expect(checkReason().error, isNotNull);
    });

    test('a chip alone is enough', () {
      final r = checkReason(picked: 'An item is sold out');
      expect(r.ok, isTrue);
      expect(r.reason, 'An item is sold out');
    });

    test('Other needs words', () {
      expect(checkReason(picked: otherReason).ok, isFalse);
      final r = checkReason(picked: otherReason, typed: '  Power cut  ');
      expect(r.reason, 'Power cut');
    });

    test('typed text alone is accepted', () {
      expect(checkReason(typed: 'Rider fell ill').reason, 'Rider fell ill');
    });

    test('a chip and a note are joined', () {
      expect(checkReason(picked: 'Duplicate order', typed: 'same as #1040').reason,
          'Duplicate order: same as #1040');
    });

    test('long text is cut to what the database accepts', () {
      final r = checkReason(typed: 'x' * 400);
      expect(r.reason!.length, 300);
    });
  });
}
