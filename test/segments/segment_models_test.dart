import 'package:ez_menu/features/segments/segment_models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('SegmentRules', () {
    test('an empty set is empty and writes no rules', () {
      const rules = SegmentRules();
      expect(rules.isEmpty, isTrue);
      expect(rules.toJson(), isEmpty);
      expect(rules.consentedOnly, isFalse);
    });

    test('set adds a rule and set to null removes it', () {
      final rules = const SegmentRules().set(RuleKeys.minOrders, 3).set(RuleKeys.maxSpend, 1500.5);
      expect(rules.minOrders, 3);
      expect(rules.maxSpend, 1500.5);
      final cleared = rules.set(RuleKeys.minOrders, null);
      expect(cleared.minOrders, isNull);
      expect(cleared.maxSpend, 1500.5);
      expect(rules.minOrders, 3, reason: 'the original is not changed');
    });

    test('empty lists, empty text and a false consent flag remove the rule', () {
      var rules = const SegmentRules().set(RuleKeys.branchIds, ['b1']).set(RuleKeys.consentedOnly, true);
      expect(rules.branchIds, ['b1']);
      expect(rules.consentedOnly, isTrue);
      rules = rules.set(RuleKeys.branchIds, <String>[]).set(RuleKeys.consentedOnly, false);
      expect(rules.isEmpty, isTrue);
      expect(const SegmentRules().set(RuleKeys.minOrders, '  ').isEmpty, isTrue);
    });

    test('other flags keep false, because it means something', () {
      final rules = const SegmentRules().set(RuleKeys.neverOrdered, false);
      expect(rules.neverOrdered, isFalse);
      expect(rules.toJson(), {'never_ordered': false});
    });

    test('fromJson reads every key and ignores unknown ones', () {
      final rules = SegmentRules.fromJson({
        'min_orders': 2,
        'max_orders': '9',
        'min_spend': 100,
        'max_spend': 900.5,
        'last_order_within_days': 30,
        'last_order_before_days': 90,
        'first_order_within_days': 7,
        'never_ordered': false,
        'tier_ids': ['t1', 't2'],
        'birthday_in_days': 3,
        'birthday_month': 12,
        'branch_ids': ['b1'],
        'order_types': ['takeaway'],
        'min_rating': 3,
        'max_rating': 4.5,
        'has_account': true,
        'min_points': 50,
        'consented_only': true,
        'surprise': 1,
      });
      expect(rules.minOrders, 2);
      expect(rules.maxOrders, 9);
      expect(rules.minSpend, 100);
      expect(rules.maxSpend, 900.5);
      expect(rules.lastOrderWithinDays, 30);
      expect(rules.lastOrderBeforeDays, 90);
      expect(rules.firstOrderWithinDays, 7);
      expect(rules.neverOrdered, isFalse);
      expect(rules.tierIds, ['t1', 't2']);
      expect(rules.birthdayInDays, 3);
      expect(rules.birthdayMonth, 12);
      expect(rules.branchIds, ['b1']);
      expect(rules.orderTypes, ['takeaway']);
      expect(rules.minRating, 3);
      expect(rules.maxRating, 4.5);
      expect(rules.hasAccount, isTrue);
      expect(rules.minPoints, 50);
      expect(rules.consentedOnly, isTrue);
      expect(rules.toJson().containsKey('surprise'), isFalse);
    });

    test('fromJson survives junk', () {
      expect(SegmentRules.fromJson(null).isEmpty, isTrue);
      expect(SegmentRules.fromJson('x').isEmpty, isTrue);
      expect(SegmentRules.fromJson({'min_orders': 'many', 'tier_ids': 'no', 'never_ordered': 'yes'}).isEmpty, isTrue);
      expect(SegmentRules.fromJson({'tier_ids': []}).isEmpty, isTrue);
    });

    test('equality compares rules and lists', () {
      final a = const SegmentRules().set(RuleKeys.minOrders, 2).set(RuleKeys.orderTypes, ['takeaway', 'delivery']);
      final b = const SegmentRules().set(RuleKeys.orderTypes, ['takeaway', 'delivery']).set(RuleKeys.minOrders, 2);
      expect(a, b);
      expect(a.hashCode, b.hashCode);
      expect(a == a.set(RuleKeys.minOrders, 3), isFalse);
      expect(a == a.set(RuleKeys.orderTypes, ['takeaway']), isFalse);
    });
  });

  group('errors', () {
    test('an error answer is recognised', () {
      expect(segmentErrorCode({'error': 'not_allowed'}), 'not_allowed');
      expect(segmentErrorCode({'segments': []}), isNull);
      expect(segmentErrorCode('x'), isNull);
      expect(segmentErrorText('not_allowed'), contains('permission'));
      expect(segmentErrorText('weird'), 'Something went wrong. Try again.');
    });
  });

  group('Segment and SegmentList', () {
    test('a segment row is read', () {
      final s = Segment.tryParse({
        'id': 's1',
        'name': 'Regulars',
        'description': 'Often here',
        'preset_key': 'loyal',
        'rules': {'min_orders': 3},
        'is_active': true,
        'members': 12,
        'consented': 9,
        'campaigns': 2,
      })!;
      expect([s.id, s.name, s.description, s.presetKey, s.members, s.consented, s.campaigns], ['s1', 'Regulars', 'Often here', 'loyal', 12, 9, 2]);
      expect(s.rules.minOrders, 3);
    });

    test('rows without an id or name are dropped', () {
      expect(Segment.tryParse({'name': 'x'}), isNull);
      expect(Segment.tryParse({'id': 'x'}), isNull);
      expect(Segment.tryParse('x'), isNull);
      final list = SegmentList.tryParse({
        'segments': [
          {'id': 'a', 'name': 'A'},
          {'name': 'broken'},
          'nope',
        ],
      })!;
      expect(list.segments.map((s) => s.id), ['a']);
    });

    test('an error answer is not a list', () {
      expect(SegmentList.tryParse({'error': 'not_allowed'}), isNull);
      expect(SegmentList.tryParse(null), isNull);
    });
  });

  group('overview, preview and members', () {
    test('the overview holds totals and both kinds of group', () {
      final o = SegmentOverview.tryParse({
        'total': 8,
        'consented': 7,
        'with_orders': 6,
        'presets': [
          {'key': 'new', 'count': 2, 'consented': 2},
          {'count': 1},
        ],
        'rfm': [
          {'key': 'champions', 'count': 1, 'consented': 1},
        ],
      })!;
      expect([o.total, o.consented, o.withOrders], [8, 7, 6]);
      expect(o.presets.map((g) => g.key), ['new']);
      expect(o.rfm.single.count, 1);
      expect(SegmentOverview.tryParse({'error': 'not_allowed'}), isNull);
    });

    test('the preview holds counts, averages and a sample', () {
      final p = SegmentPreview.tryParse({
        'count': 2,
        'consented': 1,
        'not_consented': 1,
        'average_spend': 200,
        'average_orders': '1.5',
        'sample': [
          {'id': 'c1', 'name': 'Hira', 'phone': '01*******01', 'consent': true},
          {'name': 'no id'},
        ],
      })!;
      expect([p.count, p.consented, p.notConsented, p.averageSpend, p.averageOrders], [2, 1, 1, 200, 1.5]);
      expect(p.sample.length, 1);
      expect(p.sample.single.phone, '01*******01');
      expect(SegmentPreview.tryParse({'error': 'not_allowed'}), isNull);
    });

    test('the member page holds a total and rows', () {
      final page = SegmentMembersPage.tryParse({
        'total': 4,
        'members': [
          {'id': 'c1', 'name': 'Bashir', 'phone': '01711000002', 'consent': true, 'orders': 3, 'spend': 900, 'last_order_at': '2026-10-02T10:00:00Z'},
          {'id': 'c2'},
        ],
      })!;
      expect(page.total, 4);
      expect(page.members.first.orders, 3);
      expect(page.members.first.spend, 900);
      expect(page.members.first.lastOrderAt, DateTime.utc(2026, 10, 2, 10));
      expect(page.members.last.lastOrderAt, isNull);
      expect(SegmentMembersPage.tryParse({'error': 'not_allowed'}), isNull);
    });
  });
}
