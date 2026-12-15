import 'package:ez_menu/features/segments/segment_logic.dart';
import 'package:ez_menu/features/segments/segment_models.dart';
import 'package:flutter_test/flutter_test.dart';

SegmentRules r(Map<String, Object?> m) {
  var rules = const SegmentRules();
  m.forEach((k, v) => rules = rules.set(k, v));
  return rules;
}

void main() {
  group('groups', () {
    test('every preset and RFM group has a label and a sentence', () {
      for (final g in [...presetGroups, ...rfmGroups]) {
        expect(g.label, isNotEmpty);
        expect(g.description.endsWith('.'), isTrue, reason: g.key);
      }
      expect(presetGroups.length, 9);
      expect(rfmGroups.length, 7);
    });

    test('the database key of an RFM group has the prefix', () {
      expect(rfmGroups.first.presetKey, 'rfm_champions');
      expect(presetGroups.first.presetKey, 'new');
    });

    test('groupForKey finds both kinds and refuses unknown keys', () {
      expect(groupForKey('at_risk')!.rfm, isFalse);
      expect(groupForKey('rfm_at_risk')!.rfm, isTrue);
      expect(groupForKey('rfm_at_risk')!.label, 'Slipping away');
      expect(groupForKey('rfm_nothing'), isNull);
      expect(groupForKey('nothing'), isNull);
      expect(groupForKey(null), isNull);
    });

    test('labels', () {
      expect(groupLabel('loyal'), 'Loyal customers');
      expect(groupLabel('rfm_loyal'), 'RFM: Loyal');
      expect(groupLabel('some_new_group'), 'Some new group');
      expect(groupLabel(null), 'No group');
      expect(groupLabel(''), 'No group');
    });

    test('keys of the groups match the database', () {
      expect(presetGroups.map((g) => g.key), ['new', 'returning', 'loyal', 'big_spenders', 'at_risk', 'lapsed', 'birthday_month', 'never_ordered', 'detractors']);
      expect(rfmGroups.map((g) => g.key), ['champions', 'loyal', 'potential_loyalists', 'new', 'at_risk', 'hibernating', 'lost']);
    });
  });

  group('describeRules', () {
    test('no rules read as nothing', () {
      expect(describeRules(const SegmentRules()), isEmpty);
    });

    test('orders', () {
      expect(describeRules(r({RuleKeys.minOrders: 1})), ['1 completed order or more']);
      expect(describeRules(r({RuleKeys.minOrders: 3})), ['3 completed orders or more']);
      expect(describeRules(r({RuleKeys.maxOrders: 0})), ['No completed orders']);
      expect(describeRules(r({RuleKeys.maxOrders: 1})), ['At most 1 completed order']);
      expect(describeRules(r({RuleKeys.minOrders: 2, RuleKeys.maxOrders: 5})), ['Between 2 and 5 completed orders']);
      expect(describeRules(r({RuleKeys.minOrders: 4, RuleKeys.maxOrders: 4})), ['Exactly 4 completed orders']);
    });

    test('spend', () {
      expect(describeRules(r({RuleKeys.minSpend: 1000})).single, contains('or more in total'));
      expect(describeRules(r({RuleKeys.maxSpend: 500})).single, contains('or less in total'));
      expect(describeRules(r({RuleKeys.minSpend: 100, RuleKeys.maxSpend: 900})).single, startsWith('Spent between'));
    });

    test('time since orders', () {
      expect(describeRules(r({RuleKeys.lastOrderWithinDays: 1})), ['Ordered in the last 1 day']);
      expect(describeRules(r({RuleKeys.lastOrderWithinDays: 30})), ['Ordered in the last 30 days']);
      expect(describeRules(r({RuleKeys.lastOrderBeforeDays: 90})), ['Last order more than 90 days ago']);
      expect(describeRules(r({RuleKeys.lastOrderWithinDays: 90, RuleKeys.lastOrderBeforeDays: 45})), ['Last order between 90 and 45 days ago']);
      expect(describeRules(r({RuleKeys.firstOrderWithinDays: 7})), ['First order in the last 7 days']);
    });

    test('flags', () {
      expect(describeRules(r({RuleKeys.neverOrdered: true})), ['Never placed a completed order']);
      expect(describeRules(r({RuleKeys.neverOrdered: false})), ['Has placed a completed order']);
      expect(describeRules(r({RuleKeys.hasAccount: true})), ['Has signed in to an account']);
      expect(describeRules(r({RuleKeys.hasAccount: false})), ['Has never signed in']);
      expect(describeRules(r({RuleKeys.consentedOnly: true})), ['Agreed to receive offers']);
    });

    test('birthdays', () {
      expect(describeRules(r({RuleKeys.birthdayInDays: 0})), ['Has a birthday today']);
      expect(describeRules(r({RuleKeys.birthdayInDays: 1})), ['Has a birthday in the next 1 day']);
      expect(describeRules(r({RuleKeys.birthdayInDays: 7})), ['Has a birthday in the next 7 days']);
      expect(describeRules(r({RuleKeys.birthdayMonth: 12})), ['Has a birthday in December']);
      expect(describeRules(r({RuleKeys.birthdayMonth: 13})), isEmpty);
    });

    test('tiers and branches use names when known', () {
      expect(describeRules(r({RuleKeys.tierIds: ['t1']}), tierNames: {'t1': 'Gold'}), ['In the Gold tier']);
      expect(describeRules(r({RuleKeys.tierIds: ['t1', 't2']}), tierNames: {'t1': 'Gold', 't2': 'Silver'}), ['In the Gold or Silver tiers']);
      expect(describeRules(r({RuleKeys.tierIds: ['t9']})), ['In selected loyalty tiers']);
      expect(describeRules(r({RuleKeys.branchIds: ['b1']}), branchNames: {'b1': 'Gulshan'}), ['Ordered at Gulshan']);
      expect(describeRules(r({RuleKeys.branchIds: ['b1', 'b2', 'b3']}), branchNames: {'b1': 'A', 'b2': 'B', 'b3': 'C'}), ['Ordered at A, B or C']);
      expect(describeRules(r({RuleKeys.branchIds: ['x']})), ['Ordered at selected branches']);
    });

    test('order types, ratings and points', () {
      expect(describeRules(r({RuleKeys.orderTypes: ['dine_in', 'takeaway']})), ['Ordered for dine in or takeaway']);
      expect(describeRules(r({RuleKeys.orderTypes: ['delivery']})), ['Ordered for delivery']);
      expect(describeRules(r({RuleKeys.minRating: 4})), ['Average rating 4 or higher']);
      expect(describeRules(r({RuleKeys.maxRating: 3.5})), ['Average rating 3.5 or lower']);
      expect(describeRules(r({RuleKeys.minRating: 2, RuleKeys.maxRating: 4})), ['Average rating between 2 and 4']);
      expect(describeRules(r({RuleKeys.minPoints: 100})), ['100 loyalty points or more to spend']);
    });

    test('several rules give several lines, in a steady order', () {
      final lines = describeRules(r({RuleKeys.consentedOnly: true, RuleKeys.minOrders: 2, RuleKeys.lastOrderWithinDays: 30}));
      expect(lines, ['2 completed orders or more', 'Ordered in the last 30 days', 'Agreed to receive offers']);
    });
  });

  group('segmentSummary and texts', () {
    test('a group and rules are joined', () {
      const s = Segment(id: 's', name: 'x', presetKey: 'loyal', rules: SegmentRules({'max_spend': 5000}));
      expect(segmentSummary(s), 'Loyal customers. Spent ৳ 5,000 or less in total');
    });

    test('a segment without rules or a group reads as everyone', () {
      expect(segmentSummary(const Segment(id: 's', name: 'x')), 'Everyone');
    });

    test('audienceText', () {
      expect(audienceText(0, 0), 'No customers');
      expect(audienceText(1, 1), '1 customer, all can receive offers');
      expect(audienceText(5, 5), '5 customers, all can receive offers');
      expect(audienceText(5, 0), '5 customers, none agreed to receive offers');
      expect(audienceText(5, 3), '5 customers, 3 can receive offers');
    });

    test('consentPercent', () {
      expect(consentPercent(0, 0), 0);
      expect(consentPercent(4, 3), 75);
      expect(consentPercent(3, 1), 33);
      expect(consentPercent(2, 5), 100);
    });

    test('memberName', () {
      expect(memberName(null), 'Customer without a name');
      expect(memberName('  '), 'Customer without a name');
      expect(memberName(' Rina '), 'Rina');
    });
  });

  group('SegmentDraft', () {
    test('an empty draft needs a name and a rule', () {
      final p = const SegmentDraft().validate();
      expect(p.keys, containsAll(['name', 'rules']));
    });

    test('a group alone is enough', () {
      expect(const SegmentDraft(name: 'Quiet', presetKey: 'at_risk').validate(), isEmpty);
    });

    test('a rule alone is enough', () {
      expect(SegmentDraft(name: 'Regulars', rules: r({RuleKeys.minOrders: 3})).validate(), isEmpty);
    });

    test('names are limited', () {
      expect(SegmentDraft(name: 'a' * 81, presetKey: 'new').validate().keys, ['name']);
      expect(SegmentDraft(name: 'a' * 80, presetKey: 'new').validate(), isEmpty);
      expect(SegmentDraft(name: 'ok', presetKey: 'new', description: 'a' * 241).validate().keys, ['description']);
    });

    test('ranges must be in order', () {
      expect(SegmentDraft(name: 'x', rules: r({RuleKeys.minOrders: 5, RuleKeys.maxOrders: 2})).validate()['rules'], contains('orders'));
      expect(SegmentDraft(name: 'x', rules: r({RuleKeys.minSpend: 900, RuleKeys.maxSpend: 100})).validate()['rules'], contains('spend'));
      expect(SegmentDraft(name: 'x', rules: r({RuleKeys.minRating: 5, RuleKeys.maxRating: 2})).validate()['rules'], contains('rating'));
      expect(SegmentDraft(name: 'x', rules: r({RuleKeys.minOrders: 2, RuleKeys.maxOrders: 2})).validate(), isEmpty);
    });

    test('from copies a segment and copyWith keeps or clears the group', () {
      const s = Segment(id: 's1', name: 'Regulars', description: 'd', presetKey: 'loyal', rules: SegmentRules({'min_orders': 3}), isActive: false);
      final d = SegmentDraft.from(s);
      expect([d.id, d.name, d.description, d.presetKey, d.isActive], ['s1', 'Regulars', 'd', 'loyal', false]);
      expect(d.copyWith(name: 'New name').presetKey, 'loyal');
      expect(d.copyWith(presetKey: null).presetKey, isNull);
      expect(d.copyWith(presetKey: 'new').presetKey, 'new');
      expect(d.copyWith(isActive: true).isActive, isTrue);
      expect(d.copyWith().id, 's1');
    });

    test('rpcParams match save_segment', () {
      final d = SegmentDraft(id: 's1', name: ' Regulars ', description: '  ', presetKey: 'loyal', rules: r({RuleKeys.minOrders: 3}));
      expect(d.rpcParams('biz'), {
        'p_business_id': 'biz',
        'p_name': 'Regulars',
        'p_rules': {'min_orders': 3},
        'p_description': null,
        'p_preset_key': 'loyal',
        'p_segment_id': 's1',
        'p_is_active': true,
      });
    });
  });

  group('dates and member rows', () {
    test('formatShortDate', () {
      expect(formatShortDate(null), '');
      expect(formatShortDate(DateTime(2026, 12, 11)), '11 Dec 2026');
      expect(formatShortDate(DateTime(2027, 1, 3)), '3 Jan 2027');
    });

    test('memberOrdersText', () {
      expect(memberOrdersText(const SegmentMember(id: 'a')), 'No orders yet');
      expect(memberOrdersText(const SegmentMember(id: 'a', orders: 1, spend: 500)), '1 order, ৳ 500');
      expect(memberOrdersText(SegmentMember(id: 'a', orders: 3, spend: 1200, lastOrderAt: DateTime(2026, 12, 1))), '3 orders, ৳ 1,200. Last order 1 Dec 2026');
    });
  });
}
