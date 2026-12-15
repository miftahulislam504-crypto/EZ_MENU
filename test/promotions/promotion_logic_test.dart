import 'dart:math';

import 'package:ez_menu/features/promotions/promotion_logic.dart';
import 'package:ez_menu/features/promotions/promotion_models.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> promo({
  String id = 'p1',
  String name = 'Lunch deal',
  String? code,
  String kind = 'percent',
  String status = 'active',
  bool active = true,
}) =>
    {
      'id': id,
      'name_en': name,
      'code': code,
      'kind': kind,
      'status': status,
      'is_active': active,
      'value': 10,
      'order_types': ['dine_in', 'takeaway'],
      'used': 2,
      'discount_given': 150,
    };

OfferDraft draft() => OfferDraft()
  ..nameEn = 'Weekend'
  ..value = '15';

void main() {
  group('codes', () {
    test('cleanCode trims and upper-cases', () => expect(cleanCode('  save10 '), 'SAVE10'));

    test('isValidCode accepts 3 to 24 letters, digits, dashes', () {
      expect(isValidCode('SAVE10'), isTrue);
      expect(isValidCode('eid-2026'), isTrue);
      expect(isValidCode('ab'), isFalse);
      expect(isValidCode('has space'), isFalse);
      expect(isValidCode('A' * 25), isFalse);
    });

    test('generateCode makes a valid code with the prefix', () {
      final c = generateCode(random: Random(1));
      expect(c.startsWith('SAVE'), isTrue);
      expect(isValidCode(c), isTrue);
    });
  });

  group('status and filter', () {
    test('statusInfo names each state', () {
      expect(statusInfo('active').label, 'Active');
      expect(statusInfo('paused').label, 'Paused');
      expect(statusInfo('expired').label, isNotEmpty);
    });

    test('filterPromotions splits automatic from codes and searches', () {
      final all = Promotion.listFrom([
        promo(id: 'a', name: 'Happy hour'),
        promo(id: 'b', name: 'Eid code', code: 'EID26'),
      ]);
      expect(filterPromotions(all, OfferFilter.all, '').length, 2);
      expect(filterPromotions(all, OfferFilter.automatic, '').map((p) => p.id), ['a']);
      expect(filterPromotions(all, OfferFilter.codes, '').map((p) => p.id), ['b']);
      expect(filterPromotions(all, OfferFilter.all, 'eid26').map((p) => p.id), ['b']);
      expect(filterPromotions(all, OfferFilter.all, 'happy').map((p) => p.id), ['a']);
    });
  });

  group('validateOffer', () {
    test('a good percent offer passes', () => expect(validateOffer(draft()), isNull));

    test('needs a name', () {
      expect(validateOffer(draft()..nameEn = ''), isNotNull);
      expect(validateOffer(draft()..nameEn = ''..nameBn = 'ঈদ অফার'), isNull);
    });

    test('percent must be 1 to 100', () {
      expect(validateOffer(draft()..value = '0'), isNotNull);
      expect(validateOffer(draft()..value = '101'), isNotNull);
      expect(validateOffer(draft()..value = '100'), isNull);
    });

    test('a code offer needs a valid code', () {
      expect(validateOffer(draft()..isCode = true), isNotNull);
      expect(validateOffer(draft()..isCode = true..code = 'x'), isNotNull);
      expect(validateOffer(draft()..isCode = true..code = 'save15'), isNull);
    });

    test('fixed amount must be positive', () {
      final d = draft()..setKind(PromoKind.fixed)..value = '0';
      expect(validateOffer(d), isNotNull);
      d.value = '50';
      expect(validateOffer(d), isNull);
    });

    test('buy and get needs dishes and valid counts', () {
      final d = draft()..setKind(PromoKind.bogo);
      expect(validateOffer(d), isNotNull);
      d
        ..itemIds = {'i1'}
        ..buyQty = '2'
        ..getQty = '1'
        ..getPercent = '100';
      expect(validateOffer(d), isNull);
      d.getPercent = '0';
      expect(validateOffer(d), isNotNull);
    });

    test('bundle needs 2 or more dishes and a price', () {
      final d = draft()
        ..setKind(PromoKind.bundle)
        ..itemIds = {'i1', 'i2'}
        ..bundleQty = '1'
        ..bundlePrice = '300';
      expect(validateOffer(d), isNotNull);
      d.bundleQty = '3';
      expect(validateOffer(d), isNull);
      d.bundlePrice = '';
      expect(validateOffer(d), isNotNull);
    });

    test('chosen dishes scope needs dishes', () {
      expect(validateOffer(draft()..scope = PromoScope.items), isNotNull);
      expect(validateOffer(draft()..scope = PromoScope.items..itemIds = {'i1'}), isNull);
    });

    test('tier audience needs a tier', () {
      expect(validateOffer(draft()..audience = PromoAudience.tier), isNotNull);
      expect(validateOffer(draft()..audience = PromoAudience.tier..tierId = 't1'), isNull);
    });

    test('end must be after start and a time window needs both ends', () {
      final start = DateTime(2026, 12, 10);
      expect(validateOffer(draft()..startsAt = start..endsAt = start), isNotNull);
      expect(validateOffer(draft()..startsAt = start..endsAt = start.add(const Duration(days: 1))), isNull);
      expect(validateOffer(draft()..timeFrom = '12:00'), isNotNull);
      expect(validateOffer(draft()..timeFrom = '12:00'..timeTo = '15:00'), isNull);
    });

    test('limits must be 1 or more when set', () {
      expect(validateOffer(draft()..usageLimit = '0'), isNotNull);
      expect(validateOffer(draft()..usageLimit = '5'..perCustomerLimit = '1'), isNull);
    });

    test('needs at least one order type', () => expect(validateOffer(draft()..orderTypes = {}), isNotNull));
  });

  group('OfferDraft', () {
    test('toRpc cleans the code and only sends fields of the kind', () {
      final d = draft()
        ..isCode = true
        ..code = ' save15 '
        ..minOrder = '500';
      final m = d.toRpc();
      expect(m['code'], 'SAVE15');
      expect(m['kind'], 'percent');
      expect(m['value'], 15);
      expect(m['min_order'], 500);
      expect(m['buy_qty'], isNull);
      expect(m['bundle_price'], isNull);
    });

    test('an automatic offer sends no code', () => expect(draft().toRpc()['code'], isNull));

    test('from a saved offer keeps what it had', () {
      final p = Promotion.fromJson(promo(code: 'EID26'));
      final d = OfferDraft.from(p);
      expect(d.isCode, isTrue);
      expect(d.code, 'EID26');
      expect(d.nameEn, 'Lunch deal');
      expect(d.id, 'p1');
      expect(d.isNew, isFalse);
    });
  });

  test('offerSummary says what the offer does', () {
    String money(num v) => 'Tk ${v.toStringAsFixed(0)}';
    final d = draft()
      ..minOrder = '500'
      ..isCode = true
      ..code = 'weekend';
    final s = offerSummary(d, money);
    expect(s, contains('15 percent off'));
    expect(s, contains('Tk 500'));
    expect(s, contains('WEEKEND'));
  });
}
