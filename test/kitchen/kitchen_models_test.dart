import 'package:ez_menu/features/kitchen/kitchen_models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('board', () {
    final raw = <String, dynamic>{
      'orders': [
        {
          'id': 'o1',
          'order_no': 'A-101',
          'order_type': 'dine_in',
          'status': 'confirmed',
          'table_name': 'T4',
          'priority': true,
          'note': 'No peanuts',
          'confirmed_at': '2026-11-29T12:00:00Z',
          'threshold_min': 15,
          'due_at': '2026-11-29T12:15:00Z',
          'items': [
            {
              'id': 'i1',
              'line_no': 1,
              'name_en': 'Burger',
              'name_bn': 'বার্গার',
              'quantity': 2,
              'options': [
                {'group_name_en': 'Spice', 'name_en': 'Hot'},
                {'name_bn': 'বেশি পনির'},
                {'group_name_en': 'Empty'},
              ],
              'note': 'Well done',
              'item_status': 'preparing',
              'status_at': '2026-11-29T12:02:00Z',
              'station_id': 's1',
              'is_addition': true,
            },
          ],
        },
      ],
      'stations': [
        {'id': 's1', 'name_en': 'Grill', 'color': '#B4551D'},
      ],
      'upcoming_scheduled': 3,
      'settings': {
        'item_tracking': true,
        'partial_ready': true,
        'delay_after_min': 0,
        'scheduled_lead_min': 45,
        'prep_time_min': 20,
      },
      'can': {'operate': true, 'availability': false},
      'server_time': '2026-11-29T12:03:00Z',
    };

    test('reads tickets, dishes and settings', () {
      final fetched = DateTime.utc(2026, 11, 29, 12, 3, 1);
      final board = KitchenBoard.tryParse(raw, fetchedAt: fetched)!;
      expect(board.orders.length, equals(1));
      final t = board.orders.first;
      expect(t.orderNo, equals('A-101'));
      expect(t.priority, isTrue);
      expect(t.tableName, equals('T4'));
      expect(t.thresholdMin, equals(15));
      expect(t.dueAt, equals(DateTime.utc(2026, 11, 29, 12, 15)));
      expect(t.receivedAt, equals(DateTime.utc(2026, 11, 29, 12)));
      final i = t.items.single;
      expect(i.name, equals('Burger'));
      expect(i.quantity, equals(2));
      expect(i.itemStatus, equals('preparing'));
      expect(i.isAddition, isTrue);
      expect(i.stationId, equals('s1'));
      expect(i.options.map((o) => o.text).toList(), equals(['Spice: Hot', 'বেশি পনির']));
      expect(board.stations.single.name, equals('Grill'));
      expect(board.upcomingScheduled, equals(3));
      expect(board.settings.itemTracking, isTrue);
      expect(board.settings.partialReady, isTrue);
      expect(board.settings.scheduledLeadMin, equals(45));
      expect(board.canOperate, isTrue);
      expect(board.canAvailability, isFalse);
      expect(board.fetchedAt, equals(fetched));
    });

    test('an error reply or garbage is not a board', () {
      expect(KitchenBoard.tryParse({'error': 'not_allowed'}), isNull);
      expect(KitchenBoard.tryParse(null), isNull);
      expect(KitchenBoard.tryParse('x'), isNull);
    });

    test('missing fields fall back to safe values', () {
      final board = KitchenBoard.tryParse(<String, dynamic>{
        'orders': [
          {'id': 'o'},
        ],
      })!;
      final t = board.orders.single;
      expect(t.status, equals('confirmed'));
      expect(t.items, isEmpty);
      expect(t.priority, isFalse);
      expect(board.settings.scheduledLeadMin, equals(60));
      expect(board.canOperate, isFalse);
    });

    test('a dish falls back to its Bangla name, then to a word', () {
      expect(const KitchenItem(id: 'x', nameBn: 'ভাত').name, equals('ভাত'));
      expect(const KitchenItem(id: 'x').name, equals('Dish'));
      expect(const KitchenItem(id: 'x', itemStatus: ItemStatus.served).isDone, isTrue);
      expect(const KitchenItem(id: 'x', itemStatus: ItemStatus.preparing).isDone, isFalse);
    });
  });

  group('availability', () {
    test('reads the quick sold out list', () {
      final items = AvailabilityItem.listFrom({
        'items': [
          {
            'id': 'm1',
            'name_en': 'Biryani',
            'category_id': 'c1',
            'category_name_en': 'Mains',
            'sold_out': true,
            'sold_out_until': '2026-11-29T15:00:00Z',
            'branch_override': true,
          },
          {'id': 'm2', 'name_bn': 'চা'},
        ],
      });
      expect(items.length, equals(2));
      expect(items[0].soldOut, isTrue);
      expect(items[0].branchOverride, isTrue);
      expect(items[0].categoryName, equals('Mains'));
      expect(items[0].soldOutUntil, equals(DateTime.utc(2026, 11, 29, 15)));
      expect(items[1].soldOut, isFalse);
      expect(items[1].name, equals('চা'));
      expect(AvailabilityItem.listFrom(null), isEmpty);
    });

    test('copyWith changes the flag and can clear the time', () {
      final item = AvailabilityItem(id: 'm', soldOut: true, soldOutUntil: DateTime.utc(2026));
      final back = item.copyWith(soldOut: false, clearUntil: true);
      expect(back.soldOut, isFalse);
      expect(back.soldOutUntil, isNull);
      expect(item.copyWith(soldOut: true).soldOutUntil, equals(DateTime.utc(2026)));
    });
  });

  group('setup and performance', () {
    test('setup lists stations with their categories', () {
      final setup = KitchenSetup.tryParse({
        'stations': [
          {
            'id': 's1',
            'name_en': 'Grill',
            'color': '#1D5FB4',
            'sort_order': 2,
            'is_active': false,
            'category_ids': ['c1', 'c2'],
          },
        ],
        'categories': [
          {'id': 'c1', 'name_en': 'Burgers'},
          {'id': 'c2', 'parent_id': 'c1', 'name_bn': 'রোল'},
        ],
      })!;
      expect(setup.stations.single.categoryIds, equals(['c1', 'c2']));
      expect(setup.stations.single.isActive, isFalse);
      expect(setup.categories[1].parentId, equals('c1'));
      expect(setup.categories[1].name, equals('রোল'));
      expect(KitchenSetup.tryParse({'error': 'not_allowed'}), isNull);
    });

    test('performance reads the summary, hours and slowest dishes', () {
      final p = KitchenPerformance.tryParse({
        'summary': {'orders': 40, 'avg_wait_min': 3.5, 'avg_prep_min': 11, 'avg_total_min': 14.5, 'late': 6},
        'by_hour': [
          {'hour': 12, 'orders': 10, 'avg_total_min': 13.2},
          {'hour': 13, 'orders': 0},
        ],
        'slowest': [
          {'name': 'Biryani', 'orders': 8, 'avg_total_min': 25},
        ],
      })!;
      expect(p.orders, equals(40));
      expect(p.avgWaitMin, equals(3.5));
      expect(p.avgPrepMin, equals(11));
      expect(p.late, equals(6));
      expect(p.byHour[0].avgTotalMin, equals(13.2));
      expect(p.byHour[1].avgTotalMin, isNull);
      expect(p.slowest.single.name, equals('Biryani'));
      expect(KitchenPerformance.tryParse({'error': 'not_allowed'}), isNull);
    });

    test('an empty period has no averages', () {
      final p = KitchenPerformance.tryParse({'summary': {'orders': 0}, 'by_hour': [], 'slowest': []})!;
      expect(p.orders, equals(0));
      expect(p.avgTotalMin, isNull);
    });
  });

  group('colours', () {
    test('hex colours read as opaque ARGB', () {
      expect(parseHexColor('#B4551D'), equals(0xFFB4551D));
      expect(parseHexColor('1D5FB4'), equals(0xFF1D5FB4));
      expect(parseHexColor('nope'), equals(0xFF166A4C));
      expect(parseHexColor(null), equals(0xFF166A4C));
    });

    test('every offered station colour is valid', () {
      for (final c in stationColors) {
        expect(RegExp(r'^#[0-9A-Fa-f]{6}$').hasMatch(c), isTrue, reason: c);
      }
    });
  });
}
