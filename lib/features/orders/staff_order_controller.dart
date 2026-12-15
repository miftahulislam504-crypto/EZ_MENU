import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../core/session/session_providers.dart';
import '../../core/supabase/error_text.dart';
import '../ordering/cart_logic.dart';
import '../ordering/growth_logic.dart';
import '../ordering/growth_models.dart';
import '../ordering/growth_repository.dart';
import '../ordering/order_models.dart';
import '../ordering/ordering_repository.dart';
import '../public_menu/public_menu_models.dart';
import '../public_menu/public_menu_repository.dart';
import '../tables/tables_repository.dart';
import 'orders_repository.dart';
import 'staff_order_flow.dart';
import 'staff_order_logic.dart';
import 'staff_order_repository.dart';

/// What the branch takes (types, delivery areas, tax) for the staff screen.
final staffOrderOptionsProvider = FutureProvider.autoDispose.family<OrderOptions, String>(
  (ref, branchId) => ref.watch(orderingRepositoryProvider).options(branchId),
);

/// The menu staff pick dishes from. It is the same menu guests see, loaded in
/// preview mode so it works while ordering is switched off and is not counted
/// as a scan.
final staffMenuProvider = FutureProvider.autoDispose<PublicMenuData?>((ref) async {
  final business = ref.watch(currentBusinessProvider).valueOrNull;
  final branch = ref.watch(selectedBranchProvider);
  if (business == null || branch == null) return null;
  final result = await ref.watch(publicMenuPreviewProvider(PublicMenuRequest(
    businessSlug: business.slug,
    branchSlug: branch.slug,
    preview: true,
  )).future);
  final data = result.data;
  if (data == null) throw const AppException('The menu could not be loaded.');
  return data;
});

/// Which combos to list: the branch and, when taking a new order, its kind (a
/// combo can be limited to some kinds). A null kind lists every combo on sale.
typedef StaffComboKey = ({String branchId, String? type});

/// The combos staff can put on an order. A branch whose combos cannot be loaded
/// simply shows none; the dishes stay usable.
final staffCombosProvider = FutureProvider.autoDispose.family<List<PublicCombo>, StaffComboKey>((ref, key) async {
  try {
    final combos = await ref.watch(growthRepositoryProvider).combos(key.branchId, orderType: orderTypeFromWire(key.type));
    return orderableCombos(combos);
  } catch (_) {
    return const <PublicCombo>[];
  }
});

/// The order that dishes are being added to.
final staffAddTargetProvider = FutureProvider.autoDispose.family<OrderView?, String>(
  (ref, orderId) => ref.watch(ordersRepositoryProvider).view(orderId),
);

/// The state of one staff order screen: the dishes, the details, the price.
final staffOrderProvider = NotifierProvider.autoDispose
    .family<StaffOrderController, StaffBuilderState, StaffOrderArgs>(StaffOrderController.new);

class StaffOrderController extends AutoDisposeFamilyNotifier<StaffBuilderState, StaffOrderArgs> {
  Timer? _timer;
  int _sequence = 0;
  String _lastKey = '';

  @override
  StaffBuilderState build(StaffOrderArgs arg) {
    ref.onDispose(() => _timer?.cancel());
    final start = StaffBuilderState(
      draft: staffStartDraft(arg),
      clientRequestId: _newRequestId(),
      typeChosen: arg.type != null,
    );
    Future.microtask(_prepare);
    return start;
  }

  String? get _branchId => ref.read(selectedBranchProvider)?.id;

  /// Seats the order at the table of a running sitting, and copies the dishes
  /// of an earlier order when the screen was opened from one.
  Future<void> _prepare() async {
    final session = arg.sessionId;
    if (session != null && !arg.isAddition) {
      try {
        final view = await ref.read(tablesRepositoryProvider).session(session);
        final tableId = arg.tableId ?? view.session.tableId;
        if (tableId != null) {
          state = state.copyWith(
            draft: state.draft.copyWith(
              type: OrderType.dineIn,
              tableId: tableId,
              guests: view.session.guests,
            ),
            typeChosen: true,
          );
        }
      } catch (_) {
        // The table can still be picked by hand.
      }
    }
    final copy = arg.copyOf;
    if (copy != null && !arg.isAddition) {
      try {
        final plan = await ref.read(staffOrderRepositoryProvider).reorderPlan(copy);
        var lines = state.lines;
        for (final line in plan.lines) {
          lines = cartAdd(lines, line).lines;
        }
        final type = plan.type;
        state = state.copyWith(
          lines: lines,
          draft: type == null || arg.type != null || state.typeChosen
              ? state.draft
              : state.draft.copyWith(type: type),
        );
        _requote();
      } catch (_) {
        // The screen starts empty; the person can add dishes by hand.
      }
    }
  }

  /// The branch settings arrived: if the chosen kind of order is switched off,
  /// move to one that is on.
  void adoptOptions(OrderOptions options) {
    final choices = staffTypeChoices(options);
    if (choices.contains(state.draft.type)) return;
    state = state.copyWith(draft: state.draft.copyWith(type: choices.first));
    _requote();
  }

  // ---- the details -----------------------------------------------------------------------

  void updateDraft(StaffOrderDraft Function(StaffOrderDraft draft) change) {
    final next = change(state.draft);
    final typeChanged = next.type != state.draft.type;
    state = state.copyWith(draft: next, typeChosen: typeChanged ? true : state.typeChosen);
    _requote();
  }

  // ---- the dishes ------------------------------------------------------------------------

  CartAddStatus addLine(CartLine line) {
    final result = cartAdd(state.lines, line);
    if (result.status == CartAddStatus.full) return result.status;
    state = state.copyWith(lines: result.lines);
    _requote();
    return result.status;
  }

  void setQuantity(String id, int quantity) {
    state = state.copyWith(lines: cartSetQuantity(state.lines, id, quantity));
    _requote();
  }

  void removeLine(String id) {
    state = state.copyWith(lines: cartRemove(state.lines, id));
    _requote();
  }

  void setLineNote(String id, String? note) {
    state = state.copyWith(lines: cartSetNote(state.lines, id, note));
  }

  void clear() {
    state = state.copyWith(lines: const <CartLine>[], quote: null, quoteError: null);
    _lastKey = '';
  }

  // ---- the price -------------------------------------------------------------------------

  /// Asks for a new price a moment after the last change.
  void _requote() {
    _timer?.cancel();
    final key = staffQuoteKey(state.draft, state.lines);
    if (state.lines.isEmpty) {
      _sequence++;
      _lastKey = '';
      state = state.copyWith(quote: null, quoting: false, quoteError: null);
      return;
    }
    if (key == _lastKey && state.quote != null) return;
    state = state.copyWith(quoting: true);
    _timer = Timer(const Duration(milliseconds: 350), () => _fetchQuote(key));
  }

  Future<void> _fetchQuote(String key) async {
    final branchId = _branchId;
    if (branchId == null) return;
    final mine = ++_sequence;
    try {
      final repo = ref.read(staffOrderRepositoryProvider);
      final quote = arg.isAddition
          ? await repo.quoteDishes(branchId: branchId, lines: state.lines)
          : await repo.quote(branchId: branchId, draft: state.draft, lines: state.lines);
      if (mine != _sequence) return;
      _lastKey = key;
      state = state.copyWith(quote: quote, quoting: false, quoteError: null);
    } catch (error) {
      if (mine != _sequence) return;
      state = state.copyWith(quoting: false, quoteError: friendlyError(error));
    }
  }

  // ---- sending ---------------------------------------------------------------------------

  /// Sends the order. Returns the result; a refusal carries the reasons.
  Future<StaffCreateResult> send() async {
    final branchId = _branchId;
    if (branchId == null) {
      return const StaffCreateResult(ok: false, blockers: ['branch_not_found']);
    }
    state = state.copyWith(sending: true);
    try {
      final result = await ref.read(staffOrderRepositoryProvider).create(
            branchId: branchId,
            draft: state.draft,
            lines: state.lines,
            clientRequestId: state.clientRequestId,
          );
      if (!result.ok) {
        state = state.copyWith(sending: false);
        return result;
      }
      // A new request id for whatever is taken next on this screen.
      state = state.copyWith(sending: false, clientRequestId: _newRequestId());
      return result;
    } catch (_) {
      state = state.copyWith(sending: false);
      rethrow;
    }
  }

  /// Adds the dishes to the running order.
  Future<OrderView> sendAddition(String orderId, {String? note}) async {
    state = state.copyWith(sending: true);
    try {
      final view = await ref.read(staffOrderRepositoryProvider).addItems(orderId, state.lines, note: note);
      state = state.copyWith(sending: false);
      return view;
    } catch (_) {
      state = state.copyWith(sending: false);
      rethrow;
    }
  }

  static String _newRequestId() => const Uuid().v4();
}
