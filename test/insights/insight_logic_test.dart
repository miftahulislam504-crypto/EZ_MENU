import 'package:ez_menu/features/insights/insight_logic.dart';
import 'package:ez_menu/features/insights/insight_models.dart';
import 'package:flutter_test/flutter_test.dart';

InsightCard card(
  String key, {
  InsightSeverity severity = InsightSeverity.info,
  int rank = 0,
  String? unit,
  double? value,
  double? change,
}) =>
    InsightCard(key: key, severity: severity, title: key, rank: rank, unit: unit, value: value, change: change);

SalesHeatmap heatmap(List<HeatmapCell> cells, {List<int> weekdayDays = const [], double maxSales = 0}) {
  final orders = cells.fold<int>(0, (a, c) => a + c.orders);
  final maxOrders = cells.fold<int>(0, (a, c) => c.orders > a ? c.orders : a);
  return SalesHeatmap(
    from: DateTime(2026, 12, 1),
    to: DateTime(2026, 12, 8),
    cells: cells,
    weekdayDays: weekdayDays,
    totalOrders: orders,
    maxOrders: maxOrders,
    maxSales: maxSales,
  );
}

String money(num v) => 'Tk ${v.toStringAsFixed(0)}';

void main() {
  group('groupInsightCards', () {
    test('splits by severity, warnings first, each group in rank order', () {
      final groups = groupInsightCards([
        card('a', severity: InsightSeverity.good, rank: 2),
        card('b', severity: InsightSeverity.warning, rank: 5),
        card('c', severity: InsightSeverity.info, rank: 1),
        card('d', severity: InsightSeverity.warning, rank: 1),
        card('e', severity: InsightSeverity.good, rank: 1),
      ]);
      expect(groups.map((g) => g.title), ['Needs attention', 'Going well', 'Worth knowing']);
      expect(groups[0].cards.map((c) => c.key), ['d', 'b']);
      expect(groups[1].cards.map((c) => c.key), ['e', 'a']);
      expect(groups[2].cards.map((c) => c.key), ['c']);
    });

    test('leaves out a group with no cards', () {
      final groups = groupInsightCards([card('a', severity: InsightSeverity.good)]);
      expect(groups.length, 1);
      expect(groups.single.severity, InsightSeverity.good);
      expect(groupInsightCards([]), isEmpty);
    });

    test('topInsightCards takes warnings first and stops at the count', () {
      final top = topInsightCards([
        card('a', severity: InsightSeverity.good),
        card('b', severity: InsightSeverity.warning),
        card('c', severity: InsightSeverity.info),
        card('d', severity: InsightSeverity.warning, rank: 1),
      ], count: 3);
      expect(top.map((c) => c.key), ['b', 'd', 'a']);
      expect(topInsightCards([card('a')], count: 3).length, 1);
    });
  });

  group('insightValueText', () {
    test('writes the number for its unit', () {
      expect(insightValueText(card('x', unit: 'money', value: 12500), money), 'Tk 12500');
      expect(insightValueText(card('x', unit: 'count', value: 42), money), '42');
      expect(insightValueText(card('x', unit: 'percent', value: 12.5), money), '12.5%');
      expect(insightValueText(card('x', unit: 'percent', value: 12), money), '12%');
      expect(insightValueText(card('x', unit: 'minutes', value: 18.4), money), '18.4 min');
      expect(insightValueText(card('x', unit: 'rating', value: 4.3), money), '4.3');
    });

    test('is null without a value', () {
      expect(insightValueText(card('x', unit: 'money'), money), isNull);
    });

    test('an unknown unit shows the plain number', () {
      expect(insightValueText(card('x', unit: 'weird', value: 7), money), '7');
      expect(insightValueText(card('x', value: 7.25), money), '7.3');
    });
  });

  group('insightChangeText', () {
    test('money and counts are a percent change', () {
      expect(insightChangeText(card('x', unit: 'money', change: 12.5)), 'Up 12.5% on the period before');
      expect(insightChangeText(card('x', unit: 'count', change: -8)), 'Down 8% on the period before');
      expect(insightChangeText(card('x', unit: 'money', change: 0.2)), 'Same as the period before');
    });

    test('percent values move in points', () {
      expect(insightChangeText(card('x', unit: 'percent', change: 3)), 'Up 3 points on the period before');
      expect(insightChangeText(card('x', unit: 'percent', change: -1.5)), 'Down 1.5 points on the period before');
      expect(insightChangeText(card('x', unit: 'percent', change: 0.05)), 'Same as the period before');
    });

    test('minutes are the gap to the target, not to the period before', () {
      expect(insightChangeText(card('x', unit: 'minutes', change: 4)), '4 min over target');
      expect(insightChangeText(card('x', unit: 'minutes', change: -2.5)), '2.5 min under target');
      expect(insightChangeText(card('x', unit: 'minutes', change: 0.2)), 'On target');
    });

    test('rating is a difference', () {
      expect(insightChangeText(card('x', unit: 'rating', change: 0.3)), 'Up 0.3 on the period before');
      expect(insightChangeText(card('x', unit: 'rating', change: -0.4)), 'Down 0.4 on the period before');
      expect(insightChangeText(card('x', unit: 'rating', change: 0.01)), 'Same as the period before');
    });

    test('is null without a change', () {
      expect(insightChangeText(card('x', unit: 'money')), isNull);
    });
  });

  group('insightsSummary', () {
    test('counts what needs attention and what goes well', () {
      expect(
        insightsSummary([
          card('a', severity: InsightSeverity.warning),
          card('b', severity: InsightSeverity.warning),
          card('c', severity: InsightSeverity.good),
        ]),
        '2 things need attention and 1 is going well.',
      );
      expect(
        insightsSummary([card('a', severity: InsightSeverity.warning), card('b', severity: InsightSeverity.good), card('c', severity: InsightSeverity.good)]),
        '1 thing needs attention and 2 are going well.',
      );
    });

    test('speaks for one side only when the other is empty', () {
      expect(insightsSummary([card('a', severity: InsightSeverity.warning)]), '1 thing needs attention.');
      expect(insightsSummary([card('a', severity: InsightSeverity.good), card('b', severity: InsightSeverity.good)]), '2 things are going well.');
      expect(insightsSummary([card('a', severity: InsightSeverity.good)]), '1 thing is going well.');
    });

    test('says so when nothing stands out', () {
      expect(insightsSummary([card('a')]), 'Nothing stands out. Your numbers are steady.');
      expect(insightsSummary([]), 'Nothing stands out. Your numbers are steady.');
    });
  });

  group('insightsTooLittleText and percentValueText', () {
    test('says how many orders there are and how many are needed', () {
      final d = InsightsData(from: DateTime(2026, 12, 1), to: DateTime(2026, 12, 8), orders: 2, minimumOrders: 5);
      final text = insightsTooLittleText(d);
      expect(text, contains('at least 5 orders'));
      expect(text, contains('There are 2'));
      expect(text, contains('3 more orders'));
    });

    test('handles none and one', () {
      final none = InsightsData(from: DateTime(2026, 12, 1), to: DateTime(2026, 12, 8), orders: 0, minimumOrders: 5);
      expect(insightsTooLittleText(none), contains('There are none yet'));
      final one = InsightsData(from: DateTime(2026, 12, 1), to: DateTime(2026, 12, 8), orders: 4, minimumOrders: 5);
      expect(insightsTooLittleText(one), contains('1 more order'));
    });

    test('drops a useless decimal', () {
      expect(percentValueText(12.0), '12%');
      expect(percentValueText(12.5), '12.5%');
      expect(percentValueText(0), '0%');
    });
  });

  group('heatLevel', () {
    test('an empty cell, or an empty range, is level 0', () {
      expect(heatLevel(0, 10), 0);
      expect(heatLevel(5, 0), 0);
      expect(heatLevel(-1, 10), 0);
    });

    test('splits the range in four from quietest to busiest', () {
      expect(heatLevel(1, 10), 1);
      expect(heatLevel(2.5, 10), 1);
      expect(heatLevel(3, 10), 2);
      expect(heatLevel(5, 10), 2);
      expect(heatLevel(6, 10), 3);
      expect(heatLevel(7.5, 10), 3);
      expect(heatLevel(8, 10), 4);
      expect(heatLevel(10, 10), 4);
      expect(heatLevel(12, 10), 4);
    });
  });

  group('heatmap helpers', () {
    final map = heatmap(
      const [
        HeatmapCell(weekday: 5, hour: 19, orders: 6, sales: 3000),
        HeatmapCell(weekday: 6, hour: 19, orders: 6, sales: 2800),
        HeatmapCell(weekday: 1, hour: 12, orders: 3, sales: 900),
        HeatmapCell(weekday: 2, hour: 12, orders: 1, sales: 300),
        HeatmapCell(weekday: 2, hour: 14, orders: 1, sales: 200),
        HeatmapCell(weekday: 3, hour: 14, orders: 0, sales: 0),
      ],
      weekdayDays: const [2, 2, 1, 1, 1, 1, 1],
      maxSales: 3000,
    );

    test('heatValue and heatMax follow the metric', () {
      const cell = HeatmapCell(weekday: 1, hour: 1, orders: 4, sales: 250.5);
      expect(heatValue(cell, HeatMetric.orders), 4);
      expect(heatValue(cell, HeatMetric.sales), 250.5);
      expect(heatMax(map, HeatMetric.orders), 6);
      expect(heatMax(map, HeatMetric.sales), 3000);
    });

    test('topSlots lists the busiest first and breaks ties by weekday then hour', () {
      final top = topSlots(map, HeatMetric.orders, count: 3);
      expect(top.map((c) => '${c.weekday}-${c.hour}'), ['5-19', '6-19', '1-12']);
      final bySales = topSlots(map, HeatMetric.sales, count: 2);
      expect(bySales.map((c) => '${c.weekday}-${c.hour}'), ['5-19', '6-19']);
    });

    test('topSlots leaves out slots with no orders', () {
      expect(topSlots(map, HeatMetric.orders, count: 50).length, 5);
      expect(topSlots(heatmap(const []), HeatMetric.orders), isEmpty);
    });

    test('hourTotals and weekdayTotals add up the cells', () {
      final hours = hourTotals(map, HeatMetric.orders);
      expect(hours.length, 24);
      expect(hours[19], 12);
      expect(hours[12], 4);
      expect(hours[14], 1);
      expect(hours[3], 0);
      final days = weekdayTotals(map, HeatMetric.orders);
      expect(days.length, 7);
      expect(days[0], 3);
      expect(days[1], 2);
      expect(days[4], 6);
      expect(days[6], 0);
    });

    test('quietHours lists the quietest hours that had orders, never closed hours', () {
      expect(quietHours(map, count: 2), [14, 12]);
      expect(quietHours(map, count: 10), [14, 12, 19]);
      expect(quietHours(heatmap(const [])), isEmpty);
    });

    test('busiestHour is the hour with the most orders, or null', () {
      expect(busiestHour(map), 19);
      expect(busiestHour(heatmap(const [])), isNull);
      // A tie goes to the earlier hour.
      expect(
        busiestHour(heatmap(const [HeatmapCell(weekday: 1, hour: 20, orders: 2), HeatmapCell(weekday: 1, hour: 9, orders: 2)])),
        9,
      );
    });

    test('activeHourRange trims the closed hours at both ends', () {
      final r = activeHourRange(map);
      expect(r.first, 12);
      expect(r.last, 19);
      final all = activeHourRange(heatmap(const []));
      expect(all.first, 0);
      expect(all.last, 23);
    });

    test('ordersPerWeekday divides by how many of that weekday the period holds', () {
      expect(ordersPerWeekday(map, 1), 1.5);
      expect(ordersPerWeekday(map, 2), 1);
      expect(ordersPerWeekday(map, 5), 6);
    });

    test('ordersPerWeekday falls back to the total when the count is missing', () {
      final noDays = heatmap(const [HeatmapCell(weekday: 3, hour: 10, orders: 5)]);
      expect(ordersPerWeekday(noDays, 3), 5);
    });

    test('labels', () {
      expect(hourRangeLabel(19), '7 PM to 8 PM');
      expect(hourRangeLabel(23), '11 PM to 12 AM');
      expect(hourRangeLabel(0), '12 AM to 1 AM');
      expect(slotLabel(5, 19), 'Friday, 7 PM to 8 PM');
    });

    test('headline names the busiest slot or explains the gap', () {
      expect(heatmapHeadline(map, HeatMetric.orders), 'Friday, 7 PM to 8 PM is the busiest slot, with 6 orders.');
      expect(heatmapHeadline(heatmap(const []), HeatMetric.orders), 'No orders in this period yet.');
    });
  });

  group('menu engineering wording', () {
    EngineeringItem item(String id, DishGroup g) => EngineeringItem(itemId: id, group: g);

    test('every group has a label, a plural, a meaning and advice', () {
      for (final g in DishGroup.values) {
        expect(dishGroupLabel(g), isNotEmpty);
        expect(dishGroupPlural(g), isNotEmpty);
        expect(dishGroupMeaning(g), isNotEmpty);
        expect(dishGroupAdvice(g), isNotEmpty);
      }
      expect(dishGroupLabel(DishGroup.dog), 'Low seller');
      expect(dishGroupPlural(DishGroup.star), 'Stars');
    });

    test('dishesInGroup filters, and keeps the order', () {
      final items = [item('a', DishGroup.star), item('b', DishGroup.dog), item('c', DishGroup.star)];
      expect(dishesInGroup(items, DishGroup.star).map((i) => i.itemId), ['a', 'c']);
      expect(dishesInGroup(items, DishGroup.puzzle), isEmpty);
      expect(dishesInGroup(items, null).length, 3);
    });

    test('the caveat says this is not a profit report', () {
      expect(engineeringCaveat, contains('not a profit report'));
    });

    test('popularityRuleText uses the threshold', () {
      expect(popularityRuleText(const EngineeringSummary(dishes: 8, thresholdPct: 12.5)), contains('12.5%'));
      expect(popularityRuleText(const EngineeringSummary(dishes: 8, thresholdPct: 14)), contains('14%'));
      expect(popularityRuleText(const EngineeringSummary()), contains('fair share'));
    });

    test('engineeringTooLittleText says how many dishes sold', () {
      final none = MenuEngineering(from: DateTime(2026, 12, 1), to: DateTime(2026, 12, 8), minimumDishes: 4);
      expect(engineeringTooLittleText(none), contains('at least 4 different dishes'));
      expect(engineeringTooLittleText(none), contains('None sold yet'));
      final two = MenuEngineering(from: DateTime(2026, 12, 1), to: DateTime(2026, 12, 8), minimumDishes: 4, summary: const EngineeringSummary(dishes: 2));
      expect(engineeringTooLittleText(two), contains('2 dishes sold so far'));
    });

    test('variantGroupTitle joins the dish and the option group', () {
      const g = VariantGroup(itemId: 'a', itemNameEn: 'Chicken Burger', groupNameEn: 'Size');
      expect(variantGroupTitle(g), 'Chicken Burger: Size');
    });
  });

  group('schedule wording', () {
    test('frequency labels', () {
      expect(frequencyLabel('daily'), 'Every day');
      expect(frequencyLabel('weekly'), 'Every week');
      expect(frequencyLabel('monthly'), 'Every month');
      expect(frequencyLabel('yearly'), 'Yearly');
      expect(frequencyPeriodText('daily'), contains('yesterday'));
      expect(frequencyPeriodText('weekly'), contains('seven days'));
      expect(frequencyPeriodText('monthly'), contains('calendar month'));
      expect(frequencyPeriodText('other'), '');
    });

    test('timing', () {
      expect(scheduleTimingText(frequency: 'daily', sendHour: 8), 'Every day at 8 AM');
      expect(scheduleTimingText(frequency: 'weekly', sendHour: 18, weekday: 1), 'Every Monday at 6 PM');
      expect(scheduleTimingText(frequency: 'weekly', sendHour: 8), 'Every Monday at 8 AM');
      expect(scheduleTimingText(frequency: 'monthly', sendHour: 9, dayOfMonth: 5), 'On day 5 of each month at 9 AM');
      expect(scheduleTimingText(frequency: 'monthly', sendHour: 0), 'On day 1 of each month at 12 AM');
    });

    test('timing of a schedule', () {
      const s = ReportSchedule(id: '1', name: 'x', frequency: 'weekly', sendHour: 7, weekday: 5);
      expect(scheduleTiming(s), 'Every Friday at 7 AM');
    });

    test('next and last send', () {
      final next = DateTime(2026, 12, 21, 8);
      final last = DateTime(2026, 12, 14, 8);
      expect(scheduleNextText(ReportSchedule(id: '1', name: 'x', frequency: 'weekly', sendHour: 8, nextRunAt: next)), 'Next: 21 Dec 2026, 8:00 AM');
      expect(scheduleNextText(const ReportSchedule(id: '1', name: 'x', frequency: 'weekly', sendHour: 8, isActive: false)), 'Paused');
      expect(scheduleNextText(const ReportSchedule(id: '1', name: 'x', frequency: 'weekly', sendHour: 8)), 'Waiting for the next time');
      expect(scheduleLastText(ReportSchedule(id: '1', name: 'x', frequency: 'weekly', sendHour: 8, lastSentAt: last)), 'Last sent 14 Dec 2026, 8:00 AM');
      expect(scheduleLastText(const ReportSchedule(id: '1', name: 'x', frequency: 'weekly', sendHour: 8)), 'Not sent yet');
    });

    test('section labels and the include text', () {
      expect(scheduleSections.map((s) => s.key), ['sales', 'top_items', 'payments', 'cancellations', 'customers', 'insights']);
      expect(scheduleSectionLabel('top_items'), 'Top dishes');
      expect(scheduleSectionLabel('new_thing'), 'New thing');
      expect(scheduleIncludeText(['sales']), 'Sales');
      expect(scheduleIncludeText(['sales', 'top_items']), 'Sales and Top dishes');
      expect(scheduleIncludeText(['sales', 'top_items', 'payments']), 'Sales, Top dishes and Payments');
      expect(scheduleIncludeText([]), 'Sales');
    });
  });

  group('recipients', () {
    test('isValidEmail accepts normal addresses and rejects the rest', () {
      expect(isValidEmail('owner@example.com'), isTrue);
      expect(isValidEmail('  Owner@Example.COM '), isTrue);
      expect(isValidEmail('first.last+tag@sub.example.co.uk'), isTrue);
      expect(isValidEmail(''), isFalse);
      expect(isValidEmail('owner'), isFalse);
      expect(isValidEmail('owner@'), isFalse);
      expect(isValidEmail('owner@example'), isFalse);
      expect(isValidEmail('owner@@example.com'), isFalse);
      expect(isValidEmail('own er@example.com'), isFalse);
      expect(isValidEmail('${'a' * 160}@example.com'), isFalse);
    });

    test('parseRecipients splits on commas, semicolons, spaces and lines, lower cases and de-duplicates', () {
      expect(
        parseRecipients('A@example.com, b@example.com;\nA@EXAMPLE.com  c@example.com,,'),
        ['a@example.com', 'b@example.com', 'c@example.com'],
      );
      expect(parseRecipients(''), isEmpty);
      expect(parseRecipients('  , ; '), isEmpty);
    });

    test('invalidRecipients lists the bad ones in order', () {
      expect(invalidRecipients(['a@example.com', 'bad', 'worse@', 'ok@example.com']), ['bad', 'worse@']);
      expect(invalidRecipients(['a@example.com']), isEmpty);
    });
  });

  group('scheduleProblem', () {
    const good = ScheduleDraft(name: 'Monday digest', recipients: ['a@example.com']);

    test('a good draft has no problem', () {
      expect(scheduleProblem(good), isNull);
    });

    test('checks the name', () {
      expect(scheduleProblem(good.copyWith(name: ' x ')), contains('name'));
      expect(scheduleProblem(good.copyWith(name: 'y' * 81)), contains('name'));
      expect(scheduleProblem(good.copyWith(name: 'ab')), isNull);
    });

    test('checks the frequency and the hour', () {
      expect(scheduleProblem(good.copyWith(frequency: 'hourly')), contains('daily, weekly or monthly'));
      expect(scheduleProblem(good.copyWith(sendHour: 24)), contains('hour'));
      expect(scheduleProblem(good.copyWith(sendHour: -1)), contains('hour'));
      expect(scheduleProblem(good.copyWith(sendHour: 23)), isNull);
    });

    test('checks the weekday only for weekly and the day only for monthly', () {
      expect(scheduleProblem(good.copyWith(weekday: 8)), contains('weekday'));
      expect(scheduleProblem(good.copyWith(frequency: 'daily', weekday: 8)), isNull);
      expect(scheduleProblem(good.copyWith(frequency: 'monthly', dayOfMonth: 29)), contains('1 to 28'));
      expect(scheduleProblem(good.copyWith(frequency: 'monthly', dayOfMonth: 28)), isNull);
      expect(scheduleProblem(good.copyWith(frequency: 'weekly', dayOfMonth: 40)), isNull);
    });

    test('checks the recipients', () {
      expect(scheduleProblem(good.copyWith(recipients: [])), contains('at least one email'));
      expect(scheduleProblem(good.copyWith(recipients: [for (var i = 0; i < 6; i++) 'p$i@example.com'])), contains('5 people'));
      expect(scheduleProblem(good.copyWith(recipients: [for (var i = 0; i < 5; i++) 'p$i@example.com'])), isNull);
      expect(scheduleProblem(good.copyWith(recipients: ['a@example.com', 'nope'])), 'Check the email address nope.');
    });

    test('needs at least one section', () {
      expect(scheduleProblem(good.copyWith(include: [])), contains('section'));
    });

    test('limits match the database', () {
      expect(maxScheduleRecipients, 5);
      expect(maxSchedulesPerBusiness, 20);
    });
  });
}
