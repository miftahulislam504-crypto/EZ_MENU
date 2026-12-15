import 'package:ez_menu/features/ordering/growth_models.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> slotItem(String id, String itemId,
        {double extra = 0, bool isDefault = false, bool available = true, double price = 100}) =>
    {
      'id': id,
      'item_id': itemId,
      'quantity': 1,
      'extra_price': extra,
      'option_ids': <String>[],
      'is_default': isDefault,
      'name_en': 'Dish $itemId',
      'name_bn': 'খাবার $itemId',
      'price': price,
      'is_available': available,
    };

Map<String, dynamic> comboJson({List<Map<String, dynamic>>? slots, double price = 300, double list = 380}) => {
      'id': 'c1',
      'name_en': 'Burger set',
      'name_bn': 'বার্গার সেট',
      'kind': 'choice',
      'price': price,
      'list_price': list,
      'serves': 1,
      'slots': slots ??
          [
            {
              'id': 's1',
              'name_en': 'Main',
              'name_bn': 'মেইন',
              'min_select': 1,
              'max_select': 1,
              'items': [
                slotItem('si1', 'i1', isDefault: true),
                slotItem('si2', 'i2', extra: 40),
              ],
            },
            {
              'id': 's2',
              'name_en': 'Sides',
              'name_bn': 'সাইড',
              'min_select': 0,
              'max_select': 2,
              'items': [
                slotItem('si3', 'i3'),
                slotItem('si4', 'i4'),
                slotItem('si5', 'i5'),
              ],
            },
          ],
    };

void main() {
  group('PublicCombo', () {
    final combo = PublicCombo.fromJson(comboJson());

    test('reads the fields and names in both languages', () {
      expect(combo.id, 'c1');
      expect(combo.name(bangla: false), 'Burger set');
      expect(combo.name(bangla: true), 'বার্গার সেট');
      expect(combo.slots, hasLength(2));
      expect(combo.slots.first.items.first.name(bangla: true), 'খাবার i1');
    });

    test('shows the saving only when the list price is higher', () {
      expect(combo.saving, 80);
      expect(combo.hasSaving, isTrue);
      final same = PublicCombo.fromJson(comboJson(list: 300));
      expect(same.hasSaving, isFalse);
      expect(PublicCombo.fromJson(comboJson(list: 250)).saving, 0);
    });

    test('default picks use the default dish and fill required slots only', () {
      final picks = combo.defaultPicks;
      expect(picks, [const ComboPick(slotId: 's1', itemId: 'i1')]);
      expect(combo.check(picks).ok, isTrue);
    });

    test('default picks skip dishes that are sold out', () {
      final c = PublicCombo.fromJson(comboJson(slots: [
        {
          'id': 's1',
          'min_select': 1,
          'max_select': 1,
          'items': [
            slotItem('a', 'i1', isDefault: true, available: false),
            slotItem('b', 'i2'),
          ],
        },
      ]));
      expect(c.defaultPicks, [const ComboPick(slotId: 's1', itemId: 'i2')]);
    });

    test('price adds the extra of each dish picked', () {
      expect(combo.priceWith(const [ComboPick(slotId: 's1', itemId: 'i1')]), 300);
      expect(combo.priceWith(const [ComboPick(slotId: 's1', itemId: 'i2')]), 340);
      expect(combo.priceWith(const [ComboPick(slotId: 'nope', itemId: 'i2')]), 300);
    });

    test('check finds missing, extra, unknown and unavailable picks', () {
      expect(combo.check(const []).problem, ComboPickProblem.tooFew);
      expect(combo.check(const []).slotId, 's1');
      expect(
        combo.check(const [
          ComboPick(slotId: 's1', itemId: 'i1'),
          ComboPick(slotId: 's1', itemId: 'i2'),
        ]).problem,
        ComboPickProblem.tooMany,
      );
      expect(combo.check(const [ComboPick(slotId: 's1', itemId: 'zzz')]).problem, ComboPickProblem.unknown);
      final soldOut = PublicCombo.fromJson(comboJson(slots: [
        {
          'id': 's1',
          'min_select': 1,
          'max_select': 1,
          'items': [slotItem('a', 'i1', available: false)],
        },
      ]));
      expect(soldOut.check(const [ComboPick(slotId: 's1', itemId: 'i1')]).problem, ComboPickProblem.unavailable);
      expect(soldOut.orderable, isFalse);
    });

    test('a single-choice slot swaps and keeps one dish', () {
      var picks = combo.defaultPicks;
      picks = combo.togglePick(picks, 's1', 'i2');
      expect(picks, [const ComboPick(slotId: 's1', itemId: 'i2')]);
      // Tapping the chosen dish again does not leave a required slot empty.
      expect(combo.togglePick(picks, 's1', 'i2'), picks);
    });

    test('a multi-choice slot adds, removes and stops at the maximum', () {
      var picks = combo.defaultPicks;
      picks = combo.togglePick(picks, 's2', 'i3');
      picks = combo.togglePick(picks, 's2', 'i4');
      expect(combo.picksFor('s2', picks), hasLength(2));
      final full = combo.togglePick(picks, 's2', 'i5');
      expect(combo.picksFor('s2', full), hasLength(2));
      final fewer = combo.togglePick(picks, 's2', 'i3');
      expect(combo.picksFor('s2', fewer), [const ComboPick(slotId: 's2', itemId: 'i4')]);
      expect(combo.check(picks).ok, isTrue);
    });

    test('a combo with nothing to choose needs no choice', () {
      final fixed = PublicCombo.fromJson(comboJson(slots: [
        {
          'id': 's1',
          'min_select': 1,
          'max_select': 1,
          'items': [slotItem('a', 'i1')],
        },
      ]));
      expect(fixed.needsNoChoice, isTrue);
      expect(combo.needsNoChoice, isFalse);
    });

    test('a combo without slots cannot be ordered', () {
      expect(PublicCombo.fromJson(comboJson(slots: <Map<String, dynamic>>[])).orderable, isFalse);
    });

    test('listFrom ignores rows that are not objects', () {
      expect(PublicCombo.listFrom(null), isEmpty);
      expect(PublicCombo.listFrom([1, 'x', comboJson()]), hasLength(1));
    });

    test('a pick turns into the server shape', () {
      expect(const ComboPick(slotId: 's1', itemId: 'i1').toRpc(), {'slot_id': 's1', 'item_id': 'i1'});
      expect(ComboPick.tryParse({'slot_id': 's1'}), isNull);
    });
  });

  group('GrowthOptions', () {
    test('reads switches, loyalty rules, offers and the rating', () {
      final options = GrowthOptions.tryParse({
        'business_id': 'b1',
        'accounts_enabled': true,
        'feedback_enabled': true,
        'loyalty': {
          'enabled': true,
          'earn_per': 100,
          'earn_points': 1,
          'redeem_value': 0.5,
          'min_redeem_points': 50,
          'max_redeem_percent': 30,
          'birthday_bonus_points': 20,
          'tiers': [
            {'name_en': 'Gold', 'name_bn': 'গোল্ড', 'min_points': 500, 'earn_multiplier': 1.5, 'perk_en': 'Free dessert'},
          ],
        },
        'offers': [
          {
            'id': 'p1',
            'name_en': 'Lunch deal',
            'name_bn': 'লাঞ্চ অফার',
            'kind': 'percent',
            'value': 15,
            'min_order': 500,
            'audience': 'all',
            'order_types': ['dine_in'],
            'ends_at': '2026-12-31T10:00:00Z',
          },
        ],
        'rating': {'average': 4.6, 'count': 12},
      });
      expect(options.accountsEnabled, isTrue);
      expect(options.feedbackEnabled, isTrue);
      expect(options.loyalty.enabled, isTrue);
      expect(options.loyalty.tiers.single.name(bangla: false), 'Gold');
      expect(options.loyalty.tiers.single.perk(bangla: true), 'Free dessert');
      expect(options.offers.single.name(bangla: true), 'লাঞ্চ অফার');
      expect(options.offers.single.endsAt, isNotNull);
      expect(options.offers.single.needsAccount, isFalse);
      expect(options.rating!.average, 4.6);
      expect(options.hasOffers, isTrue);
    });

    test('anything unreadable gives the plain default', () {
      expect(GrowthOptions.tryParse(null).accountsEnabled, isFalse);
      expect(GrowthOptions.tryParse('x').hasOffers, isFalse);
      final bare = GrowthOptions.tryParse({'accounts_enabled': false});
      expect(bare.loyalty.enabled, isFalse);
      expect(bare.rating, isNull);
    });

    test('a rating with no reviews is left out', () {
      expect(RatingSummary.tryParse({'average': null, 'count': 0}), isNull);
    });

    test('offers for birthdays and tiers need an account', () {
      expect(PublicOffer.fromJson({'id': 'x', 'audience': 'birthday_month'}).needsAccount, isTrue);
      expect(PublicOffer.fromJson({'id': 'x', 'audience': 'new_customers'}).needsAccount, isFalse);
    });

    test('earn rule is described in both languages', () {
      const rules = LoyaltyRules(enabled: true, earnPer: 100, earnPoints: 1);
      expect(rules.earnText(bangla: false), '1 point for every 100 BDT spent');
      expect(rules.earnText(bangla: true), contains('100'));
      const many = LoyaltyRules(enabled: true, earnPer: 50, earnPoints: 2);
      expect(many.earnText(bangla: false), '2 points for every 50 BDT spent');
    });
  });

  group('quote parts', () {
    test('QuotePromotion reads names and amount', () {
      final p = QuotePromotion.fromJson({
        'id': 'p1',
        'name_en': 'Welcome',
        'name_bn': 'স্বাগতম',
        'code': 'WELCOME10',
        'kind': 'percent',
        'amount': 55.5,
      });
      expect(p.name(bangla: false), 'Welcome');
      expect(p.code, 'WELCOME10');
      expect(p.amount, 55.5);
    });

    test('QuoteLoyalty tells whether points can be spent', () {
      final q = QuoteLoyalty.tryParse({
        'enabled': true,
        'signed_in': true,
        'balance': 120,
        'min_points': 50,
        'max_points': 100,
        'redeem_value': 0.5,
        'tier_name_en': 'Gold',
        'status': 'ok',
      });
      expect(q.canRedeem, isTrue);
      expect(q.usableMax, 100);
      expect(q.tierName(bangla: false), 'Gold');
      expect(q.tierName(bangla: true), 'Gold');

      final low = QuoteLoyalty.tryParse({'enabled': true, 'signed_in': true, 'balance': 10, 'min_points': 50, 'max_points': 100});
      expect(low.canRedeem, isFalse);
      final guest = QuoteLoyalty.tryParse({'enabled': true, 'signed_in': false, 'balance': 0});
      expect(guest.canRedeem, isFalse);
      expect(QuoteLoyalty.tryParse(null).enabled, isFalse);
    });

    test('usable points never pass the balance', () {
      final q = QuoteLoyalty.tryParse({'enabled': true, 'signed_in': true, 'balance': 60, 'min_points': 10, 'max_points': 200});
      expect(q.usableMax, 60);
    });

    test('ComboLineMeta needs a combo id', () {
      expect(ComboLineMeta.tryParse(null), isNull);
      expect(ComboLineMeta.tryParse({'name_en': 'x'}), isNull);
      final meta = ComboLineMeta.tryParse({'combo_id': 'c1', 'instance': 2, 'name_en': 'Set', 'quantity': 3});
      expect(meta!.instance, 2);
      expect(meta.quantity, 3);
      expect(meta.name(bangla: true), 'Set');
    });
  });

  group('OrderFeedbackState', () {
    test('reads what the guest can do and the review sent', () {
      final f = OrderFeedbackState.tryParse({
        'enabled': true,
        'can_review': false,
        'can_complain': true,
        'review': {'rating': 5, 'food_rating': 4, 'comment': 'Great', 'status': 'published', 'reply': 'Thank you'},
        'open_complaint': true,
      });
      expect(f.enabled, isTrue);
      expect(f.canComplain, isTrue);
      expect(f.review!.rating, 5);
      expect(f.review!.hasReply, isTrue);
      expect(f.openComplaint, isTrue);
    });

    test('a missing or empty review is null', () {
      expect(OrderFeedbackState.tryParse({'enabled': true}).review, isNull);
      expect(OrderFeedbackState.tryParse({'review': {'rating': 0}}).review, isNull);
      expect(OrderFeedbackState.tryParse(null).enabled, isFalse);
    });
  });
}
