/// Small text helpers shared by the Phase 4 screens (offers, customers,
/// reservations, reports). Pure Dart, unit tested.
library;

const List<String> _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

const List<String> _weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];

/// "5 Dec 2026".
String shortDate(DateTime d) => '${d.day} ${_months[d.month - 1]} ${d.year}';

/// "3:05 PM".
String clockText(DateTime d) {
  final hour = d.hour % 12 == 0 ? 12 : d.hour % 12;
  final minute = d.minute.toString().padLeft(2, '0');
  return '$hour:$minute ${d.hour < 12 ? 'AM' : 'PM'}';
}

/// "5 Dec 2026, 3:05 PM".
String shortDateTime(DateTime d) => '${shortDate(d)}, ${clockText(d)}';

/// "5 Dec" without the year when it is the current year.
String dayMonth(DateTime d, {DateTime? now}) {
  final current = now ?? DateTime.now();
  return d.year == current.year ? '${d.day} ${_months[d.month - 1]}' : shortDate(d);
}

/// "Mon" to "Sun" for an ISO weekday (1 is Monday).
String weekdayShort(int isoDay) => _weekdays[(isoDay - 1).clamp(0, 6)];

/// A database time ("15:30:00" or "15:30") as "3:30 PM". Empty for null.
String timeText(String? hhmm) {
  if (hhmm == null) return '';
  final parts = hhmm.split(':');
  if (parts.length < 2) return hhmm;
  final h = int.tryParse(parts[0]);
  final m = int.tryParse(parts[1]);
  if (h == null || m == null) return hhmm;
  return clockText(DateTime(2000, 1, 1, h, m));
}

/// "HH:mm" for a database time, or null.
String? hhmmOf(String? time) {
  if (time == null) return null;
  final parts = time.split(':');
  if (parts.length < 2) return null;
  return '${parts[0].padLeft(2, '0')}:${parts[1].padLeft(2, '0')}';
}

/// "Every day", "Mon to Fri", "Sat and Sun" or a comma list.
String daysText(List<int> days) {
  final set = {...days}.where((d) => d >= 1 && d <= 7).toList()..sort();
  if (set.isEmpty || set.length == 7) return 'Every day';
  if (set.length == 5 && set.first == 1 && set.last == 5) return 'Mon to Fri';
  if (set.length == 2 && set.first == 6 && set.last == 7) return 'Sat and Sun';
  return set.map(weekdayShort).join(', ');
}

/// "1 order", "3 orders".
String plural(int n, String one, [String? many]) => '$n ${n == 1 ? one : (many ?? '${one}s')}';

/// A compact count: 950, 1.2k, 3.4m.
String compactCount(num value) {
  final v = value.abs();
  if (v < 1000) return value.toStringAsFixed(value == value.roundToDouble() ? 0 : 1);
  if (v < 1000000) return '${(value / 1000).toStringAsFixed(1)}k';
  return '${(value / 1000000).toStringAsFixed(1)}m';
}

/// Turns "birth_month" style words into "Birth month".
String humanize(String raw) {
  if (raw.isEmpty) return raw;
  final spaced = raw.replaceAll('_', ' ');
  return '${spaced[0].toUpperCase()}${spaced.substring(1)}';
}
