import 'package:ez_menu/features/brands/brand_logic.dart';
import 'package:ez_menu/features/brands/brand_models.dart';
import 'package:ez_menu/features/reports/report_logic.dart';
import 'package:flutter_test/flutter_test.dart';

MyBusiness brand(
  String id, {
  bool owner = true,
  String? groupId,
  String? groupName,
  String role = 'owner',
  int branches = 1,
  bool done = true,
  bool published = true,
  BrandToday? today,
  String currency = 'BDT',
}) =>
    MyBusiness(
      id: id,
      slug: 'slug-$id',
      nameEn: 'Brand $id',
      isOwner: owner,
      role: role,
      groupId: groupId,
      groupName: groupName,
      branchCount: branches,
      onboardingDone: done,
      menuPublished: published,
      today: today,
      currency: currency,
    );

BrandGroup brandGroup(String id, String name, [List<String> ids = const []]) =>
    BrandGroup(id: id, name: name, businessIds: ids);

GroupOverview sampleOverview({bool mixed = false}) => GroupOverview(
      brandCount: 2,
      currencies: mixed ? const ['USD', 'BDT'] : const ['BDT'],
      mixedCurrency: mixed,
      totals: BrandTotals.fromJson({'orders': 5, 'sales': 2170, 'average_order': 434, 'unique_customers': 2}),
      previous: BrandTotals.fromJson({'orders': 1, 'sales': 1000, 'unique_customers': 1}),
      brands: [
        BrandRow.fromJson({
          'business_id': 'b1', 'slug': 'cafe', 'name_en': 'Cafe', 'currency': 'BDT',
          'totals': {'orders': 3, 'sales': 1370, 'average_order': 456.67, 'unique_customers': 2},
          'previous': {'orders': 1, 'sales': 1000},
          'share_pct': 63.1,
        }),
        BrandRow.fromJson({
          'business_id': 'b2', 'slug': 'bakery', 'name_en': 'Bakery', 'currency': 'BDT',
          'totals': {'orders': 2, 'sales': 800, 'unique_customers': 1},
          'previous': {'orders': 0, 'sales': 0},
          'share_pct': 36.9,
        }),
      ],
    );

void main() {
  group('names and links', () {
    test('a group name is checked for length and for duplicates', () {
      final others = [brandGroup('g1', 'Family')];
      expect(groupNameError(null, others), 'Enter a name for the group.');
      expect(groupNameError('   ', others), 'Enter a name for the group.');
      expect(groupNameError('A', others), 'A group name needs at least 2 characters.');
      expect(groupNameError('x' * 81, others), 'A group name can have up to 80 characters.');
      expect(groupNameError('x' * 80, others), isNull);
      expect(groupNameError('family', others), 'You already have a group with this name.');
      expect(groupNameError('  FAMILY  ', others), 'You already have a group with this name.');
      expect(groupNameError('Cafes', others), isNull);
    });

    test('renaming a group may keep its own name', () {
      final others = [brandGroup('g1', 'Family'), brandGroup('g2', 'Cafes')];
      expect(groupNameError('Family', others, exceptId: 'g1'), isNull);
      expect(groupNameError('Cafes', others, exceptId: 'g1'), 'You already have a group with this name.');
    });

    test('a brand name is required and limited', () {
      expect(brandNameError(null), 'Enter the name of the brand.');
      expect(brandNameError('  '), 'Enter the name of the brand.');
      expect(brandNameError('x' * 121), 'A name can have up to 120 characters.');
      expect(brandNameError('Burger House'), isNull);
    });

    test('a menu link is suggested from the name', () {
      expect(suggestBrandSlug('Burger House'), 'burger-house');
      expect(suggestBrandSlug('  Burger   House!! '), 'burger-house');
      expect(suggestBrandSlug('A B C'), 'a-b-c');
      expect(suggestBrandSlug('ab'), '');
      expect(suggestBrandSlug('বার্গার'), '');
    });

    test('a menu link follows the database rule', () {
      expect(brandSlugError(''), 'Choose a link name.');
      expect(brandSlugError(null), 'Choose a link name.');
      expect(brandSlugError('ab'), 'Use 3 to 60 letters, digits or single dashes.');
      expect(brandSlugError('Bad Slug'), 'Use 3 to 60 letters, digits or single dashes.');
      expect(brandSlugError('double--dash'), 'Use 3 to 60 letters, digits or single dashes.');
      expect(brandSlugError('good-slug'), isNull);
    });
  });

  group('lists', () {
    final data = MyBusinesses(
      businesses: [
        brand('b1', groupId: 'g1', groupName: 'Family'),
        brand('b2'),
        brand('b3', owner: false, role: 'manager'),
        brand('b4', groupId: 'g1', groupName: 'Family'),
      ],
      groups: [brandGroup('g1', 'Family', ['b1', 'b4'])],
    );

    test('only owned brands can be grouped', () {
      expect(ownedBrands(data).map((b) => b.id), ['b1', 'b2', 'b4']);
      expect(ungroupedOwnedBrands(data).map((b) => b.id), ['b2']);
      expect(brandsOfGroup(data, data.groups.first).map((b) => b.id), ['b1', 'b4']);
    });

    test('the combined view is for owners of two or more brands', () {
      expect(hasMultipleBrands(data), isTrue);
      expect(hasMultipleBrands(MyBusinesses(businesses: [brand('a')])), isFalse);
      expect(hasMultipleBrands(MyBusinesses(businesses: [brand('a'), brand('b', owner: false)])), isFalse);
      expect(hasMultipleBrands(MyBusinesses.empty), isFalse);
    });

    test('the limits are respected', () {
      final many = MyBusinesses(groups: [for (var i = 0; i < 20; i++) brandGroup('g$i', 'Group $i')]);
      expect(canCreateGroup(many), isFalse);
      expect(canCreateGroup(MyBusinesses(groups: many.groups.take(19).toList())), isTrue);
      expect(groupHasRoom(brandGroup('g', 'Full', [for (var i = 0; i < 50; i++) 'b$i'])), isFalse);
      expect(groupHasRoom(brandGroup('g', 'Almost', [for (var i = 0; i < 49; i++) 'b$i'])), isTrue);
    });

    test('the switcher lists groups first, then the rest', () {
      final sections = brandSections(
        MyBusinesses(
          businesses: [
            brand('b1', groupId: 'g1'),
            brand('b2', groupId: 'g1'),
            brand('b3', groupId: 'g2'),
            brand('b4'),
          ],
          groups: [brandGroup('g2', 'Zeta', ['b3']), brandGroup('g1', 'alpha', ['b1', 'b2']), brandGroup('g3', 'Empty')],
        ),
      );
      expect(sections.map((s) => s.title), ['alpha', 'Zeta', 'Other brands']);
      expect(sections[0].brands.map((b) => b.id), ['b1', 'b2']);
      expect(sections[1].brands.map((b) => b.id), ['b3']);
      expect(sections[2].brands.map((b) => b.id), ['b4']);
    });

    test('with no groups there is one list without a heading', () {
      final sections = brandSections(MyBusinesses(businesses: [brand('a'), brand('b')]));
      expect(sections.length, 1);
      expect(sections.single.title, isNull);
      expect(sections.single.brands.length, 2);
    });

    test('when every brand is grouped there is no leftover list', () {
      final sections = brandSections(
        MyBusinesses(businesses: [brand('a', groupId: 'g1')], groups: [brandGroup('g1', 'Only', ['a'])]),
      );
      expect(sections.map((s) => s.title), ['Only']);
    });
  });

  group('lines of text', () {
    test('roles read as words', () {
      expect(roleLabel('owner'), 'Owner');
      expect(roleLabel('kitchen'), 'Kitchen');
      expect(roleLabel('head_chef'), 'Head chef');
    });

    test('the line under a brand name says what needs attention', () {
      expect(brandSubtitle(brand('a', branches: 2)), 'Owner, 2 branches');
      expect(brandSubtitle(brand('a', role: 'manager', branches: 1, done: false)), 'Manager, 1 branch, Setup not finished');
      expect(brandSubtitle(brand('a', branches: 0, published: false)), 'Owner, Menu hidden');
      expect(brandSubtitle(brand('a', branches: 0, done: false, published: false)), 'Owner, Setup not finished');
    });

    test('today reads as a sentence or stays empty', () {
      expect(todayLine(brand('a')), '');
      expect(todayLine(brand('a', today: const BrandToday())), 'No orders today');
      expect(todayLine(brand('a', today: const BrandToday(orders: 1, sales: 250))), '1 order, ৳ 250 today');
      expect(todayLine(brand('a', today: const BrandToday(orders: 12, sales: 4500))), '12 orders, ৳ 4,500 today');
      expect(todayLine(brand('a', currency: 'USD', today: const BrandToday(orders: 2, sales: 40.5))), '2 orders, \$ 40.50 today');
    });

    test('the headline counts brands', () {
      expect(brandsHeadline(MyBusinesses(businesses: [brand('a')])), '1 brand');
      expect(brandsHeadline(MyBusinesses(businesses: [brand('a'), brand('b'), brand('c')])), '3 brands');
    });
  });

  group('today across the brands', () {
    test('orders and sales are added up', () {
      final s = todaySummary(
        MyBusinesses(businesses: [
          brand('a', today: const BrandToday(orders: 2, sales: 300)),
          brand('b', today: const BrandToday(orders: 1, sales: 90)),
          brand('c'),
        ]),
      );
      expect(s.known, isTrue);
      expect(s.orders, 3);
      expect(s.sales, 390);
      expect(s.currency, 'BDT');
      expect(s.mixedCurrency, isFalse);
    });

    test('different currencies are flagged', () {
      final s = todaySummary(
        MyBusinesses(businesses: [
          brand('a', today: const BrandToday(orders: 2, sales: 300)),
          brand('b', currency: 'USD', today: const BrandToday(orders: 1, sales: 9)),
        ]),
      );
      expect(s.mixedCurrency, isTrue);
      expect(s.orders, 3);
    });

    test('without permission to see sales nothing is known', () {
      final s = todaySummary(MyBusinesses(businesses: [brand('a'), brand('b')]));
      expect(s.known, isFalse);
      expect(s.orders, 0);
    });
  });

  group('the combined overview', () {
    test('money has a currency sign, or none when currencies are mixed', () {
      expect(groupMoney(2170, sampleOverview()), '৳ 2,170');
      expect(groupMoney(2170, sampleOverview(mixed: true)), '2,170');
      expect(brandMoney(1370, sampleOverview().brands.first), '৳ 1,370');
    });

    test('the leading brand is the one with the most sales', () {
      expect(leadingBrand(sampleOverview())?.name, 'Cafe');
      expect(leadingBrand(const GroupOverview()), isNull);
    });

    test('the fastest growing brand only compares brands that sold before', () {
      expect(fastestGrowingBrand(sampleOverview())?.name, 'Cafe');
      expect(fastestGrowingBrand(const GroupOverview()), isNull);
    });

    test('highlights are plain sentences', () {
      expect(overviewHighlights(sampleOverview()), [
        'Cafe brought in 63% of the sales.',
        'Cafe grew the most, up 37% on the period before.',
        '2 guests ordered from the group. A guest who ordered from two brands counts once.',
      ]);
    });

    test('a single brand has no comparison sentences', () {
      final one = GroupOverview(
        brandCount: 1,
        brands: [sampleOverview().brands.first],
        totals: BrandTotals.fromJson({'orders': 3, 'sales': 1370, 'unique_customers': 2}),
      );
      expect(overviewHighlights(one), ['Cafe grew the most, up 37% on the period before.']);
    });

    test('shares are written as whole percents', () {
      expect(sharePctText(63.1), '63%');
      expect(sharePctText(36.9), '37%');
      expect(sharePctText(0), '0%');
      expect(sharePctText(100), '100%');
    });

    test('chart labels are short dates', () {
      expect(trendLabel('2026-12-06'), '6 Dec');
      expect(trendCaption('2026-12-06'), '6 Dec');
      expect(trendLabel('not a date'), 'not a date');
    });

    test('the periods are the ones of Reports', () {
      expect(brandRanges, [ReportRange.today, ReportRange.last7, ReportRange.last30, ReportRange.thisMonth, ReportRange.lastMonth]);
    });

    test('the CSV has a row per brand and a row for the group', () {
      final rows = overviewCsv(sampleOverview());
      expect(rows.first, ['Brand', 'Orders', 'Sales', 'Average order', 'Guests', 'Share of sales (%)', 'Orders before', 'Sales before']);
      expect(rows[1], ['Cafe', '3', '1370', '456.67', '2', '63.10', '1', '1000']);
      expect(rows[2], ['Bakery', '2', '800', '0', '1', '36.90', '0', '0']);
      expect(rows[3], ['Group', '5', '2170', '434', '2', '100', '1', '1000']);
      expect(rows.length, 4);
    });
  });
}
