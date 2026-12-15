import '../../core/logic/money.dart';
import '../../core/utils/json_utils.dart';
import '../ordering/order_labels.dart';
import '../ordering/order_models.dart';
import 'payment_logic.dart';

enum TimelineKind { placed, status, payment, refund, edit, discount, note }

/// One line of an order's history, ready to draw.
class TimelineEntry {
  const TimelineEntry({
    required this.kind,
    required this.title,
    this.details = const <String>[],
    this.actor = '',
    this.at,
    this.warning = false,
  });

  final TimelineKind kind;
  final String title;

  /// Short lines under the title (amounts, edited items, reasons).
  final List<String> details;

  /// "Customer", "Staff", "Payment gateway" or "System".
  final String actor;
  final DateTime? at;

  /// Something to look at (a failed payment, an amount that did not match).
  final bool warning;
}

String actorLabel(String? kind) {
  switch (kind) {
    case 'customer':
      return 'Customer';
    case 'staff':
      return 'Staff';
    case 'gateway':
      return 'Payment gateway';
    case 'system':
      return 'System';
  }
  return '';
}

/// The history of an order, oldest first (the database already sorts it).
List<TimelineEntry> buildTimeline(List<OrderEventView> events, {String currency = 'BDT'}) {
  String money(Object? value) {
    final n = value is num ? value.toDouble() : double.tryParse('$value');
    return n == null ? '' : formatMoney(n, currency: currency);
  }

  final entries = <TimelineEntry>[];
  for (final e in events) {
    final message = e.message?.trim() ?? '';
    final actor = actorLabel(e.actorKind);
    switch (e.kind) {
      case 'placed':
        entries.add(TimelineEntry(
          kind: TimelineKind.placed,
          title: 'Order placed',
          details: [
            if (message.isNotEmpty && message != 'Order placed') message,
          ],
          actor: actor,
          at: e.createdAt,
        ));
      case 'status':
        final to = e.toStatus ?? '';
        final cancelled = to == OrderStatus.cancelled || to == OrderStatus.rejected;
        entries.add(TimelineEntry(
          kind: TimelineKind.status,
          title: statusLabel(to, bangla: false),
          details: [
            if (message.isNotEmpty) cancelled ? 'Reason: $message' : message,
          ],
          actor: actor,
          at: e.createdAt,
          warning: cancelled,
        ));
      case 'payment':
        final meta = e.meta;
        final amount = meta['amount'];
        final method = meta['method'];
        final details = <String>[];
        if (amount != null && method is String) {
          details.add('${money(amount)} by ${PayMethod.shortLabel(method)}');
        } else if (amount != null) {
          details.add(money(amount));
        }
        final reference = meta['reference'];
        if (reference is String && reference.trim().isNotEmpty) {
          details.add('Reference: ${reference.trim()}');
        }
        final channel = meta['channel'];
        if (channel is String && channel.trim().isNotEmpty) details.add('Channel: ${channel.trim()}');
        final reason = meta['reason'];
        if (reason is String && reason.trim().isNotEmpty) details.add('Reason: ${reason.trim()}');
        if (meta.containsKey('expected') && meta.containsKey('received')) {
          details.add('Expected ${money(meta['expected'])}, received ${money(meta['received'])}');
        }
        final lower = message.toLowerCase();
        entries.add(TimelineEntry(
          kind: TimelineKind.payment,
          title: message.isEmpty ? 'Payment' : message,
          details: details,
          actor: actor,
          at: e.createdAt,
          warning: meta.containsKey('expected') || lower.contains('failed') || lower.contains('cancelled'),
        ));
      case 'refund':
        final meta = e.meta;
        final method = meta['method'];
        entries.add(TimelineEntry(
          kind: TimelineKind.refund,
          title: 'Refund ${money(meta['amount'])}'.trim(),
          details: [
            if (method is String) 'Returned by ${PayMethod.shortLabel(method)}',
            if (message.isNotEmpty) 'Reason: $message',
          ],
          actor: actor,
          at: e.createdAt,
        ));
      case 'edit':
        final meta = e.meta;
        final lines = <String>[];
        final changes = meta['changes'];
        if (changes is List) {
          for (final change in changes) {
            if (change is! Map) continue;
            final map = Map<String, dynamic>.from(change);
            final name = map.str('name') ?? 'Item';
            final from = map['from'];
            final to = map['to'];
            lines.add(to == 0 || to == '0' ? '$name: removed' : '$name: $from to $to');
          }
        }
        final before = meta['total_before'];
        final after = meta['total_after'];
        entries.add(TimelineEntry(
          kind: TimelineKind.edit,
          title: 'Items changed',
          details: [
            ...lines,
            if (before != null && after != null) 'Total ${money(before)} to ${money(after)}',
            if (message.isNotEmpty) 'Reason: $message',
          ],
          actor: actor,
          at: e.createdAt,
        ));
      case 'discount':
        final meta = e.meta;
        final raw = meta['amount'];
        final amount = raw is num ? raw.toDouble() : double.tryParse('$raw');
        final given = amount != null && amount > 0;
        final reason = meta['reason'];
        final before = meta['total_before'];
        final after = meta['total_after'];
        entries.add(TimelineEntry(
          kind: TimelineKind.discount,
          title: given ? 'Discount ${money(amount)}' : 'Discount removed',
          details: [
            if (given && reason is String && reason.trim().isNotEmpty) 'Reason: ${reason.trim()}',
            if (before != null && after != null) 'Total ${money(before)} to ${money(after)}',
          ],
          actor: actor,
          at: e.createdAt,
        ));
      default:
        if (message.isEmpty) continue;
        entries.add(TimelineEntry(
          kind: TimelineKind.note,
          title: message,
          actor: actor,
          at: e.createdAt,
        ));
    }
  }
  return entries;
}
