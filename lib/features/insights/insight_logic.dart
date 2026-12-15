/// Pure helpers for the insight screens: grouping and wording of insight cards, heatmap levels and
/// busiest slots, menu engineering groups, and report schedule wording and checks. No Flutter here, so
/// all of it is tested directly.
library;

import '../growth/growth_format.dart';
import '../reports/report_logic.dart' show hourLabel, weekdayName;
import 'insight_models.dart';

// ---- insight cards ----------------------------------------------------------------------------

/// Cards that share a severity, shown under one heading.
class InsightGroup {
  const InsightGroup({required this.severity, required this.title, required this.subtitle, required this.cards});

  final InsightSeverity severity;
  final String title;
  final String subtitle;
  final List<InsightCard> cards;
}

/// Splits the cards into "Needs attention", "Going well" and "Worth knowing", each in the order the
/// database ranked them. A group with no cards is left out.
List<InsightGroup> groupInsightCards(List<InsightCard> cards) {
  List<InsightCard> pick(InsightSeverity s) {
    final list = [for (final c in cards) if (c.severity == s) c];
    list.sort((a, b) => a.rank.compareTo(b.rank));
    return list;
  }

  final groups = <InsightGroup>[
    InsightGroup(
      severity: InsightSeverity.warning,
      title: 'Needs attention',
      subtitle: 'Things that moved the wrong way or need a look this week.',
      cards: pick(InsightSeverity.warning),
    ),
    InsightGroup(
      severity: InsightSeverity.good,
      title: 'Going well',
      subtitle: 'Keep doing what works.',
      cards: pick(InsightSeverity.good),
    ),
    InsightGroup(
      severity: InsightSeverity.info,
      title: 'Worth knowing',
      subtitle: 'Facts that help you plan.',
      cards: pick(InsightSeverity.info),
    ),
  ];
  return [for (final g in groups) if (g.cards.isNotEmpty) g];
}

/// The first [count] cards across the groups, warnings first. For the short list on the dashboard.
List<InsightCard> topInsightCards(List<InsightCard> cards, {int count = 3}) =>
    [for (final g in groupInsightCards(cards)) ...g.cards].take(count).toList();

String _trimmed(num value, {int decimals = 1}) {
  var text = value.toStringAsFixed(decimals);
  if (text.contains('.')) {
    while (text.endsWith('0')) {
      text = text.substring(0, text.length - 1);
    }
    if (text.endsWith('.')) text = text.substring(0, text.length - 1);
  }
  return text;
}

/// The headline number of a card, written for its unit. Null when the card carries no number.
/// [money] formats an amount in the business currency.
String? insightValueText(InsightCard card, String Function(num) money) {
  final v = card.value;
  if (v == null) return null;
  switch (card.unit) {
    case 'money':
      return money(v);
    case 'count':
      return _trimmed(v, decimals: 0);
    case 'percent':
      return '${_trimmed(v)}%';
    case 'minutes':
      return '${_trimmed(v)} min';
    case 'rating':
      return _trimmed(v, decimals: 1);
  }
  return _trimmed(v, decimals: 1);
}

/// How the number moved, in words. Null when the card has no change to show or it is too small to
/// mention. The wording follows the unit, because the database fills `change` differently for each.
String? insightChangeText(InsightCard card) {
  final c = card.change;
  if (c == null) return null;
  switch (card.unit) {
    case 'minutes':
      // The change is the gap to the kitchen target, not to the period before.
      if (c.abs() < 0.5) return 'On target';
      return '${_trimmed(c.abs())} min ${c > 0 ? 'over' : 'under'} target';
    case 'percent':
      if (c.abs() < 0.1) return 'Same as the period before';
      return '${c > 0 ? 'Up' : 'Down'} ${_trimmed(c.abs())} points on the period before';
    case 'rating':
      if (c.abs() < 0.05) return 'Same as the period before';
      return '${c > 0 ? 'Up' : 'Down'} ${_trimmed(c.abs(), decimals: 1)} on the period before';
    default:
      if (c.abs() < 0.5) return 'Same as the period before';
      return '${c > 0 ? 'Up' : 'Down'} ${_trimmed(c.abs())}% on the period before';
  }
}

/// One sentence about how the cards split, for the top of the Insights screen.
String insightsSummary(List<InsightCard> cards) {
  final warnings = cards.where((c) => c.severity == InsightSeverity.warning).length;
  final good = cards.where((c) => c.severity == InsightSeverity.good).length;
  if (warnings > 0 && good > 0) {
    return '${warnings == 1 ? '1 thing needs' : '$warnings things need'} attention and $good ${good == 1 ? 'is' : 'are'} going well.';
  }
  if (warnings > 0) return '${warnings == 1 ? '1 thing needs' : '$warnings things need'} attention.';
  if (good > 0) return '${good == 1 ? '1 thing is' : '$good things are'} going well.';
  return 'Nothing stands out. Your numbers are steady.';
}

/// "12.5%" for a percent value, with a useless ".0" left off.
String percentValueText(num value) => '${_trimmed(value)}%';

/// The text shown when the period holds too little data for insights.
String insightsTooLittleText(InsightsData data) {
  final more = data.minimumOrders - data.orders;
  final needed = more <= 0 ? 'a few more orders' : plural(more, 'more order');
  return 'Insights need at least ${data.minimumOrders} orders in the period. '
      '${data.orders == 0 ? 'There are none yet' : 'There ${data.orders == 1 ? 'is' : 'are'} ${data.orders}'}, '
      'so try a longer period or come back after $needed.';
}

// ---- sales heatmap ----------------------------------------------------------------------------

/// What the heatmap colours.
enum HeatMetric { orders, sales }

double heatValue(HeatmapCell cell, HeatMetric metric) => metric == HeatMetric.orders ? cell.orders.toDouble() : cell.sales;

double heatMax(SalesHeatmap map, HeatMetric metric) => metric == HeatMetric.orders ? map.maxOrders.toDouble() : map.maxSales;

/// 0 for an empty cell, then 1 to 4 from the quietest to the busiest quarter of the range.
int heatLevel(double value, double max) {
  if (value <= 0 || max <= 0) return 0;
  final level = (value / max * 4).ceil();
  return level.clamp(1, 4);
}

/// "7 PM to 8 PM".
String hourRangeLabel(int hour) => '${hourLabel(hour)} to ${hourLabel((hour + 1) % 24)}';

/// "Friday, 7 PM to 8 PM".
String slotLabel(int weekday, int hour) => '${weekdayName(weekday)}, ${hourRangeLabel(hour)}';

/// The [count] busiest cells, busiest first. Ties go to the earlier weekday and hour.
List<HeatmapCell> topSlots(SalesHeatmap map, HeatMetric metric, {int count = 3}) {
  final list = [for (final c in map.cells) if (heatValue(c, metric) > 0) c];
  list.sort((a, b) {
    final byValue = heatValue(b, metric).compareTo(heatValue(a, metric));
    if (byValue != 0) return byValue;
    final byDay = a.weekday.compareTo(b.weekday);
    return byDay != 0 ? byDay : a.hour.compareTo(b.hour);
  });
  return list.take(count).toList();
}

/// Orders (or sales) of each hour of the day across all weekdays: 24 values.
List<double> hourTotals(SalesHeatmap map, HeatMetric metric) {
  final totals = List<double>.filled(24, 0);
  for (final c in map.cells) {
    if (c.hour >= 0 && c.hour < 24) totals[c.hour] += heatValue(c, metric);
  }
  return totals;
}

/// Orders (or sales) of each weekday across all hours, Monday first: 7 values.
List<double> weekdayTotals(SalesHeatmap map, HeatMetric metric) {
  final totals = List<double>.filled(7, 0);
  for (final c in map.cells) {
    if (c.weekday >= 1 && c.weekday <= 7) totals[c.weekday - 1] += heatValue(c, metric);
  }
  return totals;
}

/// The hours that had orders but fewer than the rest: the [count] quietest hours among the hours the
/// business was selling in, quietest first. Hours with no orders at all are treated as closed.
List<int> quietHours(SalesHeatmap map, {int count = 3}) {
  final totals = hourTotals(map, HeatMetric.orders);
  final open = [for (var h = 0; h < 24; h++) if (totals[h] > 0) h];
  open.sort((a, b) {
    final byValue = totals[a].compareTo(totals[b]);
    return byValue != 0 ? byValue : a.compareTo(b);
  });
  return open.take(count).toList();
}

/// The hour of the day with the most orders across all weekdays, or null when there are no orders.
/// Ties go to the earlier hour.
int? busiestHour(SalesHeatmap map) {
  final totals = hourTotals(map, HeatMetric.orders);
  int? best;
  for (var h = 0; h < 24; h++) {
    if (totals[h] > 0 && (best == null || totals[h] > totals[best])) best = h;
  }
  return best;
}

/// The first and last hour that had orders, so the grid can leave out the closed hours at both ends.
/// The whole day (0 to 23) when there are no orders.
({int first, int last}) activeHourRange(SalesHeatmap map) {
  final totals = hourTotals(map, HeatMetric.orders);
  int? first;
  int? last;
  for (var h = 0; h < 24; h++) {
    if (totals[h] > 0) {
      first ??= h;
      last = h;
    }
  }
  if (first == null || last == null) return (first: 0, last: 23);
  return (first: first, last: last);
}

/// Orders per day for a weekday, using how many of that weekday the period holds. Falls back to the
/// plain total when the count is missing.
double ordersPerWeekday(SalesHeatmap map, int weekday) {
  final total = weekdayTotals(map, HeatMetric.orders)[(weekday - 1).clamp(0, 6)];
  final days = (weekday >= 1 && weekday <= map.weekdayDays.length) ? map.weekdayDays[weekday - 1] : 0;
  return days > 0 ? total / days : total;
}

/// One sentence about the busiest slot, or an explanation when there is nothing to show.
String heatmapHeadline(SalesHeatmap map, HeatMetric metric) {
  if (map.isEmpty) return 'No orders in this period yet.';
  final top = topSlots(map, metric, count: 1);
  if (top.isEmpty) return 'No orders in this period yet.';
  final s = top.first;
  return '${slotLabel(s.weekday, s.hour)} is the busiest slot, with ${plural(s.orders, 'order')}.';
}

// ---- menu engineering -------------------------------------------------------------------------

String dishGroupLabel(DishGroup g) => switch (g) {
      DishGroup.star => 'Star',
      DishGroup.workhorse => 'Workhorse',
      DishGroup.puzzle => 'Puzzle',
      DishGroup.dog => 'Low seller',
    };

String dishGroupPlural(DishGroup g) => switch (g) {
      DishGroup.star => 'Stars',
      DishGroup.workhorse => 'Workhorses',
      DishGroup.puzzle => 'Puzzles',
      DishGroup.dog => 'Low sellers',
    };

/// What the group means, in plain words.
String dishGroupMeaning(DishGroup g) => switch (g) {
      DishGroup.star => 'Popular, and priced above the menu average.',
      DishGroup.workhorse => 'Popular, priced at or below the menu average.',
      DishGroup.puzzle => 'Priced above the menu average, but fewer guests order it.',
      DishGroup.dog => 'Fewer guests order it, and it is priced at or below the menu average.',
    };

/// What to do about it.
String dishGroupAdvice(DishGroup g) => switch (g) {
      DishGroup.star => 'Keep it near the top of the menu and protect its quality.',
      DishGroup.workhorse => 'Guests like it. Try a small price rise, or suggest it with a drink or side.',
      DishGroup.puzzle => 'Try a better photo, a clearer name or a spot near the top of its category.',
      DishGroup.dog => 'Rework the recipe or put it in a combo. Remove it if it stays quiet.',
    };

/// The dishes of one group, or all of them when [group] is null. Keeps the revenue order.
List<EngineeringItem> dishesInGroup(List<EngineeringItem> items, DishGroup? group) =>
    group == null ? items : [for (final i in items) if (i.group == group) i];

const String engineeringCaveat =
    'Groups use how often a dish sells and its selling price. Dish cost is not stored, so this is not a profit report.';

/// "Sells at least 7% of all units" from the summary threshold.
String popularityRuleText(EngineeringSummary s) {
  if (s.dishes == 0) return 'A dish counts as popular when it sells its fair share of all units.';
  return 'A dish counts as popular when it sells at least ${_trimmed(s.thresholdPct)}% of all units sold.';
}

String engineeringTooLittleText(MenuEngineering m) =>
    'Menu groups need at least ${m.minimumDishes} different dishes sold in the period. '
    '${m.summary.dishes == 0 ? 'None sold yet' : '${plural(m.summary.dishes, 'dish', 'dishes')} sold so far'}, so try a longer period.';

/// "Chicken Burger: Size" for an option group.
String variantGroupTitle(VariantGroup g) => '${g.itemName}: ${g.groupName}';

// ---- report schedules -------------------------------------------------------------------------

class ScheduleSection {
  const ScheduleSection(this.key, this.label, this.hint);

  final String key;
  final String label;
  final String hint;
}

/// The sections a digest can hold. The keys are the ones the database accepts.
const List<ScheduleSection> scheduleSections = [
  ScheduleSection('sales', 'Sales', 'Orders, sales and average order, against the period before.'),
  ScheduleSection('top_items', 'Top dishes', 'The dishes that sold the most.'),
  ScheduleSection('payments', 'Payments', 'How guests paid, and what is still unpaid.'),
  ScheduleSection('cancellations', 'Cancellations', 'Cancelled and rejected orders.'),
  ScheduleSection('customers', 'Customers', 'New and returning guests.'),
  ScheduleSection('insights', 'Insights', 'The plain language findings of the period.'),
];

String scheduleSectionLabel(String key) {
  for (final s in scheduleSections) {
    if (s.key == key) return s.label;
  }
  return humanize(key);
}

String frequencyLabel(String frequency) => switch (frequency) {
      'daily' => 'Every day',
      'weekly' => 'Every week',
      'monthly' => 'Every month',
      _ => humanize(frequency),
    };

/// What period a digest of this frequency covers.
String frequencyPeriodText(String frequency) => switch (frequency) {
      'daily' => 'Covers yesterday, compared with the day before.',
      'weekly' => 'Covers the seven days before, compared with the seven days before those.',
      'monthly' => 'Covers the previous calendar month, compared with the month before it.',
      _ => '',
    };

/// "Every Monday at 8 AM", "Every day at 8 AM" or "On day 5 of each month at 8 AM".
String scheduleTimingText({required String frequency, required int sendHour, int? weekday, int? dayOfMonth}) {
  final at = hourLabel(sendHour.clamp(0, 23));
  switch (frequency) {
    case 'weekly':
      return 'Every ${weekdayName(weekday ?? 1)} at $at';
    case 'monthly':
      return 'On day ${dayOfMonth ?? 1} of each month at $at';
    default:
      return 'Every day at $at';
  }
}

String scheduleTiming(ReportSchedule s) =>
    scheduleTimingText(frequency: s.frequency, sendHour: s.sendHour, weekday: s.weekday, dayOfMonth: s.dayOfMonth);

/// "Next: 21 Dec 2026, 8:00 AM", or "Paused" for a schedule that is off.
String scheduleNextText(ReportSchedule s) {
  if (!s.isActive) return 'Paused';
  final next = s.nextRunAt;
  if (next == null) return 'Waiting for the next time';
  return 'Next: ${shortDateTime(next.toLocal())}';
}

/// "Last sent 14 Dec 2026, 8:00 AM", or "Not sent yet".
String scheduleLastText(ReportSchedule s) {
  final last = s.lastSentAt;
  return last == null ? 'Not sent yet' : 'Last sent ${shortDateTime(last.toLocal())}';
}

/// "Sales, Top dishes and Payments".
String scheduleIncludeText(List<String> include) {
  final labels = [for (final k in include) scheduleSectionLabel(k)];
  if (labels.isEmpty) return 'Sales';
  if (labels.length == 1) return labels.first;
  return '${labels.sublist(0, labels.length - 1).join(', ')} and ${labels.last}';
}

final RegExp _email = RegExp(r'^[a-z0-9._%+-]+@[a-z0-9-]+(\.[a-z0-9-]+)*\.[a-z]{2,}$');

/// The same rule the database applies to a recipient.
bool isValidEmail(String value) {
  final v = value.trim().toLowerCase();
  return v.isNotEmpty && v.length <= 160 && _email.hasMatch(v);
}

/// Splits typed text into addresses: separated by commas, semicolons, spaces or new lines. Lower case,
/// without duplicates, in the order typed.
List<String> parseRecipients(String raw) {
  final seen = <String>{};
  final out = <String>[];
  for (final part in raw.split(RegExp(r'[,;\s]+'))) {
    final v = part.trim().toLowerCase();
    if (v.isEmpty) continue;
    if (seen.add(v)) out.add(v);
  }
  return out;
}

const int maxScheduleRecipients = 5;
const int maxSchedulesPerBusiness = 20;

/// The first problem with a schedule, in words, or null when it can be saved. The database checks the
/// same things; this lets the form say so before the request.
String? scheduleProblem(ScheduleDraft d) {
  final name = d.name.trim();
  if (name.length < 2 || name.length > 80) return 'Give the schedule a name of 2 to 80 characters.';
  if (!const {'daily', 'weekly', 'monthly'}.contains(d.frequency)) return 'Choose daily, weekly or monthly.';
  if (d.sendHour < 0 || d.sendHour > 23) return 'Choose an hour of the day.';
  if (d.frequency == 'weekly' && (d.weekday < 1 || d.weekday > 7)) return 'Choose a weekday for a weekly digest.';
  if (d.frequency == 'monthly' && (d.dayOfMonth < 1 || d.dayOfMonth > 28)) return 'Choose a day of the month from 1 to 28.';
  if (d.recipients.isEmpty) return 'Add at least one email address.';
  if (d.recipients.length > maxScheduleRecipients) return 'A digest can go to $maxScheduleRecipients people at most.';
  for (final r in d.recipients) {
    if (!isValidEmail(r)) return 'Check the email address $r.';
  }
  if (d.include.isEmpty) return 'Choose at least one section to include.';
  return null;
}

/// The recipients that are not valid addresses, for showing next to the field.
List<String> invalidRecipients(List<String> recipients) => [for (final r in recipients) if (!isValidEmail(r)) r];
