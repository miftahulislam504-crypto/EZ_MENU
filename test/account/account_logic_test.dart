import 'package:ez_menu/features/account/account_logic.dart';
import 'package:ez_menu/features/account/account_models.dart';
import 'package:ez_menu/features/ordering/growth_models.dart';
import 'package:ez_menu/features/public_menu/public_menu_models.dart';
import 'package:flutter_test/flutter_test.dart';

import '../ordering/growth_models_test.dart' show comboJson;

PublicMenuData menu(List<PublicItem> items) => PublicMenuData(
      business: const PublicBusiness(id: 'b', slug: 'burger', nameEn: 'Burger House'),
      branch: const PublicBranch(id: 'br', slug: 'gulshan', nameEn: 'Gulshan'),
      items: items,
    );

PublicItem dish(
  String id, {
  double price = 100,
  ItemAvailability availability = ItemAvailability.available,
  List<PublicOptionGroup> groups = const [],
}) =>
    PublicItem(id: id, categoryId: 'c', nameEn: 'Dish $id', price: price, availability: availability, optionGroups: groups);

const sizeGroup = PublicOptionGroup(
  id: 'g1',
  nameEn: 'Size',
  isRequired: true,
  maxSelect: 1,
  options: [
    PublicOption(id: 'o1', nameEn: 'Regular'),
    PublicOption(id: 'o2', nameEn: 'Large', price: 30),
  ],
);

void main() {
  group('sign in form', () {
    test('phone numbers are normalised', () {
      expect(signInPhone('01712345678'), '01712345678');
      expect(signInPhone('+880 1712-345678'), '01712345678');
      expect(signInPhone('০১৭১২৩৪৫৬৭৮'), '01712345678');
      expect(signInPhone('12345'), isNull);
    });

    test('codes keep six digits only', () {
      expect(cleanCode('12 34-56'), '123456');
      expect(cleanCode('১২৩৪৫৬৭'), '123456');
      expect(cleanCode('abc'), '');
      expect(isCompleteCode('123456'), isTrue);
      expect(isCompleteCode('12345'), isFalse);
    });

    test('the resend button counts down', () {
      expect(resendText(0, bangla: false), 'Send the code again');
      expect(resendText(25, bangla: false), 'Send again in 25s');
      expect(resendText(25, bangla: true), contains('২৫'));
    });
  });

  group('points and tiers', () {
    LoyaltyAccount loyalty({int lifetime = 450, int? next = 50}) => LoyaltyAccount.fromJson({
          'enabled': true,
          'balance': 120,
          'lifetime': lifetime,
          'tier_name_en': 'Silver',
          'next_tier_name_en': next == null ? null : 'Gold',
          'next_tier_points': next,
        });

    test('progress runs from the lifetime points to the next tier', () {
      expect(tierProgress(loyalty()), closeTo(0.9, 0.001));
      expect(tierProgress(loyalty(next: null)), 1);
      expect(tierProgress(loyalty(lifetime: 0, next: 100)), 0);
    });

    test('progress text names the next tier', () {
      expect(tierProgressText(loyalty(), bangla: false), '50 points more to reach Gold');
      expect(tierProgressText(loyalty(next: null), bangla: false), '');
    });

    test('points text and value', () {
      expect(pointsText(1, bangla: false), '1 point');
      expect(pointsText(1250, bangla: false), '1,250 points');
      expect(pointsText(10, bangla: true), contains('পয়েন্ট'));
      expect(pointsValue(500, 0.5), 250);
      expect(pointsValue(-5, 0.5), 0);
      expect(pointsValue(100, 0), 0);
    });
  });

  group('profile', () {
    test('the birthday needs both month and day, and a real date', () {
      expect(validateProfile(), isNull);
      expect(validateProfile(birthMonth: 5, birthDay: 17), isNull);
      expect(validateProfile(birthMonth: 5), 'birthday_incomplete');
      expect(validateProfile(birthDay: 5), 'birthday_incomplete');
      expect(validateProfile(birthMonth: 13, birthDay: 1), 'birthday_invalid');
      expect(validateProfile(birthMonth: 4, birthDay: 31), 'birthday_invalid');
      expect(validateProfile(birthMonth: 2, birthDay: 29), isNull);
    });

    test('month names and the birthday text', () {
      expect(monthName(3, bangla: false), 'March');
      expect(monthName(3, bangla: true), 'মার্চ');
      expect(monthName(0, bangla: false), '');
      const c = CustomerInfo(id: 'c', birthMonth: 5, birthDay: 17);
      expect(birthdayText(c, bangla: false), '17 May');
      expect(birthdayText(const CustomerInfo(id: 'c'), bangla: false), '');
      expect(daysInBirthMonth(2), 29);
      expect(daysInBirthMonth(6), 30);
      expect(daysInBirthMonth(7), 31);
    });

    test('the profile body for the server', () {
      final body = profileToRpc(
        name: ' Rafi ',
        email: ' r@x.com ',
        language: 'en',
        marketingConsent: true,
        birthMonth: 5,
        birthDay: 17,
      );
      expect(body['name'], 'Rafi');
      expect(body['email'], 'r@x.com');
      expect(body['birth_month'], 5);
      expect(body['marketing_consent'], true);
    });
  });

  group('order again', () {
    final combos = PublicCombo.listFrom([comboJson()]);

    test('dishes come back with today\'s price and options', () {
      final plan = ReorderPlan(lines: const [
        ReorderLine(itemId: 'i1', quantity: 2, optionIds: ['o2'], nameEn: 'Dish i1'),
      ]);
      final out = buildReorder(plan, menu([dish('i1', price: 250, groups: [sizeGroup])]), combos, bangla: false);
      expect(out.skipped, isEmpty);
      expect(out.lines, hasLength(1));
      expect(out.lines.single.quantity, 2);
      expect(out.lines.single.unitPrice, 280);
    });

    test('a sold out dish or a vanished option is left out and named', () {
      final plan = ReorderPlan(lines: const [
        ReorderLine(itemId: 'i1', nameEn: 'Gone burger'),
        ReorderLine(itemId: 'i2', optionIds: ['old'], nameEn: 'Changed dish'),
        ReorderLine(itemId: 'i3', nameEn: 'Missing dish'),
        ReorderLine(itemId: 'i4', nameEn: 'Fine dish'),
      ]);
      final out = buildReorder(
        plan,
        menu([
          dish('i1', availability: ItemAvailability.soldOut),
          dish('i2', groups: [sizeGroup]),
          dish('i4'),
        ]),
        combos,
        bangla: false,
      );
      expect(out.lines.map((l) => l.itemId), ['i4']);
      expect(out.skipped, ['Gone burger', 'Changed dish', 'Missing dish']);
      expect(out.hasSkipped, isTrue);
    });

    test('a required option group that no longer matches skips the dish', () {
      final plan = ReorderPlan(lines: const [ReorderLine(itemId: 'i2', nameEn: 'Needs size')]);
      final out = buildReorder(plan, menu([dish('i2', groups: [sizeGroup])]), combos, bangla: false);
      expect(out.isEmpty, isTrue);
      expect(out.skipped, ['Needs size']);
    });

    test('a combo comes back when its picks are still valid', () {
      final plan = ReorderPlan(lines: const [
        ReorderLine(comboId: 'c1', quantity: 2, picks: [ComboPick(slotId: 's1', itemId: 'i1')], nameEn: 'Burger set'),
        ReorderLine(comboId: 'c9', picks: [ComboPick(slotId: 's1', itemId: 'i1')], nameEn: 'Old combo'),
        ReorderLine(comboId: 'c1', picks: [ComboPick(slotId: 's1', itemId: 'zzz')], nameEn: 'Bad picks'),
      ]);
      final out = buildReorder(plan, menu(const []), combos, bangla: false);
      expect(out.lines, hasLength(1));
      expect(out.lines.single.comboId, 'c1');
      expect(out.lines.single.quantity, 2);
      expect(out.skipped, ['Old combo', 'Bad picks']);
    });
  });
}
