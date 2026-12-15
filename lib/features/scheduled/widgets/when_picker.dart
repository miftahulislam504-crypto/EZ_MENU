import 'package:flutter/material.dart';

import '../scheduled_logic.dart';

/// Lets the person choose a day and a time, rounded up to the next quarter
/// hour. Returns null when dismissed.
Future<DateTime?> pickWhen(
  BuildContext context, {
  DateTime? initial,
  int maxDays = 30,
  String helpText = 'Choose a day',
}) async {
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  var start = initial ?? roundUpQuarter(now.add(const Duration(minutes: 30)));
  if (start.isBefore(today)) start = roundUpQuarter(now.add(const Duration(minutes: 30)));

  final date = await showDatePicker(
    context: context,
    initialDate: DateTime(start.year, start.month, start.day),
    firstDate: today,
    lastDate: today.add(Duration(days: maxDays)),
    helpText: helpText,
  );
  if (date == null || !context.mounted) return null;
  final time = await showTimePicker(
    context: context,
    initialTime: TimeOfDay.fromDateTime(start),
    helpText: 'Choose a time',
  );
  if (time == null) return null;
  return roundUpQuarter(DateTime(date.year, date.month, date.day, time.hour, time.minute));
}
