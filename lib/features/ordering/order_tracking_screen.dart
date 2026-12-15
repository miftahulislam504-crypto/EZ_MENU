import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../app/routes.dart';
import '../../core/logic/bd_phone.dart';
import '../../core/logic/money.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_theme.dart';
import '../../core/theme/menu_palette.dart';
import '../../core/utils/launch.dart';
import '../../core/utils/public_links.dart';
import '../public_menu/widgets/menu_item_card.dart' show MenuTag;
import '../receipt/receipt_sheet.dart';
import '../public_menu/widgets/menu_scope.dart';
import 'growth_logic.dart';
import 'order_labels.dart';
import 'order_models.dart';
import 'ordering_repository.dart';
import 'widgets/checkout_parts.dart';
import 'widgets/order_feedback_card.dart';
import 'widgets/reschedule_sheet.dart';

/// The customer's page for one order, opened by its secret link (`/o/<token>`).
/// It follows the order as the restaurant moves it along, lets the customer
/// pay online when that is still open, cancel while the restaurant has not
/// accepted it, and call or message the restaurant.
class OrderTrackingScreen extends ConsumerStatefulWidget {
  const OrderTrackingScreen({super.key, required this.token, this.payResult});

  final String token;

  /// `success`, `failed`, `cancelled`, `pending` or `unknown`, set when the
  /// payment page sent the customer back here.
  final String? payResult;

  @override
  ConsumerState<OrderTrackingScreen> createState() => _OrderTrackingScreenState();
}

class _OrderTrackingScreenState extends ConsumerState<OrderTrackingScreen> {
  static const String _languageKey = 'public_menu_language';
  static const Duration _pollEvery = Duration(seconds: 8);

  OrderView? _view;
  bool _loading = true;
  bool _notFound = false;
  bool? _savedBangla;
  bool? _chosenBangla;
  bool _busy = false;
  String? _actionError;
  String? _payResult;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _payResult = widget.payResult;
    _loadLanguage();
    _load();
    _timer = Timer.periodic(_pollEvery, (_) {
      final view = _view;
      if (view == null) return;
      final waiting = view.order.paymentStatus == 'pending';
      if (view.order.isActive || waiting) _load(silent: true);
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _loadLanguage() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getString(_languageKey);
      if (!mounted) return;
      setState(() => _savedBangla = saved == 'bn' ? true : (saved == 'en' ? false : null));
    } catch (_) {
      // Storage may be unavailable; the order's own language is used.
    }
  }

  Future<void> _setLanguage(bool bangla) async {
    setState(() => _chosenBangla = bangla);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_languageKey, bangla ? 'bn' : 'en');
    } catch (_) {}
  }

  Future<void> _load({bool silent = false}) async {
    if (!silent && mounted) setState(() => _loading = _view == null);
    try {
      final view = await ref.read(orderingRepositoryProvider).tracking(widget.token);
      if (!mounted) return;
      setState(() {
        _loading = false;
        if (view == null) {
          if (_view == null) _notFound = true;
        } else {
          _view = view;
          _notFound = false;
        }
      });
    } catch (_) {
      if (!mounted) return;
      // A failed refresh keeps what is already on screen.
      setState(() {
        _loading = false;
      });
    }
  }

  bool _banglaFor(OrderView? view) =>
      _chosenBangla ?? _savedBangla ?? (view == null ? false : view.order.language == 'bn');

  MenuLook _lookFor(OrderView? view, bool bangla) {
    final base = Theme.of(context).textTheme.bodyMedium ?? const TextStyle();
    if (view == null) {
      return MenuLook(
        palette: MenuPalette.light,
        brand: AppColors.leaf,
        currency: 'BDT',
        bangla: bangla,
        isGrid: false,
        baseText: base,
      );
    }
    return MenuLook(
      palette: MenuPalette.of(view.business.menuTheme),
      brand: hexToColor(view.business.brandColor),
      currency: view.order.currency,
      bangla: bangla,
      isGrid: false,
      baseText: base,
    );
  }

  // ---- actions ----------------------------------------------------------------------

  Future<void> _pay(String choice, bool bangla) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _actionError = null;
    });
    try {
      final url = await ref.read(orderingRepositoryProvider).startOnlinePayment(widget.token, choice: choice);
      final opened = await openUrlSameTab(url);
      if (!opened && mounted) {
        setState(() => _actionError = pick(bangla, 'The payment page could not be opened.',
            'পেমেন্ট পেজ খোলা যায়নি।'));
      }
    } catch (error) {
      if (mounted) setState(() => _actionError = payStartErrorText(error, bangla: bangla));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _cancel(MenuLook menu) async {
    final bangla = menu.bangla;
    final reason = TextEditingController();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: menu.palette.paper,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: Text(pick(bangla, 'Cancel this order?', 'অর্ডারটি বাতিল করবেন?'),
            style: menu.text(17, weight: FontWeight.w800)),
        content: TextField(
          controller: reason,
          maxLength: 200,
          maxLines: 2,
          minLines: 1,
          style: menu.text(14),
          decoration: InputDecoration(
            hintText: pick(bangla, 'Reason (optional)', 'কারণ (ঐচ্ছিক)'),
            hintStyle: menu.text(14, color: menu.palette.muted),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(pick(bangla, 'Keep order', 'অর্ডার রাখুন'),
                style: menu.text(14, weight: FontWeight.w700, color: menu.accent)),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(pick(bangla, 'Cancel order', 'বাতিল করুন'),
                style: menu.text(14, weight: FontWeight.w800, color: menu.palette.closed)),
          ),
        ],
      ),
    );
    final text = reason.text.trim();
    reason.dispose();
    if (confirmed != true || !mounted) return;

    setState(() {
      _busy = true;
      _actionError = null;
    });
    try {
      final code = await ref
          .read(orderingRepositoryProvider)
          .cancel(widget.token, reason: text.isEmpty ? null : text);
      if (!mounted) return;
      if (code != null) setState(() => _actionError = cancelErrorText(code, bangla: bangla));
      await _load(silent: true);
    } catch (error) {
      if (mounted) setState(() => _actionError = customerErrorText(error, bangla: bangla));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _snack(String text, MenuLook menu) {
    final messenger = ScaffoldMessenger.maybeOf(context);
    messenger?.hideCurrentSnackBar();
    messenger?.showSnackBar(SnackBar(content: Text(text, style: menu.text(14, color: Colors.white))));
  }

  /// Calls the waiter or asks for the bill (`call_waiter` or `request_bill`).
  Future<void> _serviceRequest(String kind, MenuLook menu) async {
    final bangla = menu.bangla;
    setState(() {
      _busy = true;
      _actionError = null;
    });
    try {
      final code = await ref.read(orderingRepositoryProvider).serviceRequest(widget.token, kind: kind);
      if (!mounted) return;
      if (code != null) {
        setState(() => _actionError = serviceErrorText(code, bangla: bangla));
      } else {
        _snack(
          kind == 'call_waiter'
              ? pick(bangla, 'A waiter has been called to your table.', 'আপনার টেবিলে ওয়েটারকে ডাকা হয়েছে।')
              : pick(bangla, 'The bill has been requested.', 'বিল চাওয়া হয়েছে।'),
          menu,
        );
      }
      await _load(silent: true);
    } catch (error) {
      if (mounted) setState(() => _actionError = customerErrorText(error, bangla: bangla));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Moves a scheduled order to another time the restaurant offers.
  Future<void> _reschedule(OrderView view, MenuLook menu) async {
    final bangla = menu.bangla;
    final branchId = view.order.branchId;
    final current = view.order.scheduledFor;
    if (branchId == null || current == null) return;
    final picked = await showCustomerRescheduleSheet(context, menu: menu, branchId: branchId, current: current);
    if (picked == null || !mounted) return;
    setState(() {
      _busy = true;
      _actionError = null;
    });
    try {
      final code = await ref.read(orderingRepositoryProvider).reschedule(widget.token, picked);
      if (!mounted) return;
      if (code != null) {
        setState(() => _actionError = rescheduleErrorText(code, bangla: bangla));
      } else {
        _snack(pick(bangla, 'The time was changed.', 'সময় বদলানো হয়েছে।'), menu);
      }
      await _load(silent: true);
    } catch (error) {
      if (mounted) setState(() => _actionError = customerErrorText(error, bangla: bangla));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  // ---- build --------------------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final view = _view;
    final bangla = _banglaFor(view);
    final look = _lookFor(view, bangla);

    Widget body;
    if (view != null) {
      body = _content(view, look);
    } else if (_loading) {
      body = Center(child: CircularProgressIndicator(color: look.brand));
    } else if (_notFound) {
      body = _message(
        look,
        icon: Icons.search_off_rounded,
        title: pick(bangla, 'Order not found', 'অর্ডার পাওয়া যায়নি'),
        text: pick(bangla, 'Check that you opened the full link you were given.',
            'আপনাকে দেওয়া পুরো লিংকটি খুলেছেন কি না দেখুন।'),
      );
    } else {
      body = _message(
        look,
        icon: Icons.wifi_off_rounded,
        title: pick(bangla, 'Could not load the order', 'অর্ডার লোড করা যায়নি'),
        text: pick(bangla, 'Check your connection and try again.', 'সংযোগ দেখে আবার চেষ্টা করুন।'),
        retry: _load,
      );
    }

    return MenuScope(
      style: look,
      child: Scaffold(
        backgroundColor: look.palette.paper,
        body: SafeArea(child: body),
      ),
    );
  }

  Widget _message(MenuLook menu, {required IconData icon, required String title, required String text, VoidCallback? retry}) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 44, color: menu.palette.muted),
            const SizedBox(height: 14),
            Text(title, style: menu.text(18, weight: FontWeight.w800), textAlign: TextAlign.center),
            const SizedBox(height: 6),
            Text(text, style: menu.text(14, color: menu.palette.muted), textAlign: TextAlign.center),
            if (retry != null) ...[
              const SizedBox(height: 18),
              FilledButton(
                onPressed: retry,
                style: FilledButton.styleFrom(
                  backgroundColor: menu.brand,
                  foregroundColor: menu.onBrand,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                ),
                child: Text(pick(menu.bangla, 'Try again', 'আবার চেষ্টা করুন')),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _content(OrderView view, MenuLook menu) {
    final bangla = menu.bangla;
    final order = view.order;
    final businessName = bangla
        ? (view.business.nameBn ?? view.business.nameEn ?? '')
        : (view.business.nameEn ?? view.business.nameBn ?? '');
    final no = bangla ? toBanglaDigits(order.orderNo) : order.orderNo;

    return RefreshIndicator(
      color: menu.brand,
      onRefresh: () => _load(silent: true),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 640),
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(businessName,
                        style: menu.text(16, weight: FontWeight.w800), maxLines: 1, overflow: TextOverflow.ellipsis),
                  ),
                  PickChip(label: 'EN', selected: !bangla, onTap: () => _setLanguage(false)),
                  const SizedBox(width: 6),
                  PickChip(label: 'বাংলা', selected: bangla, onTap: () => _setLanguage(true)),
                ],
              ),
              const SizedBox(height: 18),
              Text(pick(bangla, 'Order #$no', 'অর্ডার #$no'), style: menu.text(24, weight: FontWeight.w800)),
              const SizedBox(height: 2),
              Text(_subtitle(view, bangla), style: menu.text(13.5, color: menu.palette.muted)),
              if (_payResult != null) ...[
                const SizedBox(height: 14),
                _PayResultBanner(
                  result: _payResult!,
                  onDismiss: () => setState(() => _payResult = null),
                ),
              ],
              const SizedBox(height: 16),
              _StatusCard(view: view),
              if (_showPayment(view)) ...[
                const SizedBox(height: 14),
                _paymentCard(view, menu),
              ],
              const SizedBox(height: 14),
              _detailsCard(view, menu),
              const SizedBox(height: 14),
              _itemsCard(view, menu),
              if (view.feedback.enabled) ...[
                const SizedBox(height: 14),
                OrderFeedbackCard(
                  orderToken: widget.token,
                  feedback: view.feedback,
                  onChanged: () => _load(silent: true),
                ),
              ],
              if (_actionError != null) ...[
                const SizedBox(height: 14),
                CheckoutNotice(messages: [_actionError!]),
              ],
              const SizedBox(height: 18),
              ..._actions(view, menu),
            ],
          ),
        ),
      ),
    );
  }

  String _subtitle(OrderView view, bool bangla) {
    final order = view.order;
    final parts = <String>[
      orderTypeLabel(order.orderType, bangla: bangla),
      if (order.orderType == 'dine_in' && (order.tableName ?? '').isNotEmpty)
        '${pick(bangla, 'Table', 'টেবিল')} ${order.tableName}',
      if (order.placedAt != null) formatAgo(order.placedAt!, bangla: bangla),
    ];
    return parts.join('  -  ');
  }

  bool _showPayment(OrderView view) =>
      view.can.payOnline || view.order.amountPaid > 0 || view.order.paymentMethod == 'online';

  Widget _paymentCard(OrderView view, MenuLook menu) {
    final bangla = menu.bangla;
    final order = view.order;
    String money(num v) => formatMoney(v, currency: order.currency, bangla: bangla);
    final canAdvance = view.can.payOnline && view.can.advancePercent > 0 && view.can.advanceAmount > 0 &&
        view.can.advanceAmount < order.amountDue;

    return _Card(
      title: pick(bangla, 'Payment', 'পেমেন্ট'),
      trailing: MenuTag(paymentStatusLabel(order.paymentStatus, bangla: bangla), filled: true),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SummaryRow(label: pick(bangla, 'Order total', 'অর্ডারের মোট'), value: money(order.total)),
          if (order.amountPaid > 0)
            SummaryRow(label: pick(bangla, 'Paid', 'পরিশোধিত'), value: money(order.amountPaid), positive: true),
          if (order.amountRefunded > 0)
            SummaryRow(label: pick(bangla, 'Refunded', 'ফেরত'), value: money(order.amountRefunded), muted: true),
          if (order.amountDue > 0)
            SummaryRow(label: pick(bangla, 'Due', 'বাকি'), value: money(order.amountDue), strong: true),
          if (view.can.payOnline) ...[
            const SizedBox(height: 12),
            SizedBox(
              height: 48,
              child: FilledButton(
                onPressed: _busy ? null : () => _pay('full', bangla),
                style: FilledButton.styleFrom(
                  backgroundColor: menu.brand,
                  foregroundColor: menu.onBrand,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                ),
                child: Text(
                  pick(bangla, 'Pay ${money(order.amountDue)} online', '${money(order.amountDue)} অনলাইনে পেমেন্ট করুন'),
                  style: menu.text(15, weight: FontWeight.w800, color: menu.onBrand),
                ),
              ),
            ),
            if (canAdvance) ...[
              const SizedBox(height: 8),
              SizedBox(
                height: 46,
                child: OutlinedButton(
                  onPressed: _busy ? null : () => _pay('advance', bangla),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: menu.accent,
                    side: BorderSide(color: menu.brand),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                  ),
                  child: Text(
                    pick(bangla, 'Pay ${money(view.can.advanceAmount)} advance (${view.can.advancePercent}%)',
                        '${money(view.can.advanceAmount)} অগ্রিম দিন (${view.can.advancePercent}%)'),
                    style: menu.text(14.5, weight: FontWeight.w800, color: menu.accent),
                  ),
                ),
              ),
            ],
          ],
        ],
      ),
    );
  }

  Widget _detailsCard(OrderView view, MenuLook menu) {
    final bangla = menu.bangla;
    final order = view.order;
    final rows = <(String, String)>[
      if (order.scheduledFor != null)
        (pick(bangla, 'Scheduled for', 'নির্ধারিত সময়'), formatWhen(order.scheduledFor!, bangla: bangla))
      else if (order.estimatedReadyAt != null && order.isActive)
        (
          order.orderType == 'delivery'
              ? pick(bangla, 'Expected by', 'পৌঁছানোর সম্ভাব্য সময়')
              : pick(bangla, 'Ready around', 'প্রস্তুত হবে প্রায়'),
          formatClock(order.estimatedReadyAt!, bangla: bangla),
        ),
      if ((order.customerName ?? '').isNotEmpty) (pick(bangla, 'Name', 'নাম'), order.customerName!),
      if ((order.customerPhone ?? '').isNotEmpty)
        (pick(bangla, 'Mobile', 'মোবাইল'), BdPhone.format(order.customerPhone!)),
      if (order.orderType == 'delivery' && !order.delivery.isEmpty)
        (pick(bangla, 'Deliver to', 'ঠিকানা'), order.delivery.oneLine),
      if (order.orderType == 'delivery' && (order.delivery.instructions ?? '').isNotEmpty)
        (pick(bangla, 'Rider note', 'রাইডারের জন্য'), order.delivery.instructions!),
      if (order.orderType != 'delivery')
        (pick(bangla, 'Restaurant', 'রেস্টুরেন্ট'), _branchLine(view, bangla)),
      if ((order.note ?? '').isNotEmpty) (pick(bangla, 'Your note', 'আপনার নোট'), order.note!),
    ];
    if (rows.isEmpty) return const SizedBox.shrink();
    return _Card(
      title: pick(bangla, 'Details', 'বিস্তারিত'),
      child: Column(
        children: [
          for (final row in rows)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 5),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(width: 108, child: Text(row.$1, style: menu.text(13, color: menu.palette.muted))),
                  Expanded(child: Text(row.$2, style: menu.text(13.5, weight: FontWeight.w600, height: 1.4))),
                ],
              ),
            ),
        ],
      ),
    );
  }

  String _branchLine(OrderView view, bool bangla) {
    final branch = view.branch;
    final name = bangla ? (branch.nameBn ?? branch.nameEn) : (branch.nameEn ?? branch.nameBn);
    final place = [branch.address, branch.area].whereType<String>().where((p) => p.trim().isNotEmpty).join(', ');
    return [if ((name ?? '').isNotEmpty) name!, if (place.isNotEmpty) place].join(' - ');
  }

  Widget _dishRow(
    OrderItemView item,
    MenuLook menu,
    String Function(num) money,
    String Function(String?, String?) pickName, {
    bool inCombo = false,
  }) {
    final bangla = menu.bangla;
    return Padding(
      padding: EdgeInsets.only(top: inCombo ? 2 : 6, bottom: inCombo ? 2 : 6, left: inCombo ? 14 : 0),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${bangla ? toBanglaDigits('${item.quantity}') : '${item.quantity}'} x ${pickName(item.nameEn, item.nameBn)}',
                  style: inCombo
                      ? menu.text(13.5, color: menu.palette.muted, height: 1.35)
                      : menu.text(14.5, weight: FontWeight.w700, height: 1.35),
                ),
                if (item.options.isNotEmpty)
                  Text(
                    item.options.map((o) => pickName(o.nameEn, o.nameBn)).where((n) => n.isNotEmpty).join(', '),
                    style: menu.text(12.5, color: menu.palette.muted, height: 1.4),
                  ),
                if (!inCombo && (item.note ?? '').isNotEmpty)
                  Text(
                    '${pick(bangla, 'Note', 'নোট')}: ${item.note}',
                    style: menu.text(12.5, color: menu.palette.muted, height: 1.4),
                  ),
              ],
            ),
          ),
          if (!inCombo) ...[
            const SizedBox(width: 12),
            Text(money(item.lineTotal), style: withTabularFigures(menu.text(14, weight: FontWeight.w600))),
          ],
        ],
      ),
    );
  }

  Widget _comboGroup(
    OrderItemGroup group,
    MenuLook menu,
    String Function(num) money,
    String Function(String?, String?) pickName,
  ) {
    final bangla = menu.bangla;
    final combo = group.combo!;
    final name = combo.name(bangla: bangla);
    final note = group.items.map((i) => i.note).whereType<String>().where((n) => n.isNotEmpty).toList();
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Text(
                  '1 x ${name.isEmpty ? pick(bangla, 'Combo', 'কম্বো') : name}',
                  style: menu.text(14.5, weight: FontWeight.w700, height: 1.35),
                ),
              ),
              const SizedBox(width: 12),
              Text(money(group.total), style: withTabularFigures(menu.text(14, weight: FontWeight.w600))),
            ],
          ),
          for (final dish in group.items) _dishRow(dish, menu, money, pickName, inCombo: true),
          if (note.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(left: 14, top: 2),
              child: Text(
                '${pick(bangla, 'Note', 'নোট')}: ${note.first}',
                style: menu.text(12.5, color: menu.palette.muted, height: 1.4),
              ),
            ),
        ],
      ),
    );
  }

  Widget _itemsCard(OrderView view, MenuLook menu) {
    final bangla = menu.bangla;
    final order = view.order;
    String money(num v) => formatMoney(v, currency: order.currency, bangla: bangla);
    String pickName(String? en, String? bn) => (bangla ? (bn ?? en) : (en ?? bn)) ?? '';

    return _Card(
      title: pick(bangla, 'Items', 'আইটেম'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final group in groupOrderItems(view.items))
            if (group.isCombo)
              _comboGroup(group, menu, money, pickName)
            else
              _dishRow(group.items.first, menu, money, pickName),
          Divider(height: 20, color: menu.palette.line),
          SummaryRow(label: pick(bangla, 'Subtotal', 'সাবটোটাল'), value: money(order.subtotal)),
          if (order.itemSavings > 0)
            SummaryRow(
                label: pick(bangla, 'Offer savings', 'অফারে সাশ্রয়'),
                value: '- ${money(order.itemSavings)}',
                positive: true),
          for (final row in orderDiscountRows(order, bangla: bangla))
            SummaryRow(label: row.label, value: '- ${money(row.amount)}', positive: true),
          if (order.hasService)
            SummaryRow(label: pick(bangla, 'Service charge', 'সার্ভিস চার্জ'), value: money(order.serviceCharge)),
          if (order.hasTax)
            SummaryRow(
              label: order.taxIncluded
                  ? '${order.taxLabel ?? pick(bangla, 'Tax', 'ট্যাক্স')} ${pick(bangla, '(included)', '(অন্তর্ভুক্ত)')}'
                  : (order.taxLabel ?? pick(bangla, 'Tax', 'ট্যাক্স')),
              value: money(order.taxTotal),
              muted: order.taxIncluded,
            ),
          if (order.orderType == 'delivery')
            SummaryRow(
              label: pick(bangla, 'Delivery', 'ডেলিভারি'),
              value: order.deliveryCharge <= 0 ? pick(bangla, 'Free', 'ফ্রি') : money(order.deliveryCharge),
            ),
          Divider(height: 14, color: menu.palette.line),
          SummaryRow(label: pick(bangla, 'Total', 'মোট'), value: money(order.total), strong: true),
        ],
      ),
    );
  }

  List<Widget> _actions(OrderView view, MenuLook menu) {
    final bangla = menu.bangla;
    final phone = view.branch.phone ?? view.business.phone;
    final whatsapp = BdPhone.whatsappLink(view.business.whatsappNumber ?? '');
    Widget outlined(String label, IconData icon, VoidCallback? onTap, {Color? color}) {
      final c = color ?? menu.accent;
      return SizedBox(
        height: 46,
        child: OutlinedButton.icon(
          onPressed: onTap,
          icon: Icon(icon, size: 19),
          label: Text(label, style: menu.text(14, weight: FontWeight.w800, color: c)),
          style: OutlinedButton.styleFrom(
            foregroundColor: c,
            side: BorderSide(color: menu.palette.line),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
          ),
        ),
      );
    }

    final can = view.can;
    final dineIn = view.order.orderType == 'dine_in';
    final until = can.changeUntil;
    return [
      if (dineIn && (can.callWaiter || can.requestBill)) ...[
        if (can.callWaiter) ...[
          outlined(
            can.waiterCalled
                ? pick(bangla, 'A waiter has been called', 'ওয়েটারকে ডাকা হয়েছে')
                : pick(bangla, 'Call a waiter', 'ওয়েটার ডাকুন'),
            can.waiterCalled ? Icons.check_circle_outline_rounded : Icons.notifications_active_outlined,
            _busy || can.waiterCalled ? null : () => _serviceRequest('call_waiter', menu),
          ),
          const SizedBox(height: 8),
        ],
        if (can.requestBill) ...[
          outlined(
            can.billRequested
                ? pick(bangla, 'The bill has been requested', 'বিল চাওয়া হয়েছে')
                : pick(bangla, 'Request the bill', 'বিল চান'),
            can.billRequested ? Icons.check_circle_outline_rounded : Icons.receipt_outlined,
            _busy || can.billRequested ? null : () => _serviceRequest('request_bill', menu),
          ),
          const SizedBox(height: 8),
        ],
      ],
      if (can.reschedule) ...[
        outlined(
          pick(bangla, 'Change the time', 'সময় বদলান'),
          Icons.edit_calendar_outlined,
          _busy ? null : () => _reschedule(view, menu),
        ),
        if (until != null && until.isAfter(DateTime.now()))
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 6, 4, 0),
            child: Text(
              pick(bangla, 'You can change or cancel until ${formatWhen(until, bangla: false)}.',
                  'আপনি ${formatWhen(until, bangla: true)} পর্যন্ত বদলাতে বা বাতিল করতে পারবেন।'),
              style: menu.text(12.5, color: menu.palette.muted),
            ),
          ),
        const SizedBox(height: 8),
      ],
      if (phone != null && phone.trim().isNotEmpty) ...[
        outlined(pick(bangla, 'Call the restaurant', 'রেস্টুরেন্টে ফোন করুন'), Icons.call_outlined,
            () => callPhone(phone)),
        const SizedBox(height: 8),
      ],
      if (whatsapp != null) ...[
        outlined(pick(bangla, 'Message on WhatsApp', 'হোয়াটসঅ্যাপে মেসেজ'), Icons.chat_outlined,
            () => openUrl(whatsapp)),
        const SizedBox(height: 8),
      ],
      if (view.items.isNotEmpty) ...[
        outlined(
          pick(bangla, 'Receipt: print or share', 'রশিদ: প্রিন্ট বা শেয়ার'),
          Icons.receipt_long_outlined,
          () => showCustomerReceiptSheet(
            context,
            view,
            bangla: bangla,
            trackingUrl: PublicLinks.order(widget.token),
          ),
        ),
        const SizedBox(height: 8),
      ],
      outlined(
        pick(bangla, 'Back to the menu', 'মেনুতে ফিরুন'),
        Icons.restaurant_menu_rounded,
        () => context.go(AppRoutes.publicMenu(view.business.slug, view.branch.slug)),
      ),
      if (view.can.cancel) ...[
        const SizedBox(height: 8),
        outlined(
          pick(bangla, 'Cancel order', 'অর্ডার বাতিল করুন'),
          Icons.close_rounded,
          _busy ? null : () => _cancel(menu),
          color: menu.palette.closed,
        ),
      ],
    ];
  }
}

// ---- pieces --------------------------------------------------------------------------------

class _Card extends StatelessWidget {
  const _Card({required this.title, required this.child, this.trailing});

  final String title;
  final Widget child;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final menu = context.menu;
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      decoration: BoxDecoration(
        color: menu.palette.surface,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(child: Text(title, style: menu.text(15, weight: FontWeight.w800))),
              if (trailing != null) trailing!,
            ],
          ),
          const SizedBox(height: 10),
          child,
        ],
      ),
    );
  }
}

class _PayResultBanner extends StatelessWidget {
  const _PayResultBanner({required this.result, required this.onDismiss});

  final String result;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final menu = context.menu;
    final good = result == 'success';
    final bad = result == 'failed' || result == 'cancelled';
    final color = good ? menu.palette.open : (bad ? menu.palette.closed : menu.palette.caution);
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 10, 4, 10),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color.withValues(alpha: 0.35)),
      ),
      child: Row(
        children: [
          Icon(good ? Icons.check_circle_outline_rounded : (bad ? Icons.error_outline_rounded : Icons.info_outline_rounded),
              size: 20, color: color),
          const SizedBox(width: 10),
          Expanded(
            child: Text(payResultText(result, bangla: menu.bangla),
                style: menu.text(13.5, weight: FontWeight.w600, color: color, height: 1.4)),
          ),
          IconButton(
            onPressed: onDismiss,
            icon: Icon(Icons.close_rounded, size: 18, color: color),
            tooltip: menu.bangla ? 'বন্ধ করুন' : 'Dismiss',
          ),
        ],
      ),
    );
  }
}

/// The headline, the current status and the progress line.
class _StatusCard extends StatelessWidget {
  const _StatusCard({required this.view});

  final OrderView view;

  @override
  Widget build(BuildContext context) {
    final menu = context.menu;
    final bangla = menu.bangla;
    final order = view.order;
    final stopped = order.status == OrderStatus.cancelled || order.status == OrderStatus.rejected;
    final color = stopped ? menu.palette.closed : menu.accent;

    return Container(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
      decoration: BoxDecoration(
        color: menu.brand.withValues(alpha: menu.palette.isDark ? 0.16 : 0.08),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: (stopped ? menu.palette.closed : menu.brand).withValues(alpha: 0.30)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            statusLabel(order.status, bangla: bangla, orderType: order.orderType),
            style: menu.text(12.5, weight: FontWeight.w800, color: color),
          ),
          const SizedBox(height: 4),
          Text(statusHeadline(order, bangla: bangla), style: menu.text(18, weight: FontWeight.w800, height: 1.3)),
          if (stopped && (order.cancelReason ?? '').isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(order.cancelReason!, style: menu.text(13.5, color: menu.palette.muted, height: 1.4)),
          ],
          if (!stopped) ...[
            const SizedBox(height: 16),
            _Progress(order: order),
          ],
        ],
      ),
    );
  }
}

class _Progress extends StatelessWidget {
  const _Progress({required this.order});

  final OrderHeader order;

  @override
  Widget build(BuildContext context) {
    final menu = context.menu;
    final bangla = menu.bangla;
    final steps = progressSteps(order.orderType);
    final current = progressIndex(order.status, order.orderType);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (var i = 0; i < steps.length; i++)
          Expanded(
            child: Column(
              children: [
                Row(
                  children: [
                    Expanded(
                      child: i == 0
                          ? const SizedBox(height: 2)
                          : Container(height: 2, color: i <= current ? menu.brand : menu.palette.line),
                    ),
                    AnimatedContainer(
                      duration: const Duration(milliseconds: 260),
                      width: i == current ? 16 : 12,
                      height: i == current ? 16 : 12,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: i <= current ? menu.brand : menu.palette.paper,
                        border: Border.all(color: i <= current ? menu.brand : menu.palette.line, width: 2),
                      ),
                    ),
                    Expanded(
                      child: i == steps.length - 1
                          ? const SizedBox(height: 2)
                          : Container(height: 2, color: i < current ? menu.brand : menu.palette.line),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  stepLabel(steps[i], bangla: bangla, orderType: order.orderType),
                  textAlign: TextAlign.center,
                  style: menu.text(
                    11,
                    weight: i == current ? FontWeight.w800 : FontWeight.w600,
                    color: i <= current ? menu.palette.ink : menu.palette.muted,
                    height: 1.25,
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}
