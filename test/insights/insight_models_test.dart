import 'package:ez_menu/features/insights/insight_models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('InsightCard.tryParse', () {
    test('reads a full card and keeps unknown fields in extra', () {
      final c = InsightCard.tryParse({
        'key': 'best_hour',
        'severity': 'info',
        'title': 'Your busiest hour is 7 PM',
        'detail': 'Most orders arrive then.',
        'metric': 'orders',
        'unit': 'count',
        'value': 42,
        'change': 12.5,
        'action_hint': 'Add a helper on the floor.',
        'rank': 3,
        'hour': 19,
      })!;
      expect(c.key, 'best_hour');
      expect(c.severity, InsightSeverity.info);
      expect(c.title, 'Your busiest hour is 7 PM');
      expect(c.value, 42.0);
      expect(c.change, 12.5);
      expect(c.actionHint, 'Add a helper on the floor.');
      expect(c.rank, 3);
      expect(c.extra, {'hour': 19});
    });

    test('needs a key and a title', () {
      expect(InsightCard.tryParse({'title': 'x'}), isNull);
      expect(InsightCard.tryParse({'key': 'x'}), isNull);
      expect(InsightCard.tryParse('nothing'), isNull);
      expect(InsightCard.tryParse(null), isNull);
    });

    test('an unknown severity reads as info', () {
      expect(InsightSeverity.parse('warning'), InsightSeverity.warning);
      expect(InsightSeverity.parse('good'), InsightSeverity.good);
      expect(InsightSeverity.parse('loud'), InsightSeverity.info);
      expect(InsightSeverity.parse(null), InsightSeverity.info);
    });
  });

  group('InsightsData.tryParse', () {
    test('reads the cards, the skipped keys and the thresholds', () {
      final d = InsightsData.tryParse({
        'from': '2026-12-01',
        'to': '2026-12-08',
        'currency': 'BDT',
        'orders': 9,
        'enough_data': true,
        'minimum_orders': 5,
        'cards': [
          {'key': 'sales_change', 'severity': 'good', 'title': 'Sales are up'},
          {'oops': true},
          {'key': 'orders_change', 'severity': 'warning', 'title': 'Orders are down'},
        ],
        'skipped': ['dish_rising'],
      })!;
      expect(d.orders, 9);
      expect(d.enoughData, isTrue);
      expect(d.cards.map((c) => c.key), ['sales_change', 'orders_change']);
      expect(d.skipped, ['dish_rising']);
    });

    test('falls back to sensible defaults', () {
      final d = InsightsData.tryParse({'from': '2026-12-01', 'to': '2026-12-08'})!;
      expect(d.currency, 'BDT');
      expect(d.enoughData, isFalse);
      expect(d.minimumOrders, 5);
      expect(d.cards, isEmpty);
    });

    test('is null without a period', () {
      expect(InsightsData.tryParse({'orders': 3}), isNull);
      expect(InsightsData.tryParse([]), isNull);
    });
  });

  group('SalesHeatmap', () {
    final map = SalesHeatmap.tryParse({
      'from': '2026-12-01',
      'to': '2026-12-08',
      'total_orders': 7,
      'total_sales': 3500.5,
      'max_orders': 4,
      'max_sales': 2000,
      'weekday_days': [1, 1, 1, 1, 1, 1, 1],
      'cells': [
        {'weekday': 5, 'hour': 19, 'orders': 4, 'sales': 2000},
        {'weekday': 1, 'hour': 12, 'orders': 3, 'sales': 1500.5},
      ],
      'best': {'weekday': 5, 'hour': 19, 'orders': 4, 'sales': 2000},
    })!;

    test('reads totals, cells and the best cell', () {
      expect(map.totalOrders, 7);
      expect(map.totalSales, 3500.5);
      expect(map.cells.length, 2);
      expect(map.best!.weekday, 5);
      expect(map.best!.hour, 19);
      expect(map.weekdayDays.length, 7);
      expect(map.isEmpty, isFalse);
    });

    test('cellAt returns an empty cell for a slot with no orders', () {
      expect(map.cellAt(5, 19).orders, 4);
      final empty = map.cellAt(2, 3);
      expect(empty.orders, 0);
      expect(empty.sales, 0);
      expect(empty.weekday, 2);
      expect(empty.hour, 3);
    });

    test('a heatmap with no orders is empty', () {
      final none = SalesHeatmap.tryParse({'from': '2026-12-01', 'to': '2026-12-08'})!;
      expect(none.isEmpty, isTrue);
      expect(none.best, isNull);
      expect(none.cells, isEmpty);
    });

    test('is null without a period', () {
      expect(SalesHeatmap.tryParse({'cells': []}), isNull);
    });
  });

  group('MenuEngineering.tryParse', () {
    final m = MenuEngineering.tryParse({
      'from': '2026-12-01',
      'to': '2026-12-08',
      'enough_data': true,
      'minimum_dishes': 4,
      'summary': {
        'dishes': 5,
        'units': 100,
        'revenue': 25000,
        'average_price': 250.5,
        'popularity_threshold_pct': 14,
        'star': 2,
        'workhorse': 1,
        'puzzle': 1,
        'dog': 1,
      },
      'items': [
        {
          'item_id': 'a',
          'name_en': 'Chicken Burger',
          'name_bn': 'x',
          'category_en': 'Burgers',
          'units': 40,
          'revenue': 12000,
          'avg_price': 300,
          'units_share': 40,
          'revenue_share': 48,
          'quadrant': 'star',
        },
        {'item_id': 'b', 'name_bn': 'Bangla only', 'quadrant': 'mystery'},
        {'name_en': 'No id'},
      ],
      'unsold_count': 3,
      'unsold': [
        {'item_id': 'z', 'name_en': 'Salad'},
        {'name_en': 'No id'},
      ],
    })!;

    test('reads the summary and the groups', () {
      expect(m.enoughData, isTrue);
      expect(m.summary.dishes, 5);
      expect(m.summary.thresholdPct, 14);
      expect(m.summary.countOf(DishGroup.star), 2);
      expect(m.summary.countOf(DishGroup.dog), 1);
    });

    test('reads dishes, skips rows without an id and reads an unknown group as a low seller', () {
      expect(m.items.length, 2);
      expect(m.items.first.name, 'Chicken Burger');
      expect(m.items.first.category, 'Burgers');
      expect(m.items.first.group, DishGroup.star);
      expect(m.items.last.name, 'Bangla only');
      expect(m.items.last.category, 'No category');
      expect(m.items.last.group, DishGroup.dog);
    });

    test('reads the dishes that sold nothing', () {
      expect(m.unsoldCount, 3);
      expect(m.unsold.map((u) => u.name), ['Salad']);
    });

    test('is null without a period', () {
      expect(MenuEngineering.tryParse({'items': []}), isNull);
    });
  });

  group('VariantPopularity.tryParse', () {
    test('reads groups and their options', () {
      final v = VariantPopularity.tryParse({
        'from': '2026-12-01',
        'to': '2026-12-08',
        'total_choices': 30,
        'groups': [
          {
            'item_id': 'a',
            'item_name_en': 'Chicken Burger',
            'group_id': 'g',
            'group_name_en': 'Size',
            'total_chosen': 30,
            'options': [
              {'option_id': 'o1', 'name_en': 'Large', 'chosen': 20, 'share_pct': 66.7, 'extra_revenue': 400, 'line_revenue': 6000},
              {'name_en': 'Regular', 'chosen': 10, 'share_pct': 33.3},
            ],
          },
          {'group_name_en': 'No item'},
        ],
      })!;
      expect(v.totalChoices, 30);
      expect(v.groups.length, 1);
      final g = v.groups.first;
      expect(g.itemName, 'Chicken Burger');
      expect(g.groupName, 'Size');
      expect(g.options.length, 2);
      expect(g.options.first.name, 'Large');
      expect(g.options.first.extraRevenue, 400);
      expect(g.options.last.extraRevenue, 0);
    });

    test('is null without a period', () {
      expect(VariantPopularity.tryParse({'groups': []}), isNull);
    });
  });

  group('ReportSchedule', () {
    test('reads one schedule', () {
      final s = ReportSchedule.tryParse({
        'id': 's1',
        'name': 'Monday digest',
        'frequency': 'weekly',
        'send_hour': 8,
        'weekday': 1,
        'recipients': ['owner@example.com'],
        'include': ['sales', 'top_items'],
        'is_active': true,
        'last_sent_at': '2026-12-14T02:00:00Z',
        'next_run_at': '2026-12-21T02:00:00Z',
      })!;
      expect(s.name, 'Monday digest');
      expect(s.weekday, 1);
      expect(s.dayOfMonth, isNull);
      expect(s.recipients, ['owner@example.com']);
      expect(s.include, ['sales', 'top_items']);
      expect(s.lastSentAt, isNotNull);
      expect(s.nextRunAt, isNotNull);
      expect(s.branchLabel, 'All branches');
    });

    test('names the branch when there is one', () {
      final s = ReportSchedule.tryParse({
        'id': 's1',
        'name': 'Digest',
        'frequency': 'daily',
        'send_hour': 7,
        'branch_id': 'b1',
        'branch_name_en': 'Gulshan',
      })!;
      expect(s.branchLabel, 'Gulshan');
      expect(s.isActive, isTrue);
    });

    test('needs an id, a name and a frequency', () {
      expect(ReportSchedule.tryParse({'name': 'x', 'frequency': 'daily'}), isNull);
      expect(ReportSchedule.tryParse({'id': '1', 'frequency': 'daily'}), isNull);
      expect(ReportSchedule.tryParse({'id': '1', 'name': 'x'}), isNull);
    });

    test('listFrom skips rows it cannot read and accepts a non-list as empty', () {
      final list = ReportSchedule.listFrom([
        {'id': '1', 'name': 'A', 'frequency': 'daily', 'send_hour': 8},
        {'broken': true},
        'text',
      ]);
      expect(list.length, 1);
      expect(ReportSchedule.listFrom(null), isEmpty);
      expect(ReportSchedule.listFrom({'id': '1'}), isEmpty);
    });
  });

  group('ScheduleDraft', () {
    test('starts as a weekly Monday digest at 8 AM', () {
      const d = ScheduleDraft();
      expect(d.frequency, 'weekly');
      expect(d.weekday, 1);
      expect(d.sendHour, 8);
      expect(d.include, ['sales', 'top_items']);
      expect(d.isActive, isTrue);
    });

    test('from a schedule keeps its values and fills the gaps', () {
      final s = ReportSchedule.tryParse({
        'id': 's1',
        'name': 'Daily',
        'frequency': 'daily',
        'send_hour': 6,
        'recipients': ['a@example.com'],
        'include': <String>[],
      })!;
      final d = ScheduleDraft.from(s);
      expect(d.id, 's1');
      expect(d.weekday, 1);
      expect(d.dayOfMonth, 1);
      expect(d.include, ['sales']);
      expect(d.recipients, ['a@example.com']);
    });

    test('copyWith keeps the id and can clear the branch', () {
      const d = ScheduleDraft(id: 's1', branchId: 'b1');
      expect(d.copyWith(name: 'New').id, 's1');
      expect(d.copyWith(name: 'New').branchId, 'b1');
      expect(d.copyWith(clearBranch: true).branchId, isNull);
    });

    test('a weekly digest sends the weekday and not the day of the month', () {
      final p = const ScheduleDraft(name: '  Digest ', frequency: 'weekly', weekday: 3, dayOfMonth: 9, recipients: ['a@example.com'])
          .rpcParams('biz');
      expect(p['p_business_id'], 'biz');
      expect(p['p_name'], 'Digest');
      expect(p['p_weekday'], 3);
      expect(p['p_day_of_month'], isNull);
    });

    test('a monthly digest sends the day of the month and not the weekday', () {
      final p = const ScheduleDraft(frequency: 'monthly', weekday: 3, dayOfMonth: 9).rpcParams('biz');
      expect(p['p_weekday'], isNull);
      expect(p['p_day_of_month'], 9);
    });

    test('a daily digest sends neither', () {
      final p = const ScheduleDraft(frequency: 'daily', weekday: 3, dayOfMonth: 9).rpcParams('biz');
      expect(p['p_weekday'], isNull);
      expect(p['p_day_of_month'], isNull);
      expect(p['p_schedule_id'], isNull);
      expect(p['p_is_active'], isTrue);
    });
  });
}
