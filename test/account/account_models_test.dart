import 'package:ez_menu/features/account/account_models.dart';
import 'package:ez_menu/features/ordering/cart_logic.dart';
import 'package:ez_menu/features/ordering/growth_models.dart';
import 'package:ez_menu/features/ordering/order_models.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> accountJson() => {
      'customer': {
        'id': 'c1',
        'name': 'Rafi Ahmed',
        'phone': '01712345678',
        'email': null,
        'language': 'bn',
        'birth_month': 5,
        'birth_day': 17,
        'marketing_consent': true,
      },
      'loyalty': {
        'enabled': true,
        'balance': 120,
        'lifetime': 450,
        'tier_name_en': 'Silver',
        'tier_name_bn': 'সিলভার',
        'next_tier_name_en': 'Gold',
        'next_tier_points': 50,
        'transactions': [
          {'kind': 'earn', 'points': 30, 'balance_after': 120, 'created_at': '2026-12-01T10:00:00Z'},
          {'kind': 'redeem', 'points': -50, 'balance_after': 90, 'note': 'Order A-12'},
        ],
      },
      'addresses': [
        {'id': 'a1', 'label': 'Home', 'address': 'House 4, Road 2', 'area': 'Dhanmondi', 'district': 'Dhaka', 'is_default': false},
        {'id': 'a2', 'label': 'Office', 'address': 'Level 5', 'is_default': true},
      ],
      'favourites': [
        {'item_id': 'i1', 'name_en': 'Burger', 'name_bn': 'বার্গার', 'price': 250},
      ],
    };

void main() {
  group('CustomerAccount', () {
    test('reads the customer, points, addresses and favourites', () {
      final a = CustomerAccount.tryParse(accountJson())!;
      expect(a.customer.firstName, 'Rafi');
      expect(a.customer.hasBirthday, isTrue);
      expect(a.customer.marketingConsent, isTrue);
      expect(a.loyalty.balance, 120);
      expect(a.loyalty.tierName(bangla: true), 'সিলভার');
      expect(a.loyalty.nextTierName(bangla: true), 'Gold');
      expect(a.loyalty.nextTierPoints, 50);
      expect(a.loyalty.transactions, hasLength(2));
      expect(a.loyalty.transactions.last.isGain, isFalse);
      expect(a.addresses, hasLength(2));
      expect(a.defaultAddress!.id, 'a2');
      expect(a.isFavourite('i1'), isTrue);
      expect(a.isFavourite('zz'), isFalse);
    });

    test('a not-signed-in answer gives null', () {
      expect(CustomerAccount.tryParse({'error': 'not_signed_in'}), isNull);
      expect(CustomerAccount.tryParse(null), isNull);
      expect(CustomerAccount.tryParse({'customer': {}}), isNull);
    });

    test('with no default address the first one is used', () {
      final json = accountJson();
      (json['addresses'] as List).forEach((a) => (a as Map)['is_default'] = false);
      expect(CustomerAccount.tryParse(json)!.defaultAddress!.id, 'a1');
      json['addresses'] = <Object>[];
      expect(CustomerAccount.tryParse(json)!.defaultAddress, isNull);
    });
  });

  group('SavedAddress', () {
    test('summary joins the parts that exist', () {
      final a = CustomerAccount.tryParse(accountJson())!.addresses.first;
      expect(a.summary, 'House 4, Road 2, Dhanmondi, Dhaka');
    });

    test('fills the checkout fields and keeps name and phone', () {
      final a = CustomerAccount.tryParse(accountJson())!.addresses.first;
      final filled = a.applyTo(const CheckoutProfile(name: 'Rafi', phone: '01712345678', instructions: 'Ring twice'));
      expect(filled.name, 'Rafi');
      expect(filled.phone, '01712345678');
      expect(filled.address, 'House 4, Road 2');
      expect(filled.area, 'Dhanmondi');
      expect(filled.instructions, 'Ring twice');
    });

    test('the server shape has every field', () {
      final a = CustomerAccount.tryParse(accountJson())!.addresses.first;
      expect(a.toRpc().keys, containsAll(['label', 'district', 'thana', 'area', 'address', 'instructions', 'is_default']));
    });
  });

  group('orders and reorder', () {
    test('orders list skips rows without a token', () {
      final list = CustomerOrderSummary.listFrom({
        'orders': [
          {'order_no': 'A-1', 'public_token': 't1', 'status': 'completed', 'total': 480, 'items': ['Burger', 'Fries', 'Cola', 'Brownie'], 'reviewed': false},
          {'order_no': 'A-2'},
        ],
      });
      expect(list, hasLength(1));
      expect(list.single.isDone, isTrue);
      expect(list.single.itemsSummary(bangla: false), 'Burger, Fries, Cola and 1 more');
      expect(list.single.itemsSummary(bangla: false, max: 5), 'Burger, Fries, Cola, Brownie');
      expect(CustomerOrderSummary.listFrom({'error': 'not_signed_in'}), isEmpty);
    });

    test('a reorder plan has dishes and combos', () {
      final plan = ReorderPlan.tryParse({
        'order_type': 'delivery',
        'branch_id': 'br1',
        'lines': [
          {'item_id': 'i1', 'quantity': 2, 'note': 'no ice', 'name_en': 'Burger', 'option_ids': ['o1']},
          {
            'combo_id': 'c1',
            'quantity': 1,
            'name_en': 'Set',
            'picks': [
              {'slot_id': 's1', 'item_id': 'i1'},
              {'slot_id': 's2'},
            ],
          },
          {'quantity': 3},
        ],
      })!;
      expect(plan.orderType, OrderType.delivery);
      expect(plan.branchId, 'br1');
      expect(plan.lines, hasLength(2));
      final dish = plan.lines.first.toCartLine(unitPrice: 250);
      expect(dish.itemId, 'i1');
      expect(dish.quantity, 2);
      expect(dish.optionIds, ['o1']);
      expect(dish.isCombo, isFalse);
      final combo = plan.lines.last.toCartLine();
      expect(combo.isCombo, isTrue);
      expect(combo.itemId, 'c1');
      expect(combo.picks, [const ComboPick(slotId: 's1', itemId: 'i1')]);
    });

    test('an error answer or a bad quantity is handled', () {
      expect(ReorderPlan.tryParse({'error': 'not_found'}), isNull);
      final plan = ReorderPlan.tryParse({
        'lines': [
          {'item_id': 'i1', 'quantity': 500},
        ],
      })!;
      expect(plan.lines.single.quantity, kMaxLineQuantity);
    });
  });

  group('sign in', () {
    test('a code request reads ok and the wait', () {
      expect(CodeRequestResult.parse({'ok': true, 'resend_after_sec': 30}).ok, isTrue);
      final wait = CodeRequestResult.parse({'ok': false, 'error': 'wait', 'retry_after_sec': 12});
      expect(wait.ok, isFalse);
      expect(wait.retryAfterSec, 12);
      expect(CodeRequestResult.parse(null).error, 'unknown');
    });

    test('a sign in needs a token', () {
      final ok = SignInResult.parse({
        'ok': true,
        'token': 'abc',
        'customer': {'id': 'c1', 'name': 'Rafi'},
      });
      expect(ok.ok, isTrue);
      expect(ok.customer!.name, 'Rafi');
      expect(SignInResult.parse({'ok': true}).ok, isFalse);
      expect(SignInResult.parse({'ok': false, 'error': 'invalid_code'}).error, 'invalid_code');
      expect(SignInResult.parse('x').error, 'unknown');
    });

    test('every error code has a readable message in both languages', () {
      const codes = [
        'accounts_disabled', 'phone_invalid', 'wait', 'too_many_codes', 'invalid_code', 'expired', 'too_many_attempts',
        'not_signed_in', 'address_required', 'too_many_addresses', 'birthday_incomplete', 'birthday_invalid', 'not_found', 'zzz',
      ];
      for (final c in codes) {
        expect(accountErrorText(c, bangla: false, retryAfterSec: 9), isNotEmpty);
        expect(accountErrorText(c, bangla: true, retryAfterSec: 9), isNotEmpty);
      }
      expect(accountErrorText('wait', bangla: false, retryAfterSec: 9), contains('9'));
    });

    test('points history has a label for each kind', () {
      for (final k in ['earn', 'redeem', 'refund', 'reverse', 'bonus', 'adjust', 'other']) {
        expect(loyaltyKindLabel(k, bangla: false), isNotEmpty);
        expect(loyaltyKindLabel(k, bangla: true), isNotEmpty);
      }
    });
  });
}
