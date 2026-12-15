import 'package:ez_menu/features/brands/brand_models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('MyBusinesses', () {
    final raw = {
      'businesses': [
        {
          'id': 'b1',
          'slug': 'cafe',
          'name_en': 'Cafe',
          'name_bn': 'ক্যাফে',
          'business_type': 'cafe',
          'logo_url': null,
          'brand_color': '#112233',
          'timezone': 'Asia/Dhaka',
          'currency': 'BDT',
          'role': 'owner',
          'is_owner': true,
          'group_id': 'g1',
          'group_name': 'Family',
          'onboarding_done': true,
          'menu_published': false,
          'branch_count': 2,
          'today': {'orders': 4, 'sales': 1250.5},
        },
        {
          'id': 'b2',
          'slug': 'bakery',
          'name_en': null,
          'name_bn': 'বেকারি',
          'role': 'waiter',
          'is_owner': false,
          'today': null,
        },
      ],
      'groups': [
        {'id': 'g1', 'name': 'Family', 'business_ids': ['b1'], 'brand_count': 1, 'created_at': '2026-12-01T10:00:00Z'},
      ],
    };

    test('businesses are read with their group, role and today figures', () {
      final data = MyBusinesses.parse(raw);
      expect(data.businesses.length, 2);
      final cafe = data.businesses.first;
      expect(cafe.id, 'b1');
      expect(cafe.name, 'Cafe');
      expect(cafe.businessType, 'cafe');
      expect(cafe.brandColor, '#112233');
      expect(cafe.isOwner, isTrue);
      expect(cafe.groupId, 'g1');
      expect(cafe.groupName, 'Family');
      expect(cafe.onboardingDone, isTrue);
      expect(cafe.menuPublished, isFalse);
      expect(cafe.branchCount, 2);
      expect(cafe.today?.orders, 4);
      expect(cafe.today?.sales, 1250.5);
    });

    test('a business a waiter works in has no group and no sales figures', () {
      final bakery = MyBusinesses.parse(raw).businesses[1];
      expect(bakery.name, 'বেকারি');
      expect(bakery.role, 'waiter');
      expect(bakery.isOwner, isFalse);
      expect(bakery.groupId, isNull);
      expect(bakery.today, isNull);
      expect(bakery.menuPublished, isTrue);
      expect(bakery.currency, 'BDT');
      expect(bakery.timezone, 'Asia/Dhaka');
      expect(bakery.onboardingDone, isFalse);
    });

    test('a name falls back to the link name', () {
      final b = MyBusiness.fromJson({'id': 'x', 'slug': 'only-slug'});
      expect(b.name, 'only-slug');
    });

    test('groups are read with their brands', () {
      final g = MyBusinesses.parse(raw).groups.single;
      expect(g.id, 'g1');
      expect(g.name, 'Family');
      expect(g.businessIds, ['b1']);
      expect(g.brandCount, 1);
      expect(g.createdAt, DateTime.utc(2026, 12, 1, 10));
    });

    test('anything that is not an answer gives empty lists', () {
      expect(MyBusinesses.parse(null).businesses, isEmpty);
      expect(MyBusinesses.parse('x').groups, isEmpty);
      expect(MyBusinesses.parse(<String, dynamic>{}).businesses, isEmpty);
      expect(MyBusinesses.empty.businesses, isEmpty);
    });
  });

  group('GroupOverview', () {
    final raw = {
      'group_id': 'g1',
      'from': '2026-11-12T00:00:00Z',
      'to': '2026-12-12T00:00:00Z',
      'brand_count': 2,
      'currencies': ['BDT'],
      'mixed_currency': false,
      'totals': {
        'orders': 5, 'sales': 2170, 'subtotal': 2130, 'discounts': 30, 'service_charge': 0, 'tax': 70, 'delivery': 0,
        'average_order': 434, 'cancelled': 1, 'cancelled_value': 900, 'refunded': 0,
        'gross': 2130, 'net': 2100, 'unique_customers': 2,
      },
      'previous': {'orders': 1, 'sales': 1000, 'gross': 1000, 'net': 1000, 'unique_customers': 1},
      'brands': [
        {
          'business_id': 'b1', 'slug': 'cafe', 'name_en': 'Cafe', 'brand_color': '#112233', 'currency': 'BDT', 'branch_count': 2,
          'totals': {'orders': 3, 'sales': 1370, 'average_order': 456.67, 'unique_customers': 2, 'gross': 1350, 'net': 1320},
          'previous': {'orders': 1, 'sales': 1000},
          'share_pct': 63.1,
        },
        {
          'business_id': 'b2', 'slug': 'bakery', 'name_en': 'Bakery', 'currency': 'BDT', 'branch_count': 1,
          'totals': {'orders': 2, 'sales': 800, 'unique_customers': 1},
          'previous': {'orders': 0, 'sales': 0},
          'share_pct': 36.9,
        },
      ],
      'branches': [
        {'branch_id': 'r1', 'business_id': 'b2', 'name_en': 'Bakery Main', 'is_active': true, 'totals': {'orders': 2, 'sales': 800}, 'share_pct': 36.9},
        {'branch_id': 'r2', 'business_id': 'b1', 'name_en': null, 'name_bn': 'ক্যাফে মেইন', 'is_active': false, 'totals': {'orders': 3, 'sales': 770}, 'share_pct': 35.5},
      ],
    };

    test('totals carry the report figures and the three extra ones', () {
      final o = GroupOverview.parse(raw);
      expect(o.brandCount, 2);
      expect(o.currency, 'BDT');
      expect(o.mixedCurrency, isFalse);
      expect(o.from, DateTime.utc(2026, 11, 12));
      expect(o.totals.orders, 5);
      expect(o.totals.sales, 2170);
      expect(o.totals.report.discounts, 30);
      expect(o.totals.report.tax, 70);
      expect(o.totals.report.cancelled, 1);
      expect(o.totals.report.cancelledValue, 900);
      expect(o.totals.averageOrder, 434);
      expect(o.totals.gross, 2130);
      expect(o.totals.net, 2100);
      expect(o.totals.uniqueCustomers, 2);
      expect(o.previous.sales, 1000);
      expect(o.previous.uniqueCustomers, 1);
    });

    test('brands and branches keep their shares and names', () {
      final o = GroupOverview.parse(raw);
      expect(o.brands.map((b) => b.name), ['Cafe', 'Bakery']);
      expect(o.brands.first.sharePct, 63.1);
      expect(o.brands.first.totals.averageOrder, 456.67);
      expect(o.brands.first.previous.sales, 1000);
      expect(o.brands.first.branchCount, 2);
      expect(o.branches.first.name, 'Bakery Main');
      expect(o.branches.last.name, 'ক্যাফে মেইন');
      expect(o.branches.last.isActive, isFalse);
      expect(o.branches.last.businessId, 'b1');
    });

    test('mixed currencies are carried', () {
      final o = GroupOverview.parse({
        ...raw,
        'currencies': ['USD', 'BDT'],
        'mixed_currency': true,
      });
      expect(o.mixedCurrency, isTrue);
      expect(o.currency, 'USD');
    });

    test('an empty answer is an empty overview', () {
      final o = GroupOverview.parse(null);
      expect(o.brands, isEmpty);
      expect(o.currency, 'BDT');
      expect(o.totals.sales, 0);
      expect(GroupOverview.parse(<String, dynamic>{}).brandCount, 0);
    });
  });

  group('GroupTrend', () {
    test('every brand has its days and the group has a total line', () {
      final t = GroupTrend.parse({
        'brands': [
          {
            'business_id': 'b1', 'name_en': 'Cafe', 'brand_color': '#112233',
            'series': [
              {'date': '2026-12-01', 'orders': 1, 'sales': 100},
              {'date': '2026-12-02', 'orders': 0, 'sales': 0},
              {'date': '2026-12-03', 'orders': 2, 'sales': 250.5},
            ],
          },
        ],
        'total': [
          {'date': '2026-12-01', 'orders': 1, 'sales': 100},
          {'date': '2026-12-02', 'orders': 0, 'sales': 0},
          {'date': '2026-12-03', 'orders': 2, 'sales': 250.5},
        ],
      });
      expect(t.brands.single.name, 'Cafe');
      expect(t.brands.single.days.length, 3);
      expect(t.brands.single.days.first.key, '2026-12-01');
      expect(t.brands.single.sales, 350.5);
      expect(t.total.map((d) => d.sales), [100, 0, 250.5]);
    });

    test('an empty answer is an empty trend', () {
      expect(GroupTrend.parse(null).brands, isEmpty);
      expect(GroupTrend.parse(null).total, isEmpty);
    });
  });

  group('GroupBestItems', () {
    test('both lists are read with the brand of each dish', () {
      final items = GroupBestItems.parse({
        'top_by_quantity': [
          {'business_id': 'b2', 'item_id': 'i3', 'name_en': 'Croissant', 'brand_name': 'Bakery', 'brand_color': '#445566', 'quantity': 6, 'revenue': 780},
        ],
        'top_by_revenue': [
          {'business_id': 'b1', 'item_id': 'i2', 'name_en': 'Burger', 'brand_name': 'Cafe', 'quantity': 2, 'revenue': 850},
        ],
      });
      expect(items.isEmpty, isFalse);
      expect(items.byQuantity.single.name, 'Croissant');
      expect(items.byQuantity.single.brandName, 'Bakery');
      expect(items.byQuantity.single.quantity, 6);
      expect(items.byRevenue.single.revenue, 850);
      expect(items.byRevenue.single.businessId, 'b1');
    });

    test('nothing sold is empty', () {
      expect(GroupBestItems.parse(null).isEmpty, isTrue);
      expect(GroupBestItems.parse({'top_by_quantity': [], 'top_by_revenue': []}).isEmpty, isTrue);
    });
  });
}
