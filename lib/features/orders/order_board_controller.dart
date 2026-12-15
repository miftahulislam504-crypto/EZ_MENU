import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/session/session_providers.dart';
import '../../core/supabase/supabase_providers.dart';
import 'alert_player.dart';
import 'alert_tone.dart';
import 'board_engine.dart';
import 'order_permissions.dart';
import 'order_summary.dart';
import 'orders_repository.dart';

const Object _keep = Object();

/// The live board of the branch being worked on.
class OrderBoardState {
  const OrderBoardState({
    this.branchId,
    this.orders = const <OrderSummary>[],
    this.loading = true,
    this.error,
    this.revision = 0,
    this.attention = 0,
    this.overdue = 0,
    this.arrivalSeq = 0,
    this.lastArrivals = const <OrderSummary>[],
    this.soundBlocked = false,
    this.updatedAt,
    this.live = false,
    this.alertMinutes = 5,
  });

  final String? branchId;

  /// Orders that still need work, oldest first.
  final List<OrderSummary> orders;
  final bool loading;

  /// The last refresh failed. The orders shown are from before.
  final Object? error;

  /// Goes up on every successful refresh, so other screens (Home) know when to
  /// read their own numbers again.
  final int revision;

  /// Orders waiting to be accepted: the number on the Orders tab.
  final int attention;
  final int overdue;

  /// Goes up whenever new orders arrive.
  final int arrivalSeq;
  final List<OrderSummary> lastArrivals;

  /// The browser refused to play the alert until the person taps.
  final bool soundBlocked;
  final DateTime? updatedAt;

  /// The realtime connection is up. Refreshing every few seconds covers the
  /// time it is not.
  final bool live;
  final int alertMinutes;

  bool get hasData => updatedAt != null;

  OrderBoardState copyWith({
    List<OrderSummary>? orders,
    bool? loading,
    Object? error = _keep,
    int? revision,
    int? attention,
    int? overdue,
    int? arrivalSeq,
    List<OrderSummary>? lastArrivals,
    bool? soundBlocked,
    DateTime? updatedAt,
    bool? live,
    int? alertMinutes,
  }) =>
      OrderBoardState(
        branchId: branchId,
        orders: orders ?? this.orders,
        loading: loading ?? this.loading,
        error: identical(error, _keep) ? this.error : error,
        revision: revision ?? this.revision,
        attention: attention ?? this.attention,
        overdue: overdue ?? this.overdue,
        arrivalSeq: arrivalSeq ?? this.arrivalSeq,
        lastArrivals: lastArrivals ?? this.lastArrivals,
        soundBlocked: soundBlocked ?? this.soundBlocked,
        updatedAt: updatedAt ?? this.updatedAt,
        live: live ?? this.live,
        alertMinutes: alertMinutes ?? this.alertMinutes,
      );
}

/// Keeps the live board fresh: listens for changes in real time, reads again
/// every few seconds as a safety net, and rings the alert when an order
/// arrives or waits too long.
///
/// It is watched by the app shell, so the alert works on every screen of the
/// dashboard, not only the Orders tab.
class OrderBoardController extends Notifier<OrderBoardState> {
  static const Duration pollEvery = Duration(seconds: 15);

  final BoardEngine _engine = BoardEngine();
  Timer? _poll;
  Timer? _debounce;
  RealtimeChannel? _channel;
  OrdersRepository? _repo;
  bool _busy = false;
  bool _again = false;
  int _generation = 0;
  int _alertMinutes = 5;

  @override
  OrderBoardState build() {
    final branch = ref.watch(selectedBranchProvider);
    final userId = ref.watch(currentUserIdProvider);
    final generation = ++_generation;
    _engine.reset();
    _busy = false;
    _again = false;
    ref.onDispose(_stop);
    if (branch == null || userId == null) return const OrderBoardState(loading: false);
    final repo = ref.read(ordersRepositoryProvider);
    _repo = repo;
    Future<void>.microtask(() => _start(generation, repo, branch.id));
    return OrderBoardState(branchId: branch.id, loading: true);
  }

  void _stop() {
    _poll?.cancel();
    _debounce?.cancel();
    _poll = null;
    _debounce = null;
    final channel = _channel;
    _channel = null;
    if (channel != null) {
      final repo = _repo;
      if (repo != null) unawaited(repo.unsubscribe(channel).catchError((Object _) {}));
    }
  }

  Future<void> _start(int generation, OrdersRepository repo, String branchId) async {
    try {
      _alertMinutes = await repo.pendingAlertMinutes(branchId);
    } catch (_) {
      _alertMinutes = 5;
    }
    if (generation != _generation) return;
    state = state.copyWith(alertMinutes: _alertMinutes);
    await _load(generation);
    if (generation != _generation) return;
    try {
      _channel = repo.subscribe(
        branchId,
        _onRemoteChange,
        onStatus: (connected) {
          if (generation == _generation && state.live != connected) {
            state = state.copyWith(live: connected);
          }
        },
      );
    } catch (_) {
      // Without realtime the timer below still keeps the board current.
    }
    _poll = Timer.periodic(pollEvery, (_) {
      if (generation == _generation) unawaited(_load(generation));
    });
  }

  void _onRemoteChange() {
    final generation = _generation;
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 400), () {
      if (generation == _generation) unawaited(_load(generation));
    });
  }

  /// Reads the board again now (pull to refresh, or after the person acted).
  Future<void> refresh() => _load(_generation);

  Future<void> _load(int generation) async {
    final branchId = state.branchId;
    final repo = _repo;
    if (branchId == null || repo == null) return;
    if (_busy) {
      _again = true;
      return;
    }
    _busy = true;
    try {
      do {
        _again = false;
        final orders = await repo.active(branchId);
        if (generation != _generation) return;
        final now = DateTime.now();
        final update = _engine.apply(orders, now: now, alertMinutes: _alertMinutes);
        var next = state.copyWith(
          orders: update.orders,
          loading: false,
          error: null,
          revision: state.revision + 1,
          attention: update.attention,
          overdue: update.overdue,
          updatedAt: now,
        );
        if (update.arrivals.isNotEmpty) {
          next = next.copyWith(arrivalSeq: state.arrivalSeq + 1, lastArrivals: update.arrivals);
        }
        state = next;
        await _ringIfNeeded(generation, update, now);
      } while (_again && generation == _generation);
    } catch (e) {
      if (generation == _generation) state = state.copyWith(loading: false, error: e);
    } finally {
      _busy = false;
    }
  }

  Future<void> _ringIfNeeded(int generation, BoardUpdate update, DateTime now) async {
    final prefs = ref.read(alertPrefsProvider);
    final decision = _engine.decide(update, prefs, now);
    if (decision == AlertDecision.none) return;
    final played = await ref.read(alertPlayerProvider).play(prefs.tone, prefs.volume);
    if (generation == _generation) {
      // Only the web blocks sound before a tap; phones play without asking.
      state = state.copyWith(soundBlocked: kIsWeb && !played);
    }
  }

  /// Called from a tap, which lets the browser play sound from then on.
  Future<void> enableSound() async {
    final prefs = ref.read(alertPrefsProvider);
    final played = await ref.read(alertPlayerProvider).play(prefs.tone, prefs.volume);
    state = state.copyWith(soundBlocked: kIsWeb && !played);
  }

  /// Shows a change made on this device at once, before the next refresh
  /// confirms it. Orders that reached an end state leave the board.
  void applyStatus(String orderId, String status) {
    _engine.markKnown(orderId);
    final updated = <OrderSummary>[];
    for (final order in state.orders) {
      if (order.id != orderId) {
        updated.add(order);
      } else if (liveStatuses.contains(status)) {
        updated.add(order.copyWith(status: status));
      }
    }
    state = state.copyWith(orders: updated, attention: attentionCount(updated));
    unawaited(refresh());
  }
}

final orderBoardProvider = NotifierProvider<OrderBoardController, OrderBoardState>(
  OrderBoardController.new,
);

/// The number on the Orders tab.
final orderBadgeProvider = Provider<int>(
  (ref) => ref.watch(orderBoardProvider.select((s) => s.attention)),
);

/// The signed-in person's role in the business being worked on.
final memberRoleProvider = FutureProvider<String?>((ref) async {
  final businessId = ref.watch(currentBusinessIdProvider);
  final userId = ref.watch(currentUserIdProvider);
  if (businessId == null || userId == null) return null;
  return ref.watch(ordersRepositoryProvider).memberRole(businessId, userId);
});

/// What the signed-in person may do with orders. Nothing until the role is
/// known, so a button never appears and then disappears.
final orderPermissionsProvider = Provider<OrderPermissions>((ref) {
  final access = ref.watch(accessProfileProvider);
  if (access.active) return OrderPermissions(access.role, access: access);
  final role = ref.watch(memberRoleProvider).valueOrNull;
  return role == null ? OrderPermissions.none : OrderPermissions(role);
});
