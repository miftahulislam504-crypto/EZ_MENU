import 'alert_tone.dart';
import 'order_summary.dart';

/// What one refresh of the live board found.
class BoardUpdate {
  const BoardUpdate({
    required this.orders,
    required this.attention,
    required this.overdue,
    required this.arrivals,
    required this.firstLoad,
  });

  final List<OrderSummary> orders;

  /// Orders waiting to be accepted (the number on the Orders tab).
  final int attention;

  /// New orders that have waited longer than the branch's alert time.
  final int overdue;

  /// Orders that appeared since the last refresh.
  final List<OrderSummary> arrivals;

  /// The first refresh after opening a branch. Nothing counts as an arrival
  /// then, so opening the app does not ring for orders that were already there.
  final bool firstLoad;
}

/// Keeps track of which orders this device has already announced, and decides
/// when it should make a sound. It holds no timers and no network code, so the
/// rules can be tested directly; the board controller feeds it every refresh.
class BoardEngine {
  final Set<String> _announced = <String>{};
  bool _baselined = false;
  DateTime? _lastRingAt;

  DateTime? get lastRingAt => _lastRingAt;

  /// Forget everything, for example when another branch is opened.
  void reset() {
    _announced.clear();
    _baselined = false;
    _lastRingAt = null;
  }

  /// An order this device changed itself (accepted, cancelled) needs no alert.
  void markKnown(String orderId) => _announced.add(orderId);

  BoardUpdate apply(
    List<OrderSummary> orders, {
    required DateTime now,
    required int alertMinutes,
  }) {
    final first = !_baselined;
    final List<OrderSummary> arrivals;
    if (first) {
      arrivals = const <OrderSummary>[];
      _announced.addAll(orders.map((o) => o.id));
      _baselined = true;
    } else {
      arrivals = detectArrivals(announced: _announced, current: orders);
      _announced.addAll(arrivals.map((o) => o.id));
    }
    // Orders that left the board never come back; do not keep their ids.
    final present = {for (final o in orders) o.id};
    _announced.retainWhere(present.contains);

    return BoardUpdate(
      orders: orders,
      attention: attentionCount(orders),
      overdue: overdueCount(orders, now, alertMinutes),
      arrivals: arrivals,
      firstLoad: first,
    );
  }

  /// Whether to ring for [update]. Remembers the time when it says yes, so a
  /// waiting order repeats once a minute and not on every refresh.
  AlertDecision decide(BoardUpdate update, OrderAlertPrefs prefs, DateTime now) {
    final decision = decideAlert(
      prefs: prefs,
      now: now,
      newArrivals: update.arrivals.length,
      overdue: update.overdue,
      lastRingAt: _lastRingAt,
    );
    if (decision != AlertDecision.none) _lastRingAt = now;
    return decision;
  }
}
